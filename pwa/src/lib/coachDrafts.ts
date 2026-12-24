// Programs the coach DRAFTED and the lifter has not yet said yes or no to
// (ST-65).
//
// The in-app coach writes a new program with MCP `upsert_program`, which lands
// it unconfirmed (`programs.confirmed_at` null). `confirm_program` is OFF for
// the coach on purpose: only the person confirms (AGENTS.md, plans §
// Claude-written programs). Until this module, nothing in the PWA could do
// that, so a parsed screenshot never reached the calendar
// (`getPlannedWorkouts` reads confirmed programs only).
//
// Writes are the online mutations `confirm_program_draft` and
// `discard_program_draft` (ST-151), with the direct UPDATE under the owner RLS
// policy as the fallback until M5. Online only, never the offline outbox:
// confirming is a decision made looking at the card, and a queued "yes"
// replayed later, possibly under a different account, would be the wrong
// person agreeing. Discard is a soft delete (`discarded_at`); there is no
// delete policy on programs and nothing here needs one.
import { supabase } from "./supabase";
import { throwIf } from "./data";
import { sendMutation, type OnlineAnswer } from "./onlineMutation";
import { todayLocalIso } from "./format";

/** Same threshold and measure as the MCP server's `find_similar_days`
 *  (supabase/functions/mcp-server/lib/loop.ts). Kept equal by a test. */
export const SIMILARITY_THRESHOLD = 0.6;

/** |A ∩ B| / |A ∪ B| over exercise ids; two empty sets are 0 (an empty day is
 *  a draft and matches nothing). Mirror of lib/loop.ts `jaccard`. */
export function jaccard(a: Iterable<string>, b: Iterable<string>): number {
  const sa = new Set(a);
  const sb = new Set(b);
  if (sa.size === 0 && sb.size === 0) return 0;
  let inter = 0;
  for (const x of sa) if (sb.has(x)) inter += 1;
  return inter / (sa.size + sb.size - inter);
}

export interface DraftExercise {
  exercise_id: string;
  name: string;
}

export interface DraftDay {
  id: string;
  day_index: number;
  label: string | null;
  scheduled_date: string | null;
  /** Prescription rows on the day (v_plan_workouts.exercise_count). */
  exercise_count: number;
  /** Distinct exercises in performed order (a ramp is one exercise). */
  exercises: DraftExercise[];
}

/** A confirmed day the draft would double up on, and why. */
export interface DraftOverlap {
  draft_day_id: string;
  program_name: string;
  day_label: string | null;
  scheduled_date: string | null;
  reason: "same_date" | "similar_day";
}

/** One guardrail warning stored with a coach-written program
 *  (`programs.guardrail_review`, written by the MCP server). */
export interface GuardrailNote {
  rule: string;
  reason: string;
  scheduled_date: string | null;
  /** "block" when the program was Claude's claim of a human coach's and the
   *  rule would otherwise have refused it. */
  downgraded_from: string | null;
}

/** What the guardrails said about a draft, and whose program Claude CLAIMED
 *  it was. `authored_by` is the model's own word: the server cannot check
 *  it, so the card has the lifter attest before confirming. */
export interface GuardrailReview {
  authored_by: "claude" | "human_coach";
  warnings: GuardrailNote[];
}

export interface CoachDraft {
  id: string;
  name: string;
  created_at: string;
  days: DraftDay[];
  /** A confirmed, live program already carries this exact name: the shape of
   *  the real incident where upsert_program wrote a second copy of a plan. */
  same_name_as: string | null;
  overlaps: DraftOverlap[];
  /** Null when nothing was recorded: Claude's own program with no warning. */
  review: GuardrailReview | null;
  /** `programs.revision` when the card loaded: what a confirm compares (#111).
   *  Every change the coach makes to the draft's days, rows or review bumps it
   *  in the database, so it also keys the lifter's attestation (ST-184). */
  revision: number;
}

interface ProgramRow {
  id: string;
  name: string;
  created_at: string;
  confirmed_at: string | null;
  guardrail_review?: unknown;
  revision: number;
}

