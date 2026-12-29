import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { appTz, assertIsoDate, localDayStart, nextIsoDate, todayIso } from "../lib/dates.ts";
import { guard, jsonResult, type RequestContext, ToolError } from "../lib/errors.ts";
import { originVerdicts, withheldNote } from "../lib/originPolicy.ts";
import { type StoredStream, summarizeStream } from "../lib/streams.ts";

/**
 * Endurance reads (E-B, ST-96 / ST-109): the activity list, one activity in
 * detail (laps, running dynamics, descent with provenance, summarized
 * streams), and daily wellness.
 *
 * Every read is filtered by the data-origin policy. An activity reaches the
 * model only if EVERY copy of it is from an eligible origin
 * (v_activity_model_eligibility, the most restrictive rule); a wellness row
 * only if its own origin is. What is held back is counted, never described.
 * Rows read from the counted views only (v_live_activities and the views over
 * it), so a duplicate or discarded activity never appears.
 */

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const DEFAULT_DAYS = 28;
/** Rows read per page while filling `limit` with eligible activities, and the most pages read. */
const SCAN_PAGE = 100;
const SCAN_PAGES = 10;

/** `date` minus `days` calendar days, both YYYY-MM-DD. */
function minusDays(date: string, days: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) - days * 86_400_000).toISOString().slice(0, 10);
}
const RO = { readOnlyHint: true, destructiveHint: false, openWorldHint: false } as const;

const ACTIVITY_COLUMNS =
  "id, started_at, sport, sport_raw, name, elapsed_s, moving_s, distance_m, ascent_m, descent_m, " +
  "avg_hr, max_hr, avg_power_w, avg_cadence, power_source, source, origin, source_device";

/** must() for a maybeSingle(): an absent row is null, an error still throws. */
function maybe<T>(res: { data: T | null; error: { message: string } | null }, what: string): T | null {
  if (res.error) throw new Error(`${what}: ${res.error.message}`);
  return res.data;
}

interface Eligibility {
  activity_id: string;
  model_eligible: boolean;
  origins: string[];
  attribution: string | null;
}

async function windowBounds(
  db: Db,
  args: { from?: string; to?: string },
): Promise<{ from: Date; to: Date | null; fromDate: string | null; toDate: string | null }> {
  if (args.from) assertIsoDate(args.from, "from");
  if (args.to) assertIsoDate(args.to, "to");
  if (args.from && args.to && args.from > args.to) throw new ToolError("from must be on or before to.");
  if (!args.from && !args.to) {
    return { from: new Date(Date.now() - DEFAULT_DAYS * 86_400_000), to: null, fromDate: null, toDate: null };
  }
  const tz = await appTz(db);
  return {
    from: args.from ? localDayStart(args.from, tz) : new Date(0),
    to: args.to ? localDayStart(nextIsoDate(args.to), tz) : null,
    fromDate: args.from ?? null,
    toDate: args.to ?? null,
  };
}

async function eligibilityFor(db: Db, ids: string[]): Promise<Map<string, Eligibility>> {
  const out = new Map<string, Eligibility>();
  if (ids.length === 0) return out;
  const rows = must(
    await db.client
      .from("v_activity_model_eligibility")
      .select("activity_id, model_eligible, origins, attribution")
      .eq("user_id", db.ownerId)
      .in("activity_id", ids),
    "activity eligibility",
  ) as unknown as Eligibility[];
  for (const r of rows) out.set(r.activity_id, r);
  return out;
}

