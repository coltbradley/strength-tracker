// The runs and lifts of a ski day, from its FIT file.
//
// Pure. The watch's own ski runs and lifts (FIT `split` messages of type
// ski_run_split and ski_lift_split) are used when the file names them, so the
// app counts the runs the watch counted. A mark is believed only while the
// height agrees with it: some firmware called lifts runs. Everywhere else a leg
// is a rise or a drop in the file's elevation:
//
//   * a turn from up to down counts once the height has moved MIN_VERTICAL_M;
//   * waiting at the top or the bottom is no part of a leg;
//   * a run ends at a stop of STOP_S (lunch half way down) and a new one starts;
//   * a lift ride where nothing rose for LEVEL_S while the athlete moved on is two
//     lifts (the walk from one to the next), a chair that only stood still is one;
//   * a rise slower than a lift is a climb, on skins or on foot, rests included.
//
// Laps are not used: an automatic 1 km lap on a long run looks the same as a
// lap the watch made for a run. A ride DOWN a lift is counted as a run.
//
// No name is stored, and no position: route.ts places a leg on the trimmed
// line by its times.
import { haversine } from "./parse.ts";
import { fitPosition, rawFit, type RawMessages, type TrackPoint } from "./route.ts";

export interface SkiSample {
  /** ms */
  t: number;
  ele: number | null;
  /** Metres from the start, as the file measured it. */
  dist: number | null;
  /** m/s, as the file recorded it. Never worked out from positions. */
  speed: number | null;
  at: { lat: number; lon: number } | null;
}

export interface SkiLeg {
  kind: "run" | "lift" | "climb";
  /** ms */
  from: number;
  to: number;
  /** Metres, positive: down for a run, up for a lift or a climb. */
  vertical_m: number;
  distance_m: number | null;
  max_speed_mps: number | null;
}

/** A leg the watch marked itself; what it did not measure is null. */
export interface SkiMark {
  kind: "run" | "lift";
  from: number;
  to: number;
  vertical_m: number | null;
  distance_m: number | null;
}

export interface SkiDay {
  samples: SkiSample[];
  marks: SkiMark[];
  backcountry: boolean;
}

/** activity_ski_legs.leg_index is 0..499. */
export const MAX_LEGS = 500;
/** Less height than this between two turns is a roll in the ground, or the barometer. */
export const MIN_VERTICAL_M = 30;
/** Within this of a leg's top or bottom, the leg has not begun or is over. */
const SETTLE_M = 3;
/** Standing this long within LEVEL_M ends a run. */
const STOP_S = 600;
const LEVEL_M = 5;
/** Rising less than SETTLE_M in this long is not riding up. */
const LEVEL_S = 60;
/** Moved this far meanwhile: walked to another lift, not hanging on a stopped chair. */
const CHANGE_M = 30;
/** No record for this long: the watch was off, and nothing spans it. */
const GAP_S = 1800;
/** Metres up a second. A slow chair with a stop on the way does 0.25; people on foot do 0.2 at most, hard climbers on skins 0.4. */
const LIFT_MPS = { resort: 0.2, backcountry: 0.5 };
/** Whoever rose this fast for this long rode, however long the chair then stood still. */
const RIDE_MPS = 0.5;
const RIDE_S = 120;
/** Faster than any skier: a bad fix. */
const MAX_SPEED_MPS = 60;

// ------------------------------------------------------------- reading

/** FIT counts seconds from 1989-12-31T00:00:00Z. */
const FIT_EPOCH_S = 631_065_600;
const SKI_LIFT_SPLIT = 28, SKI_RUN_SPLIT = 29, DESCENT_SPLIT = 2;
const BACKCOUNTRY = 37;

const finite = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
const above0 = (v: unknown): number | null => {
  const n = finite(v);
  return n !== null && n > 0 ? n : null;
};
const ms = (v: unknown): number | null => {
  const n = finite(v);
  return n === null ? null : (n + FIT_EPOCH_S) * 1000;
};

