// ST-114 (clock skew) and ST-71 (what reaches the logs and Sentry) on the
// MCP server's shared paths. No DSN is set, so nothing here touches Sentry;
// the payload is pinned through sentryTags instead.
import { assert, assertEquals, assertInstanceOf } from "jsr:@std/assert@^1";
import { createClient } from "@supabase/supabase-js";
import type { Caller } from "./auth.ts";
import { clockSkewFetch, must } from "./db.ts";
import { DbError, guard, jsonResult, type RequestContext } from "./errors.ts";
import { handleRequestWithCaller } from "./handler.ts";
import {
  captureError,
  currentRequestId,
  isStatementTimeout,
  pgCodeOf,
  scrubMessage,
  sentryException,
  sentryTags,
  withRequestScope,
} from "./sentry.ts";

Deno.env.set("SUPABASE_URL", "https://example.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service-role-not-used-here");
Deno.env.delete("SENTRY_DSN");

const SKEW = JSON.stringify({
  code: "PGRST303",
  details: null,
  hint: null,
  message: "JWT issued at future",
});

function stubFetch(...answers: Array<() => Response>) {
  const calls: string[] = [];
  const impl = ((input: RequestInfo | URL) => {
    calls.push(String(input));
    const next = answers.shift();
    if (!next) throw new Error("unexpected extra request");
    return Promise.resolve(next());
  }) as typeof fetch;
  return { impl, calls };
}

const json = (body: string, status: number) => () =>
  new Response(body, { status, headers: { "content-type": "application/json" } });

async function quietly<T>(fn: () => Promise<T>): Promise<{ out: T; lines: string[] }> {
  const lines: string[] = [];
  const oldLog = console.log;
  const oldError = console.error;
  console.log = console.error = (line: unknown) => lines.push(String(line));
  try {
    return { out: await fn(), lines };
  } finally {
    console.log = oldLog;
    console.error = oldError;
  }
}

Deno.test("ST-114: a skewed read is retried once and succeeds, through the real client", async () => {
  const { impl, calls } = stubFetch(
    json(SKEW, 401),
    json('[{"user_id":"u"}]', 200),
  );
  const client = createClient("https://example.test", "k", {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: clockSkewFetch(impl) },
  });
  const { out, lines } = await quietly(() =>
    withRequestScope({ function: "mcp-server", request_id: "r-1" }, async () =>
      must(await client.from("v_trend_digest").select("user_id"), "trends")
    )
  );
  assertEquals(out, [{ user_id: "u" }]);
  assertEquals(calls.length, 2);
  const retry = lines.map((l) => JSON.parse(l)).find((e) =>
    e.event === "db_clock_skew_retry"
  );
  assertEquals(retry?.request_id, "r-1");
  assertEquals(retry?.path, "/rest/v1/v_trend_digest");
});

Deno.test("ST-114: a persistent skew is one retry, then a coded DbError the guard reports generically", async () => {
  const { impl, calls } = stubFetch(json(SKEW, 401), json(SKEW, 401));
  const client = createClient("https://example.test", "k", {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { fetch: clockSkewFetch(impl) },
  });
  const ctx: RequestContext = { requestId: "r-2" };
  const { out } = await quietly(() =>
    guard(ctx, "get_trends", async () => {
      try {
        must(await client.from("v_trend_digest").select("user_id"), "trends");
      } catch (e) {
        assertInstanceOf(e, DbError);
        assertEquals(e.code, "PGRST303");
        throw e;
      }
      return jsonResult({});
    })
  );
  assertEquals(calls.length, 2);
  assertEquals(out.isError, true);
  assertEquals(ctx.toolError, "trends: JWT issued at future");
});

Deno.test("ST-114: JWT expired is not retried", async () => {
  const { impl, calls } = stubFetch(
    json('{"code":"PGRST303","message":"JWT expired"}', 401),
  );
  const res = await clockSkewFetch(impl)("https://example.test/rest/v1/x");
  assertEquals(res.status, 401);
  assertEquals(calls.length, 1);
});

Deno.test("ST-71: statement timeouts are recognised by code or by wording", () => {
  assertEquals(pgCodeOf(new DbError("x", "57014")), "57014");
  assert(isStatementTimeout(
    new Error("trends: canceling statement due to statement timeout"),
  ));
  assertEquals(pgCodeOf({ message: "boom", code: "23505" }), "23505");
  assertEquals(pgCodeOf(new Error("plain")), undefined);
  assertEquals(pgCodeOf({ code: "not a code", message: "x" }), undefined);
});

Deno.test("ST-71: tags carry the request scope and the pg code, nothing else", async () => {
  const outside = sentryTags(new Error("x"), { tool: "t" });
  assertEquals(outside, { tool: "t" });
  assertEquals(currentRequestId(), undefined);

  const inside = await withRequestScope(
    { function: "coach", request_id: "req-9" },
    async () => {
      await Promise.resolve();
      assertEquals(currentRequestId(), "req-9");
      return sentryTags(new DbError("q: canceling statement due to statement timeout", "57014"), {
        stage: "prior_history",
        user_id: undefined,
      });
    },
  );
  assertEquals(inside, {
    function: "coach",
    request_id: "req-9",
    stage: "prior_history",
    pg_code: "57014",
    statement_timeout: "true",
  });
});

