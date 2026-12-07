// What the coach knows before it asks anything.
//
// Without this, every question costs a tool round trip before the model can
// say a word — and mid-set, that round trip is the whole latency budget. Worse,
// "should I drop the last set?" is unanswerable without knowing which set they
// are on, and a model that has to go looking may just answer generically
// instead.
//
// So the app hands over the state it already has in memory: what is scheduled,
// what is running, what has been logged so far today. The tools remain the way
// to reach anything deeper (history, trends, other weeks) — this is the
// equivalent of glancing at their phone screen before answering.
//
// Sent with EVERY turn rather than once, because it goes stale the moment they
// log another set, which is exactly when they are most likely to ask.
//
// THE WEEK IS HERE TOO, one line per day. Today alone was not enough: in a
// real user's 13-turn transcript every single turn opened with get_program,
// because on a rest day the block said almost nothing and the model's only
// move was a lookup. The week lines answer "what's on Thursday" outright and
// carry each day's id, which is the one thing update_planned_workout needs and
// the only reason left to call get_program before editing a day.

import { cacheGet, cacheKeys } from "./db";
import { getTrainingPlan, hasLiveSessionForReads, type TrainingPlanRead } from "./data";
import { getCurrentUserId, onUserChange } from "./currentUser";
import { supabase } from "./supabase";
import { reportError } from "./errors";
import { getUnit, getWeekStartsOn } from "./settings";
import type { Unit } from "./units";
import { formatLoad } from "./displayLoad";
import { parseLocalDate, todayLocalIso, workoutName } from "./format";
import { weekDates } from "./calendar";
import type {
  ActiveSession,
  PlannedWorkoutRow,
  ResolvedPrescriptionRow,
  SetInsert,
} from "./types";

function load(
  kg: number | null,
  unit: Unit,
  row?: {
    load_entry?: string | null;
    entered_load?: number | null;
    entered_unit?: Unit | null;
  },
): string {
  if (kg === null) return "by feel";
  // a TOTAL typed in this unit is quoted as typed; everything else at human
  // precision (rule 2, lib/displayLoad.ts). A per-side number is one side and
  // this line is the total, so it is never quoted as typed.
  const typed =
    row?.load_entry === "total" && row.entered_load != null && row.entered_unit
      ? { value: row.entered_load, unit: row.entered_unit }
      : null;
  return `${formatLoad(kg, unit, { typed })} ${unit}`;
}

/** The plan as the app caches it. Only the program ids are needed here. */
interface CachedPlan {
  programs: { id: string }[];
  workouts: PlannedWorkoutRow[];
}

/** How many of a day's exercises a week line names before it stops counting. */
const WEEK_NAME_CAP = 10;

/** Coach conclusions due for a look, capped so the context block cannot
 *  grow without bound as they accumulate. */
export const OBSERVATIONS_CAP = 5;

/** One main lift's movement inside the trend digest. */
export interface TrendLift {
  exercise_id: string;
  name: string;
  e1rm_latest_kg: number | null;
  e1rm_4w_ago_kg: number | null;
  working_sets_this_week: number;
  working_sets_last_week: number;
}

/** `v_trend_digest`, one row per user, computed at read time. */
export interface TrendDigest {
  bw_latest_kg: number | null;
  bw_latest_at: string | null;
  bw_7d_mean_kg: number | null;
  bw_7d_n: number;
  bw_28d_mean_kg: number | null;
  bw_28d_n: number;
  bw_28d_slope_kg_per_week: number | null;
  energy_14d_mean: number | null;
  energy_14d_n: number;
  lifts: TrendLift[];
}

/** One open `coach_observations` row due for a look. */
export interface DueObservation {
  id: string;
  topic: string;
  observation: string;
  check_back_on: string | null;
}

/** "Mon", for the week lines. A date alone makes the reader do arithmetic. */
function weekdayShort(iso: string): string {
  return parseLocalDate(iso).toLocaleDateString("en-GB", { weekday: "short" });
}

/**
 * What a planned day IS, in one word.
 *
 * Same order of branches as the Today screen's `workoutStates`, deliberately:
 * this block's whole claim is that it says what is on their screen. DONE and
 * SKIPPED first because they are facts about what happened; DRAFT ahead of
 * every date check because a day with nothing programmed into it was never a
 * workout anyone missed, and calling it MISSED accuses them of skipping a
 * session nobody ever wrote (CLAUDE.md). It is not shared code with Today.tsx.
 * (Today.tsx also resolves undated DAY 1..N programs, which cannot reach here
 * because every row on these lines was selected BY its date.)
 *
 * `done` is null when this device could not find out. A past day is then PAST
 * rather than MISSED: "you skipped this" is not a thing to guess at.
 */