export function skiDayFromFit(bytes: Uint8Array): SkiDay {
  const m: RawMessages = rawFit(bytes);
  const samples: SkiSample[] = [];
  for (const r of m.recordMesgs ?? []) {
    const t = ms(r.timestamp);
    // Time only goes forward: a repeated or earlier record has nothing to add.
    if (t === null || (samples.length > 0 && t <= samples[samples.length - 1].t)) continue;
    const dist = finite(r.distance);
    const speed = finite(r.enhancedSpeed ?? r.speed);
    samples.push({
      t,
      ele: finite(r.enhancedAltitude ?? r.altitude),
      dist: dist !== null && dist >= 0 ? dist : null,
      speed: speed !== null && speed >= 0 ? speed : null,
      at: fitPosition(r),
    });
  }
  const backcountry = m.sessionMesgs?.[0]?.subSport === BACKCOUNTRY;
  const marks: SkiMark[] = [];
  for (const s of m.splitMesgs ?? []) {
    const run = s.splitType === SKI_RUN_SPLIT || (backcountry && s.splitType === DESCENT_SPLIT);
    if (!run && s.splitType !== SKI_LIFT_SPLIT) continue;
    const from = ms(s.startTime);
    const elapsed = above0(s.totalElapsedTime);
    const to = ms(s.endTime) ?? (from !== null && elapsed !== null ? from + elapsed * 1000 : null);
    if (from === null || to === null || to <= from) continue;
    marks.push({
      kind: run ? "run" : "lift", from, to,
      vertical_m: above0(run ? s.totalDescent : s.totalAscent),
      distance_m: finite(s.totalDistance),
    });
  }
  return { samples, marks, backcountry };
}

/** The day's positions as route.ts takes them. */
export function skiTrack(day: SkiDay): TrackPoint[] {
  return day.samples.flatMap((s) => (s.at ? [{ ...s.at, dist: s.dist, t: s.t }] : []));
}

// ------------------------------------------------------------- legs

type High = SkiSample & { ele: number };

const mid = (xs: number[]) => [...xs].sort((a, b) => a - b)[Math.floor(xs.length / 2)];

/** Metres between two samples, by the file's distance, else in a straight line; null when it has neither. */
function apart(a: SkiSample, b: SkiSample): number | null {
  if (a.at && b.at) return haversine([a.at.lat, a.at.lon], [b.at.lat, b.at.lon]);
  return a.dist !== null && b.dist !== null ? b.dist - a.dist : null;
}

/** Indexes where the height turns, each at least MIN_VERTICAL_M from the next. */
function turns(xs: High[], a: number, b: number): number[] {
  const out: number[] = [];
  let dir = 0;
  let hi = a;
  let lo = a;
  for (let i = a; i <= b; i++) {
    if (xs[i].ele > xs[hi].ele) hi = i;
    if (xs[i].ele < xs[lo].ele) lo = i;
    if (dir <= 0 && xs[i].ele - xs[lo].ele >= MIN_VERTICAL_M) {
      out.push(lo);
      dir = 1;
      hi = i;
    } else if (dir >= 0 && xs[hi].ele - xs[i].ele >= MIN_VERTICAL_M) {
      out.push(hi);
      dir = -1;
      lo = i;
    }
  }
  if (dir !== 0) out.push(dir > 0 ? hi : lo);
  return out;
}

/** [a, b] without the waiting at either end. */
function settled(xs: High[], a: number, b: number): [number, number] {
  const up = xs[b].ele > xs[a].ele ? 1 : -1;
  let end = b;
  for (let i = a; i <= b; i++) {
    if (up * (xs[b].ele - xs[i].ele) <= SETTLE_M) {
      end = i;
      break;
    }
  }
  let start = a;
  for (let i = end; i >= a; i--) {
    if (up * (xs[i].ele - xs[a].ele) <= SETTLE_M) {
      start = i;
      break;
    }
  }
  return [start, end];
}

/** Long stops on the way down, from a to b. */
function stops(xs: High[], a: number, b: number): [number, number][] {
  const out: [number, number][] = [];
  for (let i = a; i < b; i++) {
    let k = i;
    let low = xs[i].ele;
    let high = low;
    while (k < b) {
      low = Math.min(low, xs[k + 1].ele);
      high = Math.max(high, xs[k + 1].ele);
      if (high - low > LEVEL_M) break;
      k++;
    }
    if (xs[k].t - xs[i].t < STOP_S * 1000) continue;
    out.push([i, k]);
    i = k;
  }
  return out;
}

