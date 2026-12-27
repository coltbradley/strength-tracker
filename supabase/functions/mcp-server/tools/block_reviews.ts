// Block reviews (ST-52; docs/superpowers/specs/2026-12-09-block-review-and-proposals.md
// 3.3, 3.4, 3.7).
//
//   get_block_review   the evidence for one block, computed now, with the ids a
//                      review may cite and its hash; or the reviews already filed.
//   review_block       files a review of evidence the caller has read. The
//                      database computes the evidence again and refuses when it
//                      is not the document that was read, so the explanation
//                      never describes numbers the review does not hold.
//
// A review applies nothing. What it suggests is filed first with the proposal
// tools that already exist, and the review names those rows. There is no
// confirm tool: only the athlete reads or dismisses a review, in the app.
//
// Scoped to db.ownerId: the service role bypasses RLS, and both functions
// filter every read on the p_user they are given.

import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp";
import { z } from "zod";
import { assertIsoDate } from "../lib/dates.ts";
import type { Db } from "../lib/db.ts";
import { must } from "../lib/db.ts";
import { dbRefusal, guard, jsonResult, OPEN_PROPOSALS_FULL, type RequestContext, ToolError } from "../lib/errors.ts";
import { proposalProvenance } from "../lib/provenance.ts";
import { trimmedText } from "../lib/writeValidation.ts";

/** Bad window or argument, no such phase or run, and evidence that moved on: the database's words go back. */
const REFUSALS = ["22023", "P0002", "55000", OPEN_PROPOSALS_FULL];

const READING =
  "Every number was computed from the log. `missing` names every gap: say what is missing, never fill it in. " +
  "An unrated set is unknown, never easy. A withheld run is counted and never measured. Give the counts as " +
  "counts, never as a ratio or a score, and say nothing about physiology beyond what the evidence shows.";

const WINDOW = {
  phase_id: z.string().guid().optional().describe(
    "The phase to review (get_season's phase_id). Omit only for a custom window.",
  ),
  from: z.string().optional().describe(
    "YYYY-MM-DD. With phase_id: the start of an earlier run of that phase, else its latest run is used. " +
      "Without: the custom window's first day.",
  ),
  to: z.string().optional().describe("YYYY-MM-DD, the custom window's last day, at most 112 days in all. Never with phase_id."),
};

function windowArgs(db: Db, args: { phase_id?: string; from?: string; to?: string }) {
  if (args.from !== undefined) assertIsoDate(args.from, "from");
  if (args.to !== undefined) assertIsoDate(args.to, "to");
  if (args.phase_id === undefined && (args.from === undefined || args.to === undefined)) {
    throw new ToolError("Name the phase_id to review, or both from and to for a custom window.");
  }
  if (args.phase_id !== undefined && args.to !== undefined) {
    throw new ToolError("A phase's own run sets its last day: pass phase_id without to.");
  }
  return { p_user: db.ownerId, p_phase_id: args.phase_id ?? null, p_from: args.from ?? null, p_to: args.to ?? null };
}

export function registerGetBlockReview(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "get_block_review",
    {
      title: "Get block review",
      description:
        "Look back at one training block as a whole. With phase_id (or from and to), returns the evidence computed " +
        "now: planned and done as two counts a week, e1RM at the start and end of the block and benchmark reps per " +
        "lift, hard sets, how many sets were rated, running, how they felt, adaptations with their measured " +
        "outcomes, gates, and what is missing; with evidence_ids and evidence_sha256, which review_block needs. " +
        "With no arguments, returns the latest reviews already filed, whose evidence is frozen as of the day each was " +
        "filed. " + READING,
      annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false },
      inputSchema: WINDOW,
    },
    (args) =>
      guard(ctx, "get_block_review", async () => {
        if (args.phase_id === undefined && args.from === undefined && args.to === undefined) {
          const reviews = must(
            await db.client
              .from("block_reviews")
              .select(
                "id, phase_id, window_from, window_to, evidence, explanation, cited_evidence_ids, proposal_refs, " +
                  "created_at, read_at, dismissed_at",
              )
              .eq("user_id", db.ownerId)
              .order("created_at", { ascending: false })
              .limit(3),
            "block reviews",
          );
          return jsonResult({
            data: { reviews },
            metadata: { note: `Frozen when filed, never today's numbers. ${READING}` },
          });
        }
        const answer = await db.client.rpc("block_review_draft", windowArgs(db, args));
        if (answer.error) throw dbRefusal(answer.error, "This review", REFUSALS);
        return jsonResult({ data: must(answer, "block review evidence"), metadata: { note: READING } });
      }),
  );
}

export function registerReviewBlock(server: McpServer, db: Db, ctx: RequestContext): void {
  server.registerTool(
    "review_block",
    {
      title: "File a block review",
      description:
        "File a review of one training block for the athlete to read in the app. Only when they ask for one. First " +
        "call get_block_review for the block; write the explanation from that evidence alone; then pass the same " +
        "window, its evidence_sha256 and the evidence_ids the explanation rests on. The server freezes the evidence " +
        "with it. A review changes NOTHING: to suggest a change, file it first with the tool for it " +
        "(propose_season for a next block with a new lead, primary lifts or gates; propose_phase_change to move to a " +
        "phase already in the season; propose_adjustment or propose_deload for load or volume; upsert_program for a " +
        "draft of the days) and list the ids it returned in proposals. Name progress a benchmark shows in the text; " +
        "do not set a goal for it. At most 2 unread reviews wait at once.",
      annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false },
      inputSchema: {
        ...WINDOW,
        evidence_sha256: z.string().regex(/^[0-9a-f]{64}$/).describe("From get_block_review, for this window."),
        explanation: trimmedText(2000, "explanation"),
        evidence_ids: z.array(z.string().min(1).max(200)).min(1).max(20).describe(
          "The evidence_ids from get_block_review that the explanation rests on.",
        ),
        proposals: z.array(z.object({
          kind: z.enum(["phase_change", "season", "adjustment", "program"]),
          id: z.string().guid(),
        })).max(10).optional().describe("Proposals already filed for this review and still waiting for the athlete."),
      },
    },
    (args) =>
      guard(ctx, "review_block", async () => {
        const window = windowArgs(db, args);
        const provenance = await proposalProvenance(db, ctx);
        const filed = await db.client.rpc("file_block_review", {
          ...window,
          p_evidence_sha256: args.evidence_sha256,
          p_explanation: args.explanation,
          p_cited: [...new Set(args.evidence_ids)],
          p_proposal_refs: (args.proposals ?? []).map((p) => ({ kind: p.kind, id: p.id.toLowerCase() })),
          p_state_doc_sha256: provenance.columns.state_doc_sha256,
          p_state_version: provenance.columns.state_version,
          p_prompt_version: provenance.columns.prompt_version,
          p_model_id: provenance.columns.model_id,
        });
        if (filed.error) throw dbRefusal(filed.error, "This review", REFUSALS);
        return jsonResult({
          data: must(filed, "block review"),
          metadata: {
            provenance_note: provenance.note,
            note: "Filed for the athlete to read. It changed nothing: every proposal it names still waits for their own answer.",
          },
        });
      }),
  );
}
