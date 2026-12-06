import { assertEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert@^1";
import type { RequestContext } from "../lib/errors.ts";
import { payload, toolHarness } from "../lib/testing.ts";
import {
  FEEDBACK_CONTEXT_MAX_CHARS,
  FEEDBACK_DETAIL_MAX_CHARS,
  registerFeedback,
} from "./feedback.ts";

const h = (ctx: RequestContext = { requestId: "test-request" }) =>
  toolHarness(registerFeedback, "submit_feedback", {}, undefined, ctx);

Deno.test("BE-040: detail and context limits reject before storage", async () => {
  const t = h();
  await assertRejects(
    () => t.run({ kind: "bug", title: "Report", detail: "d".repeat(FEEDBACK_DETAIL_MAX_CHARS + 1) }),
    Error,
  );
  await assertRejects(
    () => t.run({ kind: "bug", title: "Report", context: "c".repeat(FEEDBACK_CONTEXT_MAX_CHARS + 1) }),
    Error,
  );
  assertEquals(t.calls.length, 0);
});

Deno.test("BE-040: maximum-size detail and context are accepted", async () => {
  const t = h();
  const result = await t.run({
    kind: "question",
    title: "Question",
    detail: "d".repeat(FEEDBACK_DETAIL_MAX_CHARS),
    context: "c".repeat(FEEDBACK_CONTEXT_MAX_CHARS),
  });
  assertEquals(result.isError, undefined);
  const insert = t.calls[0].insert as Record<string, unknown>;
  assertEquals(insert.detail, "d".repeat(FEEDBACK_DETAIL_MAX_CHARS));
  assertEquals(insert.context, "c".repeat(FEEDBACK_CONTEXT_MAX_CHARS));
});

Deno.test("BE-023: blank feedback titles are rejected before storage", async () => {
  const t = h();
  await assertRejects(
    () => t.run({ kind: "bug", title: "   " }),
    Error,
  );
  assertEquals(t.calls.length, 0);
});

Deno.test("BE-041: ordinary MCP submissions use stable MCP provenance", async () => {
  const t = h({ requestId: "test-request", ephemeral: false });
  await t.run({ kind: "bug", title: "Report" });
  const insert = t.calls[0].insert as Record<string, unknown>;
  assertEquals(insert.source, "mcp");
});

Deno.test("BE-041: in-app ephemeral coach submissions have distinct provenance", async () => {
  const t = h({ requestId: "test-request", ephemeral: true });
  await t.run({ kind: "bug", title: "Report" });
  const insert = t.calls[0].insert as Record<string, unknown>;
  assertEquals(insert.source, "in_app_coach");
});

Deno.test("BE-041: list preserves historical Claude and user source labels", async () => {
  const t = toolHarness(registerFeedback, "list_feedback", {
    feedback: [
      { id: "1", source: "claude", title: "Old Claude row" },
      { id: "2", source: "user", title: "Old app row" },
    ],
  });
  const result = payload(await t.run({}));
  assertEquals(result.feedback.map((row: { source: string }) => row.source), [
    "claude",
    "user",
  ]);
  assertStringIncludes(t.calls[0].columns, "source");
});