export function registerGetActivities(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_activities",
    {
      title: "Get endurance activities",
      description:
        "Endurance activities (runs, trail runs, hikes, walks), newest first, " +
        "one row per effort: a run recorded by two sources appears once. Each " +
        "carries sport (canonical) and sport_raw (the source's own words), " +
        "distance, ascent and descent (null means not measured, never flat), " +
        "heart rate, power, cadence (steps per minute), origin, device and " +
        "attribution. Activities whose data source is not cleared to reach " +
        "the model are withheld and only counted. from/to are local dates " +
        "(YYYY-MM-DD); omit both for the last 28 days. Use get_activity for " +
        "laps and running dynamics.",
      inputSchema: {
        from: z.string().regex(ISO_DATE).optional().describe("First local date, YYYY-MM-DD."),
        to: z.string().regex(ISO_DATE).optional().describe("Last local date, YYYY-MM-DD."),
        sport: z.enum(["run", "trail_run", "treadmill_run", "track", "walk", "hike", "ski", "strength", "other"])
          .optional().describe("Only this canonical sport."),
        limit: z.number().int().min(1).max(100).optional().describe("At most this many (default 30)."),
      },
      annotations: RO,
    },
    (args) =>
      guard(ctx, "get_activities", async () => {
        const w = await windowBounds(db, args);
        const want = args.limit ?? 30;
        // The limit counts what is SHOWN: page through the window until enough
        // eligible activities are found, so a newer withheld effort never
        // crowds out an older eligible one. Withheld counts what was scanned.
        const shown: Record<string, unknown>[] = [];
        let withheld = 0;
        let scannedAll = false;
        for (let page = 0; page < SCAN_PAGES && shown.length < want; page++) {
          let q = db.client.from("v_live_activities").select(ACTIVITY_COLUMNS)
            .eq("user_id", db.ownerId)
            .gte("started_at", w.from.toISOString());
          if (w.to) q = q.lt("started_at", w.to.toISOString());
          if (args.sport) q = q.eq("sport", args.sport);
          const rows = must(
            await q.order("started_at", { ascending: false }).order("id", { ascending: true })
              .range(page * SCAN_PAGE, page * SCAN_PAGE + SCAN_PAGE - 1),
            "activities",
          ) as unknown as Record<string, unknown>[];
          const elig = await eligibilityFor(db, rows.map((r) => r.id as string));
          for (const r of rows) {
            const e = elig.get(r.id as string);
            if (!e?.model_eligible) {
              withheld++;
              continue;
            }
            if (shown.length < want) shown.push({ ...r, attribution: e.attribution });
          }
          if (rows.length < SCAN_PAGE) {
            scannedAll = true;
            break;
          }
        }
        return jsonResult({
          data: { activities: shown },
          metadata: {
            ...(w.fromDate || w.toDate ? { from: w.fromDate, to: w.toDate } : { since: w.from.toISOString() }),
            count: shown.length,
            withheld,
            ...(withheld ? { note: withheldNote(withheld) } : {}),
            ...(scannedAll || shown.length >= want ? {} : { truncated: true }),
          },
        });
      }),
  );
}

interface Conditions {
  started_at: string;
  heat_days: number;
  slower: number | string;
  [k: string]: unknown;
}

/**
 * The weather as a model may read it. heat_days, and so slower, rest on the runs of
 * the two weeks before: withheld when one of those may not reach the model.
 */
async function modelConditions(db: Db, c: Conditions | null): Promise<Record<string, unknown> | null> {
  if (!c) return null;
  const { started_at, ...rest } = c;
  if (c.heat_days === 0) return rest;
  const before = must(
    await db.client.from("v_live_activities").select("id").eq("user_id", db.ownerId)
      .gte("started_at", new Date(Date.parse(started_at) - 14 * 86_400_000).toISOString()).lt("started_at", started_at).limit(200),
    "activities",
  ) as unknown as { id: string }[];
  const elig = await eligibilityFor(db, before.map((r) => r.id));
  if (before.every((r) => elig.get(r.id)?.model_eligible)) return rest;
  const { heat_days: _d, slower: _s, ...weather } = rest;
  return weather;
}