/** Changes from one lift to the next on the way up, from a to b. */
function changes(xs: High[], a: number, b: number): [number, number][] {
  const out: [number, number][] = [];
  let since = -1;
  let k = a;
  const close = (end: number) => {
    const moved = since < 0 ? null : apart(xs[since], xs[end]);
    if (moved !== null && moved >= CHANGE_M) out.push([since, end]);
    since = -1;
  };
  for (let i = a; i < b; i++) {
    const before = k;
    while (k < b && xs[k].t - xs[i].t < LEVEL_S * 1000) k++;
    const level = xs[k].t - xs[i].t >= LEVEL_S * 1000 && xs[k].ele - xs[i].ele < SETTLE_M;
    if (level && since < 0) since = i;
    else if (!level && since >= 0) close(before);
  }
  close(k);
  return out;
}

/** Was the rise from a to b a ride? */
function rode(xs: High[], a: number, b: number, backcountry: boolean): boolean {
  const [from, to] = settled(xs, a, b);
  const rate = (i: number, k: number) => (xs[k].ele - xs[i].ele) / Math.max(1, (xs[k].t - xs[i].t) / 1000);
  if (rate(from, to) >= LIFT_MPS[backcountry ? "backcountry" : "resort"]) return true;
  for (let i = from, k = from; i < to; i++) {
    while (k < to && xs[k].t - xs[i].t < RIDE_S * 1000) k++;
    if (xs[k].t - xs[i].t < RIDE_S * 1000) break;
    if (rate(i, k) >= RIDE_MPS) return true;
  }
  return false;
}

/** The heights of these samples. One wild reading is not a summit. */
function highs(samples: SkiSample[]): High[] {
  const raw = samples.filter((s): s is High => s.ele !== null);
  return raw.map((s, i) => ({ ...s, ele: mid(raw.slice(Math.max(0, i - 2), i + 3).map((x) => x.ele)) }));
}

/** The climbs and drops of a stretch of the day, as legs. */
function fromHeights(samples: SkiSample[], backcountry: boolean): SkiLeg[] {
  const xs = highs(samples);
  const out: SkiLeg[] = [];
  let start = 0;
  for (let i = 1; i <= xs.length; i++) {
    if (i < xs.length && xs[i].t - xs[i - 1].t <= GAP_S * 1000) continue;
    const at = turns(xs, start, i - 1);
    for (let k = 1; k < at.length; k++) {
      const up = xs[at[k]].ele > xs[at[k - 1]].ele;
      let cut = [at[k - 1], ...(up ? changes : stops)(xs, at[k - 1], at[k]).flat(), at[k]];
      const ridden = (p: number) => up && rode(xs, cut[p], cut[p + 1], backcountry);
      // Level ground on the way up a climb is part of it: only lifts are cut there.
      if (up && !cut.some((_, p) => p % 2 === 0 && ridden(p))) cut = [at[k - 1], at[k]];
      for (let p = 0; p < cut.length; p += 2) {
        const [from, to] = [xs[cut[p]], xs[cut[p + 1]]];
        const rise = up ? to.ele - from.ele : from.ele - to.ele;
        if (rise < MIN_VERTICAL_M) continue;
        const [a, b] = settled(xs, cut[p], cut[p + 1]).map((n) => xs[n]);
        if (b.t <= a.t) continue;
        out.push({ kind: up ? (ridden(p) ? "lift" : "climb") : "run", from: a.t, to: b.t, vertical_m: rise, distance_m: null, max_speed_mps: null });
      }
    }
    start = i;
  }
  return out;
}

