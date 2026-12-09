// Weekly continuity (ST-110): lifts and runs per week, side by side.
//
// One read over v_weekly_continuity. The view does all the counting and the
// streak; this tool picks the range and applies the data-origin policy.
//
// COUNTS, NEVER A RATIO (AGENTS.md): nothing here divides one count by
// another, in the data or in the summary. "4 of the last 6 weeks met the
// minimum" is two counts the reader can see; "67%" is not something this tool
// will ever say.
//
// Origin policy: a run counts whatever its source (counting is not describing
// it), but its distance and time are measurements. A week holding a run whose
// source is not cleared for the model has its run distance, time and ramp
// withheld, and so does the week after it (its ramp is measured against that
// week). The counts and the status stay.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { inChunks, PAGE } from "../lib/chunk.ts";
import { assertIsoDate, isoDateInTz, localDayStart } from "../lib/dates.ts";
import { dbError, guard, jsonResult, type RequestContext, ToolError } from "../lib/errors.ts";

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const DEFAULT_WEEKS = 12;
const MAX_WEEKS = 156;
const RUN_SPORTS = ["run", "trail_run", "treadmill_run", "track"];
const RO = { readOnlyHint: true, destructiveHint: false, openWorldHint: false } as const;

/** The Monday of the ISO week holding `date` (YYYY-MM-DD). */
export function mondayOf(date: string): string {
  const d = new Date(`${date}T00:00:00Z`);
  const back = (d.getUTCDay() + 6) % 7;
  d.setUTCDate(d.getUTCDate() - back);
  return d.toISOString().slice(0, 10);
}