export function registerGetActivity(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_activity",
    {
      title: "Get one endurance activity",
      description:
        "One activity in detail: for a run, status (what the app says it showed, at most one finding, " +
        "already tested against their own variation: lead with it), its summary, laps (with lap averages of " +
        "ground-contact time and balance, vertical oscillation and ratio, step " +
        "length), whole-run running dynamics, descent from the source beside " +
        "descent computed from the altitude stream (method named; the two are " +
        "different measurements and both are shown), and each recorded stream " +
        "reduced to min, max, mean and a short series of bucket means keyed by " +
        "elapsed seconds. Channels the watch did not record are absent, not " +
        "zero. Power is one source per activity (power_source). The athlete's " +
        "confirmed post-run annotation comes with it: fuel totals and per hour, " +
        "gut symptoms (gi_symptoms 0 none to 3 severe), gear, HR source; a null " +
        "is not reported, never zero or none. conditions is the weather over the run's own hours from a weather " +
        "service (null: not known, never mild): slower is the share of speed the heat costs a usual runner (0.03: 3%, off by " +
        "half either way for one person), already taken off in status; aqi over 100 is poor air. Refused when the activity's data " +
        "source is not cleared to reach the model.",
      inputSchema: {
        activity_id: z.string().guid().describe("The activity's id, from get_activities."),
        series_points: z.number().int().min(5).max(120).optional()
          .describe("Points per stream series (default 30)."),
      },
      annotations: RO,
    },
    (args) =>
      guard(ctx, "get_activity", async () => {
        // A duplicate's id resolves to the row that counts, so an id the
        // model saw before a better copy arrived still answers.
        const held = maybe(
          await db.client.from("activities").select("id, duplicate_of")
            .eq("user_id", db.ownerId).eq("id", args.activity_id).maybeSingle(),
          "activity",
        ) as unknown as { id: string; duplicate_of: string | null } | null;
        if (!held) throw new ToolError("No activity with that id.");
        const id = held.duplicate_of ?? held.id;
        // Whether this row's laps and streams are all in: a file import writes
        // the row first and stamps details_written_at only after every lap and
        // stream landed. A summary-only row (no file) has no details by design.
        const state = maybe(
          await db.client.from("activities").select("raw_file_path, details_written_at")
            .eq("user_id", db.ownerId).eq("id", id).maybeSingle(),
          "activity",
        ) as unknown as { raw_file_path: string | null; details_written_at: string | null } | null;
        const details = !state?.raw_file_path ? "summary_only" : state.details_written_at ? "complete" : "pending";

        const activity = maybe(
          await db.client.from("v_live_activities").select(ACTIVITY_COLUMNS)
            .eq("user_id", db.ownerId).eq("id", id).maybeSingle(),
          "activity",
        ) as unknown as Record<string, unknown> | null;
        if (!activity) throw new ToolError("That activity was discarded.");

        const e = (await eligibilityFor(db, [id])).get(id);
        if (!e?.model_eligible) {
          throw new ToolError(
            "This activity's data source is not cleared to reach the model " +
              "(data_origin_policy). It still counts in the app.",
          );
        }

        const [laps, dynamics, descent, streams, annotation, proposals, statuses, weather] = await Promise.all([
          db.client.from("activity_laps").select("*").eq("user_id", db.ownerId).eq("activity_id", id)
            .order("lap_index", { ascending: true }),
          db.client.from("v_activity_running_dynamics").select(
            "avg_gct_ms, gct_samples, avg_gct_balance_left_pct, gct_balance_samples, " +
              "avg_vertical_oscillation_mm, avg_vertical_ratio_pct, avg_step_length_mm, avg_cadence_spm",
          ).eq("user_id", db.ownerId).eq("activity_id", id).maybeSingle(),
          db.client.from("v_activity_descent").select(
            "source_descent_m, source_ascent_m, computed_descent_m, computed_ascent_m, altitude_samples, method",
          ).eq("user_id", db.ownerId).eq("activity_id", id).maybeSingle(),
          db.client.from("activity_streams").select("channel, unit, samples, sample_count, stride_s, power_source")
            .eq("user_id", db.ownerId).eq("activity_id", id),
          // ST-111: the athlete's confirmed post-run log, and how many coach
          // proposals for it still wait for their yes (never their content).
          db.client.from("v_activity_annotations").select(
            "annotation_id, carbs_g, sodium_mg, fluid_ml, carbs_g_per_h, sodium_mg_per_h, fluid_ml_per_h, " +
              "gi_symptoms, gear_id, gear_name, hr_source, note, proposed_by, confirmed_at",
          ).eq("user_id", db.ownerId).eq("activity_id", id).maybeSingle(),
          db.client.from("v_activity_annotation_proposals").select("annotation_id")
            .eq("user_id", db.ownerId).eq("canonical_activity_id", id),
          // What the app says this run says (run_statuses, as a model may read it).
          db.client.rpc("coach_run_statuses", { p_user: db.ownerId, p_activities: [id] }),
          // No place, and nothing that would give one away: the view has none.
          db.client.from("v_activity_conditions").select(
            "started_at, temp_c, dew_c, max_temp_c, wind_mps, sun_wm2, rain_mm, aqi, wbgt_c, heat_days, slower",
          ).eq("user_id", db.ownerId).eq("activity_id", id).maybeSingle(),
        ]);
        const conditions = await modelConditions(db, maybe(weather, "conditions") as unknown as Conditions | null);
        const lapRows = (must(laps, "laps") as unknown as Record<string, unknown>[])
          .map(({ activity_id: _a, user_id: _u, ...rest }) => rest);
        const streamRows = must(streams, "streams") as unknown as StoredStream[];
        const [status] = must(statuses, "run status") as unknown as { code: string; headline?: string; support?: string | null }[];
        const time = streamRows.find((s) => s.channel === "time")?.samples ?? null;
        const points = args.series_points ?? 30;
        const summarized = streamRows
          .filter((s) => s.channel !== "time")
          .sort((a, b) => a.channel.localeCompare(b.channel))
          .map((s) => summarizeStream(s, time, points));

        return jsonResult({
          data: {
            // A run's own line, first: null for a ride, a swim or a ski.
            status: status
              ? status.code === "withheld" ? "withheld" : { headline: status.headline, support: status.support ?? null }
              : null,
            activity: { ...activity, attribution: e.attribution, origins: e.origins },
            laps: lapRows,
            running_dynamics: maybe(dynamics, "running dynamics"),
            descent: maybe(descent, "descent"),
            streams: summarized,
            annotation: maybe(annotation, "annotation"),
            conditions,
          },
          metadata: {
            activity_id: id,
            details,
            pending_annotation_proposals: (must(proposals, "annotation proposals") as unknown as unknown[]).length,
            ...(details === "pending"
              ? { note: "This file's laps and streams are still being written (an import was interrupted; the next sync repairs it). Missing channels here are NOT evidence the watch did not record them." }
              : {}),
            ...(id !== args.activity_id ? { resolved_from: args.activity_id } : {}),
          },
        });
      }),
  );
}

