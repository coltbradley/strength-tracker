// The fuel and protein rules as the coach reads them (ST-130, TP-11;
// training-picture spec 5.2, 6.2, 6.3 and 6.5).
//
//   get_fuelling   coach_fuel(db.ownerId)         the last long runs' g/h and gut
//                                                 tap, and the gut-training
//                                                 target when one is active (an
//                                                 allowed action);
//                  fuel_under_fuelling(...)       the under-fuelling count and
//                                                 whether it may be recorded;
//                  protein_target(..., true)      the protein range at the latest
//                                                 bodyweight the model may see.
//
// A read. Every number is computed in Postgres from the catalogue's
// parameters; this tool passes the caller and returns the answers whole.
// What a model may not read is withheld in SQL (data_origin_policy): all three
// are model reads. Scoped to db.ownerId: the service role bypasses RLS, and
// each function filters every read on the p_user it is given (and refuses a
// signed-in caller asking about someone else).
//
// Reviewed against supabase/functions/coach/lib/disabledTools.ts: read-only,
// names no exercise and writes nothing, so it stays on for the in-app coach.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { guard, jsonResult, type RequestContext } from "../lib/errors.ts";

const RO = { readOnlyHint: true, destructiveHint: false, openWorldHint: false } as const;

export const FUELLING_READING =
  "Numbers come from the engine. The gut-training target is an allowed action: choose " +
  "gut_training.next or the hold beside it and never write another g/h. 'not_reported' is a " +
  "blank, never zero; 'withheld' means a run's data source is not cleared to reach you, so its " +
  "g/h (and anything built on it) is not shown. Under-fuelling is an observation, never a gate: " +
  "the engine records it in your observations at most once per its repeat window, and status " +
  "says why it is not due; say it once, with its tag. Protein is shown, never tracked: give the " +
  "range when asked or when a strength block starts, and never name protein as the cause of a " +
  "stall. Calorie counting, macro tracking, food diaries and protein logging are refused " +
  "(nutrition.no_tracking).";

export function registerGetFuelling(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_fuelling",
    {
      title: "Get fuelling",
      description:
        "The athlete's fuelling and protein as the rules read them: the last long runs (carbohydrate " +
        "g/h, total and gut symptoms 0-3, or not_reported), the gut-training target for the next long " +
        "run when an A race of 42.2 km or more is within 6 weeks (fuel.gut_training: steps by the " +
        "latest gut tap, capped by the race plan's g/h, else 90), the under-fuelling count over the " +
        "last runs of 2 h or more (fuel.under_fuelling), and the protein range in g/kg and grams at " +
        "the latest bodyweight (protein.target). Each rule carries its tag, source, population and " +
        "risk. " + FUELLING_READING,
      annotations: RO,
      inputSchema: {},
    },
    () =>
      guard(ctx, "get_fuelling", async () => {
        const [fuel, underFuelling, protein] = await Promise.all([
          db.client.rpc("coach_fuel", { p_user: db.ownerId }).then((r) => must(r, "coach_fuel")),
          db.client.rpc("fuel_under_fuelling", { p_user: db.ownerId }).then((r) => must(r, "fuel_under_fuelling")),
          db.client.rpc("protein_target", { p_user: db.ownerId, p_model_read: true })
            .then((r) => must(r, "protein_target")),
        ]);
        return jsonResult({
          data: { fuel, under_fuelling: underFuelling, protein },
          metadata: { note: FUELLING_READING },
        });
      }),
  );
}
