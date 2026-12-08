// Delete a program (its planned workouts and prescriptions cascade).
// Logged training data is never touched: sessions/sets survive with their
// planned_workout_id / prescription_id nulled by the FKs. Unconfirmed
// programs delete freely (a bad parse is routine); confirmed programs
// require the explicit flag after user approval in chat.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import {
  guard,
  jsonResult,
  refuseIfEphemeral,
  ToolError,
  type RequestContext,
} from "../lib/errors.ts";

export function registerDeleteProgram(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "delete_program",
    {
      title: "Delete program",
      description:
        "Delete a program and its planned workouts/prescriptions. Logged " +
        "sessions and sets are NEVER touched (their links to the plan are " +
        "nulled). Unconfirmed programs delete freely; deleting a CONFIRMED " +
        "program requires confirm_delete_confirmed=true, only after the user " +
        "explicitly approved it in chat. Find ids via the program list " +
        "returned by upsert_program/confirm_program, or ask the user.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: true,
        openWorldHint: false,
      },
      inputSchema: {
        program_id: z.string().guid().describe("The program's id."),
        confirm_delete_confirmed: z
          .boolean()
          .default(false)
          .describe(
            "Must be true to delete a CONFIRMED program. Set only after the " +
              "user approved the deletion in chat.",
          ),
      },
    },
    (args) =>
      guard(ctx, "delete_program", async () => {
        const rows = must(
          await db.client
            .from("programs")
            .select("id, name, confirmed_at")
            .eq("user_id", db.ownerId)
            .eq("id", args.program_id)
            .is("discarded_at", null),
          "program lookup",
        ) as { id: string; name: string; confirmed_at: string | null }[];
        if (rows.length === 0) {
          throw new ToolError(`No program with id ${args.program_id}.`);
        }
        const program = rows[0];
        if (program.confirmed_at !== null) {
          refuseIfEphemeral(ctx, "delete a confirmed plan");
        }
        if (program.confirmed_at !== null && !args.confirm_delete_confirmed) {
          throw new ToolError(
            `'${program.name}' is CONFIRMED — the active plan. Ask the user ` +
              "to approve the deletion, then retry with " +
              "confirm_delete_confirmed=true.",
          );
        }
        // Soft delete, matching sessions. This is the one table a model can
        // write, and it used to be the only one with no undo — in a codebase
        // whose whole principle is that the record survives. The row and its
        // workouts and prescriptions stay in Postgres; v_plan_workouts joins
        // through to programs, so they leave the calendar immediately.
        let discard = db.client
          .from("programs")
          .update({ discarded_at: new Date().toISOString() })
          .eq("user_id", db.ownerId)
          .eq("id", args.program_id)
          .is("discarded_at", null);
        // The decision above was taken on the program as read. A draft is
        // discarded only while it is still a draft: if a confirm commits in
        // between (ST-191), this matches nothing instead of taking a live plan
        // off the calendar without the flag. One statement, so Postgres
        // re-checks the filter under the row lock the UPDATE takes.
        if (program.confirmed_at === null) {
          discard = discard.is("confirmed_at", null);
        }
        const { data: discarded, error } = await discard.select("id");
        if (error) throw new Error(`delete program: ${error.message}`);
        if (!discarded || discarded.length === 0) {
          throw new ToolError(
            `'${program.name}' changed after it was looked up: it was ` +
              "confirmed or deleted in the meantime, so nothing was deleted. " +
              "Call list_programs to see where it stands; if it is now " +
              "confirmed, deleting it needs the user's approval and " +
              "confirm_delete_confirmed=true.",
          );
        }
        return jsonResult({
          deleted: true,
          program_id: program.id,
          name: program.name,
          was_confirmed: program.confirmed_at !== null,
          note:
            "Removed from the plan. Logged sessions and sets are untouched. " +
            "This is a soft delete: the program is still in the database and " +
            "can be restored from SQL, so tell the user it is recoverable " +
            "rather than gone.",
        });
      }),
  );
}
