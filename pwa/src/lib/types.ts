// Row shapes for the tables and views the PWA touches.
// All loads are kg everywhere; conversion happens at the display edge only.

export type SetType = "warmup" | "working" | "backoff";

/**
 * How a movement is logged: weight and reps, a completion tick, or a duration.
 *
 * All three write a REAL row in `sets`. A tick and a timed hold both carry
 * reps 0, which is what keeps them out of volume and e1RM through the filters
 * those views already have, with no view anywhere branching on this field: the
 * analysis must not depend on what the plan asked for.
 */
export type TrackingMode = "reps" | "done" | "time";

/** prescriptions.role (20261207040000). null = unspecified, which is never
 *  read as optional: a trim proposal (lib/trimSession.ts) keeps it. */
export type PrescriptionRole = "primary" | "accessory" | "prehab" | "optional";

/**
 * How a load was ENTERED. `load_kg` is always the TOTAL system load — the
 * whole weight moved in one rep — so every view, chart and MCP read stays
 * correct without asking "per hand or total?".
 *
 * - `"total"`    the value is the whole system: barbell, machine stack, or one
 *                implement on its own (a single-arm row IS total — one 30 kg
 *                dumbbell is the whole system for that rep).
 * - `"per_side"` the value was one side and both sides move together (a pair
 *                of dumbbells). `load_kg` = 2 x what the user typed; display
 *                and prefill divide by 2.
 * - `null`       not asserted: logged before the convention existed, or by a
 *                client that does not set it. NEVER treat null as "total" —
 *                `sets` is append-only, so those rows can never be corrected
 *                and their ambiguity is permanent.
 */
export type LoadEntry = "total" | "per_side";
export type LoadUnit = "kg" | "lb";

/** The exercise library as the PWA reads it. `primary_muscles` exists on the
 *  table (and the MCP server selects it) but nothing in the app renders it,
 *  and it is a quarter of a ~110 kB response fetched on five paths — so it
 *  is deliberately absent from both the projection and this type. */
export interface ExerciseRow {
  id: string;
  name: string;
  equipment: string | null;
}

export interface ProgramRow {
  id: string;
  name: string;
  source_note: string | null;
  created_at: string;
  confirmed_at: string | null;
}

export interface PlannedWorkoutRow {
  id: string;
  program_id: string;
  day_index: number;
  label: string | null;
  /** coach notes, written by the MCP program parse */
  notes: string | null;
  /** calendar date (YYYY-MM-DD) — gates the Start button to today */
  scheduled_date: string | null;
  /** the user's own pre-workout planning note, edited in the app */
  plan_note: string | null;
  skipped_at: string | null;
  /** how many prescriptions the day holds. 0 = nothing programmed yet, which
   *  is a DRAFT rather than a workout that was missed. */
  exercise_count: number;
}

/** Owner-editable planning fields on planned_workouts. */
export interface PlannedWorkoutPatch {
  label?: string | null;
  scheduled_date?: string | null;
  plan_note?: string | null;
  skipped_at?: string | null;
  day_index?: number;
}

/** Raw prescriptions insert/update shape (PWA plan editor). */
export interface PrescriptionInsert {
  id: string;
  planned_workout_id: string;
  exercise_id: string;
  position: number;
  sets: number;
  reps_min: number;
  reps_max: number;
  load_kg: number | null;
  load_pct_tm: number | null;
  rest_seconds: number | null;
  notes: string | null;
  /** total-vs-per-side convention for load_kg; omit when not asserted */
  load_entry?: LoadEntry | null;
  entered_load?: number | null;
  entered_unit?: LoadUnit | null;
  /** warmup / working / backoff; omit to take the column default ('working') */
  set_type?: SetType;
  /** 1=A … 4=D; null = not part of a superset */
  superset_group?: number | null;
  /** heading this row sits under ("Activations"); null = the main body */
  section?: string | null;
  /** 'reps' = load and reps; 'done' = a completion tick */
  tracking?: TrackingMode;
  /** primary / accessory / prehab / optional; null = unspecified. Every
   *  builder emits it on every row (bulk-insert rule, AGENTS.md). */
  role?: PrescriptionRole | null;
  /** The coach's target RPE (sets.rpe's scale); null = no target (#143).
   *  The editor does not set it; a copied day carries it. */
  target_rpe?: number | null;
}

