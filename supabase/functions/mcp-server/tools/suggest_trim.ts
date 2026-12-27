import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must, visibleExerciseIds } from "../lib/db.ts";
import { guard, jsonResult, type RequestContext, ToolError } from "../lib/errors.ts";
import { proposeTrim, type TrimRow } from "../lib/trimSession.ts";
import { COST_LABEL_NOTE, costLabels } from "./cost_labels.ts";

// One literal so scripts/check-selects.mjs checks every column against the view.
const TRIM_COLUMNS =
  "exercise_id, exercise_name, position, sets, rest_seconds, set_type, tracking, superset_group, section, role";

/**
 * ST-103 added scope: "short on time, what do I drop?" as a READ.
 *
 * Reads one planned day and returns proposeTrim's answer (lib/trimSession.ts,
 * byte-identical to the PWA module): which entries to drop, by role, to fit
 * the minutes the lifter has. Optional goes first, then prehab, then
 * accessory, latest in the day first; primary and unspecified entries are
 * never dropped. Nothing is written: acting on the proposal is the lifter's
 * call, made in the app or by an explicit plan edit after approval in chat.
 *
 * The service role bypasses RLS, so both reads filter on db.ownerId.
 */
export function registerSuggestTrim(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "suggest_trim",
    {
      title: "Suggest a session trim",
      description:
        "Short on time: propose which exercises to drop from ONE planned " +
        "day so it fits the minutes available. Drops by prescription role: " +
        "'optional' first, then 'prehab', then 'accessory', latest in the day " +
        "first within a role. NEVER drops a 'primary' entry, and never drops " +
        "an entry with no role (unspecified is not optional). Ramps and " +
        "supersets go or stay whole. Minutes are an ESTIMATE from sets, rest " +
        "and fixed per-set work times (returned as `basis`), not a " +
        "measurement. This tool writes nothing: present the proposal and let " +
        "the lifter decide. If `fits` is false the primary work alone runs " +
        "long; say so rather than cutting it. If many entries are unspecified, " +
        "say the day has no roles to trim by.",
      inputSchema: {
        planned_workout_id: z
          .string()
          .guid()
          .describe("The planned day, from get_program or the context block."),
        minutes: z
          .number()
          .int()
          .min(5)
          .max(300)
          .describe("Minutes the lifter has for this session."),
        keep_prehab: z
          .boolean()
          .optional()
          .describe(
            "Never drop prehab entries (for example while an injury is being " +
              "managed). Default false.",
          ),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    (args) =>
      guard(ctx, "suggest_trim", async () => {
        const days = must(
          await db.client
            .from("planned_workouts")
            .select("id, label, scheduled_date")
            .eq("user_id", db.ownerId)
            .eq("id", args.planned_workout_id)
            .is("discarded_at", null),
          "planned day lookup",
        ) as { id: string; label: string | null; scheduled_date: string | null }[];
        if (days.length === 0) {
          throw new ToolError(
            `No planned day with id ${args.planned_workout_id}. Call ` +
              "get_program for the current day ids.",
          );
        }
        const read = must(
          await db.client
            .from("v_resolved_prescriptions")
            .select(TRIM_COLUMNS)
            .eq("user_id", db.ownerId)
            .eq("planned_workout_id", args.planned_workout_id)
            .order("position", { ascending: true }),
          "prescriptions",
        ) as unknown as TrimRow[];
        if (read.length === 0) {
          throw new ToolError(
            "That day has no exercises (a draft), so there is nothing to trim.",
          );
        }
        // The view joins `exercises` with no visibility check and this is the
        // service role: a row naming another account's custom exercise would
        // print its private name. Such an exercise reads as unnamed (the
        // summary falls back to its id), never as forbidden (#98).
        const visible = await visibleExerciseIds(db, [
          ...new Set(read.map((r) => r.exercise_id)),
        ]);
        const rows = read.map((r) =>
          visible.has(r.exercise_id) ? r : { ...r, exercise_name: null }
        );
        const proposal = proposeTrim(rows, args.minutes, {
          keepPrehab: args.keep_prehab ?? false,
        });
        // Words to mention beside the proposal. The drop order never reads them.
        const cost_labels = await costLabels(db, [...visible]);
        return jsonResult({
          data: {
            planned_workout_id: days[0].id,
            label: days[0].label,
            scheduled_date: days[0].scheduled_date,
            ...proposal,
            ...(cost_labels.length > 0 ? { cost_labels } : {}),
          },
          metadata: {
            note:
              "A proposal, not a change: nothing was written. Drop order is " +
              "optional, prehab, accessory; primary and unspecified entries " +
              "are always kept. estimated_minutes is an estimate (see basis)." +
              (cost_labels.length > 0 ? ` ${COST_LABEL_NOTE}` : ""),
          },
        });
      }),
  );
}
