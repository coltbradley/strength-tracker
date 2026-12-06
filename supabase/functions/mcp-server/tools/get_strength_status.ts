import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { PAGE } from "../lib/chunk.ts";
import { assertIsoDate, todayIso } from "../lib/dates.ts";
import { guard, jsonResult, type RequestContext } from "../lib/errors.ts";

// One literal so scripts/check-selects.mjs checks every column against the view.
const GATE_COLUMNS =
  "exercise_id, baseline_session_id, baseline_date, latest_session_id, latest_date, sessions_after_baseline, e1rm_best3_baseline_kg, e1rm_best3_baseline_n, e1rm_best3_latest_kg, e1rm_best3_latest_n, e1rm_change_pct, rep_pr_at_load, rep_pr_evidence, rpe_comparable_n, rpe_drop_at_load, rpe_evidence, working_sets_done, working_sets_done_vs_plan, planned_working_sets";

/**
 * ST-103: strength as a first-class goal. One read over the three strength
 * views (20261206010000), so the coach can answer "is this block working, is
 * anything under-dosed, is anything going backwards" without fetching a
 * history and adding it up:
 *
 *   v_weekly_fractional_sets   weekly sets per muscle (direct 1, indirect 0.5)
 *   v_strength_fatigue_flags   current like-with-like fatigue flags
 *   v_strength_gate_inputs     block start vs latest, per lift
 *
 * Every number is computed in SQL. This tool only windows, scopes to the
 * caller and, for the gate inputs, picks ONE row per lift: the earliest
 * baseline on or after the block start, which is the comparison the gate
 * describes. Choosing a row is not deriving a metric.
 *
 * The service role bypasses RLS, so every query filters on db.ownerId.
 */
export function registerGetStrengthStatus(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "get_strength_status",
    {
      title: "Get strength status",
      description:
        "Strength block status for the lifter, three parts. (1) muscles: " +
        "weekly FRACTIONAL working sets per muscle (a set counts 1 for the " +
        "exercise's primary muscles, 0.5 for secondary), newest week first; " +
        "below_minimum_dose marks under ~4 sets a week. A muscle not trained " +
        "that week has no row. (2) fatigue_flags: e1rm_down (two session " +
        "drops in a row), rpe_up_at_load (RPE up >= 1 at one load and reps, " +
        "two rated sessions running), missed_reps (rep floor missed two " +
        "prescribed sessions running), each with its evidence. Flags PROPOSE " +
        "a conversation (a deload is the lifter's call); never act on one " +
        "alone. (3) gates: per lift, block start vs latest — rolling " +
        "best-of-3-session e1RM and its % change (under 5% is noise), rep PR " +
        "at a fixed load, RPE change at a fixed load and reps (null = not " +
        "evaluable because sets were not rated, NEVER a failure), and " +
        "working sets done and planned as two counts. Never divide those " +
        "counts into a percentage. RPE is optional; absence is never " +
        "evidence a set was easy.",
      inputSchema: {
        weeks: z
          .number()
          .int()
          .min(1)
          .max(52)
          .optional()
          .describe(
            "How many weeks of per-muscle sets to return, back from today. Default 4.",
          ),
        block_start: z
          .string()
          .optional()
          .describe(
            "ISO date (YYYY-MM-DD) the current block began. Gates compare the " +
              "first session of each lift on or after it with the latest. " +
              "Default: the start of the `weeks` window.",
          ),
        exercise_id: z
          .string()
          .optional()
          .describe(
            "Narrow flags and gates to one lift (muscles are always whole-body).",
          ),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    (args) =>
      guard(ctx, "get_strength_status", async () => {
        const blockStart = args.block_start === undefined
          ? null
          : assertIsoDate(args.block_start, "block_start");
        const weeks = args.weeks ?? 4;
        // Counted back from the lifter's own today: week_start is bucketed in
        // their timezone in SQL, so the floor must be a date in the same
        // calendar (same arithmetic as get_volume).
        const from = new Date(`${await todayIso(db)}T00:00:00Z`);
        from.setUTCDate(from.getUTCDate() - weeks * 7);
        const since = from.toISOString().slice(0, 10);
        const gateFrom = blockStart ?? since;

        const muscles: Record<string, unknown>[] = [];
        for (let offset = 0;; offset += PAGE) {
          const page = must(
            await db.client
              .from("v_weekly_fractional_sets")
              .select(
                "week_start, muscle, fractional_sets, direct_sets, indirect_sets, below_minimum_dose",
              )
              .eq("user_id", db.ownerId)
              .gte("week_start", since)
              .order("week_start", { ascending: false })
              .order("muscle", { ascending: true })
              .range(offset, offset + PAGE - 1),
            "fractional sets",
          );
          muscles.push(...page);
          if (page.length < PAGE) break;
        }

        let fq = db.client
          .from("v_strength_fatigue_flags")
          .select(
            "exercise_id, flag, latest_session_id, latest_performed_at, load_kg, reps, evidence",
          )
          .eq("user_id", db.ownerId)
          .order("exercise_id", { ascending: true })
          .order("flag", { ascending: true });
        if (args.exercise_id) fq = fq.eq("exercise_id", args.exercise_id);
        const flags = must(await fq, "fatigue flags");

        // One row per lift per candidate baseline session; ordered so the
        // first row seen for a lift is its earliest baseline in the window.
        const gateRows: Record<string, unknown>[] = [];
        for (let offset = 0;; offset += PAGE) {
          let gq = db.client
            .from("v_strength_gate_inputs")
            .select(GATE_COLUMNS)
            .eq("user_id", db.ownerId)
            .gte("baseline_date", gateFrom)
            .order("exercise_id", { ascending: true })
            .order("baseline_date", { ascending: true })
            .order("baseline_session_id", { ascending: true })
            .range(offset, offset + PAGE - 1);
          if (args.exercise_id) gq = gq.eq("exercise_id", args.exercise_id);
          const page = must(await gq, "gate inputs");
          gateRows.push(...page);
          if (page.length < PAGE) break;
        }
        const seen = new Set<unknown>();
        const gates = gateRows.filter((row) => {
          if (seen.has(row.exercise_id)) return false;
          seen.add(row.exercise_id);
          return true;
        });

        return jsonResult({
          data: { muscles, fatigue_flags: flags, gates },
          metadata: {
            since,
            block_start: gateFrom,
            counts: {
              muscles: muscles.length,
              fatigue_flags: flags.length,
              gates: gates.length,
            },
            note:
              "Strength exit rule: working sets done AND any one of e1RM gain " +
              ">= 5%, a rep PR at a fixed load, or RPE down >= 1 at a fixed " +
              "load and reps. rpe_drop_at_load null means not evaluable (no " +
              "rated pair), never failed. working_sets_done and " +
              "planned_working_sets are counts: quote them as 'N of M', never " +
              "as a percentage. Flags and gates propose; the lifter decides.",
          },
        });
      }),
  );
}