/** Read `programs.guardrail_review` defensively: it is jsonb written by
 *  another process, so anything malformed reads as "nothing recorded" for
 *  the warnings but never hides a claim of human authorship. */
export function parseGuardrailReview(raw: unknown): GuardrailReview | null {
  if (raw === null || typeof raw !== "object") return null;
  const r = raw as { authored_by?: unknown; warnings?: unknown };
  const authored_by = r.authored_by === "human_coach" ? "human_coach" : "claude";
  const warnings: GuardrailNote[] = [];
  if (Array.isArray(r.warnings)) {
    for (const w of r.warnings) {
      if (w === null || typeof w !== "object") continue;
      const v = w as Record<string, unknown>;
      if (typeof v.reason !== "string") continue;
      warnings.push({
        rule: typeof v.rule === "string" ? v.rule : "",
        reason: v.reason,
        scheduled_date: typeof v.scheduled_date === "string" ? v.scheduled_date : null,
        downgraded_from: typeof v.downgraded_from === "string" ? v.downgraded_from : null,
      });
    }
  }
  if (authored_by === "claude" && warnings.length === 0) return null;
  return { authored_by, warnings };
}

interface DayRow {
  id: string;
  program_id: string;
  day_index: number;
  label: string | null;
  scheduled_date: string | null;
  exercise_count: number;
}

interface RxRow {
  id: string;
  planned_workout_id: string;
  exercise_id: string;
  exercise_name: string;
  position: number;
}

/** PostgREST puts `in.(...)` in the URL; keep each list short. */
const ID_CHUNK = 100;
/** Rows per request, under PostgREST's default 1000-row cap. ID_CHUNK bounds
 *  the URL, not the rows: 100 days of 12 prescriptions is 1200. */
const PAGE = 500;

/** Thrown when the draft is no longer what the lifter was looking at: it was
 *  already decided (maybe by a retry whose first answer was lost), discarded,
 *  or the coach changed it since the card loaded. Not a success, and not
 *  worth retrying: the card reloads and shows what is there now. */
export class DraftNotAsReviewed extends Error {
  constructor(message: string) {
    super(message);
    this.name = "DraftNotAsReviewed";
  }
}

const NOT_WAITING = "That draft is no longer waiting for an answer";
const COACH_CHANGED = "The coach changed this draft since you opened it";

/** Read every row of a filtered, uniquely ordered query, page by page. Any
 *  failed page throws: a partial list is never shown. */
async function readAll<T>(
  query: (from: number, to: number) => PromiseLike<{
    data: unknown;
    error: { message: string; code?: string | null } | null;
  }>,
): Promise<T[]> {
  const out: T[] = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await query(from, from + PAGE - 1);
    throwIf(error);
    const page = (data ?? []) as T[];
    out.push(...page);
    if (page.length < PAGE) return out;
  }
}

function chunks<T>(xs: T[], n: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < xs.length; i += n) out.push(xs.slice(i, i + n));
  return out;
}

/** Every prescription row of these days, paged and uniquely ordered. */
async function readRows(dayIds: string[]): Promise<RxRow[]> {
  const out: RxRow[] = [];
  for (const part of chunks(dayIds, ID_CHUNK)) {
    out.push(
      ...(await readAll<RxRow>((from, to) =>
        supabase
          .from("v_resolved_prescriptions")
          .select("id,planned_workout_id,exercise_id,exercise_name,position")
          .in("planned_workout_id", part)
          .order("planned_workout_id")
          .order("position")
          .order("id")
          .range(from, to),
      )),
    );
  }
  return out;
}

function sameName(a: string, b: string): boolean {
  return a.trim().toLowerCase() === b.trim().toLowerCase();
}

/**
 * Which confirmed days would a draft double up on?
 *
 * Two days collide when they sit on the same date, or when a confirmed day
 * that is still ahead (today or later, or undated) asks for a similar set of
 * exercises (Jaccard >= 0.6, the `find_similar_days` rule). Past days are
 * history, not a second copy: a new block that repeats last month's lifts is
 * the normal case and must not read as a duplicate. Empty draft days match
 * nothing.
 */
