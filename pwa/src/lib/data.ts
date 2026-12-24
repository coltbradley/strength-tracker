// Read layer: online-first with IndexedDB cache fallback, so the app stays
// usable offline mid-gym. Session-critical reads (today's prescriptions,
// exercise list, last actuals) are cached; locally queued sets are merged in
// by callers so the UI reflects unsynced work.

import { assertAcceptedAuthoredLoad, provenanceForTotal } from "./setLoad";
import { supabase } from "./supabase";
import {
  cacheGet,
  cacheSet,
  cacheDelete,
  cacheDeleteByPrefix,
  cacheGetSessionSets,
  cacheSetSessionSets,
  cacheEpochFor,
  cacheFamilies,
  cacheKeys,
} from "./db";
import { reportError } from "./errors";
import { readPersistedUserId, storedSessionIsLive } from "./persistedSession";
import { getCurrentUserId } from "./currentUser";
import { captureSessionCleanupFence, cleanupClosedSessionCaches } from "./sessionCleanup";
import {
  clearPlanCreate,
  getOrCreatePlanCreate,
  getPendingPlanCreate,
  listPendingPlanCreates,
  type PlanCreateAction,
} from "./planCreateOperation";
import { sendMutation } from "./onlineMutation";
import { outbox } from "./sync";
import { uuid } from "./uuid";
import { MAX_BODYWEIGHT_KG, toStoredKg } from "./units";
import { countRefreshed, refreshedLoads } from "./templateLoads";
import {
  PRESCRIPTION_COPY_COLUMNS,
  copyPrescriptionRow,
  type PrescriptionCopySource,
} from "./prescriptionCopy";
import {
  buildRecordIndex,
  type RecordE1rmRow,
  type RecordIndex,
  type RecordIndexEntry,
  type RecordSetRow,
} from "./record";
import type {
  AdherenceRow,
  ExercisePrefRow,
  ExerciseRow,
  GoalProgressRow,
  LoadEntry,
  PlannedWorkoutPatch,
  PlannedWorkoutRow,
  PrescriptionInsert,
  PrescriptionPatch,
  ProgramRow,
  ResolvedPrescriptionRow,
  SessionBestE1rmRow,
  SetInsert,
  SetType,
  TrackingMode,
  TrainingMaxRow,
  WeeklyVolumeRow,
} from "./types";

/** Column list for every `sets` select — one place, matches SetInsert.
 *
 *  `load_entry` is load-bearing, not decorative. `load_kg` is always the TOTAL
 *  system load, so a pair of 15 kg dumbbells is stored as 30; `load_entry` is
 *  the only thing that says to render that back as "15 kg/side". Drop it from
 *  the projection and every reader falls through to treating the row as an
 *  explicit total — History then claims the lifter curled 30 kg per hand, and
 *  a prescribed-vs-achieved comparison reads a phantom overshoot, which is the
 *  exact failure the column was added to prevent. It stays NULLABLE on
 *  purpose: null is "not asserted", never "confirmed total".
 *
 *  `rpe` is here for a narrower reason: the server read WINS in `mergeSets`,
 *  so a column the projection omits is a column that disappears from the
 *  screen on the next reload even though Postgres still holds it. Null here
 *  means unrated, which is the ordinary case and never an error. */
const SET_COLUMNS =
  "id,session_id,exercise_id,prescription_id,set_index,set_type,load_kg,reps,performed_at,rest_seconds_actual,load_entry,rpe,entered_load,entered_unit,duration_seconds";

/** Why a read came back from the device cache rather than the server. */
export type StaleReason = "offline" | "error";

/** Every cached read returns this. `fromCache` stays for the callers that only
 *  need the boolean; `stale` says WHY, which is the part a banner has to get
 *  right — "offline" and "the server refused" call for different words and
 *  different reactions, and until this existed they were the same boolean. */
export interface CacheRead<T> {
  data: T;
  fromCache: boolean;
  stale: StaleReason | null;
}

/**
 * A PostgREST error with its code intact.
 *
 * `throwIf` used to throw `new Error(error.message)`, which threw away the one
 * field that says whether the SERVER answered. postgrest-js reports a fetch that
 * never got a response (offline, DNS, a timeout, an abort) as an error with an
 * EMPTY code and status 0; anything Postgres or PostgREST actually said carries
 * a SQLSTATE or a PGRSTxxx code. Collapsing both into a message made "column
 * does not exist" indistinguishable from "no signal in the basement", and the
 * cache fallback below then treated a broken schema as a bad day for wifi:
 * silently, on every device with a cache, with a banner that said "offline" to
 * a person who was not. The Report-a-problem sheet read "RECENT ERRORS: none"
 * through all of it, because nothing was ever reported.
 */
export class QueryError extends Error {
  readonly code: string | null;
  constructor(message: string, code: string | null) {
    super(message);
    this.name = "QueryError";
    this.code = code;
  }
}

/** "offline" means the server never answered. Everything else — a PostgREST
 *  error WITH a code, or a throw from our own code — is an answer, and an
 *  answer of "no" is a bug or an outage, never a reason to say offline. */
export function staleReason(e: unknown): StaleReason {
  return e instanceof QueryError && e.code === null ? "offline" : "error";
}

/** The worst of several reads' staleness, for a screen that shows one banner
 *  over many fetches: an error outranks offline, which outranks fresh. */
export function worstStale(
  ...reasons: Array<StaleReason | null>
): StaleReason | null {
  if (reasons.includes("error")) return "error";
  if (reasons.includes("offline")) return "offline";
  return null;
}

interface CacheDeps {
  cacheGet: <T>(key: string) => Promise<T | undefined>;
  cacheSet: (key: string, value: unknown, shouldWrite?: () => boolean) => Promise<void>;
  report: (e: unknown, context: string) => void;
  now?: () => number;
  /**
   * Reads the invalidation epoch of a key (db.ts `cacheEpochFor`). When it
   * changed while a fetch was in flight, the answer predates an invalidation
   * or a user change and must not be written back (CORE-3).
   */
  epoch?: (key: string) => number;
  /**
   * Whether the request that just ran was authenticated as a user. After a
   * failed token refresh supabase-js sends the ANON key, and PostgREST answers
   * a SELECT under RLS with 200 and zero rows, not an error (CORE-2). Omitted
   * means "assume yes".
   */
  sessionLive?: () => boolean;
}

/** Zero rows, or no row: the shape an RLS-filtered anon read comes back in. */
function isEmptyAnswer(data: unknown): boolean {
  return data === null || data === undefined || (Array.isArray(data) && data.length === 0);
}

/** How long one failing read stays quiet after it has been reported once.
 *  History fires seven reads at once; a view that 500s should say so ONCE, not
 *  three toasts deep. Keyed by message rather than cache key, so seven
 *  identical failures are one report and two different ones are two. */
export const REPORT_WINDOW_MS = 30_000;

/**
 * Online-first with cache fallback. Exported as a factory so the fallback
 * rules can be tested without IndexedDB or a network.
 *
 * The rule: the cache is served whenever it exists, because a stale plan beats
 * a blank screen in a gym. What changed is that serving it is no longer SILENT
 * when the cause was not the network. Reporting happens if and only if a real
 * error is being hidden behind cached data — when there is no cache the error
 * propagates and the caller, which already reports, owns it. One report per
 * message per window, so a screen with seven reads over one broken view does
 * not stack seven toasts.
 */
export function makeFetchWithCache(deps: CacheDeps) {
  const now = deps.now ?? (() => Date.now());
  // Message → when it was last reported. This is error TEXT, never a user id
  // or anything derived from one, so module-lifetime state is fine here (the
  // rule in CLAUDE.md is about identity, and this is not that).
  const reported = new Map<string, number>();
  return async function fetchWithCache<T>(
    key: string,
    fetcher: () => Promise<T>,
  ): Promise<CacheRead<T>> {
    try {
      const epoch = deps.epoch?.(key);
      const data = await fetcher();
      // An EMPTY answer from a request with no live session is not an answer
      // about this user's data (CORE-2). It is "the server never told us",
      // the same as offline, so the cache is kept and served. Errors still
      // take the catch path below untouched: a server that said no is not
      // relabelled as a network that was down.
      if (isEmptyAnswer(data) && deps.sessionLive && !deps.sessionLive()) {
        const cached = await deps.cacheGet<T>(key);
        if (cached !== undefined) {
          return { data: cached, fromCache: true, stale: "offline" };
        }
        return { data, fromCache: false, stale: null };
      }
      if (deps.epoch === undefined || deps.epoch(key) === epoch) {
        try {
          await deps.cacheSet(key, data, () => deps.epoch === undefined || deps.epoch(key) === epoch);
        } catch (e) {
          // The server already answered. A cache failure cannot turn that
          // answer into an older value or a failed network read.
          deps.report(e, "cache fresh response");
        }
      }
      return { data, fromCache: false, stale: null };
    } catch (e) {
      // A capped last-actuals walk is not an offline read: serving any cached
      // fold here would present an incomplete history as the latest result.
      if (e instanceof IncompleteLastActualsScanError) throw e;
      const cached = await deps.cacheGet<T>(key);
      if (cached === undefined) throw e;
      const stale = staleReason(e);
      if (stale === "error") {
        const message = e instanceof Error ? e.message : String(e);
        const last = reported.get(message);
        if (last === undefined || now() - last > REPORT_WINDOW_MS) {
          reported.set(message, now());
          deps.report(e, "couldn’t refresh, showing cached data");
        }
      }
      return { data: cached, fromCache: true, stale };
    }
  };
}

// Demo mode swaps in an in-memory client with no stored session.
const demoMode = import.meta.env.VITE_DEMO === "1";

const sessionLive = () => demoMode || storedSessionIsLive();
/** Shared with sessionHistory for its enveloped, paged session-log read. */
export const hasLiveSessionForReads = () => sessionLive();

/** The configured wrapper (epoch + session-live guards). Shared with
 *  sessionHistory.ts so no read builds an unguarded copy. */
export const fetchWithCache = makeFetchWithCache({
  cacheGet,
  cacheSet,
  report: reportError,
  epoch: cacheEpochFor,
  sessionLive,
});

// ---- cache invalidation verbs ----------------------------------------------
// Screens call these; they never name a prefix. The families are declared
// once in db.ts beside the key builders that produce them, so "did I
// invalidate the right thing" is answered by reading one place. An asymmetry
// here already cost a bug once: a finished session left the planned day
// looking unfinished because finish and discard dropped different families.

/**
 * A set was logged, voided, or left with a discarded session. Every read
 * derived from a session's SETS is now stale.
 */
export async function invalidateForSetChange(): Promise<void> {
  await cacheDeleteByPrefix(cacheFamilies.sessionDerived);
}

/**
 * A session was discarded. Everything set-derived is stale AND the week's
 * DONE state is stale.
 *
 * Finishing is deliberately NOT this: it calls `invalidateForSetChange` and
 * then PATCHES the done-workout cache instead of dropping it, because
 * dropping is a no-op offline — the refetch that would rebuild it is exactly
 * what cannot run — and the day would keep reading as unfinished. The two
 * paths must otherwise leave identical survivors; `db.test.ts` pins that.
 */
export async function invalidateForSessionClose(): Promise<void> {
  await cacheDeleteByPrefix([
    ...cacheFamilies.sessionDerived,
    ...cacheFamilies.sessionClosed,
  ]);
}

/** Postgres `restrict_violation`: a logged prescription cannot be rewritten. */
const RESTRICT_VIOLATION = "23001";
const PLAN_LOCKED = "55000";

/**
 * The database declined an edit for a reason the PERSON can act on, as
 * opposed to a failure. Callers show `message` as ordinary guidance and do
 * not report it as an exception: it is the system working, and filing it to
 * Sentry would bury real breakage under people editing their plans.
 */
export class PlanEditRefused extends Error {
  readonly refused = true;
  constructor(message: string) {
    super(message);
    this.name = "PlanEditRefused";
  }
}

export function throwIf(
  error: { message: string; code?: string | null } | null,
): void {
  if (error)
    throw new QueryError(
      error.message,
      typeof error.code === "string" && error.code.length > 0
        ? error.code
        : null,
    );
}


/** Exact authenticated server evidence used only for per-set receipts. This
 *  intentionally bypasses the session cache and throws on either query error.
 *  RLS authenticates the caller; explicit owner/session filters keep the
 *  evidence tied to the identity and session that requested it. */
export async function getExactSetReceiptIds(
  sessionId: string,
  ownerId: string,
  setIds: readonly string[],
): Promise<{ setIds: Set<string>; voidIds: Set<string> }> {
  if (setIds.length === 0) return { setIds: new Set(), voidIds: new Set() };

  const [setsResult, voidsResult] = await Promise.all([
    supabase
      .from("sets")
      .select("id")
      .eq("session_id", sessionId)
      .eq("user_id", ownerId)
      .in("id", [...setIds]),
    supabase
      .from("set_voids")
      .select("set_id")
      .eq("user_id", ownerId)
      .in("set_id", [...setIds]),
  ]);
  throwIf(setsResult.error);
  throwIf(voidsResult.error);
  return {
    setIds: new Set((setsResult.data ?? []).map((row) => row.id as string)),
    voidIds: new Set((voidsResult.data ?? []).map((row) => row.set_id as string)),
  };
}

// ---- programs / planned workouts ------------------------------------------

export interface WorkoutList {
  programs: ProgramRow[];
  workouts: PlannedWorkoutRow[];
}

/** Week display order: chronological when dates exist, coach order
 *  (day_index) otherwise. The Today list and the plan editor's
 *  earlier/later buttons must agree on this. */
export function weekOrder(a: PlannedWorkoutRow, b: PlannedWorkoutRow): number {
  if (a.scheduled_date && b.scheduled_date)
    return (
      a.scheduled_date.localeCompare(b.scheduled_date) ||
      a.day_index - b.day_index
    );
  if (a.scheduled_date) return -1;
  if (b.scheduled_date) return 1;
  return a.day_index - b.day_index;
}