export interface PrescriptionPatch {
  sets?: number;
  reps_min?: number;
  reps_max?: number;
  load_kg?: number | null;
  load_pct_tm?: number | null;
  rest_seconds?: number | null;
  position?: number;
  superset_group?: number | null;
  load_entry?: LoadEntry | null;
  entered_load?: number | null;
  entered_unit?: LoadUnit | null;
  section?: string | null;
  tracking?: TrackingMode;
}

export interface ResolvedPrescriptionRow {
  id: string;
  planned_workout_id: string;
  exercise_id: string;
  exercise_name: string;
  position: number;
  sets: number;
  reps_min: number;
  reps_max: number;
  rest_seconds: number | null;
  notes: string | null;
  load_kg: number | null;
  load_pct_tm: number | null;
  tm_kg: number | null;
  resolved_load_kg: number | null;
  plate_load_kg: number | null;
  /** exercises sharing a group in the same workout are a superset (1=A, 2=B) */
  superset_group: number | null;
  /** how load_kg / resolved_load_kg is expressed to the lifter; both are
   *  totals either way. null = the parse or editor did not assert it.
   *  Optional because prescriptions cached offline before this field, and
   *  select lists that predate it, simply omit it. */
  load_entry?: LoadEntry | null;
  /** Durable typed number/unit. Both absent/null identify a legacy row. */
  entered_load?: number | null;
  entered_unit?: LoadUnit | null;
  /** warmup / working / backoff. Optional for the same reason as load_entry:
   *  rows cached before the column existed simply omit it, and an absent
   *  value must read as 'working', never as unknown. */
  set_type?: SetType;
  /** Heading this row sits under. Null or absent = the main body of the
   *  workout, which needs no heading. */
  section?: string | null;
  /** How it is logged. Absent reads as 'reps', which is what every row was
   *  before the column existed. */
  tracking?: TrackingMode;
  /** The entry's role in the day. Null or absent = unspecified (rows cached
   *  before the column existed simply omit it). */
  role?: PrescriptionRole | null;
}

// Insert shape; user_id is filled by the DB default (auth.uid()).
export interface SessionInsert {
  id: string;
  planned_workout_id: string | null;
  started_at: string;
}

export interface SessionEndPatch {
  ended_at: string;
  session_rpe: number | null;
  bodyweight_kg: number | null;
  notes: string | null;
}

/** Soft delete: the session (and its sets) leave every view but stay stored. */
export interface SessionDiscardPatch {
  discarded_at: string;
}

export type SessionPatch = SessionEndPatch | SessionDiscardPatch;
export type SessionPatchField =
  | "ended_at"
  | "session_rpe"
  | "bodyweight_kg"
  | "notes"
  | "discarded_at";

/** Append-only correction: hides one set from every view. */
export interface SetVoidInsert {
  set_id: string;
}

/**
 * One skipped exercise or skipped warmups, written when the workout is
 * finished (End.tsx), one row per still-skipped entry. `user_id` and
 * `created_at` are left to the DB default, like every other insert here.
 * `exercises.id` is `text` (a free-exercise-db slug, e.g. "back-squat"), not
 * a uuid — matches `SetInsert.exercise_id`.
 */
export interface SessionSkipInsert {
  id: string;
  session_id: string;
  prescription_id: string | null;
  exercise_id: string;
  scope: "exercise" | "warmups";
  reason: string | null;
}

/** User annotation on one logged set; editable (last write wins). */
export interface SetNoteUpsert {
  set_id: string;
  note: string;
  /** Client enqueue timestamp, held fixed across retries for last-write-wins. */
  updated_at?: string;
}

/**
 * One person's presentation preferences for one exercise (`exercise_prefs`,
 * 20261001000000). Every value null is a TOMBSTONE: the preference was
 * cleared at `updated_at`. Never affects `load_kg`.
 */
export interface ExercisePrefRow {
  exercise_id: string;
  bar_kg: number | null;
  rest_seconds: number | null;
  load_step_kg: number | null;
  load_unit: LoadUnit | null;
  load_entry: LoadEntry | null;
  load_style: "plates" | "stack" | null;
  /** client-stamped ISO time; the last-write-wins clock */
  updated_at: string;
}

/** The queued upsert. `user_id` is the owner the outbox item is stamped
 *  with too; RLS refuses it unless it is the caller. */
export interface ExercisePrefUpsert extends ExercisePrefRow {
  user_id: string;
}

