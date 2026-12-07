// Trimming a planned session to the time the lifter actually has.
//
// ST-103 added scope (decisions.md 2026-12-07). Real feedback: "short on time,
// what do I drop?". The answer is a PROPOSAL built from each prescription's
// role (prescriptions.role, 20261207040000), never a write: nothing here
// touches the plan, a set or the network. The MCP tool `suggest_trim` and any
// PWA caller run the same function, which is why this file has no imports and
// is copied byte for byte to supabase/functions/mcp-server/lib/trimSession.ts
// (pwa/src/lib/trimSession.test.ts checks the copy).
//
// Rules:
//  - The unit is the ENTRY, never a row: a ramp (consecutive rows of one
//    exercise) or a superset (one contiguous superset_group) goes or stays
//    whole. Dropping one row of either is the bug class AGENTS.md names.
//  - Drop order: optional, then prehab, then accessory. Within one role, the
//    entry latest in the day goes first. A primary entry is never dropped.
//  - NULL role is UNSPECIFIED and is never dropped: "nobody said" is not
//    "optional", and guessing would cut the work the coach cared about.
//  - An entry takes the most protected role among its rows, so a superset
//    holding a primary lift is never dropped.
//  - Minutes are an ESTIMATE from sets, rest and fixed per-set work times
//    (TRIM_ESTIMATE below). They are returned with the basis, so nobody reads
//    them as measured.

export type TrimRole = "primary" | "accessory" | "prehab" | "optional";

export interface TrimRow {
  exercise_id: string;
  exercise_name?: string | null;
  position: number;
  sets: number;
  rest_seconds: number | null;
  set_type?: "warmup" | "working" | "backoff" | null;
  tracking?: "reps" | "done" | "time" | null;
  superset_group: number | null;
  section?: string | null;
  role?: TrimRole | null;
}

/** The fixed numbers behind every estimate, returned with each result. */
export const TRIM_ESTIMATE = {
  /** one set of weight and reps, under load */
  work_seconds_reps: 40,
  /** one completion tick (activation, mobility) */
  work_seconds_done: 30,
  /** one timed hold or carry; the prescription holds no duration */
  work_seconds_time: 45,
  /** rest when the prescription names none */
  default_rest_seconds_working: 90,
  default_rest_seconds_warmup: 60,
  /** walking to the station, loading, adjusting: once per entry */
  setup_seconds_per_entry: 60,
} as const;

/** Lower drops first. Primary and unspecified are not in the order at all. */
const DROP_ORDER: Record<"optional" | "prehab" | "accessory", number> = {
  optional: 1,
  prehab: 2,
  accessory: 3,
};

export interface TrimEntrySummary {
  /** position of the entry's first row */
  position: number;
  exercise_ids: string[];
  exercise_names: string[];
  /** the entry's role: the most protected among its rows; null = unspecified */
  role: TrimRole | null;
  superset: boolean;
  section: string | null;
  sets: number;
  estimated_minutes: number;
}

export interface TrimProposal {
  target_minutes: number;
  estimated_minutes: number;
  minutes_after_trim: number;
  /** true when the kept entries fit the target */
  fits: boolean;
  /** minutes still over the target after every droppable entry is gone */
  shortfall_minutes: number;
  /** in the order they would be dropped */
  drop: TrimEntrySummary[];
  /** in day order */
  keep: TrimEntrySummary[];
  /** entries kept only because nobody gave them a role */
  unspecified_kept: number;
  basis: typeof TRIM_ESTIMATE;
}

export interface TrimOptions {
  /** never drop prehab (an injury-prone lifter's reason for the day) */
  keepPrehab?: boolean;
}

interface Entry {
  rows: TrimRow[];
  seconds: number;
}

/** Ramps and supersets, in day order. Same adjacency rules as the app. */
export function trimEntries(rows: TrimRow[]): TrimRow[][] {
  const sorted = [...rows].sort((a, b) => a.position - b.position);
  const out: TrimRow[][] = [];
  for (const r of sorted) {
    const prev = out.length > 0 ? out[out.length - 1] : undefined;
    const last = prev ? prev[prev.length - 1] : undefined;
    const sameSuperset = last !== undefined && r.superset_group != null &&
      r.superset_group === last.superset_group;
    const sameRamp = last !== undefined && r.superset_group == null &&
      last.superset_group == null && r.exercise_id === last.exercise_id;
    if (prev && (sameSuperset || sameRamp)) prev.push(r);
    else out.push([r]);
  }
  return out;
}

