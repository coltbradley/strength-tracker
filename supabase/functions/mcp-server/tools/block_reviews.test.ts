// ST-52 block reviews. What the evidence holds, what a review may cite and
// which proposals it may name are Postgres's, proven in scripts/validate-db.mjs.
// Here: each tool asks for the caller's own window, stores the server's
// provenance, and hands the database's refusals back in words.
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetBlockReview, registerReviewBlock } from "./block_reviews.ts";

const PHASE = "aaaaaaaa-0000-4000-8000-000000000001";
const SHA = "a".repeat(64);
const REVIEW = { phase_id: PHASE, evidence_sha256: SHA, explanation: "Squat reps went up.", evidence_ids: ["rpe", "rpe", "plan"] };
const EPHEMERAL = { requestId: "t", ephemeral: true, promptVersion: "2026-12-25.1", modelId: "claude-test" };

Deno.test("ST-52 get_block_review: a phase asks for the caller's evidence", async () => {
  const draft = { evidence: { missing: [] }, evidence_ids: ["plan"], evidence_sha256: SHA };
  const t = toolHarness(registerGetBlockReview, "get_block_review", {}, TEST_USER, undefined, {
    rpc: { block_review_draft: () => ({ data: draft }) },
  });
  assertEquals(payload(await t.run({ phase_id: PHASE })).data, draft);
  assertEquals(t.rpcCalls, [{
    name: "block_review_draft",
    args: { p_user: TEST_USER, p_phase_id: PHASE, p_from: null, p_to: null },
  }]);
});

Deno.test("ST-52 get_block_review: no arguments lists the caller's filed reviews", async () => {
  const t = toolHarness(registerGetBlockReview, "get_block_review", { block_reviews: [{ id: "r" }] });
  assertEquals(payload(await t.run({})).data, { reviews: [{ id: "r" }] });
  assertEquals(t.calls[0].filters.some((f) => f.includes("user_id") && f.includes(TEST_USER)), true, "owner scoped");
  assertEquals(t.rpcCalls, []);
});

Deno.test("ST-52 both tools refuse half a window before asking the database", async () => {
  for (const args of [{ from: "2026-11-01" }, { to: "2026-11-01" }, { phase_id: PHASE, to: "2026-11-01" }, { from: "nope", to: "2026-11-01" }]) {
    const read = toolHarness(registerGetBlockReview, "get_block_review", {});
    assertEquals((await read.run(args)).isError, true, JSON.stringify(args));
    const { phase_id: _, ...rest } = REVIEW;
    const write = toolHarness(registerReviewBlock, "review_block", {});
    assertEquals((await write.run({ ...rest, ...args })).isError, true, JSON.stringify(args));
    assertEquals([...read.rpcCalls, ...write.rpcCalls], []);
  }
});

Deno.test("ST-52 review_block: files under the caller with the server's provenance, and writes nothing else", async () => {
  const t = toolHarness(registerReviewBlock, "review_block", {}, TEST_USER, EPHEMERAL, {
    rpc: { file_block_review: () => ({ data: { review_id: "r", already_filed: false } }) },
  });
  const out = payload(await t.run({ ...REVIEW, proposals: [{ kind: "season", id: PHASE.toUpperCase() }] }));
  assertEquals(out.data, { review_id: "r", already_filed: false });
  const args = t.rpcCalls.find((c) => c.name === "file_block_review")!.args as Record<string, unknown>;
  assertEquals([args.p_user, args.p_phase_id, args.p_evidence_sha256, args.p_cited], [TEST_USER, PHASE, SHA, ["rpe", "plan"]]);
  assertEquals(args.p_proposal_refs, [{ kind: "season", id: PHASE }]);
  assertEquals([args.p_state_version, args.p_prompt_version, args.p_model_id], [1, "2026-12-25.1", "claude-test"]);
  assertEquals(/^[0-9a-f]{64}$/.test(String(args.p_state_doc_sha256)), true);
  assertEquals(t.calls.filter((q) => q.insert || q.update || q.deleted), []);
});

Deno.test("ST-52 review_block: the database's refusal goes back in its own words", async () => {
  for (const [code, message] of [["55000", "the evidence changed since it was read"], ["22023", "a review cites 1 to 20 ids"],
    ["54000", "the athlete already has 2 block reviews waiting"]]) {
    const t = toolHarness(registerReviewBlock, "review_block", {}, TEST_USER, undefined, {
      rpc: { file_block_review: () => ({ error: { code, message, hint: "Nothing was written." } }) },
    });
    const r = await t.run(REVIEW);
    assertEquals(r.isError, true);
    assertStringIncludes(r.content[0].text, message);
  }
});