export async function getPlannedWorkouts(): Promise<CacheRead<WorkoutList>> {
  return fetchWithCache(cacheKeys.plannedWorkouts, async () => {
    const { data: programs, error: pErr } = await supabase
      .from("programs")
      .select("id,name,source_note,created_at,confirmed_at")
      .not("confirmed_at", "is", null)
      // A discarded program is out of the plan. v_plan_workouts already hides
      // its days; this stops the program itself heading the Today screen.
      .is("discarded_at", null)
      .order("created_at", { ascending: false });
    throwIf(pErr);
    const progs = (programs ?? []) as ProgramRow[];
    if (progs.length === 0) return { programs: [], workouts: [] };
    // v_plan_workouts, not planned_workouts: templates are dateless planned
    // days and would otherwise land in the DAY 1..N fallback list, which is
    // the one place on Today that renders days without a date.
    const { data: workouts, error: wErr } = await supabase
      .from("v_plan_workouts")
      .select(
        "id,program_id,day_index,label,notes,scheduled_date,plan_note,skipped_at,exercise_count",
      )
      .in(
        "program_id",
        progs.map((p) => p.id),
      )
      .order("day_index");
    throwIf(wErr);
    return {
      programs: progs,
      workouts: (workouts ?? []) as PlannedWorkoutRow[],
    };
  });
}

// ---- training plan (the strategy above programs) --------------------------
// Read-only here. The plan is written from Claude Desktop through the MCP
// server (set_training_plan / confirm_training_plan); this device shows it to
// the in-app coach through the context block and, later, to the person.

export interface TrainingPlanRow {
  id: string;
  objective: string;
  starts_on: string;
  ends_on: string;
  confirmed_at: string | null;
}

export interface PlanPhaseRow {
  id: string;
  position: number;
  name: string;
  starts_on: string;
  ends_on: string;
  focus: string | null;
  progression: string | null;
  sessions_per_week: number | null;
}

export interface TrainingPlanRead {
  plan: TrainingPlanRow;
  phases: PlanPhaseRow[];
}

/**
 * The live training plan with its phases, or null when none is set.
 *
 * "Live" is `superseded_at is null`, of which there is at most one per user by
 * a partial unique index. The row comes back whether or not it is confirmed
 * and the caller reads `confirmed_at`: an unconfirmed plan is not a plan to
 * build against, but it is also not "none", and the coach should say which.
 * Cached like every other read so the context block still carries the plan
 * in a basement; `null` caches too, so "no plan" is remembered offline.
 */
export async function getTrainingPlan(): Promise<
  CacheRead<TrainingPlanRead | null>
> {
  return fetchWithCache(cacheKeys.trainingPlan, async () => {
    const { data: plans, error: pErr } = await supabase
      .from("training_plans")
      .select("id,objective,starts_on,ends_on,confirmed_at")
      .is("superseded_at", null)
      .limit(1);
    throwIf(pErr);
    const plan = ((plans ?? []) as TrainingPlanRow[])[0];
    if (plan === undefined) return null;
    const { data: phases, error: phErr } = await supabase
      .from("plan_phases")
      .select(
        "id,position,name,starts_on,ends_on,focus,progression,sessions_per_week",
      )
      .eq("plan_id", plan.id)
      .order("position");
    throwIf(phErr);
    return { plan, phases: (phases ?? []) as PlanPhaseRow[] };
  });
}

// ---- plan editing ----------------------------------------------------------
// Planning writes are online-only (planning happens at home, not mid-gym) and
// go straight to Supabase — the offline outbox stays reserved for the
// session-critical tables. Every mutation invalidates the caches it touches
// so the next read refetches.

async function invalidatePlanCaches(plannedWorkoutId?: string): Promise<void> {
  await cacheDelete(cacheKeys.plannedWorkouts);
  if (plannedWorkoutId)
    await cacheDelete(cacheKeys.prescriptions(plannedWorkoutId));
}

export async function updatePlannedWorkout(
  id: string,
  patch: PlannedWorkoutPatch,
): Promise<void> {
  const { error } = await supabase
    .from("planned_workouts")
    .update(patch)
    .eq("id", id);
  throwPlanEditError(error);
  await invalidatePlanCaches(id);
}

/** Swap the week position of two workouts: both day_index (coach order;
 *  unique per program, so one routes through a temporary slot) and
 *  scheduled_date (calendar position). "Move leg day before push day" swaps
 *  the days wholesale. */
export async function swapWorkoutOrder(
  a: PlannedWorkoutRow,
  b: PlannedWorkoutRow,
): Promise<void> {
  const { error } = await supabase.rpc("swap_planned_workout_order", {
    p_first_id: a.id,
    p_second_id: b.id,
  });
  throwPlanEditError(error);
  await invalidatePlanCaches();
}

/**
 * Does any session point at this planned day? Once one does, the database
 * locks the day's structure for good (finished, open or discarded alike, since
 * another phone may still hold sets for it), so the editor can say so BEFORE
 * someone types into a row and meets the refusal. Null = could not find out;
 * the caller says nothing rather than guess.
 */
export async function isPlannedDayLocked(
  plannedWorkoutId: string,
): Promise<boolean | null> {
  const { data, error } = await supabase
    .from("sessions")
    .select("id")
    .eq("planned_workout_id", plannedWorkoutId)
    .limit(1);
  if (error) return null;
  return (data ?? []).length > 0;
}

interface PlannedWorkoutCreateRequest {
  programId: string | null;
  createConfirmedProgram: boolean;
  workout: {
    label?: string | null;
    notes?: string | null;
    plan_note?: string | null;
    scheduled_date?: string | null;
    is_template?: boolean;
  };
  prescriptions: PrescriptionInsert[];
  refreshed?: number;
}

interface PlannedWorkoutCreateResult {
  plannedWorkoutId: string;
  programId: string;
  dayIndex: number;
  replayed: boolean;
}

/** Persist an owner-bound plan operation before sending its exact bytes. */
async function createPlannedWorkoutAtomically(
  action: PlanCreateAction,
  intent: string,
  build: (operationId: string) => Promise<PlannedWorkoutCreateRequest> | PlannedWorkoutCreateRequest,
): Promise<PlannedWorkoutCreateResult & { request: PlannedWorkoutCreateRequest }> {
  const ownerId = getCurrentUserId();
  if (!ownerId) throw new Error("A signed-in account is required to create a planned workout");
  if (typeof navigator !== "undefined" && navigator.onLine === false) {
    throw new Error("Creating a planned workout requires a connection");
  }
  const fence = captureSessionCleanupFence(ownerId);
  try {
    const pending = await getOrCreatePlanCreate<PlannedWorkoutCreateRequest>(action, intent, build);
    if (pending.ownerId !== ownerId || !fence.isCurrent()) {
      throw new Error("The account changed while preparing this planned workout; retry when it is active again");
    }
    const { data, error } = await supabase.rpc("create_planned_workout_atomic", {
      p_user_id: ownerId,
      p_operation_id: pending.operationId,
      p_program_id: pending.payload.programId,
      p_create_confirmed_program: pending.payload.createConfirmedProgram,
      p_workout: pending.payload.workout,
      p_prescriptions: pending.payload.prescriptions,
    });
    throwIf(error);
    if (!fence.isCurrent()) {
      throw new Error("The account changed while saving this planned workout; its saved retry is held for its original account");
    }
    const result = (Array.isArray(data) ? data[0] : data) as Record<string, unknown> | null;
    if (
      !result || typeof result.planned_workout_id !== "string" ||
      typeof result.program_id !== "string" || typeof result.day_index !== "number"
    ) {
      throw new Error("The server did not confirm the planned workout creation");
    }
    await invalidatePlanCaches(result.planned_workout_id);
    if (!fence.isCurrent()) {
      throw new Error("The account changed while refreshing the plan; retry when the original account is active");
    }
    await clearPlanCreate(action, intent, pending.operationId);
    return {
      plannedWorkoutId: result.planned_workout_id,
      programId: result.program_id,
      dayIndex: result.day_index,
      replayed: result.replayed === true,
      request: pending.payload,
    };
  } finally {
    fence.release();
  }
}

/** Explicitly abandon a saved ambiguous create; this does not delete server data. */
export async function cancelPendingPlannedWorkoutCreation(
  action: PlanCreateAction,
  intent: string,
): Promise<boolean> {
  return clearPlanCreate(action, intent);
}

/** Retry the saved exact request without rereading the source template/day.
 *  This is the recovery path after an ambiguous response, even if the source
 *  was deleted before the user could retry. */
export async function retryPendingPlannedWorkoutCreation(
  action: PlanCreateAction,
  intent: string,
): Promise<PlannedWorkoutCreateResult> {
  const pending = await getPendingPlanCreate<PlannedWorkoutCreateRequest>(action, intent);
  if (!pending) throw new Error("There is no saved plan write to retry");
  const result = await createPlannedWorkoutAtomically(action, intent, () => pending.payload);
  return {
    plannedWorkoutId: result.plannedWorkoutId,
    programId: result.programId,
    dayIndex: result.dayIndex,
    replayed: result.replayed,
  };
}

export async function getPendingPlannedWorkoutCreations(): Promise<{
  action: PlanCreateAction;
  intent: string;
  operationId: string;
  payload: PlannedWorkoutCreateRequest;
  createdAt: number;
}[]> {
  const pending = await listPendingPlanCreates<PlannedWorkoutCreateRequest>();
  return pending.map(({ action, intent, operationId, payload, createdAt }) => ({
    action,
    intent,
    operationId,
    payload,
    createdAt,
  }));
}

/** Copy a workout (and its prescriptions) onto another calendar date, at the
 *  end of the program's day order. */
export async function duplicatePlannedWorkout(
  workout: PlannedWorkoutRow,
  targetDate: string | null,
): Promise<string> {
  const { data: rx, error: rErr } = await supabase
    .from("prescriptions")
    .select(PRESCRIPTION_COPY_COLUMNS)
    .eq("planned_workout_id", workout.id)
    .order("position");
  throwIf(rErr);
  const intent = `${workout.id}:${targetDate ?? "undated"}`;
  const result = await createPlannedWorkoutAtomically("duplicate", intent, (operationId) => ({
    programId: workout.program_id,
    createConfirmedProgram: false,
    workout: {
      label: workout.label,
      notes: workout.notes,
      plan_note: workout.plan_note,
      scheduled_date: targetDate,
      is_template: false,
    },
    prescriptions: ((rx ?? []) as unknown as PrescriptionCopySource[]).map((r) =>
      copyPrescriptionRow(r, { id: uuid(), planned_workout_id: operationId }),
    ),
  }));
  return result.plannedWorkoutId;
}

/**
 * Remove a planned day from every view WITHOUT destroying what was logged
 * against it.
 *
 * This was a hard delete, and prescriptions cascade from planned_workouts
 * while `sets.prescription_id` is `on delete set null` — so deleting a day
 * permanently severed sets that had already been logged against it from the
 * plan they fulfilled. Adherence history went with them, and `sets` is
 * append-only, so nothing restored it. The plan editor reached that on the
 * ordinary edit path.
 *
 * Soft delete, same name and shape as `sessions.discarded_at` and
 * `programs.discarded_at`, so the schema has one idiom for this and not
 * three.
 */
export async function deletePlannedWorkout(id: string): Promise<void> {
  const { error } = await supabase
    .from("planned_workouts")
    .update({ discarded_at: new Date().toISOString() })
    .eq("id", id);
  throwPlanEditError(error);
  await invalidatePlanCaches(id);
}

function throwPlanEditError(error: { message: string; code?: string | null } | null): void {
  if (!error) return;
  if (error.code === RESTRICT_VIOLATION) {
    throw new PlanEditRefused(
      "You've already logged sets for this workout, so its exercise plan is " +
        "locked. Keep the training history intact and edit a future day instead.",
    );
  }
  if (error.code === PLAN_LOCKED && error.message.toLowerCase().includes("session")) {
    throw new PlanEditRefused(
      "This workout's plan is locked because a session refers to it. Keep the day intact so sets still queued on another device can sync against the right exercises, or edit a future day.",
    );
  }
  throwIf(error);
}

/**
 * Commit a structural planned-day edit in one Postgres transaction. The
 * section membership, optional prescription patch, and every row's final
 * position form one description of the workout, so they must not land as
 * separate PostgREST requests.
 */
export async function applyPlanEdit(
  plannedWorkoutId: string,
  orderedIds: string[],
  edit: {
    targetId?: string;
    patch?: Omit<PrescriptionPatch, "position" | "section">;
    sectionIds?: string[];
    section?: string | null;
    applySection?: boolean;
    deleteId?: string;
  } = {},
): Promise<void> {
  const p = edit.patch;
  // A patch that restates the whole load picture must be one the database
  // accepts; partial patches merge with the stored row server-side.
  if (p && "load_kg" in p && "load_entry" in p && "entered_load" in p && "entered_unit" in p)
    assertAcceptedAuthoredLoad(p, "prescriptions", "prescription");
  const { error } = await supabase.rpc("apply_plan_edit_with_delete", {
    p_planned_workout_id: plannedWorkoutId,
    p_target_id: edit.targetId ?? null,
    p_patch: edit.patch ?? {},
    p_section_ids: edit.sectionIds ?? [],
    p_section: edit.section ?? null,
    p_apply_section: edit.applySection ?? false,
    p_ordered_ids: orderedIds,
    p_delete_id: edit.deleteId ?? null,
  });
  throwPlanEditError(error);
  await invalidatePlanCaches(plannedWorkoutId);
}

