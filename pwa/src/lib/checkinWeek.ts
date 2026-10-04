// The History check-in grid, as data.
//
// Mornings compared with mornings: energy has a daily rhythm, so each cell is
// one fixed clock bucket on one day, never a whole-day average. Every cell
// that shows a mean also shows how many check-ins it rests on.
import { addDaysIso, type BucketRow } from "./checkinHistory";
import type { CheckinRow } from "./types";

export const BUCKETS: readonly { value: BucketRow["bucket"]; label: string }[] =
  [
    { value: "morning", label: "Morning" },
    { value: "midday", label: "Midday" },
    { value: "evening", label: "Evening" },
  ];

export type Cell =
  | { kind: "empty" }
  | { kind: "noEnergy"; n: number }
  | {
      kind: "energy";
      mean: number;
      label: string;
      n: number;
      percent: number;
    };

export function formatMean(mean: number): string {
  const r = Math.round(mean * 10) / 10;
  return Number.isInteger(r) ? String(r) : r.toFixed(1);
}

/** How strongly to fill a cell: 10% of the accent at 1, up to
 *  MAX_ENERGY_FILL_PERCENT at 5. The cap (not 95, as an earlier version used)
 *  exists so cell text can stay --text (dark) at every energy level: at
 *  MAX_ENERGY_FILL_PERCENT the composited fill (--accent over --paper) still
 *  clears 4.5:1 (WCAG AA) against --text, verified for every 0.1 step from
 *  1.0-5.0 and against continuous mean values in
 *  checkinWeek.test.ts. Past that percent the fill gets dark enough that
 *  NEITHER --text nor --text-inverse clears 4.5:1 against it (see the
 *  contrast script referenced in docs/decisions.md / task-6-report.md), so
 *  there is no percent/text-colour combination above the cap that is both AA
 *  and readable — capping the fill is the only way to keep dark text legal
 *  at the top of the scale. The fill still strictly increases with energy
 *  across the whole 1-5 range (10 -> MAX_ENERGY_FILL_PERCENT), it just rises
 *  more gently than the old 10-95 range did. */
const MIN_ENERGY_FILL_PERCENT = 10;
const MAX_ENERGY_FILL_PERCENT = 57;

export function energyShade(mean: number): { percent: number } {
  const span = MAX_ENERGY_FILL_PERCENT - MIN_ENERGY_FILL_PERCENT;
  const percent = Math.round(MIN_ENERGY_FILL_PERCENT + ((mean - 1) / 4) * span);
  return { percent };
}

/** [bucket][day]: BUCKETS order, Monday first. */
export function buildGrid(
  rows: readonly BucketRow[],
  weekStart: string,
): Cell[][] {
  const days = Array.from({ length: 7 }, (_, i) => addDaysIso(weekStart, i));
  return BUCKETS.map((b) =>
    days.map((day): Cell => {
      const r = rows.find((x) => x.local_date === day && x.bucket === b.value);
      if (!r || r.checkins === 0) return { kind: "empty" };
      if (r.energy_n === 0 || r.energy_mean === null)
        return { kind: "noEnergy", n: r.checkins };
      return {
        kind: "energy",
        mean: r.energy_mean,
        label: formatMean(r.energy_mean),
        n: r.checkins,
        ...energyShade(r.energy_mean),
      };
    }),
  );
}

/**
 * Provisional grid for History: derive device-local calendar/time buckets from
 * the same deduplicated server-plus-outbox rows used by the day count/details.
 * This is presentation only; SQL remains the authority for coach metrics.
 */
export function buildGridFromCheckins(
  rows: readonly CheckinRow[],
  weekStart: string,
  localDateOf: (iso: string) => string,
): Cell[][] {
  const days = Array.from({ length: 7 }, (_, i) => addDaysIso(weekStart, i));
  const aggregates = new Map<string, { count: number; energy: number[] }>();
  for (const row of rows) {
    const date = localDateOf(row.recorded_at);
    if (!days.includes(date)) continue;
    const hour = new Date(row.recorded_at).getHours();
    const bucket = hour < 11 ? "morning" : hour < 16 ? "midday" : "evening";
    const key = `${date}:${bucket}`;
    const aggregate = aggregates.get(key) ?? { count: 0, energy: [] };
    aggregate.count++;
    if (row.energy !== null) aggregate.energy.push(row.energy);
    aggregates.set(key, aggregate);
  }
  return BUCKETS.map(({ value }) => days.map((date): Cell => {
    const aggregate = aggregates.get(`${date}:${value}`);
    if (!aggregate) return { kind: "empty" };
    if (aggregate.energy.length === 0) return { kind: "noEnergy", n: aggregate.count };
    const mean = aggregate.energy.reduce((sum, energy) => sum + energy, 0) / aggregate.energy.length;
    return {
      kind: "energy",
      mean,
      label: formatMean(mean),
      n: aggregate.count,
      ...energyShade(mean),
    };
  }));
}

export function dayCounts(
  checkins: readonly { recorded_at: string }[],
  weekStart: string,
  localDateOf: (iso: string) => string,
): number[] {
  const days = Array.from({ length: 7 }, (_, i) => addDaysIso(weekStart, i));
  return days.map(
    (d) => checkins.filter((c) => localDateOf(c.recorded_at) === d).length,
  );
}

export function defaultDayIndex(weekStart: string, today: string): number {
  for (let i = 0; i < 7; i++) if (addDaysIso(weekStart, i) === today) return i;
  return 0;
}
