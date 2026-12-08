// The shapes every ingest path is flattened into before it reaches Postgres.
//
// Parsers (FIT, GPX, TCX) and the Garmin pull do NOT write rows. They return
// these, and ingest.ts turns them into inserts. That keeps "add a source" from
// meaning "reread the dedup rule, the null handling and the column list".
//
// The intervals.icu and Strava adapters were retired on 2026-12-06
// (decisions.md): rows they wrote stay, and nothing here writes new ones.

export type Source = "garmin" | "fit_upload" | "archive";
export type Origin = "garmin_api" | "athlete_file";

/** Fidelity rank, mirrored from the column comment in 20261207020100. */
export const FIDELITY = {
  athleteFit: 40,
  garminApiFit: 30,
  gpxOrTcx: 20,
  apiSummary: 10,
} as const;

/** A row as `activities` wants it, minus the user and the bookkeeping. */
export interface NormalizedActivity {
  source: Source;
  external_id: string;
  /** What the source called it; Postgres maps it to the canonical sport. */
  sport_raw: string;
  /** ISO 8601 with an offset. */
  started_at: string;
  elapsed_s: number;
  moving_s: number | null;
  distance_m: number | null;
  /** Null means the source did not say, which is not the same as flat. */
  ascent_m: number | null;
  descent_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_power_w: number | null;
  avg_cadence: number | null;
  name: string | null;
  origin: Origin;
  fidelity: number;
  source_device: string | null;
  power_source: "native" | "developer" | null;
  fit_file_id: string | null;
  raw_sha256: string | null;
  raw_file_path: string | null;
}

export interface LapRow {
  lap_index: number;
  started_at: string;
  elapsed_s: number | null;
  moving_s: number | null;
  distance_m: number | null;
  ascent_m: number | null;
  descent_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_speed_mps: number | null;
  avg_power_w: number | null;
  avg_cadence_spm: number | null;
  avg_gct_ms: number | null;
  avg_gct_balance_left_pct: number | null;
  avg_vertical_oscillation_mm: number | null;
  avg_vertical_ratio_pct: number | null;
  avg_step_length_mm: number | null;
  avg_temperature_c: number | null;
  intensity: string | null;
  lap_trigger: string | null;
}

export type Channel =
  | "time" | "distance" | "heart_rate" | "speed" | "power" | "cadence"
  | "altitude" | "gct" | "gct_balance" | "vertical_oscillation"
  | "vertical_ratio" | "step_length" | "temperature"
  // Beat-to-beat intervals (ms), one per heartbeat: the one channel NOT
  // index-aligned with "time" (20261208160000).
  | "rr";

export interface StreamRow {
  channel: Channel;
  unit: string;
  samples: (number | null)[];
  sample_count: number;
  stride_s: number | null;
  power_source: "native" | "developer" | null;
}

/** What a parser returns for one file. */
export interface ParsedActivity {
  activity: Omit<NormalizedActivity, "source" | "external_id" | "origin" | "fidelity" | "raw_file_path" | "raw_sha256" | "name"> & { name?: string | null };
  laps: LapRow[];
  streams: StreamRow[];
  format: "fit" | "gpx" | "tcx";
}

/**
 * A number, or null.
 *
 * Providers are inconsistent about absent values: some omit the key, some send
 * null, some send 0, and some send a string. Only the first two are "unknown".
 * A 0 is kept as 0 because zero ascent on a track session is a real
 * measurement -- guessing that 0 means "unset" is how a flat week becomes an
 * unknown one, and this schema draws that distinction on purpose.
 */
export function num(v: unknown): number | null {
  if (v === null || v === undefined) return null;
  const n = typeof v === "string" ? Number(v) : v;
  if (typeof n !== "number" || !Number.isFinite(n)) return null;
  return n;
}

/** A non-negative number, or null. Negatives are provider noise, not data. */
export function nonNeg(v: unknown): number | null {
  const n = num(v);
  return n === null || n < 0 ? null : n;
}

/**
 * A value a `numeric(precision, scale)` column holds, or null.
 *
 * Rounded to `scale` places first (what Postgres stores), then refused when it
 * would overflow the column or fall outside [min, max]. An out-of-range sensor
 * value is dropped, never clamped and never sent to fail the whole insert:
 * one bad lap must not cost the activity its laps (bpm() is the same rule).
 * `exclusiveMin` is for columns checked `> 0`.
 */
export function fitsNumeric(
  v: unknown,
  precision: number,
  scale: number,
  { min = -Infinity, max = Infinity, exclusiveMin = false }: { min?: number; max?: number; exclusiveMin?: boolean } = {},
): number | null {
  const n = num(v);
  if (n === null) return null;
  const f = 10 ** scale;
  const r = Math.round(n * f) / f;
  if (Math.abs(r) >= 10 ** (precision - scale)) return null;
  if (exclusiveMin ? r <= min : r < min) return null;
  return r > max ? null : r;
}

/** The largest value an `int` column holds. */
export const INT_MAX = 2_147_483_647;

/** An integer count of seconds, or null. */
export function secs(v: unknown): number | null {
  const n = nonNeg(v);
  if (n === null) return null;
  const r = Math.round(n);
  return r <= INT_MAX ? r : null;
}

/**
 * A heart rate the column will accept (20-250), or null.
 *
 * Clamping would be worse than dropping: a 300 bpm reading is a broken strap,
 * and recording it as 250 turns a sensor fault into a training fact.
 */
export function bpm(v: unknown): number | null {
  const n = num(v);
  if (n === null) return null;
  const r = Math.round(n);
  return r >= 20 && r <= 250 ? r : null;
}

/** Trimmed, length-capped, or null. The column allows 200. */
export function name(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const t = v.trim();
  return t.length === 0 ? null : t.slice(0, 200);
}

/**
 * An ISO timestamp Postgres will accept, or null (which drops the activity:
 * an effort with no start time cannot be placed on a calendar or deduped).
 */
export function when(v: unknown): string | null {
  if (typeof v === "number") {
    const d = new Date(v * 1000);
    return Number.isNaN(d.getTime()) ? null : d.toISOString();
  }
  if (typeof v !== "string") return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

const HAS_ZONE = /(Z|[+-]\d{2}:?\d{2})$/i;

/**
 * Like `when`, but a string with no zone designator is read as UTC rather than
 * in whatever zone the runtime has, so the result never depends on the host.
 */
export function whenUtc(v: unknown): string | null {
  if (typeof v === "string" && !HAS_ZONE.test(v.trim())) {
    return when(`${v.trim()}Z`);
  }
  return when(v);
}

/**
 * The columns a re-read may refresh on a row already held (EDGE-4): every
 * measurement, and not `name`, which the owner may have edited (annotations
 * belong to the owner, measurements to the sync).
 */
export function measurementsOnly(
  r: NormalizedActivity,
): Omit<NormalizedActivity, "name"> {
  // deno-lint-ignore no-unused-vars
  const { name: _name, ...rest } = r;
  return rest;
}

/**
 * Where one provider's poll starts (EDGE-5): its OWN newest row minus the
 * overlap, so a newly connected or long-failing provider is not judged by
 * another source's progress. No rows of its own means a full backfill window.
 * Clamped to now so a future-dated row cannot halt polling.
 */
export function pollSince(
  newestIso: string | null,
  nowMs: number,
  overlapMs: number,
  backfillDays: number,
): Date {
  const newest = newestIso ? Date.parse(newestIso) : NaN;
  if (Number.isNaN(newest)) return new Date(nowMs - backfillDays * 86_400_000);
  return new Date(Math.min(newest, nowMs) - overlapMs);
}