/**
 * Remove ONE exercise from a planned day. Still a hard delete: a prescription
 * has no life outside its day, and giving it its own `discarded_at` would
 * make every read filter on two nullable timestamps to spare a row nobody
 * refers to.
 *
 * A day with any logged prescription is immutable at the prescription level,
 * and its DB guard covers this call as well as MCP replacements. The delete
 * and final order land through the same parent-first transaction as edits.
 */
export async function deletePrescription(
  id: string,
  plannedWorkoutId: string,
): Promise<void> {
  await applyPlanEdit(plannedWorkoutId, [], { deleteId: id });
}

/**
 * Add an exercise to the library from the app.
 *
 * The MCP tool has always been able to do this; the person holding the phone
 * could not, so a movement the seed happens not to carry (or carries under a
 * name nobody searches for — a dumbbell lateral raise is filed as "Side
 * Lateral Raise") was simply untrackable from the gym floor.
 *
 * source = 'custom' keeps it out of the way of the generated seed, which only
 * ever updates its own rows.
 *
 * The SERVER makes the id (#99): `add_custom_exercise` folds the name to a
 * slug, adds a random suffix, inserts the row and claims it for auth.uid() in
 * one transaction, and returns the id. The app used to insert its own slug
 * ('Secret_Lift'), which anyone could guess, and the insert's answer (taken or
 * not) told another account's private exercise from a missing one. A direct
 * insert with a slug is now refused by RLS, so the id that comes back is the
 * only one this row will ever have; nothing here may assume ids are slugs.
 */
export async function addCustomExercise(input: {
  name: string;
  primary_muscles: string[];
  equipment: string | null;
  mechanic: "compound" | "isolation" | null;
  category: string;
}): Promise<ExerciseRow> {
  const name = input.name.trim();
  if (name.length === 0) throw new Error("An exercise needs a name");

  const { data, error } = await supabase.rpc("add_custom_exercise", {
    // null: the owner is the signed-in caller (auth.uid()), never a choice.
    p_owner_id: null,
    p_name: name,
    p_primary_muscles: input.primary_muscles,
    p_secondary_muscles: [],
    p_equipment: input.equipment,
    p_mechanic: input.mechanic,
    p_force: null,
    p_category: input.category,
    p_level: "intermediate",
    p_instructions: [],
  });
  throwIf(error);
  if (typeof data !== "string" || data.length === 0)
    throw new Error("The new exercise came back without an id");
  // The row is committed. Failing the save here would invite a retry, and with
  // a new id each time a retry makes a second exercise.
  try {
    await cacheDelete(cacheKeys.exercises);
  } catch (e) {
    reportError(e, "clear the exercise list cache");
  }
  return { id: data, name, equipment: input.equipment };
}

// ---- workout templates -----------------------------------------------------
// A template is a planned day with no date and is_template set. It never
// reaches the calendar (the DB forbids a dated template, and v_plan_workouts
// drops them), and it owns prescriptions like any other day, so the plan
// editor and the MCP see one shape.

export interface TemplateRow {
  id: string;
  label: string | null;
  exercise_count: number;
}

/**
 * The saved workouts, newest first.
 *
 * Two queries rather than a `prescriptions(count)` embed: the embedded
 * aggregate is a PostgREST extension, and counting a handful of rows in JS is
 * both portable and free at this size.
 */
export async function getTemplates(): Promise<TemplateRow[]> {
  const { data, error } = await supabase
    .from("planned_workouts")
    .select("id,label")
    .eq("is_template", true)
    .order("day_index", { ascending: false });
  throwIf(error);
  const rows = (data ?? []) as { id: string; label: string | null }[];
  if (rows.length === 0) return [];

  const { data: rx, error: rxErr } = await supabase
    .from("prescriptions")
    .select("planned_workout_id")
    .in(
      "planned_workout_id",
      rows.map((r) => r.id),
    );
  throwIf(rxErr);
  const counts = new Map<string, number>();
  for (const r of (rx ?? []) as { planned_workout_id: string }[])
    counts.set(
      r.planned_workout_id,
      (counts.get(r.planned_workout_id) ?? 0) + 1,
    );

  return rows.map((r) => ({
    id: r.id,
    label: r.label,
    exercise_count: counts.get(r.id) ?? 0,
  }));
}

/**
 * Save a planned day as a reusable template: a dateless copy of the day and
 * every prescription on it.
 *
 * The copy is deliberate rather than a reference. A template you saved in
 * March should not change because you edited March's Tuesday in April, and a
 * day applied FROM a template should not follow the template afterwards.
 */
export async function saveWorkoutAsTemplate(
  workout: PlannedWorkoutRow,
  name: string,
  rx: ResolvedPrescriptionRow[],
): Promise<string> {
  const templateName = name.trim();
  const result = await createPlannedWorkoutAtomically(
    "save-template",
    `${workout.id}:${templateName}`,
    (operationId) => ({
      programId: workout.program_id,
      createConfirmedProgram: false,
      workout: { label: templateName, is_template: true, scheduled_date: null },
      prescriptions: rx.map((r, i) =>
        copyPrescriptionRow(r, { id: uuid(), planned_workout_id: operationId, position: i }),
      ),
    }),
  );
  return result.plannedWorkoutId;
}

export interface AppliedTemplate {
  workoutId: string;
  /** exercises whose load came from a logged set rather than the template */
  refreshed: number;
  total: number;
}

/**
 * Drop a template onto a date.
 *
 * Loads come from what was LAST ACTUALLY LIFTED for each exercise, not from
 * the numbers frozen into the template. A template saved three months ago
 * would otherwise walk your strength backwards every time you used it, which
 * is the opposite of what saving a session for reuse is for.
 *
 * Two deliberate exclusions. A %TM prescription is left alone: it is already
 * relative to a training max that moves on its own, and overwriting it with an
 * absolute number would break that link. A warmup is left alone too — warmups
 * are chosen relative to the day's top set, and the last warmup you happened
 * to log is not a better guess than what the template says.
 */
export async function applyTemplate(
  templateId: string,
  programId: string | null,
  date: string,
  lastActuals: LastActuals,
): Promise<AppliedTemplate> {
  const result = await createPlannedWorkoutAtomically(
    "apply-template",
    // Program choice is part of the durable payload. Excluding it from this
    // intent key lets an ambiguous default-plan create replay after reload,
    // when the just-created confirmed program is now visible in Today.
    `${templateId}:${date}`,
    async (operationId) => {
      const { data: tpl, error: tErr } = await supabase
        .from("planned_workouts")
        .select("label")
        .eq("id", templateId)
        .single();
      throwIf(tErr);
      const { data: rxRows, error: rErr } = await supabase
        .from("prescriptions")
        .select(PRESCRIPTION_COPY_COLUMNS)
        .eq("planned_workout_id", templateId)
        .order("position");
      throwIf(rErr);
      const src = (rxRows ?? []) as unknown as (PrescriptionInsert & {
        superset_group: number | null;
        load_entry: LoadEntry | null;
        set_type: SetType;
      })[];
      const next = refreshedLoads(src, lastActuals);
      const refreshed = countRefreshed(next);
      const prescriptions = src.map((r, i) => {
        const total = next[i] ?? r.load_kg;
        const authored =
          next[i] != null && r.entered_unit != null && r.load_entry != null
            ? provenanceForTotal(next[i], r.entered_unit, r.load_entry)
            : next[i] == null
              ? { entered_load: r.entered_load ?? null, entered_unit: r.entered_unit ?? null }
              : { entered_load: null, entered_unit: null };
        const row = copyPrescriptionRow(
          { ...r, load_kg: total, ...authored },
          { id: uuid(), planned_workout_id: operationId },
        );
        assertAcceptedAuthoredLoad(row, "prescriptions", "prescription");
        return row;
      });
      return {
        programId,
        createConfirmedProgram: programId === null,
        workout: {
          label: (tpl as { label: string | null } | null)?.label ?? null,
          scheduled_date: date,
          is_template: false,
        },
        prescriptions,
        refreshed,
      };
    },
  );
  return {
    workoutId: result.plannedWorkoutId,
    refreshed: result.request.refreshed ?? 0,
    total: result.request.prescriptions.length,
  };
}

/** Delete a saved template. Days applied from it are copies and survive. */
export async function deleteTemplate(id: string): Promise<void> {
  const { error } = await supabase
    .from("planned_workouts")
    .delete()
    .eq("id", id)
    .eq("is_template", true);
  throwIf(error);
  await invalidatePlanCaches();
}

/**
 * Write a whole set scheme at once: one prescription row per group, appended
 * in order.
 *
 * Groups come from the add-exercise sheet, which asks how many sets, what each
 * weighs and which are warmups, then collapses runs that agree. Consecutive
 * rows naming the same exercise are the ramp convention (CLAUDE.md), so a
 * warmup build-up into a top set is several rows here and ONE grouped entry on
 * Today — which is what the coach meant when they wrote it on the whiteboard.
 *
 * Inserted as a single statement so a day never ends up holding half a scheme.
 */
export type PrescriptionGroups = {
    sets: number;
    reps_min: number;
    reps_max: number;
    load_kg: number | null;
    set_type: SetType;
    rest_seconds: number;
    superset_group: number;
    section: string | null;
    tracking: TrackingMode;
    load_entry: LoadEntry | null;
    entered_load: number | null;
    entered_unit: "kg" | "lb" | null;
  }[];

type PrescriptionGroupAdd = {
  exerciseId: string;
  groups: PrescriptionGroups;
};

/** Build every row before writing any of them. A superset pair has no useful
 * half-state, so both exercises must be present in the one PostgREST insert. */
function prescriptionGroupRows(
  plannedWorkoutId: string,
  additions: PrescriptionGroupAdd[],
  existing: ResolvedPrescriptionRow[],
): PrescriptionInsert[] {
  let position = existing.reduce((m, r) => Math.max(m, r.position), -1) + 1;
  return additions.flatMap(({ exerciseId, groups }) =>
    groups.map((g) => {
      assertAcceptedAuthoredLoad(g, "prescriptions", "prescription");
      return {
      id: uuid(),
      planned_workout_id: plannedWorkoutId,
      exercise_id: exerciseId,
      position: position++,
      sets: g.sets,
      reps_min: g.reps_min,
      reps_max: g.reps_max,
      load_kg: g.load_kg,
      load_pct_tm: null,
      rest_seconds: g.rest_seconds,
      notes: null,
      set_type: g.set_type,
      superset_group: g.superset_group === 0 ? null : g.superset_group,
      section: g.section,
      tracking: g.tracking,
      // load_kg is the TOTAL; this says how the person typed it, so the session
      // screen can hand back "30 x 2" instead of prefilling half the weight.
      load_entry: g.load_entry,
      entered_load: g.entered_load,
      entered_unit: g.entered_unit,
      // The editor does not set a role; null (unspecified) is written
      // explicitly so every row of the bulk insert carries the same keys.
      role: null,
      };
    }),
  );
}

/** Every row in one write, so a superset is never half stored. */
async function insertPrescriptions(
  plannedWorkoutId: string,
  rows: PrescriptionInsert[],
): Promise<void> {
  const answer = await sendMutation("add_prescriptions", {
    planned_workout_id: plannedWorkoutId,
    prescriptions: rows,
  });
  if (answer.status === "accepted") return;
  if (answer.status === "refused") return throwPlanEditError(answer.error);
  const { error } = await supabase.from("prescriptions").insert(rows);
  throwPlanEditError(error);
}

export async function addPrescriptionGroups(
  plannedWorkoutId: string,
  exerciseId: string,
  groups: PrescriptionGroups,
  existing: ResolvedPrescriptionRow[],
): Promise<string | null> {
  if (groups.length === 0) return null;
  const rows = prescriptionGroupRows(
    plannedWorkoutId,
    [{ exerciseId, groups }],
    existing,
  );
  await insertPrescriptions(plannedWorkoutId, rows);
  await invalidatePlanCaches(plannedWorkoutId);
  return rows[0]!.id;
}

/**
 * Add the first two members of a new superset as one insert. The plan editor
 * deliberately refuses a lone group, so serial inserts could never get past
 * the first member without storing a malformed plan between requests.
 */
export async function addSupersetGroups(
  plannedWorkoutId: string,
  additions: [PrescriptionGroupAdd, PrescriptionGroupAdd],
  existing: ResolvedPrescriptionRow[],
): Promise<[string, string]> {
  const rows = prescriptionGroupRows(plannedWorkoutId, additions, existing);
  await insertPrescriptions(plannedWorkoutId, rows);
  await invalidatePlanCaches(plannedWorkoutId);
  const first = additions[0].groups.length;
  return [rows[0]!.id, rows[first]!.id];
}

/**
 * Reorder a whole day at once, from a dragged order.
 *
 * `unique (planned_workout_id, position)` means positions cannot simply be
 * reassigned in place — the first UPDATE would collide with a row still
 * holding its target number. So every row parks above the range first, then
 * comes back down into its new slot. Two passes, never a collision.
 *
 * Rows whose position is already correct are skipped, so dropping a row back
 * where it came from writes nothing.
 */
export async function reorderPrescriptions(
  plannedWorkoutId: string,
  orderedIds: string[],
  existing: ResolvedPrescriptionRow[],
): Promise<void> {
  const current = [...existing]
    .sort((a, b) => a.position - b.position)
    .map((r) => r.id);
  if (
    orderedIds.length === current.length &&
    orderedIds.every((id, i) => id === current[i])
  )
    return;
  await applyPlanEdit(plannedWorkoutId, orderedIds);
}

/**
 * Create a planned day ON A DATE and return its id.
 *
 * A day with no `scheduled_date` does not merely sort oddly, it leaves the
 * calendar entirely: the week strip disappears and Today falls back to a
 * DAY 1..N list. So everything this app creates is dated, always.
 *
 * A day needs a program. Rather than make the user invent one, this attaches
 * to their newest confirmed program and creates a plain one only when there is
 * none. That program is CONFIRMED on creation, unlike anything Claude writes:
 * the confirm step exists so a parsed or prompt-injected program cannot go
 * live unreviewed, and there is nothing to review in a day the user is
 * authoring by hand. See docs/decisions.md.
 */