Deno.test("ST-71: concurrent scopes do not leak into each other", async () => {
  const seen = await Promise.all(["a", "b", "c"].map((id) =>
    withRequestScope({ function: "f", request_id: id }, async () => {
      await new Promise((r) => setTimeout(r, id === "a" ? 20 : 1));
      return currentRequestId();
    })
  ));
  assertEquals(seen, ["a", "b", "c"]);
});

Deno.test("ST-71: captureError is a no-op without a DSN", async () => {
  await captureError(new Error("nothing to send"), { request_id: "x" });
});

// Audit D-7: what captureError hands the SDK is sentryException(err), never
// err. These are the shapes Postgres and PostgREST quote input in.
const SECRET = "Sm1th's Private Press";
const everything = (e: Error) =>
  [e.name, e.message, e.stack ?? "", JSON.stringify(e), JSON.stringify(Object.getOwnPropertyNames(e))].join("\n");

Deno.test("D-7: a quoted input value never reaches the captured exception", () => {
  const cases: unknown[] = [
    // must() rethrows `what: message` with the code kept
    new DbError(`exercise lookup: invalid input syntax for type uuid: "${SECRET}"`, "22P02"),
    new Error(`propose season: invalid input value for enum lead: "${SECRET}"`),
    // single quotes (PostgREST schema-cache wording, custom raises)
    new Error(`upsert: could not find '${SECRET}' in the schema cache`),
    // a key or row detail folded into a message
    new Error(`goals: duplicate key value violates unique constraint "goals_user_exercise_key" Key (user_id, name)=(u1, ${SECRET}) already exists`),
    new Error(`insert: new row for relation "sets" violates check constraint "sets_reps_check" Failing row contains (${SECRET}, 3, 100).`),
    // a thrown PostgrestError-shaped object: details and hint must not ride along
    { message: `insert failed for "${SECRET}"`, details: `Failing row contains (${SECRET})`, hint: SECRET, code: "23514" },
    // a thrown string, and an address
    `coach: cannot reach ${SECRET.length} ${"lifter@example.test"} "${SECRET}"`,
  ];
  for (const err of cases) {
    const sent = sentryException(err);
    assertInstanceOf(sent, Error);
    const all = everything(sent);
    assert(!all.includes("Sm1th"), `leaked the value: ${all}`);
    assert(!all.includes("lifter@example.test"), `leaked the address: ${all}`);
    assertEquals(Object.hasOwn(sent, "details"), false);
    assertEquals(Object.hasOwn(sent, "hint"), false);
    assertEquals(sent.cause, undefined);
  }
});

Deno.test("D-7: the scrub keeps what an operator needs: class, wording, schema names, frames", () => {
  class TimeoutError extends Error {
    override name = "TimeoutError";
  }
  const original = new TimeoutError(
    `prior history: duplicate key value violates unique constraint "coach_usage_turn_id_key" on relation "coach_usage" near "${SECRET}"`,
  );
  original.cause = new Error(SECRET);
  const sent = sentryException(original);
  assertEquals(sent.name, "TimeoutError");
  assertEquals(
    sent.message,
    'prior history: duplicate key value violates unique constraint "coach_usage_turn_id_key" on relation "coach_usage" near "…"',
  );
  // The stack is the original's frames under a rebuilt first line.
  const frames = (original.stack ?? "").split("\n").filter((l) => /^\s+at /.test(l));
  assert(frames.length > 0, "the test error has frames");
  assertEquals(sent.stack, [`TimeoutError: ${sent.message}`, ...frames].join("\n"));
  // The pg code still goes up, as a tag, from the original.
  assertEquals(sentryTags(new DbError(`x: "${SECRET}"`, "23505")).pg_code, "23505");
  // Bounded.
  assert(sentryException(new Error("x".repeat(5000))).message.length <= 300);
  assertEquals(scrubMessage("plain wording stays"), "plain wording stays");
  assertEquals(sentryException(null).message, "non-error value thrown (null)");
});

const CALLER: Caller = { userId: "00000000-0000-4000-8000-000000000001", label: "test", ephemeral: false };

Deno.test("ST-71: a transport refusal gets a structured line with its status and reason", async () => {
  const { out: res, lines } = await quietly(() =>
    handleRequestWithCaller(
      new Request("https://example.test/functions/v1/mcp-server", {
        method: "POST",
        // no text/event-stream: the SDK refuses before any tool runs
        headers: { "content-type": "application/json", accept: "application/json" },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method: "tools/list",
          params: {},
        }),
      }),
      async () => CALLER,
    )
  );
  assert(res.status >= 400, `expected a refusal, got ${res.status}`);
  const events = lines.map((l) => JSON.parse(l));
  const refused = events.find((e) => e.event === "request_refused");
  const request = events.find((e) => e.event === "request");
  assertEquals(refused?.http_status, res.status);
  assertEquals(refused?.request_id, request?.request_id);
  assertEquals(typeof refused?.reason, "string");
  assert(refused?.reason !== "unknown", refused?.reason);
  assertEquals(request?.outcome, "error");
  assertEquals(request?.http_status, res.status);
});

Deno.test("ST-71: an unparseable body is a 400 with a refusal line", async () => {
  const { out: res, lines } = await quietly(() =>
    handleRequestWithCaller(
      new Request("https://example.test/functions/v1/mcp-server", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: "{not json",
      }),
      async () => CALLER,
    )
  );
  assertEquals(res.status, 400);
  const events = lines.map((l) => JSON.parse(l));
  assertEquals(events.find((e) => e.event === "request_refused")?.reason, "invalid JSON body");
  assertEquals(events.find((e) => e.event === "request")?.http_status, 400);
});