export function findOverlaps(
  draftDays: DraftDay[],
  liveDays: (DraftDay & { program_name: string })[],
  today: string,
): DraftOverlap[] {
  const out: DraftOverlap[] = [];
  for (const d of draftDays) {
    if (d.exercises.length === 0) continue;
    const mine = d.exercises.map((e) => e.exercise_id);
    for (const live of liveDays) {
      const sameDate =
        d.scheduled_date !== null && d.scheduled_date === live.scheduled_date;
      const ahead = live.scheduled_date === null || live.scheduled_date >= today;
      const similar =
        ahead &&
        jaccard(
          mine,
          live.exercises.map((e) => e.exercise_id),
        ) >= SIMILARITY_THRESHOLD;
      if (!sameDate && !similar) continue;
      out.push({
        draft_day_id: d.id,
        program_name: live.program_name,
        day_label: live.label,
        scheduled_date: live.scheduled_date,
        reason: sameDate ? "same_date" : "similar_day",
      });
    }
  }
  return out;
}

/** Live (undiscarded) unconfirmed programs, newest first, each with what it
 *  contains and what it would double up on. RLS scopes every read to the
 *  caller; `user_id` is filtered too so a mistake there cannot widen it. */
export async function getCoachDrafts(ownerId: string): Promise<CoachDraft[]> {
  // The revision is read FIRST, with the review, before any day or row. An
  // edit that lands between this read and the days shows new days under an
  // old revision, whose confirm is refused; never old days under a new
  // revision, which a confirm would accept (#111).
  const { data: progData, error: pErr } = await supabase
    .from("programs")
    .select("id,name,created_at,confirmed_at,guardrail_review,revision")
    .eq("user_id", ownerId)
    .is("discarded_at", null)
    .order("created_at", { ascending: false });
  throwIf(pErr);
  const programs = (progData ?? []) as ProgramRow[];
  const drafts = programs.filter((p) => p.confirmed_at === null);
  if (drafts.length === 0) return [];
  const confirmed = programs.filter((p) => p.confirmed_at !== null);

  // v_plan_workouts drops templates and discarded days; filter there, never
  // at the call site (plans § Templates).
  const days: DayRow[] = [];
  for (const part of chunks(programs.map((p) => p.id), ID_CHUNK)) {
    days.push(
      ...(await readAll<DayRow>((from, to) =>
        supabase
          .from("v_plan_workouts")
          .select("id,program_id,day_index,label,scheduled_date,exercise_count")
          .eq("user_id", ownerId)
          .in("program_id", part)
          .order("day_index")
          .order("id")
          .range(from, to),
      )),
    );
  }

  // Only the confirmed days an overlap could involve need their exercises:
  // ahead of today, undated, or on a date the draft also uses. A year of
  // finished days would otherwise be read on every Today load.
  const draftIds = new Set(drafts.map((p) => p.id));
  const today = todayLocalIso();
  const draftDates = new Set(
    days
      .filter((d) => draftIds.has(d.program_id) && d.scheduled_date !== null)
      .map((d) => d.scheduled_date!),
  );
  const relevant = days.filter(
    (d) =>
      draftIds.has(d.program_id) ||
      d.scheduled_date === null ||
      d.scheduled_date >= today ||
      draftDates.has(d.scheduled_date),
  );

  const rxRows = await readRows(relevant.map((d) => d.id));
  const exercisesByDay = new Map<string, DraftExercise[]>();
  for (const r of rxRows) {
    const list = exercisesByDay.get(r.planned_workout_id) ?? [];
    if (!list.some((e) => e.exercise_id === r.exercise_id)) {
      list.push({ exercise_id: r.exercise_id, name: r.exercise_name });
    }
    exercisesByDay.set(r.planned_workout_id, list);
  }

  const toDay = (d: DayRow): DraftDay => ({
    id: d.id,
    day_index: d.day_index,
    label: d.label,
    scheduled_date: d.scheduled_date,
    exercise_count: d.exercise_count,
    exercises: exercisesByDay.get(d.id) ?? [],
  });
  const byOrder = (a: DraftDay, b: DraftDay) =>
    a.scheduled_date && b.scheduled_date
      ? a.scheduled_date.localeCompare(b.scheduled_date) ||
        a.day_index - b.day_index
      : a.scheduled_date
        ? -1
        : b.scheduled_date
          ? 1
          : a.day_index - b.day_index;

  const confirmedName = new Map(confirmed.map((p) => [p.id, p.name]));
  const liveDays = relevant
    .filter((d) => confirmedName.has(d.program_id))
    .map((d) => ({ ...toDay(d), program_name: confirmedName.get(d.program_id)! }));

  return drafts.map((p) => {
    const mine = days
      .filter((d) => d.program_id === p.id)
      .map(toDay)
      .sort(byOrder);
    return {
      id: p.id,
      name: p.name,
      created_at: p.created_at,
      days: mine,
      same_name_as: confirmed.find((c) => sameName(c.name, p.name))?.name ?? null,
      overlaps: findOverlaps(mine, liveDays, today),
      review: parseGuardrailReview(p.guardrail_review),
      revision: p.revision,
    };
  });
}