export async function createPlannedWorkout(
  scheduledDate: string,
  label: string,
): Promise<string> {
  const normalizedLabel = label.trim();
  const result = await createPlannedWorkoutAtomically(
    "manual",
    `${scheduledDate}:${normalizedLabel}`,
    () => ({
      programId: null,
      createConfirmedProgram: true,
      workout: {
        label: normalizedLabel.length === 0 ? null : normalizedLabel,
        scheduled_date: scheduledDate,
        is_template: false,
      },
      prescriptions: [],
    }),
  );
  return result.plannedWorkoutId;
}

// ---- workout completion ----------------------------------------------------

/**
 * planned_workout_ids (of the given set) that have a FINISHED session.
 * Drives DONE / TODAY / TO COME on the Today screen.
 *
 * `ended_at IS NOT NULL` is load-bearing: an open session must not mark its
 * day done. Without it the week reads as finished while you are still
 * lifting, and the day offers "Start again" next to the RESUME banner.
 */
export async function getDoneWorkoutIds(
  programId: string,
  workoutIds: string[],
): Promise<CacheRead<string[]>> {
  return fetchWithCache(cacheKeys.doneWorkouts(programId), async () => {
    if (workoutIds.length === 0) return [];
    const { data, error } = await supabase
      .from("sessions")
      .select("planned_workout_id")
      .is("discarded_at", null)
      .not("ended_at", "is", null)
      .in("planned_workout_id", workoutIds);
    throwIf(error);
    const rows = (data ?? []) as Array<{ planned_workout_id: string | null }>;
    return [
      ...new Set(
        rows
          .map((r) => r.planned_workout_id)
          .filter((id): id is string => id !== null),
      ),
    ];
  });
}

// ---- prescriptions ---------------------------------------------------------

export async function getResolvedPrescriptions(
  plannedWorkoutId: string,
): Promise<CacheRead<ResolvedPrescriptionRow[]>> {
  return fetchWithCache(cacheKeys.prescriptions(plannedWorkoutId), async () => {
    const { data, error } = await supabase
      .from("v_resolved_prescriptions")
      .select("*")
      .eq("planned_workout_id", plannedWorkoutId)
      .order("position");
    throwIf(error);
    return (data ?? []) as ResolvedPrescriptionRow[];
  });
}

// ---- training maxes --------------------------------------------------------
// `training_maxes` is NOT one of the four PWA-only tables (sets, sessions,
// set_voids, set_notes) and it is not session-critical, so — exactly like the
// plan editor above — these writes go straight to Supabase with a toast and
// never through the offline outbox. It is the same dual-writer class as
// programs/prescriptions: the MCP server writes it with the service role
// (set_training_max), the PWA writes it under the owner RLS policies
// (`tm_insert` / `tm_update` / `tm_delete`, 20260825120002_rls.sql:25-29).

/**
 * THE resolver for "which training max is in force". Mirrors `v_current_tm`
 * (20260825120003_views.sql:8-14): the latest `effective_date` that is not in
 * the future. Taking the newest row outright would let a value the user dated
 * for next Monday silently become today's number, and % TM prescriptions
 * would then resolve against a load nobody is lifting yet.
 *
 * `rows` may be for one exercise or many; pass a filtered list.
 */
export function currentTrainingMax(
  rows: TrainingMaxRow[],
  today: string,
): TrainingMaxRow | null {
  let best: TrainingMaxRow | null = null;
  for (const r of rows) {
    if (r.effective_date > today) continue; // scheduled, not yet in force
    if (best === null || r.effective_date > best.effective_date) best = r;
  }
  return best;
}

/** exercise_id -> that exercise's rows, newest effective_date first. */
export function groupTrainingMaxes(
  rows: TrainingMaxRow[],
): Map<string, TrainingMaxRow[]> {
  const out = new Map<string, TrainingMaxRow[]>();
  for (const r of rows) {
    const list = out.get(r.exercise_id) ?? [];
    list.push(r);
    out.set(r.exercise_id, list);
  }
  for (const list of out.values()) {
    list.sort((a, b) => b.effective_date.localeCompare(a.effective_date));
  }
  return out;
}

/** Every training max the user has ever set, newest first. */
export async function getTrainingMaxes(): Promise<CacheRead<TrainingMaxRow[]>> {
  return fetchWithCache(cacheKeys.trainingMaxes, async () => {
    const { data, error } = await supabase
      .from("training_maxes")
      .select("id,exercise_id,value_kg,effective_date")
      .order("effective_date", { ascending: false });
    throwIf(error);
    // numeric(6,2) can arrive as a string from PostgREST
    return ((data ?? []) as TrainingMaxRow[]).map((r) => ({
      ...r,
      value_kg: Number(r.value_kg),
    }));
  });
}

/** Every % TM prescription the plan holds that has no TM to resolve against —
 *  the exact lifts behind a "NO TM SET" badge. Deduped, name included. */
export async function getUnresolvedTmExercises(): Promise<
  { exercise_id: string; exercise_name: string }[]
> {
  const { data, error } = await supabase
    .from("v_resolved_prescriptions")
    .select("exercise_id,exercise_name")
    .not("load_pct_tm", "is", null)
    .is("resolved_load_kg", null);
  throwIf(error);
  const seen = new Map<string, string>();
  for (const r of (data ?? []) as {
    exercise_id: string;
    exercise_name: string;
  }[]) {
    if (!seen.has(r.exercise_id)) seen.set(r.exercise_id, r.exercise_name);
  }
  return [...seen].map(([exercise_id, exercise_name]) => ({
    exercise_id,
    exercise_name,
  }));
}

/**
 * Set the training max for one exercise on one date. A new date is a NEW row
 * (the progression is the point); re-setting a date the user already used
 * replaces that row's value, which the unique constraint would otherwise
 * reject — corrections are legitimate here, unlike on `sets`.
 *
 * `id` is deliberately absent: the DB default fills it on insert, and on
 * conflict the existing row keeps its own id.
 */
export async function setTrainingMax(
  exerciseId: string,
  valueKg: number,
  effectiveDate: string,
): Promise<void> {
  const { error } = await supabase.from("training_maxes").upsert(
    {
      exercise_id: exerciseId,
      value_kg: valueKg,
      effective_date: effectiveDate,
    },
    { onConflict: "user_id,exercise_id,effective_date" },
  );
  throwIf(error);
  await invalidateTmCaches();
}

export async function deleteTrainingMax(id: string): Promise<void> {
  const { error } = await supabase.from("training_maxes").delete().eq("id", id);
  throwIf(error);
  await invalidateTmCaches();
}

/** Resolved prescriptions carry `tm_kg` / `resolved_load_kg`, so any TM write
 *  invalidates every cached prescription list as well as the TM list. */
async function invalidateTmCaches(): Promise<void> {
  await cacheDelete(cacheKeys.trainingMaxes);
  await cacheDeleteByPrefix(cacheFamilies.planResolved);
  await cacheDeleteByPrefix(cacheFamilies.futurePlanPrescriptions);
}

// ---- exercises -------------------------------------------------------------

export async function getExercises(): Promise<CacheRead<ExerciseRow[]>> {
  return fetchWithCache(cacheKeys.exercises, async () => {
    const { data, error } = await supabase
      .from("exercises")
      .select("id,name,equipment")
      .order("name")
      .limit(2000);
    throwIf(error);
    return (data ?? []) as ExerciseRow[];
  });
}

// ---- exercise prefs (synced presentation) ----------------------------------

/**
 * The signed-in user's per-exercise presentation prefs, tombstones included,
 * straight from the server. NOT through fetchWithCache, deliberately: the
 * device copy is the settings envelope (lib/settings.ts), so a cached server
 * read could only be an older answer than the one already on screen — and in
 * the moment between a user change and the kv owner check, someone else's.
 * Throws QueryError like every other read so the caller can tell offline
 * (code null) from a refusal. See lib/exercisePrefsSync.ts.
 */
export async function getExercisePrefRows(): Promise<ExercisePrefRow[]> {
  // PostgREST caps a response at the project's max_rows (1000 by default) and
  // says nothing when it cuts: a bare `.limit(2000)` returned a silently
  // truncated list, and the merge would then upload rows it merely had not
  // been shown. Page by primary key until a short page, and refuse (throw)
  // rather than merge a partial read if the ceiling is reached.
  const PAGE = 1000;
  const MAX_PAGES = 10;
  const rows: ExercisePrefRow[] = [];
  for (let page = 0; page < MAX_PAGES; page++) {
    const { data, error } = await supabase
      .from("exercise_prefs")
      .select(
        "exercise_id,bar_kg,rest_seconds,load_step_kg,load_unit,load_entry,load_style,updated_at",
      )
      .order("exercise_id", { ascending: true })
      .range(page * PAGE, page * PAGE + PAGE - 1);
    throwIf(error);
    const got = (data ?? []) as ExercisePrefRow[];
    rows.push(...got);
    if (got.length < PAGE) return rows;
  }
  throw new Error("exercise_prefs: more rows than one sync will read");
}

// ---- exercise demo ---------------------------------------------------------

/** What the seed knows about HOW to do a movement: photos (as paths, see
 *  lib/exerciseMedia.ts) and numbered steps. Empty arrays for custom rows. */
export interface ExerciseDemo {
  name: string;
  images: string[];
  instructions: string[];
}

/** Read lazily, one exercise at a time, and cached per exercise: the steps
 *  for 873 movements are far too much to ride along in the exercise list
 *  every plan editor mount loads, and a person opens this for the one or two
 *  movements they do not know. Null means the exercise is not visible to this
 *  account, which for a shared library means it does not exist. */
export async function getExerciseDemo(
  exerciseId: string,
): Promise<CacheRead<ExerciseDemo | null>> {
  return fetchWithCache(cacheKeys.exerciseDemo(exerciseId), async () => {
    const { data, error } = await supabase
      .from("exercises")
      .select("name,images,instructions")
      .eq("id", exerciseId)
      .maybeSingle();
    throwIf(error);
    if (!data) return null;
    const row = data as {
      name: string;
      images: string[] | null;
      instructions: string[] | null;
    };
    return {
      name: row.name,
      images: row.images ?? [],
      instructions: row.instructions ?? [],
    };
  });
}

// ---- last actuals ----------------------------------------------------------

/** One set as "last time" quotes it back. */
export interface LastActualSet {
  load_kg: number;
  reps: number;
  /** How the number was typed. Optional: a value cached before these existed,
   *  and a legacy row, carries only the total. Read back through
   *  `shownLoadValue` so last time quotes what the lifter typed. */
  load_entry?: LoadEntry | null;
  entered_load?: number | null;
  entered_unit?: "kg" | "lb" | null;
}

/**
 * What an exercise was last done with.
 *
 * `load_kg`/`reps` are the TOP of the shape below — the most recent
 * qualifying set — and they are the whole of what prefill reads
 * (`prefillSet`), so they stay exactly where they were. `run` is the rest of
 * that same session, because "60 kg × 8" answers a question nobody asked:
 * what you want on the gym floor is "8, 8, 6", the shape you have to beat.
 *
 * `run` is OPTIONAL and may be absent: this record is cached in IndexedDB,
 * and a value written before the run existed carries only the two numbers.
 * Readers fall back to the top set rather than rendering nothing.
 */
export interface LastActual extends LastActualSet {
  /** the top set's session, in the order performed, newest last */
  run?: LastActualSet[];
}

export type LastActuals = Record<string, LastActual>;

/** One row of the last-actuals scan. */
export interface ActualsRow {
  id: string;
  exercise_id: string;
  load_kg: number;
  reps: number;
  set_type: string;
  performed_at: string;
  session_id: string;
  load_entry?: LoadEntry | null;
  entered_load?: number | null;
  entered_unit?: "kg" | "lb" | null;
}

/** Rows per request. Also the signal for "there may be more". */
export const ACTUALS_PAGE = 1000;
/** Maximum scan budget. A full final page remains incomplete until exhaustion is proved. */
const ACTUALS_MAX_PAGES = 20;

export interface ActualsCursor {
  performed_at: string;
  id: string;
}

export class IncompleteLastActualsScanError extends Error {
  constructor() {
    super(`Last-actuals history exceeded the ${ACTUALS_PAGE * ACTUALS_MAX_PAGES}-row scan budget; results are incomplete.`);
    this.name = "IncompleteLastActualsScanError";
  }
}

/** How many sets of one exercise "last time" quotes. A working set count
 *  past this is a drop-set marathon nobody reads back on a phone screen;
 *  the run keeps the most RECENT six, which are the sets that mattered. */
export const LAST_RUN_CAP = 6;

/** A run being accumulated: the top set, plus which session it belongs to so
 *  everything after it can be tested against the same day. */
interface RunBuild extends LastActualSet {
  session_id: string;
  /** newest first while building — the order the pages arrive in */
  run: LastActualSet[];
}

/**
 * Fold time-descending pages of live sets into "the latest working SESSION
 * per exercise, falling back to the latest sets of any type".
 *
 * The first row seen for an exercise is its top set (the pages are newest
 * first) and it also fixes the SESSION: every later row from that same
 * session joins the run, and the first row from an older one is ignored.
 * That is what makes the answer "8, 8, 6" — one day's work — rather than a
 * rolling six sets that could straddle two workouts a fortnight apart and
 * read as a single session that never happened.
 *
 * Paging is keyset (each page asks for rows strictly older than the last row
 * of the previous page), NOT a single capped `limit`. The old single
 * 1000-row read silently truncated at roughly 35 sessions: past that, lifts
 * stopped prefilling and vanished from History's exercise index with no
 * error anywhere. `fetchPage` is injected so the walk is testable without a
 * database.
 */