/** What the file's own records say about a stretch of time. */
function measured(samples: SkiSample[], from: number, to: number) {
  const inside = samples.filter((s) => s.t >= from && s.t <= to);
  const own = inside.filter((s) => s.dist !== null);
  const placed = inside.filter((s) => s.at !== null);
  const heights = highs(inside).map((s) => s.ele);
  const drop = heights.length > 1 ? heights[0] - heights[heights.length - 1] : null;
  // A leg is at least as long as it is high: a watch that stops counting on a
  // lift says 0, and the positions know better.
  let distance = own.length > 1 ? own[own.length - 1].dist! - own[0].dist! : null;
  if (distance !== null && (distance <= 0 || distance < Math.abs(drop ?? 0))) distance = null;
  if (distance === null && placed.length > 1) distance = placed.slice(1).reduce((n, s, i) => n + apart(placed[i], s)!, 0);
  // The middle of three, so one bad fix is not the day's top speed.
  const speeds = inside.flatMap((s) => (s.speed === null ? [] : [s.speed]));
  let top = 0;
  for (let i = 2; i < speeds.length; i++) top = Math.max(top, mid(speeds.slice(i - 2, i + 1)));
  return { distance, top: top > 0 ? top : null };
}

/**
 * The watch's mark as a leg, or null when the height says otherwise: it must go
 * its own way by MIN_VERTICAL_M and never that far the other way. Without heights
 * the watch's figure is all there is.
 */
function believed(samples: SkiSample[], m: SkiMark): SkiLeg | null {
  const xs = highs(samples.filter((s) => s.t >= m.from && s.t <= m.to));
  let vertical = m.vertical_m;
  if (xs.length > 1) {
    const at = turns(xs, 0, xs.length - 1);
    if (at.length !== 2) return null;
    const drop = xs[at[0]].ele - xs[at[1]].ele;
    if (drop > 0 !== (m.kind === "run")) return null;
    vertical ??= Math.abs(drop);
  }
  return vertical !== null && vertical >= MIN_VERTICAL_M ? { ...m, vertical_m: vertical, max_speed_mps: null } : null;
}

const fixed = (v: number | null, dp: number) => (v === null ? null : Math.round(v * 10 ** dp) / 10 ** dp);

/** The day's legs in order. Empty when the file has neither marks nor heights. */
export function deriveLegs(day: SkiDay): SkiLeg[] {
  const { samples, marks, backcountry } = day;
  const kept: SkiLeg[] = [], refused: SkiMark[] = [];
  for (const m of [...marks].sort((a, b) => a.from - b.from)) {
    const leg = believed(samples, m);
    if (leg) kept.push(leg);
    else refused.push(m);
  }
  let legs: SkiLeg[];
  if (kept.some((l) => l.kind === "run")) {
    legs = kept;
    // Between the watch's marks the height decides: lifts and climbs it did not
    // name, and what really happened where a mark was refused. A drop it passed
    // over anywhere else stays uncounted, as on the watch.
    let since = -Infinity;
    for (const next of [...kept.map((l) => [l.from, l.to]), [Infinity, Infinity]]) {
      legs = legs.concat(fromHeights(samples.filter((s) => s.t >= since && s.t <= next[0]), backcountry)
        .filter((l) => l.kind !== "run" || refused.some((m) => m.from < l.to && m.to > l.from)));
      since = Math.max(since, next[1]);
    }
  } else legs = fromHeights(samples, backcountry);

  legs.sort((a, b) => a.from - b.from || a.to - b.to);
  const out: SkiLeg[] = [];
  for (const l of legs) {
    // Two legs never share a moment: the later one starts where the earlier ends.
    const from = Math.max(l.from, out.length > 0 ? out[out.length - 1].to : -Infinity);
    if (l.to <= from) continue;
    const own = measured(samples, from, l.to);
    // The watch's own top speed is one number nobody can check, so it is not used.
    const speed = own.top;
    const leg = {
      kind: l.kind, from, to: l.to,
      vertical_m: fixed(l.vertical_m, 1)!,
      distance_m: fixed(l.distance_m ?? own.distance, 1),
      max_speed_mps: speed !== null && speed <= MAX_SPEED_MPS ? fixed(speed, 2) || null : null,
    };
    if (leg.vertical_m > 0) out.push(leg);
    if (out.length === MAX_LEGS) break;
  }
  return out;
}