export function weekDayState(
  w: PlannedWorkoutRow,
  done: Set<string> | null,
  today: string,
): string {
  if (done?.has(w.id)) return "DONE";
  if (w.skipped_at !== null) return "SKIPPED";
  if (w.exercise_count === 0) return "DRAFT";
  if (w.scheduled_date === today) return "TODAY";
  if ((w.scheduled_date ?? "") < today)
    return done === null ? "PAST" : "MISSED";
  return "UPCOMING";
}

/**
 * The week, one dense line per day.
 *
 * WHAT THIS TRADES. Every turn pays for these lines, so they carry names and
 * nothing else: no sets, reps, loads, supersets or sections, which is what
 * today's own detail block above already spends its tokens on. Restating a
 * whole week of prescriptions would cost four or five times as much on every
 * turn to answer a question asked once, so "what's on Thursday" is free and a
 * faithful rewrite of Thursday still reads the day first. The day's id rides
 * along because it is cheap, unguessable, and the only thing that forced a
 * get_program before an edit.
 *
 * Fields are separated by "|", which is NOT a delimiter an exercise name can
 * close from the inside. Names are cross-user input (whoever added the
 * movement wrote it), but exercises.name is bounded to single-line printable
 * text by a CHECK, so no name can break the one-line-per-day shape; the worst
 * a hostile one manages is a stray "|" inside its own field.
 */
export function formatWeek(a: {
  days: string[];
  workouts: PlannedWorkoutRow[];
  names: Map<string, string[]>;
  done: Set<string> | null;
  today: string;
}): string[] {
  const span = `${a.days[0]} to ${a.days[a.days.length - 1]}`;
  if (a.workouts.length === 0) {
    return [`\nTHIS WEEK (${span}): nothing is planned on any day.`];
  }
  const lines = [`\nTHIS WEEK (${span}), one line per day:`];
  for (const iso of a.days) {
    const onDay = a.workouts.filter((w) => w.scheduled_date === iso);
    if (onDay.length === 0) {
      lines.push(`  ${weekdayShort(iso)} ${iso} | nothing scheduled`);
      continue;
    }
    for (const w of onDay) {
      const names = a.names.get(w.id) ?? [];
      const shown = names.slice(0, WEEK_NAME_CAP).join(", ");
      const more =
        names.length > WEEK_NAME_CAP
          ? `, +${names.length - WEEK_NAME_CAP} more`
          : "";
      // Three different ways a day can have no names, and they mean different
      // things: nothing is programmed yet (a draft), or the count says there
      // is something but this device could not read what.
      const body =
        w.exercise_count === 0
          ? "no exercises yet"
          : names.length === 0
            ? `${w.exercise_count} exercises (names unread)`
            : shown + more;
      lines.push(
        `  ${weekdayShort(iso)} ${iso} | ${weekDayState(w, a.done, a.today)} | ` +
          `${workoutName(w)} | ${body} | id ${w.id}`,
      );
    }
  }
  if (a.done === null) {
    lines.push(
      "  (Could not check which days are finished, so none is marked DONE " +
        "or MISSED.)",
    );
  }
  return lines;
}

/**
 * Exercise names for the week's days, in the order they are performed.
 *
 * A read rather than a cache hit: Today loads prescriptions lazily, so the
 * only day reliably cached is the one they last opened. One query for the
 * whole week is the cheap shape, and it runs alongside the memory read above.
 *
 * Consecutive repeats collapse. Three rows of Barbell Squat in a row are a
 * ramp, which the plan renders as one entry, and listing it three times spends
 * tokens saying less.
 */