/** True when the mutation decided the draft, false when the server cannot run
 *  it and the direct UPDATE below must. Throws on a refusal, which the server
 *  names from the row it could not update. */
function decided(answer: OnlineAnswer): boolean {
  if (answer.status === "accepted") return true;
  if (answer.status === "direct") return false;
  if (answer.error.code === "draft_changed") throw new DraftNotAsReviewed(COACH_CHANGED);
  if (answer.error.code === "draft_not_pending") throw new DraftNotAsReviewed(NOT_WAITING);
  throwIf(answer.error);
  return false;
}

/** The direct path. One UPDATE, of a still-pending draft only: never re-confirm, never confirm
 *  a discarded program back into existence (the same guard as
 *  confirm_program), and given a revision, only at that revision. True when it
 *  changed the row. RLS and the filters answer "not yours / already decided /
 *  changed since" with zero rows, not an error. */
async function decide(
  programId: string,
  column: "confirmed_at" | "discarded_at",
  revision: number | null,
): Promise<boolean> {
  let update = supabase
    .from("programs")
    .update({ [column]: new Date().toISOString() })
    .eq("id", programId)
    .is("confirmed_at", null)
    .is("discarded_at", null);
  if (revision !== null) update = update.eq("revision", revision);
  const { data, error } = await update.select("id");
  throwIf(error);
  return !!data && data.length > 0;
}

/**
 * The lifter says yes: the program goes onto their calendar.
 *
 * `reviewed` is the draft's `revision` as the card loaded it with what it
 * showed. Every coach change to the draft's days, rows or guardrail review
 * bumps it in the database under the program row lock (#111), and the confirm
 * compares it in its own UPDATE. A coach edit that commits before the
 * confirm, or while the confirm waits on that lock, leaves it nothing to
 * update: refused, and the card reloads. There is no separate check first.
 */
export async function confirmCoachDraft(
  programId: string,
  reviewed: number,
): Promise<void> {
  if (decided(await sendMutation("confirm_program_draft", { program_id: programId, revision: reviewed }))) return;
  if (await decide(programId, "confirmed_at", reviewed)) return;
  // Refused. Reading the row back only chooses the words; the decision was
  // the UPDATE's. Still pending means its revision moved on.
  const { data, error } = await supabase
    .from("programs")
    .select("confirmed_at,discarded_at")
    .eq("id", programId);
  throwIf(error);
  const row = ((data ?? []) as { confirmed_at: string | null; discarded_at: string | null }[])[0];
  const pending = row !== undefined && row.confirmed_at === null && row.discarded_at === null;
  throw new DraftNotAsReviewed(pending ? COACH_CHANGED : NOT_WAITING);
}

/** The lifter says no: soft delete, recoverable from SQL, never a DELETE. */
export async function discardCoachDraft(programId: string): Promise<void> {
  if (decided(await sendMutation("discard_program_draft", { program_id: programId }))) return;
  if (!(await decide(programId, "discarded_at", null))) {
    throw new DraftNotAsReviewed(NOT_WAITING);
  }
}
