import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must, visibleExerciseIds } from "../lib/db.ts";
import { guard, jsonResult, type RequestContext } from "../lib/errors.ts";

export function registerGetGoalProgress(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "get_goal_progress",
    {
      title: "Get goal progress",
      description:
        "Progress toward e1RM goals: target e1RM (kg), optional target date, best " +
        "e1RM in the last 45 days, all-time best e1RM, and percent of target. " +
        "Omit exercise_id to list every goal.",
      inputSchema: {
        exercise_id: z
          .string()
          .optional()
          .describe(
            "Limit to one exercise id slug (e.g. 'Barbell_Deadlift'). Omit for all goals.",
          ),
      },
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
    },
    (args) =>
      guard(ctx, "get_goal_progress", async () => {
        let query = db.client
          .from("v_goal_progress")
          .select(
            "goal_id, exercise_id, exercise_name, target_e1rm_kg, target_date, " +
              "recent_best_e1rm_kg, alltime_best_e1rm_kg, pct_of_target",
          )
          .eq("user_id", db.ownerId);
        if (args.exercise_id) query = query.eq("exercise_id", args.exercise_id);

        const rows = must(
          await query.order("exercise_id"),
          "goal progress",
        ) as unknown as { exercise_id: string; exercise_name: string | null }[];
        // v_goal_progress joins `exercises` by id with no visibility check,
        // and this is the service role: a goal of the caller's naming another
        // account's custom exercise (one written before 20261001010000) would
        // print its private name. Such an exercise reads as unnamed, never as
        // forbidden, through the one visibility rule (#98).
        const visible = await visibleExerciseIds(db, [
          ...new Set(rows.map((r) => r.exercise_id)),
        ]);
        const goals = rows.map((r) =>
          visible.has(r.exercise_id) ? r : { ...r, exercise_name: null }
        );
        return jsonResult({ count: goals.length, goals });
      }),
  );
}