async function weekExerciseNames(
  ids: string[],
): Promise<Map<string, string[]>> {
  const map = new Map<string, string[]>();
  if (ids.length === 0) return map;
  const add = (id: string, name: string) => {
    const list = map.get(id) ?? [];
    if (list[list.length - 1] !== name) list.push(name);
    map.set(id, list);
  };
  try {
    const { data, error } = await supabase
      .from("v_resolved_prescriptions")
      .select("planned_workout_id,exercise_name,position")
      .in("planned_workout_id", ids)
      .order("position");
    if (error) throw new Error(error.message);
    for (const r of (data ?? []) as {
      planned_workout_id: string;
      exercise_name: string;
    }[]) {
      add(r.planned_workout_id, r.exercise_name);
    }
  } catch {
    // Offline: whatever days this device has actually opened are still here,
    // and a week with three days named beats a week with none.
    for (const id of ids) {
      const rx = await cacheGet<ResolvedPrescriptionRow[]>(
        cacheKeys.prescriptions(id),
      );
      for (const r of rx ?? []) add(id, r.exercise_name);
    }
  }
  return map;
}

/**
 * Which of the week's days have a FINISHED session against them.
 *
 * `ended_at is not null` is load-bearing and matches getDoneWorkoutIds: an
 * open session must never mark its day done, or the week reads as finished
 * while they are still lifting.
 *
 * Returns null when it could not be answered at all, which the week lines
 * render as PAST rather than inventing a verdict.
 */
async function finishedWorkoutIds(
  ids: string[],
  programIds: string[],
): Promise<Set<string> | null> {
  if (ids.length === 0) return new Set();
  try {
    const { data, error } = await supabase
      .from("sessions")
      .select("planned_workout_id")
      .is("discarded_at", null)
      .not("ended_at", "is", null)
      .in("planned_workout_id", ids);
    if (error) throw new Error(error.message);
    const rows = (data ?? []) as { planned_workout_id: string | null }[];
    return new Set(
      rows
        .map((r) => r.planned_workout_id)
        .filter((id): id is string => id !== null),
    );
  } catch {
    // The Today screen caches exactly this, per program, and it is warm
    // whenever the week strip has rendered.
    const cached = new Set<string>();
    let answered = false;
    for (const p of programIds) {
      const list = await cacheGet<string[]>(cacheKeys.doneWorkouts(p));
      if (list === undefined) continue;
      answered = true;
      for (const id of list) cached.add(id);
    }
    return answered ? cached : null;
  }
}

/**
 * Standing facts about this lifter. An unavailable read is unknown, never proof
 * that no constraints exist. No cached facts are substituted for a current read.
 */
// This is a read/injection budget, not a retention or storage quota. Query at
// most 40 facts plus one sentinel per kind, then keep the rendered standing-
// memory section within 12k characters and disclose every omitted category.
const STANDING_FACTS_PER_KIND_CAP = 40;
const STANDING_FACTS_QUERY_LIMIT = STANDING_FACTS_PER_KIND_CAP + 1;
export const STANDING_FACTS_CONTEXT_LIMIT = 12_000;
const STANDING_FACTS_KINDS = ["injury", "constraint", "preference", "context"] as const;
let standingFactsOwnerRevision = 0;
onUserChange(() => { standingFactsOwnerRevision += 1; });
type StandingFactKind = (typeof STANDING_FACTS_KINDS)[number];
type StandingFact = { id: string; kind: StandingFactKind; fact: string; updated_at: string };
type StandingCoverage = Record<StandingFactKind, { fetched: number; hasMore: boolean }>;
type StandingFactsResult =
  | { known: true; facts: StandingFact[]; coverage: StandingCoverage }
  | { known: false };

async function standingFacts(): Promise<StandingFactsResult> {
  try {
    const ownerAtStart = getCurrentUserId();
    const revisionAtStart = standingFactsOwnerRevision;
    const pages = await Promise.all(STANDING_FACTS_KINDS.map(async (kind) => {
      const { data, error } = await supabase
        .from("coach_memory")
        .select("id, kind, fact, updated_at")
        .eq("kind", kind)
        .order("updated_at", { ascending: false })
        .order("id", { ascending: true })
        .limit(STANDING_FACTS_QUERY_LIMIT);
      if (error || data === null) throw new Error("standing memory unavailable");
      const fetched = data as StandingFact[];
      return {
        kind,
        rows: fetched.slice(0, STANDING_FACTS_PER_KIND_CAP),
        hasMore: fetched.length > STANDING_FACTS_PER_KIND_CAP,
      };
    }));
    if (getCurrentUserId() !== ownerAtStart || standingFactsOwnerRevision !== revisionAtStart) throw new Error("account changed during memory read");
    // RLS can return [] for an expired or missing auth token. That is not
    // evidence that this person's memory is empty.
    if (!hasLiveSessionForReads() && pages.every((page) => page.rows.length === 0 && !page.hasMore)) {
      throw new Error("memory read was not authenticated");
    }
    const priority = (kind: StandingFactKind) =>
      kind === "injury" || kind === "constraint" ? 0 : 1;
    const facts = pages.flatMap((page) => page.rows).sort((a, b) =>
      (priority(a.kind) - priority(b.kind)) ||
      (b.updated_at ?? "").localeCompare(a.updated_at ?? "") || (a.id ?? "").localeCompare(b.id ?? "")
    );
    const coverage = Object.fromEntries(pages.map((page) => [page.kind, {
      fetched: page.rows.length,
      hasMore: page.hasMore,
    }])) as StandingCoverage;
    return { known: true, facts, coverage };
  } catch {
    return { known: false };
  }
}

