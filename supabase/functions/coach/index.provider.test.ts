import { assert, assertEquals } from "jsr:@std/assert@1";

// The Anthropic SDK through the real handler, with Sentry switched on and
// `fetch` stubbed: what the coach sends the provider, what it reads back from
// the stream, and what reaches Sentry when the stream fails. Made-up text only.

const TEST_USER = "00000000-0000-4000-8000-000000000229";
const LIFTER_TEXT = "LIFTERBAIT left shoulder clicks";
const ANSWER_TEXT = "ANSWERBAIT rest it";
const PROVIDER_TEXT = "PROVIDERBAIT messages.0.content was refused";

function sse(events: Record<string, unknown>[]): Response {
  return new Response(
    events.map((e) => `event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`).join(""),
    { headers: { "content-type": "text/event-stream" } },
  );
}

const START = {
  type: "message_start",
  message: {
    id: "msg_test",
    type: "message",
    role: "assistant",
    model: "claude-sonnet-5",
    content: [],
    stop_reason: null,
    stop_sequence: null,
    usage: { input_tokens: 1, output_tokens: 1 },
  },
};

const block = (index: number, content_block: unknown, deltas: unknown[] = []) => [
  { type: "content_block_start", index, content_block },
  ...deltas.map((delta) => ({ type: "content_block_delta", index, delta })),
  { type: "content_block_stop", index },
];

/** An envelope's events; fails if it holds anything else, such as a span. */
function eventsIn(envelope: string) {
  const [, ...lines] = envelope.trim().split("\n").map((l) => JSON.parse(l));
  const events = [];
  for (let i = 0; i < lines.length; i += 2) {
    assertEquals(lines[i].type, "event", "Sentry gets events only");
    events.push(lines[i + 1]);
  }
  return events;
}

async function turn(turnId: string, provider: () => Response) {
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", TEST_USER);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  Deno.env.set("COACH_MEMORY_EXTRACT", "off");
  Deno.env.set("SENTRY_DSN", "https://public@sentry.example.test/1");
  const providerHeaders: Headers[] = [];
  const sentry: string[] = [];
  const usageWrites: Record<string, unknown>[] = [];
  const original = { fetch: globalThis.fetch, log: console.log, error: console.error };
  console.log = console.error = () => {};
  globalThis.fetch = async (input, init) => {
    const request = input instanceof Request ? input : new Request(input, init);
    const url = new URL(request.url);
    if (url.hostname === "sentry.example.test") {
      sentry.push(await request.text());
      return Response.json({});
    }
    if (url.hostname === "api.anthropic.com") {
      providerHeaders.push(request.headers);
      return provider();
    }
    if (url.pathname.endsWith("/auth/v1/user")) return Response.json({ id: TEST_USER, aud: "authenticated" });
    if (url.pathname.endsWith("/coach_access")) return Response.json({ enabled: true, reason: null });
    if (url.pathname.endsWith("/coach_consent")) return Response.json({ accepted: true });
    if (url.pathname.endsWith("/reserve_coach_turn")) return Response.json({ ok: true });
    if (url.pathname.endsWith("/begin_coach_turn_generation")) return Response.json(true);
    if (url.pathname.endsWith("/coach_usage") && request.method === "PATCH") {
      usageWrites.push(JSON.parse(await request.text()));
    }
    return Response.json([]);
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const response = await handleCoachRequest(
      new Request("https://example.test/coach", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token", "content-type": "application/json" },
        body: JSON.stringify({ turn_id: turnId, turns: [{ role: "user", text: LIFTER_TEXT }] }),
      }),
    );
    return { stream: await response.text(), providerHeaders, sentry, usageWrites };
  } finally {
    Object.assign(globalThis, { fetch: original.fetch });
    console.log = original.log;
    console.error = original.error;
  }
}

