import { assert, assertEquals, assertNotEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert@^1";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import type { RequestContext } from "../lib/errors.ts";
import { payload, TEST_USER, type ToolResult, toolHarness } from "../lib/testing.ts";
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

// ---------------------------------------------------------------------------
// BE-043 (ST-38): a retry after an ambiguous failure must not file the report
// twice, and separate reports must never be merged. The key is an explicit
// operation_id, unique per owner in the database (feedback_operation_unique,
// migration 20261209200000); there is no fuzzy or title-based suppression.

interface FeedbackRow {
  id: string;
  user_id: string;
  kind: string;
  title: string;
  detail: string | null;
  context: string | null;
  source: string;
  operation_id: string | null;
  created_at: string;
}

const OPERATION_CONFLICT =
  'duplicate key value violates unique constraint "feedback_operation_unique"';

/**
 * A stateful fake of public.feedback behind PostgREST. Inserts are kept, and
 * feedback_operation_unique (user_id, operation_id) is enforced as Postgres
 * does it: a repeat answers 23505, and NULL keys never collide. A select
 * filters by its eq() calls and records them in `reads`. `failInsert` answers
 * the next insert with the given error instead.
 */
function feedbackTable() {
  const rows: FeedbackRow[] = [];
  const reads: string[][] = [];
  const state: { failInsert: { code: string; message: string } | null } = { failInsert: null };
  const client = {
    from(table: string) {
      assertEquals(table, "feedback");
      const op: { insert?: Record<string, unknown>; single: boolean; filters: [string, unknown][] } = {
        single: false,
        filters: [],
      };
      const answer = () => {
        if (op.insert !== undefined) {
          if (state.failInsert !== null) {
            const error = state.failInsert;
            state.failInsert = null;
            return { data: null, error };
          }
          // A key PostgREST is not sent is NULL, as is an explicit null.
          const row = { ...op.insert, operation_id: op.insert.operation_id ?? null } as unknown as FeedbackRow;
          if (
            row.operation_id !== null &&
            rows.some((r) => r.user_id === row.user_id && r.operation_id === row.operation_id)
          ) {
            return {
              data: null,
              error: {
                code: "23505",
                message: OPERATION_CONFLICT,
                details: `Key (user_id, operation_id)=(${row.user_id}, ${row.operation_id}) already exists.`,
              },
            };
          }
          const stored = { ...row, id: crypto.randomUUID(), created_at: new Date().toISOString() };
          rows.push(stored);
          return { data: [{ id: stored.id, created_at: stored.created_at }], error: null };
        }
        reads.push(op.filters.map(([c, v]) => `${c}=${v}`));
        const hits = rows.filter((r) =>
          op.filters.every(([c, v]) => (r as unknown as Record<string, unknown>)[c] === v)
        );
        return { data: op.single ? hits[0] ?? null : hits, error: null };
      };
      const q = {
        insert(row: Record<string, unknown>) {
          op.insert = row;
          return q;
        },
        select(_columns: string) {
          return q;
        },
        eq(column: string, value: unknown) {
          op.filters.push([column, value]);
          return q;
        },
        maybeSingle() {
          op.single = true;
          return q;
        },
        then<R>(resolve: (r: { data: unknown; error: unknown }) => R) {
          return Promise.resolve(answer()).then(resolve);
        },
      };
      return q;
    },
  };
  return { rows, reads, state, client };
}

/** submit_feedback as one owner, against `table`, parsed through its own schema. */
function submitAs(
  table: ReturnType<typeof feedbackTable>,
  ownerId: string,
  ctx: RequestContext = { requestId: "test-request" },
) {
  const reg: {
    schema?: z.ZodTypeAny;
    handler?: (args: Record<string, unknown>) => Promise<ToolResult>;
  } = {};
  const server = {
    registerTool(
      name: string,
      config: { inputSchema: z.ZodRawShape },
      fn: (args: Record<string, unknown>) => Promise<ToolResult>,
    ) {
      if (name !== "submit_feedback") return;
      reg.schema = z.object(config.inputSchema);
      reg.handler = fn;
    },
  };
  registerFeedback(
    server as unknown as Parameters<typeof registerFeedback>[0],
    { client: table.client, ownerId } as unknown as Db,
    ctx,
  );
  return async (args: Record<string, unknown>) =>
    await reg.handler!(reg.schema!.parse(args) as Record<string, unknown>);
}

const OP_A = "38000000-0000-4000-8000-0000000000a1";
const OP_B = "38000000-0000-4000-8000-0000000000b2";
const OTHER_OWNER = "38000000-0000-4000-8000-00000000beef";

Deno.test("BE-043: an identical operation_id replay returns the same feedback id", async () => {
  const table = feedbackTable();
  const submit = submitAs(table, TEST_USER);
  const report = {
    kind: "data_gap",
    title: "Cannot express AMRAP sets",
    detail: "The coach wrote 3x5 + AMRAP.",
    context: "Parsing a coach screenshot.",
    operation_id: OP_A,
  };
  const first = payload(await submit(report));
  const retry = payload(await submit(report));
  assertEquals(table.rows.length, 1, "the retry filed nothing new");
  assertEquals(retry.data.id, first.data.id);
  assertEquals([first.data.replayed, retry.data.replayed], [false, true]);
  assertEquals(retry.data.operation_id, OP_A);
  assertEquals(retry.data.created_at, table.rows[0].created_at);
  // The replay read this owner's row for this key, and nothing else.
  assertEquals(table.reads, [[`user_id=${TEST_USER}`, `operation_id=${OP_A}`]]);
});

Deno.test("BE-043: a replay with the optional fields left out matches the stored nulls", async () => {
  const table = feedbackTable();
  const submit = submitAs(table, TEST_USER);
  const report = { kind: "bug", title: "Rest tone fired twice", operation_id: OP_A };
  const first = payload(await submit(report));
  const retry = payload(await submit(report));
  assertEquals(table.rows.length, 1);
  assertEquals(retry.data.id, first.data.id);
  assertEquals(retry.data.replayed, true);
});

Deno.test("BE-043: separate reports without operation_id both survive, same title included", async () => {
  const table = feedbackTable();
  const submit = submitAs(table, TEST_USER);
  const a = payload(await submit({ kind: "bug", title: "Rest timer skipped" }));
  const b = payload(await submit({ kind: "bug", title: "Rest timer skipped" }));
  assertEquals(table.rows.length, 2, "no title suppression");
  assertNotEquals(a.data.id, b.data.id);
  assertEquals(table.reads.length, 0, "a keyless report never looks for an earlier one");
});

Deno.test("BE-043: separate reports with different operation_ids both survive", async () => {
  const table = feedbackTable();
  const submit = submitAs(table, TEST_USER);
  const report = { kind: "feature", title: "Log tempo per set" };
  const a = payload(await submit({ ...report, operation_id: OP_A }));
  const b = payload(await submit({ ...report, operation_id: OP_B }));
  assertEquals(table.rows.length, 2);
  assertNotEquals(a.data.id, b.data.id);
  assertEquals([a.data.replayed, b.data.replayed], [false, false]);
});

Deno.test("BE-043: reusing an operation_id for a different report is refused, not merged", async () => {
  const table = feedbackTable();
  const submit = submitAs(table, TEST_USER);
  await submit({ kind: "bug", title: "First report", detail: "one", operation_id: OP_A });
  for (
    const different of [
      { kind: "bug", title: "Second report", detail: "one" },
      { kind: "feature", title: "First report", detail: "one" },
      { kind: "bug", title: "First report", detail: "two" },
      { kind: "bug", title: "First report", detail: "one", context: "added later" },
    ]
  ) {
    const res = await submit({ ...different, operation_id: OP_A });
    assertEquals(res.isError, true, JSON.stringify(different));
    assertStringIncludes(res.content[0].text, "new operation_id");
  }
  assertEquals(table.rows.length, 1);
  assertEquals(table.rows[0].title, "First report");
});

Deno.test("BE-043: the same operation_id from two owners files two rows, each replay its own", async () => {
  const table = feedbackTable();
  const mine = submitAs(table, TEST_USER);
  const theirs = submitAs(table, OTHER_OWNER);
  const report = { kind: "question", title: "Should deloads be automatic?", operation_id: OP_A };
  const a = payload(await mine(report));
  const b = payload(await theirs(report));
  assertEquals(table.rows.length, 2);
  assertNotEquals(a.data.id, b.data.id);
  assertEquals(table.rows.map((r) => r.user_id), [TEST_USER, OTHER_OWNER]);
  assertEquals(payload(await mine(report)).data.id, a.data.id);
  assertEquals(payload(await theirs(report)).data.id, b.data.id);
  // The other owner using my key for a different report is just their report.
  const c = payload(await theirs({ ...report, operation_id: OP_B }));
  const d = payload(await mine({ kind: "bug", title: "Unrelated", operation_id: OP_B }));
  assertEquals([c.data.replayed, d.data.replayed], [false, false]);
  assertEquals(table.rows.length, 4);
  for (const read of table.reads) {
    assert(
      read.includes(`user_id=${TEST_USER}`) || read.includes(`user_id=${OTHER_OWNER}`),
      "every read is owner-scoped",
    );
  }
});

Deno.test("BE-043: the row builder always emits operation_id", async () => {
  const keyless = h();
  await keyless.run({ kind: "bug", title: "Report" });
  const row = keyless.calls[0].insert as Record<string, unknown>;
  assert(Object.hasOwn(row, "operation_id"), "the column is on every row");
  assertEquals(row.operation_id, null);
  assertEquals(row.user_id, TEST_USER);

  const keyed = h();
  await keyed.run({ kind: "bug", title: "Report", operation_id: OP_A });
  assertEquals((keyed.calls[0].insert as Record<string, unknown>).operation_id, OP_A);
});

Deno.test("BE-043: a non-UUID operation_id is rejected before storage", async () => {
  const t = h();
  await assertRejects(
    () => t.run({ kind: "bug", title: "Report", operation_id: "retry-1" }),
    Error,
  );
  assertEquals(t.calls.length, 0);
});

Deno.test("BE-043: a database error other than the key conflict is reported, never replayed", async () => {
  for (
    const error of [
      { code: "23514", message: 'new row violates check constraint "feedback_title_check"' },
      { code: "23505", message: 'duplicate key value violates unique constraint "feedback_pkey"' },
    ]
  ) {
    const table = feedbackTable();
    const submit = submitAs(table, TEST_USER);
    table.state.failInsert = error;
    const res = await submit({ kind: "bug", title: "Report", operation_id: OP_A });
    assertEquals(res.isError, true, error.message);
    assertStringIncludes(res.content[0].text, "Unexpected server error");
    assertEquals(table.reads.length, 0, "no lookup for a conflict that is not the operation key");
  }
});

Deno.test("BE-043: a key conflict with no row to replay is an error, never a made-up id", async () => {
  const table = feedbackTable();
  const submit = submitAs(table, TEST_USER);
  table.state.failInsert = { code: "23505", message: OPERATION_CONFLICT };
  const res = await submit({ kind: "bug", title: "Report", operation_id: OP_A });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "Unexpected server error");
  assertEquals(table.reads, [[`user_id=${TEST_USER}`, `operation_id=${OP_A}`]]);
});
