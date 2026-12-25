// A running coach's FIT workout file -> one planned session (ST-53 P4; spec
// docs/superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md 3.3).
//
// READS ONLY: nothing is stored. A workout file has no calendar day, so the
// app shows what was read, the athlete says which day each is for, and their
// own session writes the draft (import_external_plan). `session` has the shape
// that mutation takes, less planned_on.
//
// Whatever the file says that the session cannot carry goes to `unreadable`,
// in words, and is never guessed: a total is given only when every step has
// one, and a step with no length has none.
import { Decoder, Stream } from "@garmin/fitsdk";
import { isFit, ParseError } from "./parse.ts";

export interface PlannedStep {
  kind: "warm_up" | "work" | "recovery" | "cool_down" | "other";
  repeats?: number;
  distance_m?: number;
  duration_s?: number;
  target?: string;
}

export interface PlannedSession {
  title: string;
  description?: string;
  distance_km?: number;
  duration_min?: number;
  steps?: PlannedStep[];
}

export type PlanFileResult =
  | { name: string; status: "read"; session: PlannedSession; date_in_name: string | null; unreadable: string[] }
  | { name: string; status: "rejected"; error: string };

type Msg = Record<string, unknown>;

/** external_plans' bounds: planned_effort_steps_valid, planned_efforts_* and the unreadable items. */
const MAX_STEPS = 60;
const MAX_LENGTH = 200_000;
const MAX_UNREADABLE = 10;

// public.plain_line's characters, C0 and line breaks included.
// deno-lint-ignore no-control-regex
const NOT_PLAIN = /[\u0000-\u001f\u007f-\u009f\u2028\u2029\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u206f\ufeff\ufff9-\ufffb]+/g;

/** One line of another person's text, cut by character; "" when nothing is left. */
export function plainLine(v: unknown, max: number): string {
  if (typeof v !== "string") return "";
  const one = v.toWellFormed().replace(NOT_PLAIN, " ").replace(/\s+/g, " ").trim();
  return [...one].slice(0, max).join("").trim();
}

const count = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) && v > 0 ? v : 0);

const KIND: Record<number, PlannedStep["kind"]> = { 0: "work", 1: "recovery", 2: "warm_up", 3: "cool_down", 4: "recovery", 5: "work" };
const TIME = 0, DISTANCE = 1, OPEN = 5, REPEAT = 6;
/** Every "repeat until" that is not a number of times. */
const REPEAT_OTHER = new Set([7, 8, 9, 10, 11, 12, 13, 17, 18, 27]);

const pace = (mmPerS: number): string => {
  const s = Math.round(1e6 / mmPerS);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};
const range = (lo: number | string, hi: number | string, unit: string) => (lo === hi ? `${lo}${unit}` : `${lo}-${hi}${unit}`);

/** The step's target in words; "" for none, null when it has one this cannot say. */
function targetOf(s: Msg): string | null {
  const type = s.targetType;
  if (type === undefined || type === 2) return "";
  const lo = count(s.customTargetValueLow);
  const hi = count(s.customTargetValueHigh);
  const zone = count(s.targetValue);
  const custom = lo > 0 && hi >= lo;
  // Raw FIT values: speed in mm/s; heart rate as bpm + 100, or % of max up to
  // 100; power as watts + 1000, or % of FTP up to 1000.
  if (type === 0 || type === 12) {
    if (custom) return range(pace(hi), pace(lo), "/km");
    return lo === 0 && hi === 0 && zone > 0 ? `pace zone ${zone}` : null;
  }
  if (type === 1 || type === 13) {
    if (custom && lo > 100) return range(lo - 100, hi - 100, " bpm");
    if (custom && hi <= 100) return range(lo, hi, "% of max heart rate");
    return lo === 0 && hi === 0 && zone > 0 ? `heart rate zone ${zone}` : null;
  }
  if (type === 4 || (typeof type === "number" && type >= 7 && type <= 10)) {
    if (custom && lo > 1000) return range(lo - 1000, hi - 1000, " W");
    if (custom && hi <= 1000) return range(lo, hi, "% of FTP");
    return lo === 0 && hi === 0 && zone > 0 ? `power zone ${zone}` : null;
  }
  return null;
}

/** A real YYYY-MM-DD in the file's name: some platforms write one. A suggestion, never the answer. */
export function dateInName(name: string): string | null {
  const day = /(?<!\d)(\d{4}-\d{2}-\d{2})(?!\d)/.exec(name)?.[1];
  if (day === undefined) return null;
  const ms = Date.parse(`${day}T00:00:00Z`);
  return !Number.isNaN(ms) && new Date(ms).toISOString().slice(0, 10) === day ? day : null;
}