function standingFactsContext(standing: Extract<StandingFactsResult, { known: true }>): string {
  if (standing.facts.length === 0 && STANDING_FACTS_KINDS.every((kind) => !standing.coverage[kind].hasMore)) {
    return "STANDING FACTS: none recorded in the current read.";
  }

  const included: Record<StandingFactKind, number> = {
    injury: 0, constraint: 0, preference: 0, context: 0,
  };
  const rendered: string[] = [];
  let used = "WHAT YOU ALREADY KNOW ABOUT THEM:\n".length;
  // Reserve space for bounded per-kind coverage and advice instructions.
  const factsBudget = STANDING_FACTS_CONTEXT_LIMIT - 1_500;
  for (const m of standing.facts) {
    const line = `  - [${m.kind}] ${m.fact}`;
    if (used + line.length + 1 > factsBudget) continue;
    rendered.push(line);
    included[m.kind] += 1;
    used += line.length + 1;
  }
  const coverageLines = STANDING_FACTS_KINDS.map((kind) => {
    const item = standing.coverage[kind];
    const omitted = item.fetched - included[kind];
    const more = item.hasMore ? "; at least one more row was not loaded" : "";
    return `  - ${kind}: included ${included[kind]}, omitted ${omitted}${more}`;
  });
  const incomplete = STANDING_FACTS_KINDS.some((kind) =>
    standing.coverage[kind].hasMore || included[kind] < standing.coverage[kind].fetched
  );
  const criticalIncomplete = (["injury", "constraint"] as const).some((kind) =>
    standing.coverage[kind].hasMore || included[kind] < standing.coverage[kind].fetched
  );
  const ending = incomplete
    ? `\nSTANDING FACTS OMITTED (coverage is incomplete):\n${coverageLines.join("\n")}\n` +
      (criticalIncomplete
        ? "Page `get_memory` for remaining facts and confirm relevant current injuries and constraints before giving constraint-sensitive training advice. These bounded facts are not the full memory."
        : "Page `get_memory` for remaining facts before giving memory-sensitive advice. These bounded facts are not the full memory.")
    : "\n(Use `remember` when they tell you something standing and new, and `forget` when one of these stops being true.)";
  return `WHAT YOU ALREADY KNOW ABOUT THEM:\n${rendered.join("\n")}${ending}`;
}

/**
 * `v_trend_digest`: bodyweight, energy and the top lifts, computed at read
 * time. Null on any failure — TRENDS then says "not enough data yet" rather
 * than blocking the rest of the context block on a view with no offline
 * cache of its own.
 */
async function trendsDigest(): Promise<TrendDigest | null> {
  try {
    const { data, error } = await supabase.from("v_trend_digest").select("*");
    if (error) throw new Error(error.message);
    const row = (data ?? [])[0] as TrendDigest | undefined;
    return row ?? null;
  } catch {
    return null;
  }
}

/**
 * Open `coach_observations` due today or earlier, plus open items with no
 * check-back date at all — the rule the design doc gives the context
 * block. Empty rather than throwing: this section is a nicety, not
 * something worth losing the rest of the block over.
 */
async function dueObservations(today: string): Promise<DueObservation[]> {
  try {
    const { data, error } = await supabase
      .from("coach_observations")
      .select("id, topic, observation, check_back_on")
      .eq("status", "open")
      .or(`check_back_on.lte.${today},check_back_on.is.null`)
      .order("check_back_on", { ascending: true, nullsFirst: false })
      .limit(OBSERVATIONS_CAP);
    if (error) throw new Error(error.message);
    return (data ?? []) as DueObservation[];
  } catch {
    return [];
  }
}

