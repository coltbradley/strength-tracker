// What an exercise costs this athlete, in words (ST-52 P3;
// docs/superpowers/specs/2026-12-09-block-review-and-proposals.md 3.5).
//
//   propose_cost_label   an unconfirmed exercise_cost_labels row. The table's
//                        trigger refuses a confirmation from anything but the
//                        athlete's own session, so there is no confirm tool.
//
// Labels in force are read with get_exercise_notes and beside suggest_trim's
// answer (costLabels). They are words for a conversation: nothing here or in
// SQL turns one into a load, a recovery time or an order.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must, requireExercise } from "../lib/db.ts";
import { dbRefusal, guard, jsonResult, OPEN_PROPOSALS_FULL, type RequestContext, ToolError } from "../lib/errors.ts";
import { proposalProvenance } from "../lib/provenance.ts";
import { trimmedText } from "../lib/writeValidation.ts";

const LEVEL = z.enum(["low", "moderate", "high"]).optional();
const COLUMNS = "local_cost, systemic_cost, eccentric_cost, note";

export const COST_LABEL_NOTE =
  "cost_labels are the athlete's own words for what a movement costs them (low, moderate or high; null is not said). " +
  "Quote them as words. Never turn one into a load, a number of rest days or a score.";

/** The caller's labels in force, for these exercises or all of them. */
export async function costLabels(db: Db, exerciseIds?: readonly string[]): Promise<unknown[]> {
  if (exerciseIds?.length === 0) return [];
  let q = db.client.from("v_exercise_cost_labels").select(`exercise_id, ${COLUMNS}`).eq("user_id", db.ownerId);
  if (exerciseIds) q = q.in("exercise_id", [...exerciseIds]);
  return must(await q.order("exercise_id", { ascending: true }), "cost labels");
}

export function registerProposeCostLabel(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "propose_cost_label",
    {
      title: "Propose cost label",
      description:
        "Propose, in words, what one exercise costs the athlete, from what they TOLD you or logged in their notes: " +
        "local (the muscles it works), systemic (tired all over) and eccentric (sore for days after). Pass only the " +
        "ones they spoke to, and say in note what they said. Never infer a label from numbers or from what an exercise " +
        "usually does to people. It is a proposal: it is not their label until they confirm it in the app, and " +
        "confirming replaces the current one. A label never changes a load, a rest time or a plan.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        exercise_id: z.string().describe("Exercise id (use search_exercises to find it)."),
        local: LEVEL,
        systemic: LEVEL,
        eccentric: LEVEL,
        note: trimmedText(300, "note").describe("What the athlete said, in a sentence."),
      },
    },
    (args) =>
      guard(ctx, "propose_cost_label", async () => {
        const label = { local_cost: args.local ?? null, systemic_cost: args.systemic ?? null, eccentric_cost: args.eccentric ?? null };
        if (Object.values(label).every((v) => v === null)) {
          throw new ToolError("Say at least one of local, systemic and eccentric: the ones the athlete spoke to.");
        }
        const exercise = await requireExercise(db, args.exercise_id);
        const [waiting] = must(
          await db.client.from("exercise_cost_labels").select(`id, ${COLUMNS}`)
            .eq("user_id", db.ownerId).eq("exercise_id", args.exercise_id)
            .is("confirmed_at", null).is("dismissed_at", null),
          "waiting cost label",
        ) as unknown as ({ id: string; note: string | null } & typeof label)[];
        const same = waiting !== undefined && waiting.local_cost === label.local_cost &&
          waiting.systemic_cost === label.systemic_cost && waiting.eccentric_cost === label.eccentric_cost;
        if (waiting !== undefined && !same) {
          throw new ToolError(
            `A different cost label for ${exercise.name} is already waiting for the athlete. Ask them to confirm or dismiss it in the app first.`,
          );
        }
        const id = same ? waiting.id : crypto.randomUUID();
        if (!same) {
          const provenance = await proposalProvenance(db, ctx);
          const inserted = await db.client.from("exercise_cost_labels").insert({
            id,
            user_id: db.ownerId,
            exercise_id: args.exercise_id,
            ...label,
            note: args.note,
            proposed_by: "coach",
            confirmed_at: null,
            ...provenance.columns,
          }).select("id");
          if (inserted.error) throw dbRefusal(inserted.error, "This cost label", [OPEN_PROPOSALS_FULL]);
        }
        return jsonResult({
          data: { proposal: { cost_label_id: id, status: "proposed_unconfirmed", exercise_id: args.exercise_id, exercise: exercise.name, ...label } },
          metadata: {
            already_proposed: same,
            note: "Proposed, NOT confirmed. It is not the athlete's label until they confirm it in the app; you cannot confirm it.",
          },
        });
      }),
  );
}