export function readPlanFile(name: string, bytes: Uint8Array): PlanFileResult & { status: "read" } {
  if (!isFit(bytes)) throw new ParseError("not a FIT file");
  const decoder = new Decoder(Stream.fromByteArray(bytes));
  if (!decoder.checkIntegrity()) throw new ParseError("FIT file failed its integrity check (CRC or size)");
  // Raw numbers throughout: the units are the ones targetOf and the loop name.
  const { messages, errors } = decoder.read({
    applyScaleAndOffset: false,
    expandSubFields: false,
    expandComponents: false,
    convertTypesToStrings: false,
    convertDateTimesToDates: false,
    mergeHeartRates: false,
  });
  if (errors.length > 0) throw new ParseError(`FIT decode: ${String((errors[0] as Error)?.message ?? errors[0])}`);
  const m = messages as Record<string, Msg[] | undefined>;
  const type = m.fileIdMesgs?.[0]?.type;
  if (type === 4) throw new ParseError("this is a recorded activity, not a planned workout");
  const workouts = m.workoutMesgs ?? [];
  if (type !== 5 || workouts.length !== 1) throw new ParseError("not a workout file");
  const workout = workouts[0];
  if (count(workout.sport) !== 0 && workout.sport !== 1) throw new ParseError("not a running workout");

  const unreadable: string[] = [];
  if (workout.sport !== 1) unreadable.push("it does not say it is a run");
  const raw = (m.workoutStepMesgs ?? []).map((s, i) => ({ s, at: typeof s.messageIndex === "number" ? s.messageIndex : i }))
    .sort((a, b) => a.at - b.at);
  if (raw.length === 0) unreadable.push("it has no steps");

  // A repeat is its own step, after the ones it repeats: back to `durationValue`,
  // `targetValue` times in all.
  const times = new Map<number, number>();
  let nested = false;
  for (const { s, at } of raw) {
    if (s.durationType !== REPEAT) continue;
    const n = count(s.targetValue);
    const inside = raw.filter((r) => typeof s.durationValue === "number" && r.at >= s.durationValue && r.at < at && r.s.durationType !== REPEAT);
    if (n === 0 || inside.length === 0) {
      unreadable.push("a repeat it does not describe");
      continue;
    }
    for (const r of inside) {
      nested ||= times.has(r.at);
      times.set(r.at, (times.get(r.at) ?? 1) * n);
    }
  }
  if (nested) unreadable.push("repeats inside repeats, shown as totals");

  const steps: PlannedStep[] = [];
  const notes: string[] = [];
  let meters = 0, seconds = 0;
  let allDistance = true, allTime = true;
  for (const { s, at } of raw) {
    if (s.durationType === REPEAT) continue;
    if (REPEAT_OTHER.has(s.durationType as number)) {
      unreadable.push("a repeat that is not a number of times");
      allDistance = allTime = false;
      continue;
    }
    const n = steps.length + 1;
    const step: PlannedStep = { kind: KIND[s.intensity as number] ?? "other" };
    const repeats = times.get(at) ?? 1;
    if (repeats > MAX_LENGTH) throw new ParseError("a repeat count out of range");
    if (repeats > 1) step.repeats = repeats;
    const value = count(s.durationValue);
    // ms, then cm.
    if (s.durationType === TIME && value > 0 && value / 1000 <= MAX_LENGTH) step.duration_s = value / 1000;
    else if (s.durationType === DISTANCE && value > 0 && value / 100 <= MAX_LENGTH) step.distance_m = value / 100;
    else if (s.durationType !== OPEN) unreadable.push(`how long step ${n} is`);
    if (step.distance_m === undefined) allDistance = false;
    if (step.duration_s === undefined) allTime = false;
    meters += (step.distance_m ?? 0) * repeats;
    seconds += (step.duration_s ?? 0) * repeats;
    const target = targetOf(s);
    if (target === null) unreadable.push(`the target of step ${n}`);
    else if (target !== "") step.target = target;
    if (s.secondaryTargetType !== undefined && s.secondaryTargetType !== 2) unreadable.push(`the second target of step ${n}`);
    const said = [plainLine(s.wktStepName, 200), plainLine(s.notes, 500)].filter((t) => t !== "").join(": ");
    if (said !== "") notes.push(`Step ${n}: ${said}`);
    steps.push(step);
  }

  const session: PlannedSession = {
    title: plainLine(workout.wktName, 80) || plainLine(name.replace(/^.*\//, "").replace(/\.fit$/i, ""), 80) || "Workout",
  };
  // The coach's words only, and all of them or a line saying they were cut.
  const words = [plainLine(workout.wktDescription, 1000), ...notes].filter((t) => t !== "").join("\n");
  const cut = [...words].slice(0, 1000).join("").trim();
  if (cut !== "") session.description = cut;
  if (cut.length < words.length) unreadable.push("the end of its notes, cut for length");
  const km = Math.round(meters / 10) / 100;
  const min = Math.round(seconds / 6) / 10;
  if (allDistance && km > 0 && km <= 500) session.distance_km = km;
  if (allTime && min > 0 && min <= 6000) session.duration_min = min;
  if (steps.length > MAX_STEPS) unreadable.push(`its ${steps.length} steps (at most ${MAX_STEPS} are kept)`);
  else if (steps.length > 0) session.steps = steps;

  const said = [...new Set(unreadable)];
  return {
    name,
    status: "read",
    session,
    date_in_name: dateInName(name),
    unreadable: said.length <= MAX_UNREADABLE ? said : [...said.slice(0, MAX_UNREADABLE - 1), `and ${said.length - MAX_UNREADABLE + 1} more things`],
  };
}

/** Each file on its own: one that cannot be read never costs the others. */
export function readPlanFiles(files: { name: string; bytes: Uint8Array }[]): PlanFileResult[] {
  return files.map((f) => {
    try {
      return readPlanFile(f.name, f.bytes);
    } catch (e) {
      if (!(e instanceof ParseError)) throw e;
      return { name: f.name, status: "rejected", error: e.message };
    }
  });
}
