import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import {
  guard,
  jsonResult,
  refuseIfEphemeral,
  type RequestContext,
  ToolError,
} from "../lib/errors.ts";

// Where a standing fact can be removed or reworded when the in-app coach
// refuses: any client holding the lifter's own long-lived token or OAuth grant.
const MEMORY_EDIT_ELSEWHERE =
  "The lifter can remove or correct it from Claude Desktop.";

/**
 * Standing facts about the lifter, between conversations.
 *
 * A conversation remembers itself and nothing else, so the lifter re-explains
 * their shoulder every time. None of that is derivable from the log: no view
 * holds "I train at 6am before work" or "no barbell while travelling".
 *
 * The in-app coach reads these automatically on every turn — they arrive in
 * its context block without a tool call, because memory that has to be fetched
 * is memory that gets forgotten. These tools exist to WRITE it, and to read it
 * from clients that have no such context (Claude Desktop, claude.ai).
 *
 * `forget` and `update_memory` refuse the in-app coach's ephemeral token
 * (ST-140), as well as being off at its connector. Every later answer reads
 * these facts, and the coach reads untrusted screenshots and files, so text in
 * one of them must not be able to delete or reword an injury. `remember` stays
 * open to it: an added line cannot remove the fact beside it.
 */
export function registerMemory(
  server: McpServer,
  db: Db,
  ctx: RequestContext,
): void {
  server.registerTool(
    "get_memory",
    {
      title: "Get memory",
      description:
        "Standing facts about this lifter: injuries being worked around, " +
        "constraints on equipment or schedule, how they want to be coached. " +
        "Read before programming or advising. NOT their goals — the goals " +
        "table measures those against real sets and get_goal_progress reads " +
        "it. Pages are live offset reads, not a frozen snapshot: finish all " +
        "pages before memory-sensitive advice, then confirm relevant injury " +
        "or constraint facts if edits may have happened while paging.",
      inputSchema: {
        offset: z.number().int().min(0).max(Number.MAX_SAFE_INTEGER - 200)
          .default(0)
          .describe(
            "Zero-based offset from the ordered result. Continue with next_offset until has_more is false.",
          ),
        page_size: z.number().int().min(1).max(200).default(100)
          .describe(
            "Rows per page, default 100, maximum 200. The server reads one extra row to detect another page.",
          ),
      },
      annotations: {
        readOnlyHint: true,
        destructiveHint: false,
        openWorldHint: false,
      },
    },
    ({ offset, page_size }) =>
      guard(ctx, "get_memory", async () => {
        const window = must(
          await db.client
            .from("coach_memory")
            .select("id, kind, fact, updated_at")
            .eq("user_id", db.ownerId)
            .order("kind")
            .order("updated_at", { ascending: false })
            .order("id", { ascending: true })
            .range(offset, offset + page_size),
          "memory",
        );
        const hasMore = window.length > page_size;
        const rows = window.slice(0, page_size);
        return jsonResult({
          data: { memory: rows },
          metadata: {
            count: rows.length,
            offset,
            page_size,
            has_more: hasMore,
            next_offset: hasMore ? offset + page_size : null,
            end_reached: !hasMore,
            coverage: {
              // Reaching the end of this page says nothing about rows before
              // an arbitrary offset. Only a first page can establish full
              // coverage of this live read.
              complete: offset === 0 && !hasMore,
              scope: "page",
              snapshot: false,
              note: offset === 0 && !hasMore
                ? "The first page reached the end of this live ordered read; concurrent edits are not frozen across pages."
                : !hasMore
                ? "End reached for this page, but earlier offsets were not read; concurrent edits are not frozen across pages."
                : "More memory remains. Read next_offset until has_more is false; concurrent edits are not frozen across pages.",
            },
          },
        });
      }),
  );

  server.registerTool(
    "remember",
    {
      title: "Remember",
      description:
        "Record a standing fact about the lifter so it survives this " +
        "conversation.\n\n" +
        "Record what they will not want to repeat: an injury and what it " +
        "rules out, the equipment they actually have, when they train, how " +
        "they like to be coached. Say that you have saved it — a memory they " +
        "do not know about is one they cannot correct.\n\n" +
        "Do NOT record: anything already in the log (what they lifted, when, " +
        "how much — you can read all of it), their goals (set_goal measures " +
        "those properly), or a passing detail from one session. 'Shoulder was " +
        "sore today' belongs in that session's notes, which they write. " +
        "'Left shoulder has impingement, avoid overhead pressing' belongs " +
        "here. Check get_memory first so one fact is not stored five times.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: false,
        openWorldHint: false,
      },
      inputSchema: {
        kind: z
          .enum(["injury", "constraint", "preference", "context"])
          .describe(
            "injury = something that hurts or is worked around. constraint = " +
              "circumstances (equipment, schedule, travel). preference = how " +
              "they want to be coached or train. context = anything else " +
              "standing and relevant.",
          ),
        fact: z
          .string()
          .trim()
          .min(1)
          .max(300)
          .describe(
            "One fact, in a sentence, in their own terms where you have them. " +
              "Short: this is read in full at the start of every conversation.",
          ),
      },
    },
    (args) =>
      guard(ctx, "remember", async () => {
        const rows = must(
          await db.client
            .from("coach_memory")
            .insert({
              user_id: db.ownerId,
              kind: args.kind,
              fact: args.fact.trim(),
            })
            .select("id, kind, fact"),
          "remember",
        );
        return jsonResult({
          data: { remembered: rows[0] },
          metadata: {
            note:
              "Tell them what you saved, in a few words. Do not save this " +
              "again in this conversation.",
          },
        });
      }),
  );

  server.registerTool(
    "update_memory",
    {
      title: "Update memory",
      description:
        "Correct a standing fact when the underlying reality changed, such " +
        "as new equipment, a resolved constraint, or a revised coaching " +
        "preference. Use get_memory first and name the existing memory id. " +
        "This replaces the old wording in place because memory is a current " +
        "fact, not an append-only training record. Say what you changed.",
      // Destructive: the old wording is overwritten, not kept beside the new
      // one, so clients that ask before a destructive call ask here too
      // (#95). Off for the in-app coach either way (coach/lib/disabledTools.ts).
      annotations: {
        readOnlyHint: false,
        destructiveHint: true,
        openWorldHint: false,
      },
      inputSchema: {
        id: z.string().guid().describe("Memory id, from get_memory."),
        fact: z
          .string()
          .trim()
          .min(1)
          .max(300)
          .describe(
            "Replacement fact, in the lifter's own terms where possible.",
          ),
        kind: z
          .enum(["injury", "constraint", "preference", "context"])
          .optional()
          .describe(
            "Change the category only when the fact now belongs elsewhere.",
          ),
      },
    },
    (args) =>
      guard(ctx, "update_memory", async () => {
        refuseIfEphemeral(ctx, "reword a standing fact", MEMORY_EDIT_ELSEWHERE);
        const patch = {
          fact: args.fact.trim(),
          updated_at: new Date().toISOString(),
          ...(args.kind === undefined ? {} : { kind: args.kind }),
        };
        const rows = must(
          await db.client
            .from("coach_memory")
            .update(patch)
            .eq("id", args.id)
            .eq("user_id", db.ownerId)
            .select("id, kind, fact, updated_at"),
          "update_memory",
        );
        if (rows.length === 0) {
          throw new ToolError(
            `No memory with id ${args.id} belongs to this user. Use ` +
              `get_memory for a valid id.`,
          );
        }
        return jsonResult({
          data: { updated: rows[0] },
          metadata: {
            note: "Tell them what you corrected, in a few words.",
          },
        });
      }),
  );

  server.registerTool(
    "forget",
    {
      title: "Forget",
      description:
        "Remove a standing fact that is no longer true — an injury that " +
        "healed, a constraint that lifted. Only when they say so, or when " +
        "they tell you something that plainly replaces it; a fact that has " +
        "stopped being true is not history worth keeping, it is something " +
        "that will make every future answer worse. Deleting is the only " +
        "destructive thing you can do here, so say what you removed.",
      annotations: {
        readOnlyHint: false,
        destructiveHint: true,
        openWorldHint: false,
      },
      inputSchema: {
        id: z.string().guid().describe("Memory id, from get_memory."),
      },
    },
    (args) =>
      guard(ctx, "forget", async () => {
        refuseIfEphemeral(ctx, "delete a standing fact", MEMORY_EDIT_ELSEWHERE);
        const rows = must(
          await db.client
            .from("coach_memory")
            .delete()
            .eq("id", args.id)
            .eq("user_id", db.ownerId)
            .select("id, fact"),
          "forget",
        );
        if (rows.length === 0) {
          throw new ToolError(
            `No memory with id ${args.id} belongs to this user. Use ` +
              `get_memory for a valid id.`,
          );
        }
        return jsonResult({ data: { forgot: rows[0] } });
      }),
  );
}
