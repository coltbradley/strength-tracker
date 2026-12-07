// Elevation-adjusted pace plan for a course (ST-115, the PacePro fallback).
//
// Even effort, not even pace: each stretch of the course gets time in
// proportion to the metabolic cost of running its grade, from Minetti et al.
// 2002 (J Appl Physiol 93:1039), the energy cost of running on gradients from
// -45% to +45%:
//   C(i) = 155.4 i^5 - 30.4 i^4 - 43.3 i^3 + 46.3 i^2 + 19.5 i + 3.6  (J/kg/m)
// then scaled so the whole course takes the goal time.
//
// Descents: Minetti's curve says a -10 to -20% grade costs about 60% of flat,
// which would plan descents near 40% faster than flat. Runners on trail do
// not bank that (footing, braking, quads late in a race), so the cost of a
// stretch is never taken below `descentFloor` x flat (default 0.8, a
// CONVENTION, overridable).
//
// Evidence tag: WEAK for race pacing. The curve is treadmill data from
// trained runners; it ignores technical terrain, fatigue across an ultra,
// aid-station time and heat. It is a starting plan for the athlete or coach
// to edit, never a gate. Garmin's own PacePro, created on the watch from the
// same course, is the better tool where it is available (see decisions.md).

export class PlanError extends Error {}

const STEP_M = 10;
const FLAT_COST = 3.6;

export function minettiCost(grade) {
  const i = Math.max(-0.45, Math.min(0.45, grade));
  return 155.4 * i ** 5 - 30.4 * i ** 4 - 43.3 * i ** 3 + 46.3 * i ** 2 + 19.5 * i + 3.6;
}

function interp(xs, ys, x) {
  let lo = 0;
  let hi = xs.length - 1;
  if (x <= xs[0]) return ys[0];
  if (x >= xs[hi]) return ys[hi];
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (xs[mid] <= x) lo = mid;
    else hi = mid;
  }
  const t = (x - xs[lo]) / (xs[hi] - xs[lo] || 1);
  return ys[lo] + t * (ys[hi] - ys[lo]);
}

/**
 * @param profile {dist: number[] (m, ascending), ele: number[] (m)}
 * @param opts {goalTimeS, splitM = 1000, smoothM = 100, descentFloor = 0.8}
 * @returns {splits, timeAt(distanceM) -> seconds from start, totalM}
 */
export function buildPacePlan(profile, opts) {
  const { dist, ele } = profile;
  const goal = opts?.goalTimeS;
  const splitM = opts?.splitM ?? 1000;
  const smoothM = opts?.smoothM ?? 100;
  const floor = opts?.descentFloor ?? 0.8;
  if (!Number.isFinite(floor) || floor <= 0 || floor > 1) throw new PlanError('descent floor must be in (0, 1]');
  if (!Number.isFinite(goal) || goal <= 0) throw new PlanError('goal time must be a positive number of seconds');
  if (!Number.isFinite(splitM) || splitM < 100) throw new PlanError('split length must be at least 100 m');
  if (!Array.isArray(dist) || dist.length < 2 || dist.length !== ele?.length) throw new PlanError('profile needs matching dist and ele arrays');
  if (ele.some((e) => !Number.isFinite(e))) throw new PlanError('a pace plan needs elevation on every point');
  const totalM = dist[dist.length - 1];
  if (!(totalM > 0)) throw new PlanError('course has no length');

  // Resample on a regular grid, then smooth so GPS elevation noise does not
  // read as steep grade.
  const n = Math.max(2, Math.ceil(totalM / STEP_M) + 1);
  const xs = Array.from({ length: n }, (_, k) => Math.min(totalM, k * STEP_M));
  const raw = xs.map((x) => interp(dist, ele, x));
  const half = Math.max(0, Math.round(smoothM / STEP_M / 2));
  const prefix = [0];
  for (const v of raw) prefix.push(prefix[prefix.length - 1] + v);
  const smooth = raw.map((_, k) => {
    const a = Math.max(0, k - half);
    const b = Math.min(n - 1, k + half);
    return (prefix[b + 1] - prefix[a]) / (b - a + 1);
  });

  const cumCost = [0];
  for (let k = 1; k < n; k++) {
    const len = xs[k] - xs[k - 1];
    const grade = len > 0 ? (smooth[k] - smooth[k - 1]) / len : 0;
    cumCost.push(cumCost[k - 1] + Math.max(minettiCost(grade), floor * FLAT_COST) * len);
  }
  const scale = goal / cumCost[n - 1];
  const cumTime = cumCost.map((c) => c * scale);
  const timeAt = (d) => interp(xs, cumTime, d);

  const splits = [];
  for (let from = 0, i = 1; from < totalM - 1e-6; from += splitM, i++) {
    const to = Math.min(totalM, from + splitM);
    const t = timeAt(to) - timeAt(from);
    let gain = 0;
    let loss = 0;
    for (let k = 1; k < n; k++) {
      if (xs[k] <= from || xs[k - 1] >= to) continue;
      const dz = smooth[k] - smooth[k - 1];
      if (dz > 0) gain += dz;
      else loss -= dz;
    }
    splits.push({
      index: i,
      from_m: from,
      to_m: to,
      gain_m: Math.round(gain),
      loss_m: Math.round(loss),
      time_s: t,
      pace_s_per_km: (t / (to - from)) * 1000,
    });
  }
  return { splits, timeAt, totalM };
}

export function formatPace(secPerKm) {
  const s = Math.round(secPerKm);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

/** "h:mm:ss", "mm:ss" or seconds to seconds. */
export function parseDuration(text) {
  if (typeof text === 'number') return text;
  const parts = String(text).trim().split(':').map(Number);
  if (parts.length === 0 || parts.length > 3 || parts.some((p) => !Number.isFinite(p) || p < 0)) {
    throw new PlanError(`cannot read duration "${text}" (use h:mm:ss)`);
  }
  return parts.reduce((acc, p) => acc * 60 + p, 0);
}