export interface SetInsert {
  id: string;
  session_id: string;
  exercise_id: string;
  prescription_id: string | null;
  set_index: number;
  set_type: SetType;
  load_kg: number;
  reps: number;
  performed_at: string;
  /** rest taken BEFORE this set, seconds (null on the first set of an
   *  exercise or when the timer state was lost); DB caps at 3600 */
  rest_seconds_actual: number | null;
  /** how load_kg was entered. Optional: rows written before the convention
   *  (and reads whose column list predates it) simply carry no assertion.
   *  DB rejects "per_side" on a 0 kg bodyweight set. */
  load_entry?: LoadEntry | null;
  /** Durable typed number/unit. Both absent/null identify a legacy row. */
  entered_load?: number | null;
  entered_unit?: LoadUnit | null;
  /**
   * How hard the set felt: 5 to 10 in half points, the scale in lib/rpe.ts.
   *
   * Null is the NORMAL case, never an error — rating is one optional tap and
   * nothing derived may require it. Optional for the same reason as
   * `load_entry`: rows cached before the column, and reads whose column list
   * predates it, simply carry nothing. Because `sets` is append-only, an
   * unrated set can only be rated through a correction.
   */
  rpe?: number | null;
  /**
   * How long the effort lasted, for work measured in TIME rather than reps:
   * a plank, a carry, a dead hang. Null on every ordinary set.
   *
   * A timed set carries reps 0 so the existing filters ignore it, and
   * `load_kg` still means the total system load, so a weighted carry records
   * both what was carried and for how long. Seconds are NOT stored in `reps`:
   * the column is checked between 0 and 100, and a 45 second carry at 64 kg
   * would otherwise land inside the e1RM window and be priced as 45
   * repetitions.
   */
  duration_seconds?: number | null;
}

/**
 * A bodyweight measurement that does not belong to a session.
 *
 * `sessions.bodyweight_kg` has existed all along and was written zero times in
 * a month of real use, because the End screen is only reached by tapping
 * Finish. Reads go through `v_bodyweight`, which unions the two sources;
 * writes go here, queued through the outbox like a set, with a
 * client-generated id so a replay is idempotent rather than a second weigh-in.
 */
export interface BodyweightInsert {
  id: string;
  measured_at: string;
  weight_kg: number;
}

/**
 * A bug report from ReportBugSheet, queued like a set — client-generated
 * id, so a replay after a partial flush is the SAME report rather than a
 * second one. `kind` is always 'bug' here: `feedback` also carries
 * Claude's own 'feature' / 'data_gap' / 'question' rows, written directly
 * by the MCP server (submit_feedback), which never goes through this
 * queue.
 */
export interface FeedbackInsert {
  id: string;
  kind: "bug";
  title: string;
  detail: string;
  context: string;
  source: "user";
}

/**
 * One dated training-max value. The table is HISTORY-carrying:
 * `(user_id, exercise_id, effective_date)` is unique and the row with the
 * latest `effective_date <= today` is the one that resolves a % TM
 * prescription (`v_current_tm`). A future-dated row is scheduled, not
 * current — see `currentTrainingMax` in lib/data.ts.
 */
export interface TrainingMaxRow {
  id: string;
  exercise_id: string;
  value_kg: number;
  /** YYYY-MM-DD, the day this value took effect */
  effective_date: string;
}

/**
 * One logged working/backoff set beside the prescription it fulfilled
 * (`v_adherence`). Both loads are TOTAL system load, so the numbers are
 * directly comparable — EXCEPT where an entry mode is null, which means "not
 * asserted", never "total" (see LoadEntry).
 */
export interface AdherenceRow {
  set_id: string;
  session_id: string;
  exercise_id: string;
  prescription_id: string;
  set_index: number;
  performed_at: string;
  actual_load_kg: number;
  actual_reps: number;
  reps_min: number;
  reps_max: number;
  prescribed_load_kg: number | null;
  load_delta_kg: number | null;
  rep_outcome: "hit" | "missed" | "exceeded";
  actual_load_entry: LoadEntry | null;
  prescribed_load_entry: LoadEntry | null;
  actual_entered_load: number | null;
  actual_entered_unit: LoadUnit | null;
  prescribed_entered_load: number | null;
  prescribed_entered_unit: LoadUnit | null;
}

export interface SessionBestE1rmRow {
  exercise_id: string;
  session_id: string;
  performed_at: string;
  best_e1rm_kg: number;
}

export interface WeeklyVolumeRow {
  exercise_id: string;
  week_start: string;
  working_sets: number;
  tonnage_kg: number;
}