export async function scanLastActuals(
  fetchPage: (cursor: ActualsCursor | null) => Promise<ActualsRow[]>,
  excludeSessionId?: string,
): Promise<LastActuals> {
  const best: Record<string, RunBuild> = {};
  const anyType: Record<string, RunBuild> = {};
  const seen = new Set<string>();
  const add = (into: Record<string, RunBuild>, r: ActualsRow): void => {
    const cur = into[r.exercise_id];
    const one: LastActualSet = {
      load_kg: r.load_kg,
      reps: r.reps,
      ...(r.entered_load != null && r.entered_unit != null
        ? { load_entry: r.load_entry ?? null, entered_load: r.entered_load, entered_unit: r.entered_unit }
        : {}),
    };
    if (cur === undefined) {
      into[r.exercise_id] = { ...one, session_id: r.session_id, run: [one] };
      return;
    }
    // a row from an EARLIER session is not part of this run
    if (cur.session_id !== r.session_id || cur.run.length >= LAST_RUN_CAP)
      return;
    cur.run.push(one);
  };
  let cursor: ActualsCursor | null = null;
  for (let page = 0; page < ACTUALS_MAX_PAGES; page++) {
    const rows = await fetchPage(cursor);
    if (rows.length === 0) break;
    for (const r of rows) {
      if (seen.has(r.id)) continue;
      seen.add(r.id);
      if (excludeSessionId && r.session_id === excludeSessionId) continue;
      add(anyType, r);
      if (r.set_type === "working") add(best, r);
    }
    if (rows.length < ACTUALS_PAGE) break;
    const last = rows[rows.length - 1];
    const next = { performed_at: last.performed_at, id: last.id };
    // A non-advancing page is an unknown tail, not proof of exhaustion.
    if (
      cursor !== null && next.performed_at === cursor.performed_at &&
      next.id === cursor.id
    ) throw new IncompleteLastActualsScanError();
    // A full twentieth page cannot tell us whether another page exists.
    if (page === ACTUALS_MAX_PAGES - 1) {
      throw new IncompleteLastActualsScanError();
    }
    cursor = next;
  }
  // the walk is newest-first; a run is READ in the order it was performed
  const finish = (built: Record<string, RunBuild>): LastActuals =>
    Object.fromEntries(
      Object.entries(built).map(([id, b]) => [
        id,
        {
          load_kg: b.load_kg,
          reps: b.reps,
          ...(b.entered_load != null && b.entered_unit != null
            ? { load_entry: b.load_entry ?? null, entered_load: b.entered_load, entered_unit: b.entered_unit }
            : {}),
          run: [...b.run].reverse(),
        },
      ]),
    );
  return { ...finish(anyType), ...finish(best) };
}

/** Rows per page of the logged-exercise scan. Same 1000 the last-actuals
 *  scan uses — a page size the deployment is known to actually receive, so
 *  "a short page means the end" stays a safe stop signal. */
const LOGGED_PAGE = ACTUALS_PAGE;

/**
 * Fold pages of exercise_id-ordered rows into the distinct ids present.
 *
 * The cursor is `exercise_id > last`, so each page jumps past the whole of
 * the id it ended on instead of walking its remaining sets — the scan is
 * bounded by how many distinct exercises exist, not by how much was lifted.
 * `fetchPage` is injected so the walk is testable without a database.
 */
export async function scanLoggedExercises(
  fetchPage: (cursor: string | null) => Promise<{ exercise_id: string }[]>,
): Promise<string[]> {
  const ids = new Set<string>();
  let cursor: string | null = null;
  for (let page = 0; page < ACTUALS_MAX_PAGES; page++) {
    const rows = await fetchPage(cursor);
    if (rows.length === 0) break;
    for (const r of rows) ids.add(r.exercise_id);
    if (rows.length < LOGGED_PAGE) break;
    const next = rows[rows.length - 1].exercise_id;
    // a page that cannot advance the cursor would loop forever
    if (next === cursor) break;
    cursor = next;
  }
  return [...ids];
}

/** Put the most recently trained exercise first, the rest behind it.
 *  History opens on `[0]`, and the lift you just trained is the one you
 *  want to look at — the old full-history scan gave that ordering for free
 *  because it read in time order. */
export function orderLoggedExercises(
  ids: string[],
  mostRecent: string | null,
): string[] {
  if (mostRecent === null || !ids.includes(mostRecent)) return ids;
  return [mostRecent, ...ids.filter((id) => id !== mostRecent)];
}

/**
 * Which exercises have at least one live logged set — History's index, and
 * nothing more, most recently trained first.
 *
 * History used to answer this with `getLastActuals()`, which carries
 * load/reps/type/time/session for every set ever logged and then keeps only
 * `Object.keys()`. PostgREST has no DISTINCT and Supabase ships with
 * aggregate functions disabled, so the cheapest exact answer is a
 * single-column scan whose cursor skips duplicates, plus one tiny read for
 * the default selection — issued in parallel, so it costs no extra latency.
 */
export async function getLoggedExerciseIds(): Promise<CacheRead<string[]>> {
  return fetchWithCache(cacheKeys.loggedExercises, async () => {
    const [ids, mostRecent] = await Promise.all([
      scanLoggedExercises(async (cursor) => {
        let q = supabase
          .from("v_live_sets")
          .select("exercise_id")
          .order("exercise_id")
          .limit(LOGGED_PAGE);
        if (cursor !== null) q = q.gt("exercise_id", cursor);
        const { data, error } = await q;
        throwIf(error);
        return (data ?? []) as { exercise_id: string }[];
      }),
      (async () => {
        const { data, error } = await supabase
          .from("v_live_sets")
          .select("exercise_id")
          .order("performed_at", { ascending: false })
          .limit(1);
        throwIf(error);
        return (data?.[0]?.exercise_id as string | undefined) ?? null;
      })(),
    ]);
    return orderLoggedExercises(ids, mostRecent);
  });
}

/**
 * Most recent working set per exercise across past sessions (fallback: most
 * recent set of any type). Used to prefill when there is no prescription.
 */
export async function getLastActuals(excludeSessionId?: string): Promise<CacheRead<LastActuals>> {
  return fetchWithCache(cacheKeys.lastActuals(excludeSessionId), () =>
    scanLastActuals(async (cursor) => {
      let q = supabase
        .from("v_live_sets")
        .select("id,exercise_id,load_kg,reps,set_type,performed_at,session_id,load_entry,entered_load,entered_unit")
        .order("performed_at", { ascending: false })
        .order("id", { ascending: false })
        .limit(ACTUALS_PAGE);
      // The UUID is the stable tie-breaker for sets written in the same
      // millisecond. Both tuple parts use strict descending keyset bounds.
      if (cursor !== null) {
        q = q.or(
          `performed_at.lt.${cursor.performed_at},and(performed_at.eq.${cursor.performed_at},id.lt.${cursor.id})`,
        );
      }
      const { data, error } = await q;
      throwIf(error);
      return (data ?? []) as ActualsRow[];
    }, excludeSessionId),
  );
}

// ---- open-session lifecycle ------------------------------------------------
// A session left open past its calendar day is finished business: on the
// next app open it auto-completes (ended_at = last set's time) or, if it
// never logged a set, auto-discards (an accidental start must not mark the
// planned workout done). Same-day open sessions this device has no cache
// for (other device, restored phone) are surfaced for adoption.

export interface OpenSessionRow {
  id: string;
  planned_workout_id: string | null;
  started_at: string;
}

export interface OpenSessionSync {
  /** sessions auto-completed this pass */
  autoCompleted: number;
  /** empty stale sessions auto-discarded this pass */
  autoDiscarded: number;
  /** the local activeSession cache pointed at a closed/discarded session */
  clearedActive: boolean;
  /** a same-day open session with no local cache (offer resume/finish) */
  orphan: OpenSessionRow | null;
}

/** Closed state of one session row, as the server has it. */
export interface SessionClosedState {
  ended_at: string | null;
  discarded_at: string | null;
}

/**
 * The four server operations the reconciliation needs. Injected the way
 * `scanLastActuals` takes `fetchPage`, so the auto-complete / auto-discard /
 * stale-pointer / orphan matrix is a table test with no database. The
 * default binds these to Supabase and is the only thing here that knows
 * about PostgREST.
 */
export interface OpenSessionPort {
  /** open (not ended, not discarded) sessions, oldest first */
  listOpen(): Promise<OpenSessionRow[]>;
  /** when the session's newest live set was performed, or null if it has none */
  lastSetAt(sessionId: string): Promise<string | null>;
  /** the same over EVERY set row, voided ones included: what the discard
   *  guard counts (#108) */
  lastAnySetAt(sessionId: string): Promise<string | null>;
  /** close a session that is still open (no-op if it closed meanwhile) */
  complete(sessionId: string, endedAt: string): Promise<void>;
  /** discard a session that is STILL OPEN; false when it had already been
   *  ended or discarded (by another device since the snapshot), in which
   *  case nothing changed (A-204) */
  discard(sessionId: string, discardedAt: string): Promise<boolean>;
  /** null when the server has never seen the row — its insert may still be
   *  queued in the outbox, which is NOT the same as "closed" */
  closedState(sessionId: string): Promise<SessionClosedState | null>;
  /** how many of this session's sets are still queued on THIS device.
   *  Local on purpose. Everything else on this port asks the server, but
   *  "this session has no sets" is the fact that decides whether a day of
   *  training gets discarded, and the server cannot see what has not
   *  finished uploading. */
  queuedSetCount(sessionId: string): Promise<number>;
}

export const supabaseOpenSessions: OpenSessionPort = {
  async listOpen() {
    const { data, error } = await supabase
      .from("sessions")
      .select("id,planned_workout_id,started_at")
      .is("ended_at", null)
      .is("discarded_at", null)
      .order("started_at");
    throwIf(error);
    return (data ?? []) as OpenSessionRow[];
  },
  async lastSetAt(sessionId) {
    const { data, error } = await supabase
      .from("v_live_sets")
      .select("performed_at")
      .eq("session_id", sessionId)
      .order("performed_at", { ascending: false })
      .limit(1);
    throwIf(error);
    return (data?.[0]?.performed_at as string | undefined) ?? null;
  },
  async lastAnySetAt(sessionId) {
    const { data, error } = await supabase
      .from("sets")
      .select("performed_at")
      .eq("session_id", sessionId)
      .order("performed_at", { ascending: false })
      .limit(1);
    throwIf(error);
    return (data?.[0]?.performed_at as string | undefined) ?? null;
  },
  async complete(sessionId, endedAt) {
    const timestamps = await outbox.nextSessionPatchTimestamps(sessionId, ["ended_at"]);
    const { error } = await supabase.rpc("apply_session_patch", {
      p_session_id: sessionId,
      p_patch: { ended_at: endedAt },
      p_field_timestamps: timestamps,
      p_precondition: "ended_at_null",
    });
    throwIf(error);
  },
  async discard(sessionId, discardedAt) {
    // Conditional on the session still being open, like complete() above:
    // the listOpen() snapshot can be stale, and another device may have
    // finished this session since (A-204).
    const timestamps = await outbox.nextSessionPatchTimestamps(sessionId, ["discarded_at"]);
    const { data, error } = await supabase.rpc("apply_session_patch", {
      p_session_id: sessionId,
      p_patch: { discarded_at: discardedAt },
      p_field_timestamps: timestamps,
      p_precondition: "open",
    });
    throwIf(error);
    return data === true;
  },
  async closedState(sessionId) {
    const { data, error } = await supabase
      .from("sessions")
      .select("id,ended_at,discarded_at")
      .eq("id", sessionId)
      .maybeSingle();
    throwIf(error);
    return (data as SessionClosedState | null) ?? null;
  },
  async queuedSetCount(sessionId) {
    return (await outbox.pendingSets(sessionId)).length;
  },
};

/**
 * Reconcile open sessions with the calendar. Online-only; callers treat a
 * throw as "offline, retry on next launch". `localDayOf` maps a timestamptz
 * to the device's local calendar date; `today` is that date for now.
 */
