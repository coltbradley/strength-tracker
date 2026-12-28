// The coach's state document (ST-127, TP-8; training-picture spec 5.1, 5.2).
//
//   get_training_state   coach_state(db.ownerId): the same versioned JSON the
//                        in-app coach reads in its per-turn block.
//
// A read. Every number in it was computed in Postgres (coach_state composes
// the views and engine functions that already derive them); this tool passes
// the caller, checks the version, and applies the one exercise-visibility
// rule again (visibleExerciseIds), dropping any entry that names an exercise
// the caller may not see. Origin withholding happens in SQL: coach_state is a
// model read.
//
// Scoped to db.ownerId: the service role bypasses RLS, and coach_state
// filters every read on the p_user it is given.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import type { Db } from "../lib/db.ts";
import { must, visibleExerciseIds } from "../lib/db.ts";
import { guard, jsonResult, type RequestContext } from "../lib/errors.ts";
import {
  exerciseIdsIn,
  parseTrainingState,
  TRAINING_STATE_READING,
  withoutHiddenExercises,
} from "../lib/trainingState.ts";

const RO = { readOnlyHint: true, destructiveHint: false, openWorldHint: false } as const;

export function registerGetTrainingState(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_training_state",
    {
      title: "Get training state",
      description:
        "The athlete's training state as one versioned JSON document (state_version 1), the same " +
        "one the in-app coach reads every turn: season and goal lens, where they stand for the race (race), " +
        "what their last two runs said (latest_runs), safety (the engine's verdicts " +
        "and open confirmed injuries), this week's load per modality beside their usual band, the " +
        "6-week and 7-day load lines, this week's running and legs, domain minutes over 7 days, " +
        "running anchors, the Strength panel, fatigue flags, phase gates as counts, the athlete's " +
        "standing 'Not yet' to moving on from a current phase (not_yet), how they feel " +
        "(each signal its own mean with n), their fuelling on the last long runs and the gut-training " +
        "target when one is active (fuel, as get_fuelling returns it), training gaps, adaptations, " +
        "the last three measured outcomes " +
        "of past adaptations (frozen as the check-back stored them), allowed_today (per modality, " +
        "the closed list of actions the rules allow, with ranges and the rule ids that bound them) and " +
        "evidence for every rule it names. Read it before proposing a change; as_of is their own today. " +
        // The full reading rules travel with the answer (metadata.note), where
        // they are used, rather than in every client's context twice.
        "Numbers come from the engine, never from you: choose among allowed_today, never a number " +
        "outside an action's range, and cite evidence ids. A missing answer is unknown, never fine. " +
        "metadata.note in the answer says how to read each field.",
      annotations: RO,
      inputSchema: {},
    },
    () =>
      guard(ctx, "get_training_state", async () => {
        const state = parseTrainingState(
          must(await db.client.rpc("coach_state", { p_user: db.ownerId }), "coach_state"),
        );
        const visible = await visibleExerciseIds(db, exerciseIdsIn(state));
        return jsonResult({
          data: withoutHiddenExercises(state, (id) => !visible.has(id)),
          metadata: { note: TRAINING_STATE_READING },
        });
      }),
  );
}