const WELLNESS_PAGE = 500;

interface WellnessRow {
  day: string;
  source: string;
  origin: string;
  resting_hr: number | null;
  hrv_overnight_ms: number | null;
  sleep_s: number | null;
  source_device: string | null;
}

export function registerGetWellness(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_wellness",
    {
      title: "Get daily wellness",
      description:
        "Daily resting heart rate, overnight HRV (ms) and sleep duration " +
        "(seconds), newest first, each as the source measured it, with origin " +
        "and attribution. Each 7-day mean carries its own count, because a " +
        "night the watch was off is missing, not zero. There is deliberately " +
        "no readiness or recovery score: these move independently and a " +
        "composite would hide which one moved. Days whose source is not " +
        "cleared to reach the model are withheld and counted. from/to are " +
        "local dates; omit both for the last 28 days.",
      inputSchema: {
        from: z.string().regex(ISO_DATE).optional().describe("First date, YYYY-MM-DD."),
        to: z.string().regex(ISO_DATE).optional().describe("Last date, YYYY-MM-DD."),
      },
      annotations: RO,
    },
    (args) =>
      guard(ctx, "get_wellness", async () => {
        if (args.from) assertIsoDate(args.from, "from");
        if (args.to) assertIsoDate(args.to, "to");
        if (args.from && args.to && args.from > args.to) throw new ToolError("from must be on or before to.");
        // wellness_daily.day is already a calendar date. "Today" is the
        // athlete's local today (app_tz), never UTC's: at 00:30 UTC it is still
        // yesterday in Los Angeles. Without `from`, the window is the
        // DEFAULT_DAYS ending at `to` (or today), so a historical `to` alone
        // still finds its days.
        const anchor = args.to ?? await todayIso(db);
        const from = args.from ?? minusDays(anchor, DEFAULT_DAYS - 1);
        // Paged: PostgREST cuts a read at its max-rows cap with no error, and
        // the cut would drop the OLDEST days of a wide range. (day, source) is
        // the table's key, so the order is stable across pages.
        const rows: WellnessRow[] = [];
        for (let page = 0;; page++) {
          let q = db.client.from("wellness_daily")
            .select("day, source, origin, resting_hr, hrv_overnight_ms, sleep_s, source_device")
            .eq("user_id", db.ownerId)
            .gte("day", from);
          if (args.to) q = q.lte("day", args.to);
          const got = must(
            await q.order("day", { ascending: false }).order("source", { ascending: true })
              .range(page * WELLNESS_PAGE, (page + 1) * WELLNESS_PAGE - 1),
            "wellness",
          ) as unknown as WellnessRow[];
          // A day the watch only made a VO2 max on has none of these three.
          rows.push(...got.filter((r) => r.resting_hr !== null || r.hrv_overnight_ms !== null || r.sleep_s !== null));
          if (got.length < WELLNESS_PAGE) break;
        }
        const verdicts = await originVerdicts(db, rows.map((r) => r.origin));
        const shown = rows
          .filter((r) => verdicts.get(r.origin)?.eligible)
          .map((r) => ({ ...r, attribution: verdicts.get(r.origin)!.attribution }));
        const withheld = rows.length - shown.length;

        const cutoff = minusDays(anchor, 6);
        const recent = shown.filter((r) => r.day >= cutoff && r.day <= anchor);
        const mean7 = (k: "resting_hr" | "hrv_overnight_ms" | "sleep_s") => {
          const v = recent.map((r) => r[k]).filter((x): x is number => typeof x === "number");
          return { mean: v.length ? Math.round((v.reduce((a, b) => a + b, 0) / v.length) * 10) / 10 : null, n: v.length };
        };
        return jsonResult({
          data: {
            days: shown,
            mean_7d: { resting_hr: mean7("resting_hr"), hrv_overnight_ms: mean7("hrv_overnight_ms"), sleep_s: mean7("sleep_s") },
          },
          metadata: {
            from, to: args.to ?? null, count: shown.length, withheld,
            ...(withheld ? { note: withheldNote(withheld) } : {}),
          },
        });
      }),
  );
}