Deno.test({
  name: "a streamed turn: text, thinking, tools, stop reason and usage all read back",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    const out = await turn("00000000-0000-4000-8000-000000000230", () =>
      sse([
        START,
        ...block(0, { type: "thinking", thinking: "", signature: "" }, [
          { type: "thinking_delta", thinking: "Looking" },
          { type: "signature_delta", signature: "sig" },
        ]),
        ...block(1, { type: "mcp_tool_use", id: "t1", name: "get_program", server_name: "strength-log", input: {} }, [
          { type: "input_json_delta", partial_json: "{}" },
        ]),
        ...block(2, { type: "mcp_tool_result", tool_use_id: "t1", is_error: false, content: [] }),
        ...block(3, { type: "text", text: "" }, [{ type: "text_delta", text: ANSWER_TEXT }]),
        {
          type: "message_delta",
          delta: { stop_reason: "max_tokens", stop_sequence: null },
          usage: {
            input_tokens: 11,
            output_tokens: 22,
            cache_read_input_tokens: 33,
            cache_creation_input_tokens: 44,
          },
        },
        { type: "message_stop" },
      ]));
    assert(out.stream.includes(`event: text\ndata: {"text":"${ANSWER_TEXT}"}`));
    assert(out.stream.includes('event: thinking\ndata: {"text":"Looking"}'));
    assert(out.stream.includes('event: tool\ndata: {"name":"get_program"}'));
    assert(out.stream.includes('event: done\ndata: {"stop_reason":"max_tokens"'));
    assertEquals(out.usageWrites.length, 1);
    const row = out.usageWrites[0];
    assertEquals(
      [row.input_tokens, row.output_tokens, row.cache_read_tokens, row.cache_write_tokens, row.stop_reason],
      [11, 22, 33, 44, "max_tokens"],
    );
    // The stubbed database has no coach context, which reports itself. That
    // loads Sentry before the provider call, so its global tracer is live here.
    assertEquals(
      out.sentry.flatMap(eventsIn).map((e) => e.tags.stage),
      ["coach_context"],
      "the model call itself sends Sentry nothing",
    );

    // The key goes out once, and no trace headers go with it.
    const headers = out.providerHeaders[0];
    assertEquals(headers.get("authorization"), "Bearer test-key");
    assertEquals(headers.get("x-api-key"), null);
    assertEquals(headers.get("anthropic-version"), "2026-10-21");
    assertEquals(headers.get("anthropic-beta"), "mcp-client-2025-11-20");
    for (const name of ["traceparent", "tracestate", "baggage", "sentry-trace"]) {
      assertEquals(headers.get(name), null, name);
    }
  },
});

Deno.test({
  name: "a failed turn: Sentry gets the error's class, status and type, never its text or the conversation",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    const failures: [string, () => Response, string, string][] = [
      ["00000000-0000-4000-8000-000000000231", () =>
        Response.json(
          { type: "error", error: { type: "invalid_request_error", message: PROVIDER_TEXT } },
          { status: 400 },
        ), "BadRequestError", "Anthropic SDK: 400 invalid_request_error"],
      ["00000000-0000-4000-8000-000000000232", () =>
        sse([
          START,
          ...block(0, { type: "text", text: "" }, [{ type: "text_delta", text: ANSWER_TEXT }]),
          { type: "error", error: { type: "overloaded_error", message: PROVIDER_TEXT } },
        ]), "", "Anthropic SDK: overloaded_error"],
    ];
    for (const [id, provider, name, message] of failures) {
      const out = await turn(id, provider);
      assert(out.stream.includes("event: error"), "the lifter is told");
      const events = out.sentry.flatMap(eventsIn).filter((e) => e.tags.stage === "generate");
      assertEquals(events.length, 1, "one event for the failure");
      const [exception] = events[0].exception.values;
      assertEquals(exception.value, message);
      if (name) assertEquals(exception.type, name);
      for (const bait of ["LIFTERBAIT", "ANSWERBAIT", "PROVIDERBAIT", "test-key", "test-session-token"]) {
        assertEquals(out.sentry.join().includes(bait), false, `${bait} must not reach Sentry`);
      }
    }
  },
});