export async function syncOpenSessions(
  activeId: string | null,
  localDayOf: (iso: string) => string,
  today: string,
  /** session ids with a QUEUED update (ended/discarded offline) — the server
   *  hasn't heard yet, so they must be neither auto-closed nor surfaced */
  pendingUpdateIds: Set<string> = new Set(),
  port: OpenSessionPort = supabaseOpenSessions,
): Promise<OpenSessionSync> {
  const ownerId = getCurrentUserId() ?? readPersistedUserId();
  const fence = captureSessionCleanupFence(ownerId);
  let expectedPointer = activeId;
  try {
  const open = (await port.listOpen()).filter(
    (s) => !pendingUpdateIds.has(s.id),
  );

  let autoCompleted = 0;
  let autoDiscarded = 0;
  let clearedActive = false;

  for (const s of open) {
    if (localDayOf(s.started_at) >= today) continue; // still today's business
    // Sets for this session still sitting in this device's outbox mean the
    // server's answer is not the whole truth, so leave the session entirely
    // alone — neither branch below is safe. Completing it would stamp
    // ended_at at a server-known time that is earlier than the real last
    // set; discarding it would soft-delete a workout that is mid-upload,
    // and the queued sets would then land in a session no view will ever
    // show, with no un-discard anywhere in the PWA. Next launch reconciles
    // it, by which point the flush has either gone through or the item is
    // visibly dead in the outbox.
    if ((await port.queuedSetCount(s.id)) > 0) continue;
    const last = await port.lastSetAt(s.id);
    if (last) {
      // complete at the last logged set (clamped: the DB requires
      // ended_at >= started_at)
      // Completing is safe from ANY device: sets that arrive afterwards still
      // belong to this session, and ended_at only says the day is over.
      await port.complete(s.id, last > s.started_at ? last : s.started_at);
      autoCompleted++;
      const cleaned = await cleanupClosedSessionCaches({
        fence,
        sessionId: s.id,
        expectedActiveSessionId: expectedPointer,
        disposition: "auto-completed",
        plannedWorkoutId: s.planned_workout_id ?? null,
        clearActivePointer: activeId === s.id,
      });
      if (cleaned && activeId === s.id) {
        clearedActive = true;
        expectedPointer = null;
      }
    } else if (s.id === activeId) {
      // Only the device that STARTED the session may discard it. Both
      // "empty" signals above are local truths dressed as global ones:
      // `queuedSetCount` reads THIS device's outbox and `lastSetAt` reads a
      // server that has not heard from the other phone yet. On a second
      // device they both say zero for a session that logged 25 sets at the
      // gym last night and is still waiting for signal — and discarding
      // there is unrecoverable, because the queued sets then flush into a
      // session `v_live_sets` excludes and the PWA has no un-discard.
      // Owning the active pointer is the one piece of evidence that the
      // absent outbox is OUR absent outbox.
      let discarded: boolean;
      try {
        discarded = await port.discard(s.id, new Date().toISOString());
      } catch (e) {
        // 23514: Postgres refused because the session HAS sets. Its guard
        // counts every `sets` row, voided ones included, while "empty" above
        // came from v_live_sets, so a session whose sets were all voided
        // lands here (#108). It has history: complete it at its last set of
        // any kind instead of failing the whole sweep on every launch.
        if (!(e instanceof QueryError) || e.code !== "23514") throw e;
        const any = (await port.lastAnySetAt(s.id)) ?? s.started_at;
        await port.complete(s.id, any > s.started_at ? any : s.started_at);
        autoCompleted++;
        const cleaned = await cleanupClosedSessionCaches({
          fence,
          sessionId: s.id,
          expectedActiveSessionId: expectedPointer,
          disposition: "auto-completed",
          plannedWorkoutId: s.planned_workout_id ?? null,
          clearActivePointer: true,
        });
        if (cleaned) {
          clearedActive = true;
          expectedPointer = null;
        }
        continue;
      }
      if (discarded) autoDiscarded++;
      const cleaned = await cleanupClosedSessionCaches({
        fence,
        sessionId: s.id,
        expectedActiveSessionId: expectedPointer,
        disposition: "auto-discarded",
        clearActivePointer: true,
      });
      if (cleaned) {
        clearedActive = true;
        expectedPointer = null;
      }
      // false: it was closed elsewhere after the snapshot. Closed either way,
      // so the pointer below still goes, but it was not thrown away here.
    } else {
      // Someone else's open session that looks empty from here. Leave it
      // OPEN: its own device will either flush its sets (after which any
      // device auto-completes it) or discard it there. An open session left
      // open is a card on Today; a wrongly discarded one is training that
      // only SQL can find again.
      continue;
    }
  }

  // The local cache can also point at a session that was finished or
  // discarded elsewhere. A session MISSING from the server is different —
  // its insert may still be queued in the outbox — so only a row that
  // exists and is closed clears the cache.
  if (activeId !== null && !clearedActive) {
    const row = await port.closedState(activeId);
    if (row && (row.ended_at !== null || row.discarded_at !== null)) {
      if (!await cleanupClosedSessionCaches({
        fence,
        sessionId: activeId,
        expectedActiveSessionId: expectedPointer,
        disposition: row.discarded_at !== null ? "discarded" : "auto-completed",
        clearActivePointer: true,
      })) {
        return { autoCompleted, autoDiscarded, clearedActive, orphan: null };
      }
      clearedActive = true;
      expectedPointer = null;
    }
  }

  const validActive = activeId !== null && !clearedActive;
  const orphan =
    open.find(
      (s) =>
        localDayOf(s.started_at) >= today &&
        (!validActive || s.id !== activeId),
    ) ?? null;

  return { autoCompleted, autoDiscarded, clearedActive, orphan };
  } finally {
    fence.release();
  }
}

// ---- session meta (History renders the post-workout note + sRPE) -----------

export interface SessionMetaRow {
  id: string;
  session_rpe: number | null;
  notes: string | null;
  /** Optional because sessions cached before History read it back simply
   *  carry no bodyweight field; treat undefined as "not recorded". */
  bodyweight_kg?: number | null;
}

/** Scope overlapping History reads independently while retaining each cache
 * family prefix for invalidation. */
export function historyReadCacheKey(
  prefix: "sessionMeta" | "setNotes",
  ownerId: string,
  exerciseId: string,
  ids: readonly string[],
): string {
  return `${prefix}:${ownerId}:${exerciseId}:${[...new Set(ids)].sort().join(",")}`;
}

function historyReadOwner(): string | null {
  return getCurrentUserId() ?? readPersistedUserId();
}

/** Recheck ownership before serving cache and inside delayed cache writes. */
async function readOwnerHistory<T>(key: string, ownerId: string, read: () => Promise<T>): Promise<CacheRead<T>> {
  const fence = captureSessionCleanupFence(ownerId);
  const assertOwner = () => {
    if (!fence.isCurrent()) throw new Error("The account changed while reading history notes");
  };
  try {
    assertOwner();
    const scopedRead = makeFetchWithCache({
      cacheGet: async <R>(cacheKey: string) => {
        assertOwner();
        const cached = await cacheGet<R>(cacheKey);
        assertOwner();
        return cached;
      },
      cacheSet: (cacheKey, value, shouldWrite) =>
        cacheSet(cacheKey, value, () => fence.isCurrent() && shouldWrite?.() !== false),
      epoch: cacheEpochFor,
      sessionLive: hasLiveSessionForReads,
      report: reportError,
    });
    const result = await scopedRead(key, async () => {
      const result = await read();
      assertOwner();
      return result;
    });
    assertOwner();
    return result;
  } finally { fence.release(); }
}

/** Notes/sRPE/bodyweight for the sessions behind one exercise's history,
 *  cached under `sessionMeta:<exerciseId>` so they read back offline too. */
export async function getSessionMeta(
  exerciseId: string,
  ids: string[],
): Promise<CacheRead<Record<string, SessionMetaRow>>> {
  const ownerId = historyReadOwner();
  if (!ownerId) throw new Error("cannot read history metadata without a known owner");
  return readOwnerHistory(historyReadCacheKey("sessionMeta", ownerId, exerciseId, ids), ownerId, async () => {
    if (ids.length === 0) return {};
    const { data, error } = await supabase
      .from("sessions")
      .select("id,session_rpe,notes,bodyweight_kg")
      .in("id", ids);
    throwIf(error);
    if (data === null || (data.length === 0 && !hasLiveSessionForReads()))
      throw new QueryError("Session notes could not be authenticated", null);
    return Object.fromEntries(
      ((data ?? []) as SessionMetaRow[]).map((r) => [
        r.id,
        {
          ...r,
          bodyweight_kg:
            r.bodyweight_kg == null ? null : Number(r.bodyweight_kg),
        },
      ]),
    );
  });
}

// ---- per-set notes ---------------------------------------------------------

/** Notes for a list of set ids, set_id -> note. Online; callers cache. */
export async function getSetNotesByIds(
  ids: string[],
): Promise<Record<string, string>> {
  if (ids.length === 0) return {};
  const { data, error } = await supabase
    .from("set_notes")
    .select("set_id,note")
    .in("set_id", ids);
  throwIf(error);
  if (data === null || (data.length === 0 && !hasLiveSessionForReads()))
    throw new QueryError("Set notes could not be authenticated", null);
  return Object.fromEntries(
    ((data ?? []) as { set_id: string; note: string }[]).map((r) => [
      r.set_id,
      r.note,
    ]),
  );
}

/** History variant, cached by exercise and stable requested set-id scope. */
export async function getSetNotesForExercise(
  exerciseId: string,
  ids: string[],
): Promise<CacheRead<Record<string, string>>> {
  const ownerId = historyReadOwner();
  if (!ownerId) throw new Error("cannot read history notes without a known owner");
  return readOwnerHistory(historyReadCacheKey("setNotes", ownerId, exerciseId, ids), ownerId, () =>
    getSetNotesByIds(ids),
  );
}

// ---- session sets (server + cache; caller merges outbox pending) -----------

/** Each page stays below PostgREST's default response cap. */
export const SESSION_SET_PAGE_SIZE = 500;

/**
 * Authoritative count of a session's live (non-voided) sets, straight from
 * the server. THROWS when the server cannot be reached — a caller must treat
 * that as "unknown", never as zero: End offers "Discard empty session" as
 * its primary action off this number, and a wrong zero discards real work.
 */
export async function countServerSessionSets(
  sessionId: string,
): Promise<number> {
  const { data, error } = await supabase
    .from("v_session_set_counts")
    .select("session_id,total_sets")
    .eq("session_id", sessionId)
    .maybeSingle();
  throwIf(error);
  // An empty answer with no live session is RLS filtering an anon request,
  // not a confirmed zero (CORE-2). Unknown, so throw like an unreachable
  // server: End then does not lead with Discard.
  if (data === null && !sessionLive()) {
    throw new Error("empty session count without a live session");
  }
  const row = data as { session_id: string; total_sets: number | string } | null;
  const count = row === null ? 0 : Number(row.total_sets);
  if (!Number.isSafeInteger(count) || count < 0) {
    throw new Error("invalid session set count");
  }
  return count;
}

/**
 * How many sets a finishing session has, and whether we actually know.
 *
 * A local count above zero is proof of work on its own. A local ZERO is not
 * proof of an empty session: the device cache is empty in exactly the case
 * that matters (an adopted orphan whose best-effort server fetch failed), so
 * only a server that answers can confirm emptiness.
 */
export interface SessionSetCount {
  count: number;
  /** false = the emptiness could not be confirmed; do not offer Discard */
  authoritative: boolean;
}

export function resolveSessionSetCount(
  local: number,
  server: number | null,
): SessionSetCount {
  if (local > 0) return { count: local, authoritative: true };
  if (server === null) return { count: 0, authoritative: false };
  return { count: server, authoritative: true };
}

export interface SessionSetsRead extends CacheRead<SetInsert[]> {
  /** The rows form a complete snapshot from the server or a verified receipt. */
  complete: boolean;
  /** True only for a complete authenticated server response containing zero rows. */
  emptyConfirmed: boolean;
  /** CAS token for the coherent session cache pair. */
  cacheRevision: number;
}

function sessionCacheOwner(): string | null {
  return getCurrentUserId() ?? readPersistedUserId();
}

function unknownSessionSets(
  revision: number,
  stale: StaleReason,
): SessionSetsRead {
  return {
    data: [],
    complete: false,
    emptyConfirmed: false,
    fromCache: false,
    stale,
    cacheRevision: revision,
  };
}

/** A full owner-fenced paged read, with freshness and completeness preserved. */
export async function readServerSessionSets(
  sessionId: string,
  options: { isCurrent?: () => boolean } = {},
): Promise<SessionSetsRead> {
  const key = cacheKeys.sessionSets(sessionId);
  const epoch = cacheEpochFor(key);
  const ownerId = sessionCacheOwner();
  const stillCurrent = () =>
    cacheEpochFor(key) === epoch &&
    sessionCacheOwner() === ownerId &&
    options.isCurrent?.() !== false;
  const cached = await cacheGetSessionSets<SetInsert>(sessionId, ownerId);
  if (!stillCurrent()) return unknownSessionSets(cached.revision, "error");
  try {
    const rows: SetInsert[] = [];
    const seenSetIds = new Set<string>();
    for (let from = 0; ; from += SESSION_SET_PAGE_SIZE) {
      const { data, error } = await supabase
        .from("v_live_sets")
        .select(SET_COLUMNS)
        .eq("session_id", sessionId)
        .order("performed_at", { ascending: true })
        .order("id", { ascending: true })
        .range(from, from + SESSION_SET_PAGE_SIZE - 1);
      throwIf(error);
      const page = (data ?? []) as SetInsert[];
      // Offset pagination is not a frozen snapshot. A concurrent insert can
      // shift a row across the page boundary, so one append-only set UUID may
      // appear twice in the merged read. Preserve first-seen order and count
      // each durable row once in both the returned data and its receipt.
      for (const row of page) {
        if (seenSetIds.has(row.id)) continue;
        seenSetIds.add(row.id);
        rows.push(row);
      }
      if (page.length < SESSION_SET_PAGE_SIZE) break;
    }
    // Empty with no live session is the anon-key RLS shape (CORE-2): a failed
    // read, not "zero sets". Take the catch path; never overwrite the cache.
    if (rows.length === 0 && !sessionLive()) {
      throw new QueryError("empty session sets without a live session", null);
    }
    if (!stillCurrent()) return unknownSessionSets(cached.revision, "error");
    let writtenRevision: number | null = null;
    let cacheWriteFailed = false;
    try {
      writtenRevision = await cacheSetSessionSets(sessionId, rows, {
        ownerId,
        mode: "server",
        expectedRevision: cached.revision,
        shouldWrite: stillCurrent,
      });
    } catch (e) {
      // A complete server read remains authoritative for this render even if
      // IndexedDB is unavailable. Do not downgrade fresh rows to stale cache.
      reportError(e, "cache fresh session sets");
      cacheWriteFailed = true;
    }
    if (!stillCurrent()) return unknownSessionSets(cached.revision, "error");
    if (cacheWriteFailed) {
      return {
        data: rows,
        complete: true,
        emptyConfirmed: rows.length === 0,
        fromCache: false,
        stale: null,
        cacheRevision: cached.revision,
      };
    }
    if (writtenRevision === null) {
      // Another same-session writer won the CAS. Prefer its newer coherent
      // cache if it has a receipt; otherwise the complete network result is
      // still safe to render but will not be treated as a cache baseline.
      const latest = await cacheGetSessionSets<SetInsert>(sessionId, ownerId);
      if (!stillCurrent()) return unknownSessionSets(latest.revision, "error");
      if (latest.complete && latest.rows !== undefined && stillCurrent()) {
        return {
          data: latest.rows,
          complete: true,
          emptyConfirmed: false,
          fromCache: true,
          stale: null,
          cacheRevision: latest.revision,
        };
      }
      return {
        data: rows,
        complete: true,
        emptyConfirmed: rows.length === 0,
        fromCache: false,
        stale: null,
        cacheRevision: latest.revision,
      };
    }
    return {
      data: rows,
      complete: true,
      emptyConfirmed: rows.length === 0,
      fromCache: false,
      stale: null,
      cacheRevision: writtenRevision,
    };
  } catch (e) {
    if (!stillCurrent()) return unknownSessionSets(cached.revision, staleReason(e));
    const latest = await cacheGetSessionSets<SetInsert>(sessionId, ownerId);
    if (!stillCurrent()) return unknownSessionSets(latest.revision, staleReason(e));
    const stale = staleReason(e);
    if (stale === "error") {
      reportError(e, "couldn’t refresh session sets");
    }
    return {
      data: latest.rows ?? [],
      complete: latest.complete,
      emptyConfirmed: false,
      fromCache: latest.rows !== undefined,
      stale,
      cacheRevision: latest.revision,
    };
  }
}