export interface GoalProgressRow {
  goal_id: string;
  exercise_id: string;
  exercise_name: string;
  target_e1rm_kg: number;
  target_date: string | null;
  recent_best_e1rm_kg: number | null;
  alltime_best_e1rm_kg: number | null;
  pct_of_target: number | null;
}

// Metadata about the in-flight (started, not ended) session, cached locally.
export interface ActiveSession {
  id: string;
  planned_workout_id: string | null;
  started_at: string;
  workout_label: string | null;
  /** snapshot of the day's notes so they're readable mid-workout, offline
   *  (optional: sessions cached before this field simply omit them) */
  plan_note?: string | null;
  coach_note?: string | null;
}

// ---- subjective capture (E1) ------------------------------------------------
//
// Every field on the daily panel is OPTIONAL. A panel somebody must complete is
// a panel somebody stops opening, and the views carry per-item counts so a
// half-filled row cannot be mistaken for a full one.

// LEGACY. The table was dropped in 20260916000000; this type remains only so a
// daily_readiness op queued on a phone before that release still type-checks
// in the outbox, where it replays, is refused, and shows as a dead item.
export interface DailyReadinessUpsert {
  /** Stable per (user, local_date): a correction MERGES onto the same row. */
  id: string;
  user_id: string;
  local_date: string;
  sleep_hours?: number | null;
  sleep_quality?: number | null;
  fatigue?: number | null;
  soreness?: number | null;
  stress?: number | null;
  mood?: number | null;
  bodyweight_kg?: number | null;
  resting_hr?: number | null;
  illness?: boolean | null;
  alcohol_units?: number | null;
  travel?: boolean | null;
  note?: string | null;
  custom?: Record<string, unknown>;
  recorded_at?: string;
}

export type CheckinTag =
  "great" | "slept_badly" | "unusually_sore" | "stressed" | "sick" | "pain";

export type TrainingImpact = "none" | "modified" | "stopped";

export type EpisodeSide = "left" | "right" | "bilateral" | "n/a";

export interface CheckinInsert {
  id: string;
  user_id: string;
  kind: "pre_session" | "post_session" | "spontaneous" | "prompted";
  recorded_at: string;
  note: string | null;
  energy: number | null;
  feeling: number | null;
  tags: CheckinTag[];
  episode_id: string | null;
  training_impact: TrainingImpact | null;
  session_id: string | null;
  activity_id: string | null;
}

/** A check-in as a screen reads it, from the server or the outbox. */
export interface CheckinRow {
  id: string;
  recorded_at: string;
  note: string | null;
  energy: number | null;
  tags: CheckinTag[];
  training_impact: TrainingImpact | null;
  episode_id: string | null;
}

export interface SymptomEpisodeInsert {
  id: string;
  user_id: string;
  body_region: string;
  side: EpisodeSide;
  opened_on: string;
}

/** One row of v_injury_state. `quiet` is derived and never written. */
export interface InjuryState {
  episode_id: string;
  body_region: string;
  side: EpisodeSide | null;
  opened_on: string;
  closed_on: string | null;
  last_reported_at: string | null;
  last_reported_on: string | null;
  reports: number;
  state: "active" | "quiet" | "closed";
}

/** One row of v_injury_proposals: a coach proposal the athlete has not
 *  answered. Not an injury on record until confirmed. */
export interface InjuryProposal {
  episode_id: string;
  body_region: string;
  side: EpisodeSide | null;
  opened_on: string;
  closed_on: string | null;
  status: "active" | "resolved";
  note: string | null;
  proposed_at: string;
}

/** A coach-proposed adaptation waiting for the athlete (v_adaptation_proposals, ST-100). */
export interface AdaptationProposal {
  proposal_id: string;
  kind:
    | "deload"
    | "load_adjustment"
    | "volume_adjustment"
    | "detraining_replan"
    | "illness_swap"
    | "stress_swap";
  modality: "strength" | "running" | "both";
  exercise_id: string | null;
  starts_on: string;
  ends_on: string;
  change: Record<string, unknown>;
  explanation: string;
  proposed_at: string;
  /** Its window has ended: it can only be dismissed. */
  stale: boolean;
}

export interface PainCheckInsert {
  id: string;
  user_id: string;
  episode_id?: string | null;
  session_id?: string | null;
  activity_id?: string | null;
  phase: "during" | "post" | "next_morning";
  nrs_0_10: number;
  captured_at?: string;
}