/**
 * The plan paragraph: the strategy above programs, in about 80 words, ALWAYS
 * present. This is what makes the plan something the coach builds AGAINST
 * rather than a document it could look up — the design doc's phrase, and the
 * reason the current phase's focus, progression and id all ride along: the
 * coach checks each day it writes against the first two and files programs
 * under the third without a round trip.
 *
 *   PLAN: Squat 200 kg by spring. Phase 1 of 3, "Accumulation" (2026-09-01 to
 *   2026-10-12): hypertrophy on the squat pattern. Progression: add 2.5 kg when
 *   every working set hits the top of the range. Next: "Intensification" from
 *   2026-10-13. [phase_id 7777…]
 *
 * "None" and "drafted but unconfirmed" are said in so many words, because the
 * phone checklist asks the coach "show me my plan" before one exists and the
 * honest answer is how to make one, not a shrug. Pure, and exported for the
 * test.
 */
export function formatPlanLine(
  read: TrainingPlanRead | null,
  today: string,
): string {
  if (read === null) {
    return (
      "PLAN: none is set. A plan is written from Claude Desktop with " +
      "set_training_plan; it cannot be written from here."
    );
  }
  const { plan, phases } = read;
  if (plan.confirmed_at === null) {
    return (
      "PLAN: one is drafted but not confirmed yet (confirm_training_plan, " +
      "from Claude Desktop); until then there is no plan to build against."
    );
  }
  const head = `PLAN: ${plan.objective.trim().replace(/\.$/, "")}.`;
  const idx = phases.findIndex(
    (p) => p.starts_on <= today && today <= p.ends_on,
  );
  if (idx === -1) {
    const next = phases.find((p) => p.starts_on > today);
    if (next !== undefined) {
      return (
        `${head} No phase covers today; next is "${next.name}" from ` +
        `${next.starts_on} to ${next.ends_on}` +
        `${next.focus ? `: ${next.focus}` : ""}. [phase_id ${next.id}]`
      );
    }
    const last = phases[phases.length - 1];
    if (last === undefined) {
      return `${head} It has no phases yet; it needs revising from Claude Desktop.`;
    }
    return (
      `${head} Its last phase, "${last.name}", ended ${last.ends_on}; the ` +
      "plan needs revising from Claude Desktop."
    );
  }
  const cur = phases[idx];
  const next = phases[idx + 1];
  const parts = [
    `${head} Phase ${idx + 1} of ${phases.length}, "${cur.name}" ` +
      `(${cur.starts_on} to ${cur.ends_on})` +
      `${cur.focus ? `: ${cur.focus}` : ""}.`,
  ];
  if (cur.progression) parts.push(`Progression: ${cur.progression}.`);
  parts.push(
    next === undefined
      ? `Last phase; the plan ends ${plan.ends_on}.`
      : `Next: "${next.name}" from ${next.starts_on}.`,
  );
  parts.push(`[phase_id ${cur.id}]`);
  return parts.join(" ");
}

/**
 * TRENDS, in one line. `v_trend_digest` is read at call time and nothing
 * here recomputes it — this only decides which of its (possibly absent)
 * numbers earn a clause, and in which unit. Every mean carries its own
 * count, because a 7-day average from one weigh-in reads as more certain
 * than it is if the count is left off.
 */
export function formatTrendsLine(d: TrendDigest | null, unit: Unit): string {
  if (d === null) return "\nTRENDS: not enough data yet.";
  const parts: string[] = [];
  if (d.bw_latest_kg !== null) {
    let bw = `bodyweight ${formatLoad(d.bw_latest_kg, unit)} ${unit}`;
    if (d.bw_7d_n > 0 && d.bw_7d_mean_kg !== null) {
      bw += ` (7d avg ${formatLoad(d.bw_7d_mean_kg, unit)} ${unit}, n=${d.bw_7d_n}`;
      if (d.bw_28d_n > 0 && d.bw_28d_mean_kg !== null) {
        const slope = d.bw_28d_slope_kg_per_week ?? 0;
        const sign = slope >= 0 ? "+" : "";
        bw +=
          `; 28d avg ${formatLoad(d.bw_28d_mean_kg, unit)} ${unit}, ` +
          `n=${d.bw_28d_n}, ${sign}${formatLoad(slope, unit)} ${unit}/wk`;
      }
      bw += ")";
    }
    parts.push(bw);
  }
  if (d.energy_14d_n > 0 && d.energy_14d_mean !== null) {
    parts.push(
      `energy 14d avg ${d.energy_14d_mean.toFixed(1)}/5 (n=${d.energy_14d_n})`,
    );
  }
  for (const l of d.lifts) {
    const latest =
      l.e1rm_latest_kg !== null
        ? `${formatLoad(l.e1rm_latest_kg, unit)} ${unit}`
        : "no e1RM yet";
    const was =
      l.e1rm_4w_ago_kg !== null
        ? ` (was ${formatLoad(l.e1rm_4w_ago_kg, unit)} ${unit} 4w ago)`
        : "";
    parts.push(
      `${l.name} e1RM ${latest}${was}, ${l.working_sets_this_week} sets ` +
        `this wk vs ${l.working_sets_last_week} last`,
    );
  }
  if (parts.length === 0) return "\nTRENDS: not enough data yet.";
  return `\nTRENDS: ${parts.join("; ")}`;
}