/** Compatibility adapter. New write-enabling callers must use the metadata API. */
export async function getServerSessionSets(
  sessionId: string,
): Promise<SetInsert[]>;
export async function getServerSessionSets(
  sessionId: string,
  opts: { orNull: true },
): Promise<SetInsert[] | null>;
export async function getServerSessionSets(
  sessionId: string,
  opts?: { orNull?: boolean },
): Promise<SetInsert[] | null> {
  const result = await readServerSessionSets(sessionId);
  if (!result.complete && !result.fromCache && opts?.orNull) return null;
  if (result.data.length === 0 && !result.emptyConfirmed && opts?.orNull) {
    return null;
  }
  if (
    result.stale !== null &&
    result.data.length === 0 &&
    !result.emptyConfirmed &&
    !opts?.orNull
  ) {
    reportError(new Error("session sets unavailable"), "load session sets");
  }
  return result.data;
}

/** server/cached sets + locally queued sets, deduped by id, in time order. */
export function mergeSets(
  server: SetInsert[],
  pending: SetInsert[],
): SetInsert[] {
  const byId = new Map<string, SetInsert>();
  for (const s of server) byId.set(s.id, s);
  for (const s of pending) if (!byId.has(s.id)) byId.set(s.id, s);
  return [...byId.values()].sort((a, b) =>
    a.performed_at.localeCompare(b.performed_at),
  );
}

// ---- history ---------------------------------------------------------------

export async function getE1rmSeries(
  exerciseId: string,
): Promise<CacheRead<SessionBestE1rmRow[]>> {
  return fetchWithCache(cacheKeys.e1rm(exerciseId), async () => {
    const { data, error } = await supabase
      .from("v_session_best_e1rm")
      .select("exercise_id,session_id,performed_at,best_e1rm_kg")
      .eq("exercise_id", exerciseId)
      .order("performed_at");
    throwIf(error);
    return (data ?? []) as SessionBestE1rmRow[];
  });
}

export async function getWeeklyVolume(
  exerciseId: string,
): Promise<CacheRead<WeeklyVolumeRow[]>> {
  return fetchWithCache(cacheKeys.volume(exerciseId), async () => {
    const { data, error } = await supabase
      .from("v_weekly_volume")
      .select("exercise_id,week_start,working_sets,tonnage_kg")
      .eq("exercise_id", exerciseId)
      .order("week_start");
    throwIf(error);
    return (data ?? []) as WeeklyVolumeRow[];
  });
}

export async function getGoalProgress(
  exerciseId: string,
): Promise<CacheRead<GoalProgressRow | null>> {
  return fetchWithCache(cacheKeys.goal(exerciseId), async () => {
    const { data, error } = await supabase
      .from("v_goal_progress")
      .select("*")
      .eq("exercise_id", exerciseId)
      .limit(1);
    throwIf(error);
    const rows = (data ?? []) as GoalProgressRow[];
    return rows[0] ?? null;
  });
}

// ---- Record list: per-exercise recency, goals (pin) -------------------------

/**
 * Pages newest-first through a view on `performed_at`.
 *
 * The cursor is INCLUSIVE (`lte`) and rows already seen are dropped by `key`,
 * so rows that share the boundary millisecond are never skipped (corrections
 * reuse the original `performed_at`, so equal timestamps are not exotic). The
 * one case an inclusive cursor cannot cross is a whole page of rows with one
 * timestamp; that stops the scan and reports it as truncated instead of
 * looping. `truncated` is also true when ACTUALS_MAX_PAGES ran out with more
 * rows behind it, so the screen can say the oldest exercises may be missing.
 */
export async function scanNewestFirst<T extends { performed_at: string }>(
  fetchPage: (cursor: string | null, strict: boolean) => Promise<T[]>,
  key: (row: T) => string,
  pageSize: number = ACTUALS_PAGE,
  maxPages: number = ACTUALS_MAX_PAGES,
): Promise<{ rows: T[]; truncated: boolean }> {
  const out: T[] = [];
  const seen = new Set<string>();
  let cursor: string | null = null;
  let strict = false;
  let lossy = false;
  for (let page = 0; page < maxPages; page++) {
    const rows = await fetchPage(cursor, strict);
    strict = false;
    for (const r of rows) {
      const k = key(r);
      if (seen.has(k)) continue;
      seen.add(k);
      out.push(r);
    }
    if (rows.length < pageSize) return { rows: out, truncated: lossy };
    const next = rows[rows.length - 1].performed_at;
    if (next === cursor) {
      // a whole page at one instant: step past it, and admit rows tied
      // beyond the page may have been skipped
      strict = true;
      lossy = true;
    }
    cursor = next;
  }
  return { rows: out, truncated: true };
}

/** Per-exercise recency, session counts and newest e1RM, from v_live_sets and
 *  v_session_best_e1rm. Ordering is lib/record.ts; unsent sets and pending
 *  voids are layered on by the caller (`applyPendingToIndex`). `truncated`:
 *  the scan hit its page cap, so the oldest exercises may be missing. */
export async function getRecordIndex(): Promise<CacheRead<RecordIndex>> {
  const read = await fetchWithCache<RecordIndex | RecordIndexEntry[]>(
    cacheKeys.recordIndex,
    async () => {
      const [sets, e1rms] = await Promise.all([
        scanNewestFirst<RecordSetRow>(
          async (cursor, strict) => {
            let q = supabase
              .from("v_live_sets")
              .select("id,exercise_id,session_id,performed_at")
              .order("performed_at", { ascending: false })
              .limit(ACTUALS_PAGE);
            if (cursor !== null)
              q = strict
                ? q.lt("performed_at", cursor)
                : q.lte("performed_at", cursor);
            const { data, error } = await q;
            throwIf(error);
            return (data ?? []) as RecordSetRow[];
          },
          (r) => r.id ?? `${r.session_id}|${r.exercise_id}|${r.performed_at}`,
        ),
        scanNewestFirst<RecordE1rmRow>(
          async (cursor, strict) => {
            let q = supabase
              .from("v_session_best_e1rm")
              .select("exercise_id,session_id,performed_at,best_e1rm_kg")
              .order("performed_at", { ascending: false })
              .limit(ACTUALS_PAGE);
            if (cursor !== null)
              q = strict
                ? q.lt("performed_at", cursor)
                : q.lte("performed_at", cursor);
            const { data, error } = await q;
            throwIf(error);
            return (data ?? []) as RecordE1rmRow[];
          },
          (r) => `${r.session_id}|${r.exercise_id}`,
        ),
      ]);
      return {
        entries: buildRecordIndex(sets.rows, e1rms.rows),
        truncated: sets.truncated || e1rms.truncated,
      };
    },
  );
  // a value cached by an earlier build was a bare array
  const data: RecordIndex = Array.isArray(read.data)
    ? { entries: read.data, truncated: false }
    : read.data;
  return { ...read, data };
}

/** Every goal with its progress. An exercise is PINNED iff it is in here. */
export async function getGoals(): Promise<CacheRead<GoalProgressRow[]>> {
  return fetchWithCache(cacheKeys.goals, async () => {
    const { data, error } = await supabase.from("v_goal_progress").select("*");
    throwIf(error);
    return (data ?? []) as GoalProgressRow[];
  });
}

/**
 * Pin an exercise, or change its target: one `goals` row per (user, exercise),
 * upserted on that key. A direct write rather than the outbox, like
 * deleteObservation: the outbox is for the append-only training record and its
 * upsert conflicts on `id`, and a goal is a single editable row. Online only;
 * the caller reports a failure and the screen keeps what it had. user_id is
 * the column default (auth.uid()).
 */
export async function setGoal(
  exerciseId: string,
  targetE1rmKg: number,
): Promise<void> {
  const { error } = await supabase
    .from("goals")
    .upsert(
      { exercise_id: exerciseId, target_e1rm_kg: targetE1rmKg },
      { onConflict: "user_id,exercise_id" },
    );
  throwIf(error);
  await cacheDelete(cacheKeys.goals);
  await cacheDelete(cacheKeys.goal(exerciseId));
}

/**
 * Put back a goal row exactly as it was (Undo of an unpin): id, target AND
 * target_date, so a coach-written goal comes back whole. Same upsert key as
 * setGoal.
 */
export async function restoreGoal(prev: {
  goal_id: string;
  exercise_id: string;
  target_e1rm_kg: number;
  target_date: string | null;
}): Promise<void> {
  const { error } = await supabase.from("goals").upsert(
    {
      ...(prev.goal_id && prev.goal_id !== "pending" ? { id: prev.goal_id } : {}),
      exercise_id: prev.exercise_id,
      target_e1rm_kg: prev.target_e1rm_kg,
      target_date: prev.target_date,
    },
    { onConflict: "user_id,exercise_id" },
  );
  throwIf(error);
  await cacheDelete(cacheKeys.goals);
  await cacheDelete(cacheKeys.goal(prev.exercise_id));
}

/** Unpin: delete the goal row (RLS goals_delete: owner only). The sets are
 *  untouched; only the target goes. */
export async function removeGoal(exerciseId: string): Promise<void> {
  const { error } = await supabase
    .from("goals")
    .delete()
    .eq("exercise_id", exerciseId);
  throwIf(error);
  await cacheDelete(cacheKeys.goals);
  await cacheDelete(cacheKeys.goal(exerciseId));
}

// ---- adherence (prescribed vs achieved) ------------------------------------

/** v_adherence rows plus the SET COUNT each prescription asked for, which the
 *  view does not carry (it is one row per LOGGED set, not per planned set). */
export interface AdherenceBundle {
  rows: AdherenceRow[];
  /** prescription_id -> prescriptions.sets; absent if the row is gone */
  plannedSets: Record<string, number>;
}

/**
 * What was prescribed for the sets already on screen. Scoped to the session
 * ids History is showing rather than the whole training record, so the read
 * stays proportional to what is rendered.
 */
export async function getAdherence(
  exerciseId: string,
  sessionIds: string[],
): Promise<CacheRead<AdherenceBundle>> {
  return fetchWithCache(cacheKeys.adherence(exerciseId), async () => {
    if (sessionIds.length === 0) return { rows: [], plannedSets: {} };
    const { data, error } = await supabase
      .from("v_adherence")
      .select(
        "set_id,session_id,exercise_id,prescription_id,set_index,performed_at,actual_load_kg,actual_reps,reps_min,reps_max,prescribed_load_kg,load_delta_kg,rep_outcome,actual_load_entry,prescribed_load_entry,actual_entered_load,actual_entered_unit,prescribed_entered_load,prescribed_entered_unit",
      )
      .eq("exercise_id", exerciseId)
      .in("session_id", sessionIds);
    throwIf(error);
    const rows = ((data ?? []) as AdherenceRow[]).map((r) => ({
      ...r,
      actual_load_kg: Number(r.actual_load_kg),
      prescribed_load_kg:
        r.prescribed_load_kg == null ? null : Number(r.prescribed_load_kg),
      load_delta_kg: r.load_delta_kg == null ? null : Number(r.load_delta_kg),
    }));
    const rxIds = [...new Set(rows.map((r) => r.prescription_id))];
    const plannedSets: Record<string, number> = {};
    if (rxIds.length > 0) {
      const { data: rx, error: rErr } = await supabase
        .from("prescriptions")
        .select("id,sets")
        .in("id", rxIds);
      throwIf(rErr);
      for (const p of (rx ?? []) as { id: string; sets: number }[]) {
        plannedSets[p.id] = Number(p.sets);
      }
    }
    return { rows, plannedSets };
  });
}

/** One prescription as it played out in one session. */
export interface RxOutcome {
  prescriptionId: string;
  repsMin: number;
  repsMax: number;
  prescribedLoadKg: number | null;
  prescribedEntry: LoadEntry | null;
  /** exactly what the plan's author typed, when recorded */
  prescribedEnteredLoad: number | null;
  prescribedEnteredUnit: "kg" | "lb" | null;
  /** what the plan asked for; null when the prescription has since gone */
  plannedSets: number | null;
  loggedSets: number;
  /** the set_index the first set against this prescription carried */
  firstIndex: number;
  /**
   * One side of the comparison says "per side" and the other says nothing at
   * all. `load_kg` is the total by convention, but a NULL entry mode is an
   * ABSENT assertion, not a total — so those two numbers may be on different
   * scales and the app must not imply otherwise.
   */
  entryAmbiguous: boolean;
}

/**
 * Fold v_adherence into "per session, what each prescription asked for and
 * how many sets answered it". Pure, so the honesty rules above are testable
 * without a database.
 */