export function addDays(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

export interface ContinuityRow {
  week_start: string;
  week_end: string;
  in_progress: boolean;
  lifts: number;
  runs: number;
  walks_hikes: number;
  run_distance_m: number | null;
  runs_with_distance: number;
  run_moving_s: number | null;
  min_lifts: number | null;
  min_runs: number | null;
  status: "no_minimum" | "met" | "in_progress" | "excused" | "below_minimum";
  disruption_kinds: string[] | null;
  streak_weeks: number | null;
  prev_run_distance_m: number | null;
  prev_run_moving_s: number | null;
  run_distance_change_m: number | null;
  run_moving_change_s: number | null;
  distance_ramp_warning: boolean | null;
  time_ramp_warning: boolean | null;
}

const COLUMNS =
  "week_start, week_end, in_progress, lifts, runs, walks_hikes, run_distance_m, runs_with_distance, " +
  "run_moving_s, min_lifts, min_runs, status, disruption_kinds, streak_weeks, prev_run_distance_m, " +
  "prev_run_moving_s, run_distance_change_m, run_moving_change_s, distance_ramp_warning, time_ramp_warning";

/**
 * Withhold the measurements of weeks holding a run the model may not see, and
 * the ramp of the week after each (it is measured against it). Counts stay.
 * Pure, so it is tested without a database.
 */
export function applyWithheld(
  rows: ContinuityRow[],
  withheldByWeek: Map<string, number>,
): (ContinuityRow & { withheld_runs: number })[] {
  return rows.map((r) => {
    const own = withheldByWeek.get(r.week_start) ?? 0;
    const prev = withheldByWeek.get(addDays(r.week_start, -7)) ?? 0;
    const out = { ...r, withheld_runs: own };
    if (own > 0) {
      out.run_distance_m = null;
      out.run_moving_s = null;
    }
    if (own > 0 || prev > 0) {
      out.prev_run_distance_m = null;
      out.prev_run_moving_s = null;
      out.run_distance_change_m = null;
      out.run_moving_change_s = null;
      out.distance_ramp_warning = null;
      out.time_ramp_warning = null;
    }
    return out;
  });
}

/** Counts across the range, never divided into each other. */
export function summarize(rows: ContinuityRow[]) {
  const closed = rows.filter((r) => !r.in_progress);
  const latest = rows.at(-1) ?? null;
  return {
    weeks: rows.length,
    weeks_met: rows.filter((r) => r.status === "met").length,
    weeks_below_minimum: closed.filter((r) => r.status === "below_minimum").length,
    weeks_excused: closed.filter((r) => r.status === "excused").length,
    weeks_without_minimum: rows.filter((r) => r.status === "no_minimum").length,
    lifts: rows.reduce((n, r) => n + r.lifts, 0),
    runs: rows.reduce((n, r) => n + r.runs, 0),
    current_streak_weeks: latest?.streak_weeks ?? null,
    current_minimum: latest ? { lifts: latest.min_lifts, runs: latest.min_runs } : null,
    ramp_warnings: rows.filter((r) => r.distance_ramp_warning === true || r.time_ramp_warning === true)
      .map((r) => r.week_start),
    weeks_below_minimum_without_reason: closed.filter((r) => r.status === "below_minimum").map((r) => r.week_start),
  };
}

/** app_tz(owner) straight from the database, bypassing lib/dates.ts's per-request cache. */
async function freshAppTz(db: Db): Promise<string> {
  const { data, error } = await db.client.rpc("app_tz", { p_user_id: db.ownerId });
  if (error) throw dbError("resolve app_tz for user", error);
  const tz = (data as string | null) ?? "UTC";
  isoDateInTz(new Date(), tz); // throws on a zone the runtime cannot use
  return tz;
}

export function registerGetWeeklyContinuity(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_weekly_continuity",
    {
      title: "Get weekly continuity",
      description:
        "Strength sessions and runs per week, side by side as equals, for a " +
        "range of local ISO weeks (Monday to Sunday), empty weeks included. " +
        "Each week carries the athlete's own weekly minimum (min_lifts, " +
        "min_runs; null = none set), a status (met, below_minimum, excused = " +
        "short with a confirmed disruption as the reason, in_progress for the " +
        "current week, no_minimum), the streak of weeks meeting the minimum " +
        "(an excused week pauses it, an unexplained short week breaks it), " +
        "and a week-over-week run ramp: distance and time change against last " +
        "week, with a warning above +30% (the novice rule; distance is null " +
        "when a run had no distance). Counts only: never turn these into a " +
        "percentage or adherence score. If the athlete tells you why a week " +
        "was short, record_disruption proposes the reason for them to confirm. " +
        "from/to are any dates inside the first and last week; omit both for " +
        "the last 12 weeks.",
      inputSchema: {
        from: z.string().regex(ISO_DATE).optional().describe("A date in the first week, YYYY-MM-DD."),
        to: z.string().regex(ISO_DATE).optional().describe("A date in the last week, YYYY-MM-DD."),
      },
      annotations: RO,
    },
    (args) =>
      guard(ctx, "get_weekly_continuity", async () => {
        if (args.from) assertIsoDate(args.from, "from");
        if (args.to) assertIsoDate(args.to, "to");
        if (args.from && args.to && args.from > args.to) throw new ToolError("from must be on or before to.");
        // One zone for the whole read, fresh from the database: the default
        // range's "this week" and the week each withheld run lands in must
        // both be the view's own. Both reads bypass lib/dates.ts, which keeps
        // the first answer for the whole request (BE-037): the second read
        // below exists to catch a change made during this one.
        const tz = await freshAppTz(db);
        const today = isoDateInTz(new Date(), tz);
        const lastWeek = mondayOf(args.to ?? today);
        const firstWeek = args.from ? mondayOf(args.from) : addDays(lastWeek, -7 * (DEFAULT_WEEKS - 1));
        const span = Math.round((Date.parse(lastWeek) - Date.parse(firstWeek)) / (7 * 86_400_000)) + 1;
        if (span > MAX_WEEKS) throw new ToolError(`At most ${MAX_WEEKS} weeks at a time.`);

        const rows = must(
          await db.client.from("v_weekly_continuity").select(COLUMNS)
            .eq("user_id", db.ownerId)
            .gte("week_start", firstWeek)
            .lte("week_start", lastWeek)
            .order("week_start", { ascending: true }),
          "weekly continuity",
        ) as unknown as ContinuityRow[];
        // The view read app_tz on its own. Read it again after: if the athlete
        // changed zone in between, the view used one of the two, so a restricted
        // run is withheld in its week under EITHER zone. Same zone (the normal
        // case): one week per run, exactly as before.
        const tzAfter = await freshAppTz(db);
        const zones = tzAfter === tz ? [tz] : [tz, tzAfter];

        // Which weeks hold a run the model may not see. One week earlier too,
        // because the first week's ramp is measured against it. EVERY run in
        // the window, paged: the view counts them all, so a run cut off by the
        // row cap would leave its week's measurements visible.
        const runs: { id: string; started_at: string }[] = [];
        // Advance by what came back and stop only on an empty page, so a
        // server row cap below PAGE cannot end the scan early.
        for (let from = 0;;) {
          const page = must(
            await db.client.from("v_live_activities").select("id, started_at")
              .eq("user_id", db.ownerId)
              .in("sport", RUN_SPORTS)
              // A day of slack each side, so the window also covers the
              // zone read after the view (below) if it moved.
              .gte("started_at", localDayStart(addDays(firstWeek, -8), tz).toISOString())
              .lt("started_at", localDayStart(addDays(lastWeek, 8), tz).toISOString())
              .order("started_at", { ascending: true })
              .order("id", { ascending: true })
              .range(from, from + PAGE - 1),
            "runs",
          ) as unknown as { id: string; started_at: string }[];
          if (page.length === 0) break;
          runs.push(...page);
          from += page.length;
        }
        const withheldRuns = new Map<string, Set<string>>();
        if (runs.length > 0) {
          const eligible = new Set(
            (await inChunks<{ activity_id: string; model_eligible: boolean }>(
              runs.map((r) => r.id),
              "activity eligibility",
              (ids) =>
                db.client.from("v_activity_model_eligibility").select("activity_id, model_eligible")
                  .eq("user_id", db.ownerId)
                  .in("activity_id", ids),
            )).filter((e) => e.model_eligible).map((e) => e.activity_id),
          );
          for (const r of runs) {
            if (eligible.has(r.id)) continue;
            for (const zone of zones) {
              const wk = mondayOf(isoDateInTz(new Date(r.started_at), zone));
              if (!withheldRuns.has(wk)) withheldRuns.set(wk, new Set());
              withheldRuns.get(wk)!.add(r.id);
            }
          }
        }
        const withheldByWeek = new Map([...withheldRuns].map(([wk, ids]) => [wk, ids.size]));

        const weeks = applyWithheld(rows, withheldByWeek);
        const shownWeeks = new Set(weeks.map((w) => w.week_start));
        const withheld = new Set(
          [...withheldRuns].filter(([wk]) => shownWeeks.has(wk)).flatMap(([, ids]) => [...ids]),
        ).size;
        return jsonResult({
          data: { weeks, summary: summarize(weeks) },
          metadata: {
            from_week: firstWeek,
            to_week: lastWeek,
            count: weeks.length,
            ...(withheld
              ? {
                withheld_runs: withheld,
                note: `${withheld} run(s) come from a data source not cleared to reach the model: they are ` +
                  "counted, but their weeks' distance, time and ramp are withheld.",
              }
              : {}),
            ...(rows.length === 0
              ? { note: "No weeks yet: the athlete has no sessions, runs or weekly minimum on record in this range." }
              : {}),
          },
        });
      }),
  );
}