/**
 * OBSERVATIONS: the coach's own open conclusions due for a look, one line
 * each with the id `resolve_observation` takes. Capped at
 * `OBSERVATIONS_CAP`; the query feeding this already orders soonest-due
 * first, so slicing here is a backstop, not the real limit.
 */
export function formatObservations(items: DueObservation[]): string[] {
  if (items.length === 0) return [];
  const capped = items.slice(0, OBSERVATIONS_CAP);
  const lines = ["\nOBSERVATIONS (yours, due for a look):"];
  for (const o of capped) {
    const when =
      o.check_back_on !== null
        ? `check back ${o.check_back_on}`
        : "no check-back date";
    lines.push(`  - id ${o.id} [${o.topic}] ${o.observation} (${when})`);
  }
  return lines;
}

/** A coach-proposed or confirmed adaptation (ST-100), as the block names it. */
export interface AdaptationLine {
  id: string;
  kind: string;
  modality: string;
  exercise_id: string | null;
  starts_on: string;
  ends_on: string;
  status: "in_effect" | "upcoming" | "pending" | "stale";
}

export const ADAPTATIONS_CAP = 6;

// One literal per view, so scripts/check-selects.mjs checks the columns.
const PENDING_ADAPTATION_COLUMNS =
  "proposal_id, kind, modality, exercise_id, starts_on, ends_on, stale";
const ACTIVE_ADAPTATION_COLUMNS =
  "adaptation_id, kind, modality, exercise_id, starts_on, ends_on, in_effect";

/**
 * Adaptations confirmed or waiting for the lifter (ST-100). Empty on any
 * failure: like observations, a nicety not worth losing the block over.
 * Names, sides and dates only: the evidence and explanation stay behind
 * get_adaptation_proposals, so this block cannot grow with them.
 */
async function adaptations(): Promise<AdaptationLine[]> {
  try {
    const [active, pending] = await Promise.all([
      supabase
        .from("v_active_adaptations")
        .select(ACTIVE_ADAPTATION_COLUMNS)
        .order("starts_on", { ascending: true }),
      supabase
        .from("v_adaptation_proposals")
        .select(PENDING_ADAPTATION_COLUMNS)
        .order("starts_on", { ascending: true }),
    ]);
    if (active.error) throw new Error(active.error.message);
    if (pending.error) throw new Error(pending.error.message);
    const out: AdaptationLine[] = [];
    for (const a of (active.data ?? []) as Record<string, unknown>[]) {
      out.push({
        id: a.adaptation_id as string,
        kind: a.kind as string,
        modality: a.modality as string,
        exercise_id: (a.exercise_id as string | null) ?? null,
        starts_on: a.starts_on as string,
        ends_on: a.ends_on as string,
        status: a.in_effect ? "in_effect" : "upcoming",
      });
    }
    for (const p of (pending.data ?? []) as Record<string, unknown>[]) {
      out.push({
        id: p.proposal_id as string,
        kind: p.kind as string,
        modality: p.modality as string,
        exercise_id: (p.exercise_id as string | null) ?? null,
        starts_on: p.starts_on as string,
        ends_on: p.ends_on as string,
        status: p.stale ? "stale" : "pending",
      });
    }
    return out;
  } catch (err) {
    // Optional context: the turn goes ahead without it, but a broken read is
    // reported, not swallowed (no toast; the lifter did nothing).
    reportError(err, "coach context: adaptations", { toast: false });
    return [];
  }
}

/**
 * ADAPTATIONS: what the lifter decided and what is waiting for them, one
 * line each. A pending proposal is NOT in effect, and says so.
 */