export function summariseAdherence(
  bundle: AdherenceBundle,
): Map<string, RxOutcome[]> {
  const bySession = new Map<string, Map<string, RxOutcome>>();
  for (const r of bundle.rows) {
    const perRx = bySession.get(r.session_id) ?? new Map<string, RxOutcome>();
    bySession.set(r.session_id, perRx);
    const cur = perRx.get(r.prescription_id);
    // an entry mode of null is UNKNOWN; only a per_side claim facing an
    // unasserted counterpart makes the two loads incomparable
    const ambiguous =
      (r.prescribed_load_entry === "per_side" &&
        r.actual_load_entry === null) ||
      (r.prescribed_load_entry === null && r.actual_load_entry === "per_side");
    if (cur === undefined) {
      perRx.set(r.prescription_id, {
        prescriptionId: r.prescription_id,
        repsMin: r.reps_min,
        repsMax: r.reps_max,
        prescribedLoadKg: r.prescribed_load_kg,
        prescribedEntry: r.prescribed_load_entry,
        prescribedEnteredLoad: r.prescribed_entered_load ?? null,
        prescribedEnteredUnit: r.prescribed_entered_unit ?? null,
        plannedSets: bundle.plannedSets[r.prescription_id] ?? null,
        loggedSets: 1,
        firstIndex: r.set_index,
        entryAmbiguous: ambiguous,
      });
    } else {
      cur.loggedSets += 1;
      cur.firstIndex = Math.min(cur.firstIndex, r.set_index);
      cur.entryAmbiguous = cur.entryAmbiguous || ambiguous;
    }
  }
  const out = new Map<string, RxOutcome[]>();
  for (const [sessionId, perRx] of bySession) {
    out.set(
      sessionId,
      [...perRx.values()].sort((a, b) => a.firstIndex - b.firstIndex),
    );
  }
  return out;
}

export async function getRecentSets(
  exerciseId: string,
): Promise<CacheRead<SetInsert[]>> {
  return fetchWithCache(cacheKeys.recentSets(exerciseId), async () => {
    const { data, error } = await supabase
      .from("v_live_sets")
      .select(SET_COLUMNS)
      .eq("exercise_id", exerciseId)
      .order("performed_at", { ascending: false })
      .limit(60);
    throwIf(error);
    return (data ?? []) as SetInsert[];
  });
}

// ---- bodyweight ------------------------------------------------------------
// `sessions.bodyweight_kg` has existed since the first schema and was written
// zero times in a month of real use, because the End screen is only reached by
// tapping Finish. `bodyweight_log` gives the number a home that does not
// depend on training, and `v_bodyweight` is where the two meet. Nothing here
// reads either source alone: a caller that reads only the log is blind to
// every figure taken before a workout, and one that reads only sessions is
// blind to every rest day, and both answer "what did you weigh" wrongly
// without ever looking wrong.

export interface BodyweightPoint {
  measured_at: string;
  weight_kg: number;
  /** which table it came from; the UI says "before training" off this */
  source: "log" | "session";
  /** Row identity in the source table. Old cache entries may not carry it. */
  source_id?: string;
}

/** Enough to answer "today" and "last time", with room for a trend later. */
const BODYWEIGHT_WINDOW = 60;

export async function getBodyweight(): Promise<{
  data: BodyweightPoint[];
  fromCache: boolean;
}> {
  const ownerId = historyReadOwner();
  if (!ownerId) throw new Error("Cannot read bodyweight without a known owner");
  return readOwnerHistory(cacheKeys.bodyweight, ownerId, async () => {
    const { data, error } = await supabase
      .from("v_bodyweight")
      .select("measured_at,weight_kg,source,source_id,user_id")
      .eq("user_id", ownerId)
      .order("measured_at", { ascending: false })
      .limit(BODYWEIGHT_WINDOW);
    throwIf(error);
    // numeric(5,2) arrives as a string from PostgREST often enough that the
    // arithmetic downstream would silently concatenate instead of adding
    return ((data ?? []) as BodyweightPoint[]).map((r) => ({
      ...r,
      weight_kg: Number(r.weight_kg),
    }));
  });
}

/**
 * Put a figure into the cached series without a refetch.
 *
 * Write-through, not invalidate, and for the reason the finish path already
 * patches the DONE state: dropping the cache is a no-op offline, because the
 * refetch that would rebuild it is exactly what cannot run. A lifter who
 * weighs in on a phone with no signal must see the row say so, today, not on
 * whatever morning the network comes back.
 */
export async function cacheBodyweightPoint(
  point: BodyweightPoint,
  epoch = cacheEpochFor(cacheKeys.bodyweight),
): Promise<void> {
  const ownerId = historyReadOwner();
  if (!ownerId) return;
  const fence = captureSessionCleanupFence(ownerId);
  const stillCurrent = () =>
    fence.isCurrent() && cacheEpochFor(cacheKeys.bodyweight) === epoch;
  try {
    if (!stillCurrent()) return;
    const cached = await cacheGet<BodyweightPoint[]>(cacheKeys.bodyweight);
    if (cached === undefined || !stillCurrent()) return;
    await cacheSet(
      cacheKeys.bodyweight,
      [
        ...cached.filter((row) =>
          !point.source_id || row.source_id !== point.source_id ||
          row.source !== point.source
        ),
        point,
      ]
        .sort((a, b) => b.measured_at.localeCompare(a.measured_at))
        .slice(0, BODYWEIGHT_WINDOW),
      stillCurrent,
    );
  } finally {
    fence.release();
  }
}

/**
 * Record a weigh-in. Queued like a set — client-generated UUID, so the replay
 * after a partial flush is the same measurement rather than a second one.
 * Returns the point it wrote so the caller can render it before the flush.
 */
export async function recordBodyweight(
  weightKg: number,
  measuredAt: string = new Date().toISOString(),
): Promise<BodyweightPoint & { operationId: string }> {
  const operationId = uuid();
  const epoch = cacheEpochFor(cacheKeys.bodyweight);
  const ownerId = historyReadOwner();
  const fence = captureSessionCleanupFence(ownerId);
  const point: BodyweightPoint & { operationId: string } = {
    operationId,
    source_id: operationId,
    measured_at: measuredAt,
    weight_kg: weightKg,
    source: "log",
  };
  try {
    await outbox.enqueue({
      kind: "insert",
      table: "bodyweight_log",
      payload: { id: operationId, measured_at: measuredAt, weight_kg: weightKg },
    });
    try {
      if (fence.isCurrent()) await cacheBodyweightPoint(point, epoch);
    } catch (e) {
      // The durable queue row is the measurement. Cache maintenance cannot
      // turn it into a failed save that invites a new UUID on retry.
      reportError(e, "cache bodyweight");
    }
    return point;
  } finally {
    fence.release();
  }
}

function requireOnlineBodyweightOwner(): {
  ownerId: string;
  fence: ReturnType<typeof captureSessionCleanupFence>;
} {
  const ownerId = getCurrentUserId();
  if (!ownerId) throw new Error("A known account is required to change a weigh-in");
  if (typeof navigator !== "undefined" && navigator.onLine === false) {
    throw new Error("Changing a weigh-in requires a connection");
  }
  const fence = captureSessionCleanupFence(ownerId);
  if (!fence.isCurrent()) {
    fence.release();
    throw new Error("The account changed before this weigh-in could be changed");
  }
  return { ownerId, fence };
}

function assertBodyweightFence(
  fence: ReturnType<typeof captureSessionCleanupFence>,
): void {
  if (!fence.isCurrent()) {
    throw new Error("The account changed while this weigh-in was being saved");
  }
}

/** Correct one standalone log row online. Session measurements have no write path here. */
export async function correctBodyweight(
  sourceId: string,
  weightKg: number,
): Promise<{ data: BodyweightPoint[]; fromCache: boolean }> {
  if (!Number.isFinite(weightKg) || weightKg < 1 || weightKg > MAX_BODYWEIGHT_KG) {
    throw new Error(`Bodyweight must be between 1 and ${MAX_BODYWEIGHT_KG} kg`);
  }
  weightKg = toStoredKg(weightKg);
  const { ownerId, fence } = requireOnlineBodyweightOwner();
  try {
    const { data: changed, error } = await supabase
      .from("bodyweight_log")
      .update({ weight_kg: weightKg })
      .eq("user_id", ownerId)
      .eq("id", sourceId)
      .select("id,measured_at,weight_kg")
      .maybeSingle();
    throwIf(error);
    assertBodyweightFence(fence);
    if (!changed) {
      throw new Error("This weigh-in did not update. It may need to sync first");
    }
    const refreshed = await getBodyweight();
    assertBodyweightFence(fence);
    const point = refreshed.data.find((row) =>
      row.source === "log" && row.source_id === sourceId
    );
    if (
      refreshed.fromCache || !point || point.weight_kg !== weightKg ||
      point.measured_at !== changed.measured_at
    ) {
      throw new Error("The server did not confirm this weigh-in correction");
    }
    return refreshed;
  } finally {
    fence.release();
  }
}

/** Remove one standalone log row online, then confirm its absence from the union view. */
export async function removeBodyweight(
  sourceId: string,
): Promise<{ data: BodyweightPoint[]; fromCache: boolean }> {
  const { ownerId, fence } = requireOnlineBodyweightOwner();
  try {
    const { data: removed, error } = await supabase
      .from("bodyweight_log")
      .delete()
      .eq("user_id", ownerId)
      .eq("id", sourceId)
      .select("id")
      .maybeSingle();
    throwIf(error);
    assertBodyweightFence(fence);
    if (!removed) {
      throw new Error("This weigh-in could not be removed. It may need to sync first");
    }
    const refreshed = await getBodyweight();
    assertBodyweightFence(fence);
    if (
      refreshed.fromCache || refreshed.data.some((row) =>
        row.source === "log" && row.source_id === sourceId
      )
    ) {
      throw new Error("The server did not confirm this weigh-in removal");
    }
    return refreshed;
  } finally {
    fence.release();
  }
}

// ---- coach observations (History's "What the coach is watching") -------
// A read-mostly view onto the coach's own conclusions. Not through
// `cacheKeys` in db.ts: this key belongs to no invalidation family
// (nothing a set or a session does can make it stale), so a literal key
// string here is one file this task touches instead of two.

const OBSERVATIONS_CACHE_KEY = "coachObservations";

export interface CoachObservationRow {
  id: string;
  topic: string;
  observation: string;
  check_back_on: string | null;
}

/** Every OPEN observation, soonest check-back first, nulls last — the same
 *  ordering the coach's own context-block read uses. */
export async function getObservations(): Promise<
  CacheRead<CoachObservationRow[]>
> {
  return fetchWithCache(OBSERVATIONS_CACHE_KEY, async () => {
    const { data, error } = await supabase
      .from("coach_observations")
      .select("id, topic, observation, check_back_on")
      .eq("status", "open")
      .order("check_back_on", { ascending: true, nullsFirst: false });
    throwIf(error);
    return (data ?? []) as CoachObservationRow[];
  });
}

/** The cached list with one row removed, or undefined when there was
 *  nothing cached to patch — the same write-through-not-invalidate shape
 *  `cacheBodyweightPoint` uses: dropping the cache instead is a no-op
 *  offline, so a delete made without a signal would leave the row on
 *  screen until the next successful fetch. */
export function applyObservationDelete(
  cached: CoachObservationRow[] | undefined,
  id: string,
): CoachObservationRow[] | undefined {
  if (cached === undefined) return undefined;
  return cached.filter((o) => o.id !== id);
}

/**
 * Delete one observation. `coach_observations` has an owner DELETE policy
 * and no soft-delete column — it is the coach's own opinion, deletable
 * like `coach_memory` — so this is a real delete, not a queued outbox op:
 * deleting twice is still deleted, and the row has no dependents for an
 * offline write to race against.
 */
export async function deleteObservation(id: string): Promise<void> {
  const { error } = await supabase
    .from("coach_observations")
    .delete()
    .eq("id", id);
  throwIf(error);
  const cached = await cacheGet<CoachObservationRow[]>(
    OBSERVATIONS_CACHE_KEY,
  );
  const patched = applyObservationDelete(cached, id);
  if (patched !== undefined) {
    await cacheSet(OBSERVATIONS_CACHE_KEY, patched);
  }
}

// ---- rating a session after the fact ---------------------------------------

export interface UnratedSessionRow {
  id: string;
  ended_at: string;
  planned_workout_id: string | null;
}

/** How long after a session the question is still worth asking. Past a day
 *  the answer is a guess, and a guess in `session_rpe` is worse than a null:
 *  every load-management read downstream treats it as measured. */
export const RATE_WINDOW_MS = 24 * 60 * 60 * 1000;

/**
 * The most recent FINISHED, undiscarded, unrated session inside the window.
 *
 * `ended_at IS NOT NULL` is the same load-bearing filter the DONE state uses:
 * an OPEN session is not finished, its sRPE is a question about a workout
 * still happening, and asking it on Today while the RESUME banner is up would
 * offer to rate something the lifter is in the middle of.
 */
export async function getUnratedSession(
  now: number = Date.now(),
): Promise<UnratedSessionRow | null> {
  const since = new Date(now - RATE_WINDOW_MS).toISOString();
  const { data, error } = await supabase
    .from("sessions")
    .select("id,ended_at,planned_workout_id")
    .is("session_rpe", null)
    .is("discarded_at", null)
    .not("ended_at", "is", null)
    .gte("ended_at", since)
    .order("ended_at", { ascending: false })
    .limit(1);
  throwIf(error);
  return ((data ?? []) as UnratedSessionRow[])[0] ?? null;
}

/** Rate a finished session. One column, through the existing sessions update
 *  op, so it queues and replays like any other write. */
export async function rateSession(
  sessionId: string,
  rpe: number,
): Promise<void> {
  await outbox.enqueue({
    kind: "update",
    table: "sessions",
    id: sessionId,
    patch: { session_rpe: rpe },
  });
}