function workSeconds(r: TrimRow): number {
  if (r.tracking === "done") return TRIM_ESTIMATE.work_seconds_done;
  if (r.tracking === "time") return TRIM_ESTIMATE.work_seconds_time;
  return TRIM_ESTIMATE.work_seconds_reps;
}

function restSeconds(r: TrimRow): number {
  if (r.rest_seconds != null) return r.rest_seconds;
  return r.set_type === "warmup"
    ? TRIM_ESTIMATE.default_rest_seconds_warmup
    : TRIM_ESTIMATE.default_rest_seconds_working;
}

/** Estimated seconds for one entry. A superset rests once per ROUND, after
 *  its last member, so its rest is the longest member rest times the rounds. */
export function entrySeconds(rows: TrimRow[]): number {
  const setup = TRIM_ESTIMATE.setup_seconds_per_entry;
  const superset = rows.some((r) => r.superset_group != null);
  if (!superset) {
    return setup +
      rows.reduce((t, r) => t + r.sets * (workSeconds(r) + restSeconds(r)), 0);
  }
  const work = rows.reduce((t, r) => t + r.sets * workSeconds(r), 0);
  const setsPerExercise = new Map<string, number>();
  for (const r of rows) {
    setsPerExercise.set(r.exercise_id, (setsPerExercise.get(r.exercise_id) ?? 0) + r.sets);
  }
  const rounds = Math.max(...setsPerExercise.values());
  const rest = Math.max(...rows.map(restSeconds));
  return setup + work + rounds * rest;
}

const PROTECTION: Record<TrimRole, number> = {
  optional: 1,
  prehab: 2,
  accessory: 3,
  primary: 4,
};

/** The most protected role among the rows; any unspecified row makes the
 *  whole entry unspecified, because nobody said it could go. */
export function entryRole(rows: TrimRow[]): TrimRole | null {
  let best: TrimRole | null = null;
  for (const r of rows) {
    if (r.role == null) return null;
    if (best === null || PROTECTION[r.role] > PROTECTION[best]) best = r.role;
  }
  return best;
}

const minutes = (seconds: number) => Math.ceil(seconds / 60);

function summary(e: Entry): TrimEntrySummary {
  const ids: string[] = [];
  const names: string[] = [];
  for (const r of e.rows) {
    if (!ids.includes(r.exercise_id)) {
      ids.push(r.exercise_id);
      names.push(r.exercise_name ?? r.exercise_id);
    }
  }
  return {
    position: e.rows[0]!.position,
    exercise_ids: ids,
    exercise_names: names,
    role: entryRole(e.rows),
    superset: e.rows.some((r) => r.superset_group != null),
    section: e.rows[0]!.section ?? null,
    sets: e.rows.reduce((t, r) => t + r.sets, 0),
    estimated_minutes: minutes(e.seconds),
  };
}

/**
 * Propose which entries to drop so the day fits `targetMinutes`. Pure: the
 * input is not mutated and nothing is written anywhere.
 */
export function proposeTrim(
  rows: TrimRow[],
  targetMinutes: number,
  options: TrimOptions = {},
): TrimProposal {
  const entries: Entry[] = trimEntries(rows).map((r) => ({
    rows: r,
    seconds: entrySeconds(r),
  }));
  const total = entries.reduce((t, e) => t + e.seconds, 0);
  const target = targetMinutes * 60;

  const droppable = entries
    .map((e, i) => ({ e, i, role: entryRole(e.rows) }))
    .filter((x): x is { e: Entry; i: number; role: "optional" | "prehab" | "accessory" } =>
      x.role !== null && x.role !== "primary" &&
      !(options.keepPrehab && x.role === "prehab")
    )
    .sort((a, b) => DROP_ORDER[a.role] - DROP_ORDER[b.role] || b.i - a.i);

  // Insertion order is drop order, which is what `drop` reports.
  const dropped = new Set<number>();
  let remaining = total;
  for (const x of droppable) {
    if (remaining <= target) break;
    dropped.add(x.i);
    remaining -= x.e.seconds;
  }

  const keep = entries.filter((_, i) => !dropped.has(i));
  return {
    target_minutes: targetMinutes,
    estimated_minutes: minutes(total),
    minutes_after_trim: minutes(remaining),
    fits: remaining <= target,
    shortfall_minutes: remaining <= target ? 0 : minutes(remaining - target),
    drop: [...dropped].map((i) => summary(entries[i]!)),
    keep: keep.map(summary),
    unspecified_kept: keep.filter((e) => entryRole(e.rows) === null).length,
    basis: TRIM_ESTIMATE,
  };
}