export function formatAdaptations(items: AdaptationLine[]): string[] {
  if (items.length === 0) return [];
  const label: Record<AdaptationLine["status"], string> = {
    in_effect: "in effect (they confirmed)",
    upcoming: "confirmed, starts",
    pending: "proposed, waiting for their yes or no; NOT in effect",
    stale: "proposed, window over; they can only dismiss it",
  };
  const lines = ["\nADAPTATIONS:"];
  for (const a of items.slice(0, ADAPTATIONS_CAP)) {
    const what = `${a.kind.replace(/_/g, " ")} (${a.modality}${a.exercise_id ? `, ${a.exercise_id}` : ""})`;
    const when = `${a.starts_on} to ${a.ends_on}`;
    lines.push(`  - ${what} ${when}: ${label[a.status]} [id ${a.id}]`);
  }
  if (items.length > ADAPTATIONS_CAP) {
    lines.push(`  (${items.length - ADAPTATIONS_CAP} more: get_adaptation_proposals)`);
  }
  return lines;
}

/**
 * A compact, human-readable snapshot. Deliberately prose-ish rather than JSON:
 * it is read by a model, and the tool results it will fetch are already JSON,
 * so this reads as "what the screen says" instead of a second data format.
 */
export async function buildCoachContext(): Promise<string> {
  const unit = getUnit();
  const lines: string[] = [];
  const today = todayLocalIso();

  lines.push(`Today is ${today}. Weights below are shown in ${unit}.`);

  // Standing facts, first, before anything about today. They arrive here
  // rather than through a tool because memory that has to be fetched is memory
  // that gets forgotten — and the whole point is that the lifter stops having
  // to re-explain their shoulder.
  //
  // Started before the plan is read and awaited after, so the week's two
  // queries overlap it rather than queueing behind it. Nothing in this block
  // depends on another part of it, and the person is waiting.
  const memory = standingFacts();

  // Trends and due observations, kicked off alongside memory for the same
  // reason: neither depends on anything else in this function, and the
  // person is waiting.
  const trends = trendsDigest();
  const observations = dueObservations(today);
  const adapting = adaptations();

  // The plan comes from the device cache (instant, and correct offline); the
  // week's names and completions are reads, kicked off here for the same
  // reason as the memory query.
  let plan: CachedPlan | null = null;
  let planFailed = false;
  try {
    plan = (await cacheGet<CachedPlan>(cacheKeys.plannedWorkouts)) ?? null;
  } catch {
    planFailed = true;
  }
  const days = weekDates(today, getWeekStartsOn());
  const thisWeek = (plan?.workouts ?? []).filter(
    (w) => w.scheduled_date !== null && days.includes(w.scheduled_date),
  );
  const weekIds = thisWeek.map((w) => w.id);
  const weekFacts = Promise.all([
    weekExerciseNames(weekIds),
    finishedWorkoutIds(
      weekIds,
      (plan?.programs ?? []).map((p) => p.id),
    ),
  ]);

  const standing = await memory;
  if (!standing.known) {
    lines.push(
      "\nSTANDING FACTS UNAVAILABLE: the current read failed; no cached facts were used. " +
      "Do not assume there are no constraints. Retry `get_memory` once, then ask the lifter " +
      "about relevant constraints before giving constraint-sensitive training advice if the read still fails.",
    );
  } else {
    lines.push("\n" + standingFactsContext(standing));
  }

  // Anything currently hurting.
  //
  // In the context block rather than behind a tool call, for the reason
  // coach_memory is: something the coach must fetch is something it will
  // forget to fetch, and an open symptom episode is the one fact that should
  // change what it says before it says anything else.

  try {
    const { data: eps } = await supabase
      .from("v_symptom_episode_state")
      .select(
        "body_region, side, consecutive_weeks, persistent, latest_is_substantial",
      )
      .eq("is_open", true)
      .order("consecutive_weeks", { ascending: false });
    const open = (eps ?? []) as {
      body_region: string;
      side: string | null;
      consecutive_weeks: number;
      persistent: boolean;
      latest_is_substantial: boolean | null;
    }[];
    if (open.length > 0) {
      lines.push("", "CURRENTLY BOTHERING THEM:");
      for (const e of open) {
        const where =
          e.side && e.side !== "n/a"
            ? `${e.side} ${e.body_region}`
            : e.body_region;
        const weeks = `${e.consecutive_weeks} week${e.consecutive_weeks === 1 ? "" : "s"} running`;
        const flags = [
          e.latest_is_substantial ? "substantial (training modified)" : null,
          // Persistence, not intensity, is the overuse signature: one person's
          // week-to-week severity change is mostly measurement noise.
          e.persistent ? "3+ weeks — suggest they see someone" : null,
        ].filter(Boolean);
        lines.push(
          `  - ${where}, ${weeks}${flags.length ? ` (${flags.join("; ")})` : ""}`,
        );
      }
    }
  } catch {
    // Offline: answering with less beats not answering.
  }

  lines.push(formatTrendsLine(await trends, unit));
  for (const line of formatObservations(await observations)) lines.push(line);
  for (const line of formatAdaptations(await adapting)) lines.push(line);

  // The plan, before today: it is the frame every day is written inside.
  // Cached, so a basement still knows which phase this is; a read that has
  // never succeeded on this device says so rather than claiming there is none.
  try {
    const plan = await getTrainingPlan();
    lines.push("", formatPlanLine(plan.data, today));
  } catch {
    lines.push("\n(Could not read the training plan from this device.)");
  }

  try {
    const active = await cacheGet<ActiveSession>(cacheKeys.activeSession);
    if (active?.id) {
      const sets =
        (await cacheGet<SetInsert[]>(cacheKeys.sessionSets(active.id))) ?? [];
      lines.push(
        `\nA SESSION IS IN PROGRESS (${active.workout_label ?? "unplanned"}), ` +
          `started ${active.started_at}.`,
      );
      if (active.coach_note) lines.push(`Coach's note: ${active.coach_note}`);
      if (active.plan_note) lines.push(`Their own note: ${active.plan_note}`);
      if (sets.length === 0) {
        lines.push("No sets logged in it yet.");
      } else {
        lines.push(`${sets.length} sets logged so far, most recent last:`);
        for (const s of sets.slice(-12)) {
          lines.push(
            `  - ${s.exercise_id}: ${load(s.load_kg ?? null, unit, s)} x ${s.reps} (${s.set_type})`,
          );
        }
      }
    } else {
      lines.push("\nNo session is running right now.");
    }
  } catch {
    lines.push("\n(Could not read the current session from this device.)");
  }

  if (planFailed) {
    lines.push("\n(Could not read the plan from this device.)");
  } else {
    try {
      const todays = thisWeek.filter(
        (w) => w.scheduled_date === today && w.skipped_at === null,
      );
      if (todays.length === 0) {
        lines.push("\nNothing is scheduled for today.");
      } else {
        for (const w of todays) {
          lines.push(`\nSCHEDULED TODAY: ${workoutName(w)}`);
          if (w.notes) lines.push(`Coach's note: ${w.notes}`);
          if (w.plan_note) lines.push(`Their own note: ${w.plan_note}`);
          const rx =
            (await cacheGet<ResolvedPrescriptionRow[]>(
              cacheKeys.prescriptions(w.id),
            )) ?? [];
          for (const r of rx) {
            const target =
              r.load_pct_tm !== null
                ? `${r.load_pct_tm}% TM`
                : load(r.load_kg ?? r.resolved_load_kg ?? null, unit, r);
            lines.push(
              `  - ${r.exercise_name}: ${r.sets}x${r.reps_min === r.reps_max ? r.reps_min : `${r.reps_min}-${r.reps_max}`} @ ${target}` +
                `${r.set_type && r.set_type !== "working" ? ` [${r.set_type}]` : ""}` +
                `${r.superset_group !== null ? ` [superset ${String.fromCharCode(64 + r.superset_group)}]` : ""}` +
                `${r.role ? ` [${r.role}]` : ""}` +
                `${r.notes ? ` — ${r.notes}` : ""}`,
            );
          }
        }
      }
    } catch {
      lines.push("\n(Could not read today's plan from this device.)");
    }

    // Today's day appears on its own line here as well as in full above. The
    // duplication is a few tokens; a gap in the week would read as a rest day.
    const [names, done] = await weekFacts;
    for (const line of formatWeek({
      days,
      workouts: thisWeek,
      names,
      done,
      today,
    })) {
      lines.push(line);
    }
  }

  lines.push(
    "\nThis is what the app has on their phone right now: today in full, and " +
      "this week a line at a time. Use your tools for history, trends, days " +
      "outside this week, or anything you are unsure of.",
  );
  return lines.join("\n");
}
