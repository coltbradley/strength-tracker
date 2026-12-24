import { assertEquals } from "jsr:@std/assert@1";

Deno.test("coach SSE result metadata is matched by use ID and omits result content", async () => {
  configureCoachEnv();
  const { completedCoachToolResult } = await import("./index.ts");
  const names = new Map([
    ["use-1", "set_goal"],
    ["use-2", "set_training_max"],
    ["use-3", "upsert_program"],
  ]);
  assertEquals(completedCoachToolResult(names, {
    type: "mcp_tool_result", tool_use_id: "use-1", is_error: false,
  }), { name: "set_goal", is_error: false });
  assertEquals(completedCoachToolResult(names, {
    type: "mcp_tool_result", tool_use_id: "use-2", is_error: true,
  }), { name: "set_training_max", is_error: true });
  assertEquals(completedCoachToolResult(names, {
    type: "mcp_tool_result", tool_use_id: "unknown", is_error: false,
  }), null);
  assertEquals(completedCoachToolResult(names, {
    type: "mcp_tool_result", tool_use_id: "use-3",
  }), { name: "upsert_program", is_error: true });
  assertEquals(names.size, 0);
});

const TEST_USER = "00000000-0000-4000-8000-000000000117";
const TURN_ID = "00000000-0000-4000-8000-000000000151";
function configureCoachEnv() {
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", TEST_USER);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
}
function coachRequest(turnId = TURN_ID) {
  return new Request("https://example.test/coach", {
    method: "POST",
    headers: {
      authorization: "Bearer test-session-token",
      "content-type": "application/json",
    },
    body: JSON.stringify({
      turn_id: turnId,
      turns: [{ role: "user", text: "How did that set look?" }],
    }),
  });
}
function requestUrl(input: RequestInfo | URL): string {
  return input instanceof Request ? input.url : String(input);
}

Deno.test("BE-117: Coach JSON size guard trusts declared Content-Length", async () => {
  const userId = "00000000-0000-4000-8000-000000000117";
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", userId);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");

  let modelCalls = 0;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input) => {
    const url = requestUrl(input);
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: userId, aud: "authenticated" });
    }
    modelCalls++;
    return new Response("unexpected upstream request", { status: 500 });
  };

  try {
    const { handleCoachRequest } = await import("./index.ts");
    const encoder = new TextEncoder();
    const request = new Request("https://example.test/coach", {
      method: "POST",
      headers: {
        authorization: "Bearer test-session-token",
        "content-type": "application/json",
        // The witnessed failure: actual body bytes exceed the cap while this
        // declaration falsely says the request is one byte long.
        "content-length": "1",
      },
      body: new ReadableStream({
        start(controller) {
          controller.enqueue(encoder.encode(
            '{"turn_id":"00000000-0000-4000-8000-000000000001","turns":[],"padding":"',
          ));
          controller.enqueue(new Uint8Array(32 * 1024 * 1024 + 1).fill(0x61));
          controller.enqueue(encoder.encode('"}'));
          controller.close();
        },
      }),
    } as RequestInit);

    const response = await handleCoachRequest(request);
    assertEquals(response.status, 413);
    assertEquals(modelCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test("Coach admits a supported 20 MiB decoded attachment envelope", async () => {
  const userId = "00000000-0000-4000-8000-000000000117";
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", userId);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");

  let modelCalls = 0;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: userId, aud: "authenticated" });
    }
    if (url.includes("/rest/v1/rpc/reserve_coach_turn")) {
      return Response.json({ ok: false, reason: "daily_limit" });
    }
    if (url.includes("/rest/v1/coach_usage")) return Response.json([]);
    if (url.includes("/rest/v1/coach_access")) {
      return Response.json({ enabled: true, reason: null });
    }
    if (url.includes("/rest/v1/coach_consent")) {
      return Promise.resolve(Response.json({ accepted: true }));
    }
    if (url.includes("api.anthropic.com")) modelCalls++;
    return Response.json({});
  };

  try {
    const { handleCoachRequest } = await import("./index.ts");
    const encodedFor = (decodedBytes: number) =>
      "A".repeat(Math.ceil(decodedBytes * 4 / 3));
    const payload = JSON.stringify({
      turn_id: "00000000-0000-4000-8000-000000000118",
      turns: [{
        role: "user",
        text: "Review these training screenshots",
        attachments: [
          {
            kind: "image",
            media_type: "image/jpeg",
            name: "one.jpg",
            data: encodedFor(8 * 1024 * 1024),
          },
          {
            kind: "image",
            media_type: "image/jpeg",
            name: "two.jpg",
            data: encodedFor(8 * 1024 * 1024),
          },
          {
            kind: "pdf",
            media_type: "application/pdf",
            name: "three.pdf",
            data: encodedFor(4 * 1024 * 1024),
          },
        ],
      }],
    });
    const bodyBytes = new TextEncoder().encode(payload);
    assertEquals(bodyBytes.byteLength > 24 * 1024 * 1024, true);
    assertEquals(bodyBytes.byteLength < 32 * 1024 * 1024, true);
    const request = new Request("https://example.test/coach", {
      method: "POST",
      headers: {
        authorization: "Bearer test-session-token",
        "content-type": "application/json",
      },
      body: payload,
    });

    const response = await handleCoachRequest(request);
    // The mocked quota refusal comes after turn and attachment validation.
    // Reaching it proves body admission kept this supported payload intact.
    assertEquals(response.status, 429);
    assertEquals(modelCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test("BE-051 refuses a prior-history read error before reserving or minting", async () => {
  configureCoachEnv();
  let reserveCalls = 0;
  let mintCalls = 0;
  let providerCalls = 0;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input, init) => {
    const url = requestUrl(input);
    const method = init?.method ??
      (input instanceof Request ? input.method : "GET");
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: TEST_USER, aud: "authenticated" });
    }
    if (url.includes("/rest/v1/coach_usage?") && method === "GET") {
      return Response.json({ message: "history read failed" }, { status: 503 });
    }
    if (url.includes("/rest/v1/coach_access?")) {
      return Response.json({ enabled: true, reason: null });
    }
    if (url.includes("/rest/v1/coach_consent")) {
      return Promise.resolve(Response.json({ accepted: true }));
    }
    if (url.includes("/rest/v1/rpc/reserve_coach_turn")) reserveCalls++;
    if (url.includes("/rest/v1/mcp_tokens")) mintCalls++;
    if (url.includes("api.anthropic.com")) providerCalls++;
    return Response.json({});
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const response = await handleCoachRequest(coachRequest());
    assertEquals(response.status, 503);
    assertEquals(reserveCalls, 0);
    assertEquals(mintCalls, 0);
    assertEquals(providerCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test("BE-051 mint failure releases the pre-generation slot so the same turn ID can retry", async () => {
  configureCoachEnv();
  let reservation = false;
  let mintAttempt = 0;
  let releaseCalls = 0;
  let generationMarks = 0;
  let providerCalls = 0;
  const reservedIds: string[] = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input, init) => {
    const url = String(input);
    const method = init?.method ??
      (input instanceof Request ? input.method : "GET");
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: TEST_USER, aud: "authenticated" });
    }
    if (url.includes("/rest/v1/coach_usage?") && method === "GET") {
      return Response.json([]);
    }
    if (url.includes("/rest/v1/coach_access?")) {
      return Response.json({ enabled: true, reason: null });
    }
    if (url.includes("/rest/v1/coach_consent")) {
      return Promise.resolve(Response.json({ accepted: true }));
    }
    if (url.includes("/rest/v1/rpc/reserve_coach_turn")) {
      const bodyText = typeof init?.body === "string"
        ? init.body
        : input instanceof Request
        ? await input.clone().text()
        : "{}";
      const body = JSON.parse(bodyText);
      reservedIds.push(body.p_turn_id);
      if (reservation) {
        return Response.json({ ok: false, reason: "duplicate_turn" });
      }
      reservation = true;
      return Response.json({ ok: true });
    }
    if (url.includes("/rest/v1/mcp_tokens") && method === "POST") {
      mintAttempt++;
      if (mintAttempt === 1) {
        return Response.json({ message: "mint unavailable" }, { status: 503 });
      }
      return Response.json([], { status: 201 });
    }
    if (url.includes("/rest/v1/rpc/release_coach_turn_reservation")) {
      releaseCalls++;
      reservation = false;
      return Response.json("released");
    }
    if (url.includes("/rest/v1/rpc/begin_coach_turn_generation")) {
      generationMarks++;
      return Response.json(true);
    }
    if (url.includes("/rest/v1/rpc/purge_expired_mcp_tokens")) {
      return Response.json(null);
    }
    if (url.includes("api.anthropic.com")) {
      providerCalls++;
      return Response.json({
        type: "error",
        error: {
          type: "invalid_request_error",
          message: "test provider failure",
        },
      }, { status: 400 });
    }
    if (url.includes("/rest/v1/coach_usage?") && method === "PATCH") {
      return Response.json([]);
    }
    return Response.json([]);
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const failedMint = await handleCoachRequest(coachRequest());
    assertEquals(failedMint.status, 503);
    assertEquals(releaseCalls, 1);
    assertEquals(providerCalls, 0);

    const retry = await handleCoachRequest(coachRequest());
    assertEquals(
      retry.status,
      200,
      "same turn must pass reservation after safe refund",
    );
    await retry.text();
    assertEquals(reservedIds, [TURN_ID, TURN_ID]);
    assertEquals(generationMarks, 1);
    assertEquals(providerCalls, 1);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test("a degraded context block is logged even when the token mint then fails", async () => {
  configureCoachEnv();
  Deno.env.delete("SENTRY_DSN");
  let providerCalls = 0;
  const originalFetch = globalThis.fetch;
  const originalError = console.error;
  const logged: string[] = [];
  console.error = (...a: unknown[]) => {
    logged.push(a.map(String).join(" "));
  };
  globalThis.fetch = (input, init) => {
    const url = requestUrl(input);
    const method = init?.method ??
      (input instanceof Request ? input.method : "GET");
    if (url.endsWith("/auth/v1/user")) {
      return Promise.resolve(Response.json({ id: TEST_USER, aud: "authenticated" }));
    }
    if (url.includes("/rest/v1/coach_usage?") && method === "GET") return Promise.resolve(Response.json([]));
    if (url.includes("/rest/v1/coach_access?")) {
      return Promise.resolve(Response.json({ enabled: true, reason: null }));
    }
    if (url.includes("/rest/v1/coach_consent")) {
      return Promise.resolve(Response.json({ accepted: true }));
    }
    if (url.includes("/rest/v1/rpc/reserve_coach_turn")) return Promise.resolve(Response.json({ ok: true }));
    // One context section cannot be read; the mint then fails.
    if (url.includes("/rest/v1/v_active_adaptations")) {
      return Promise.resolve(Response.json({ message: "adaptations down" }, { status: 500 }));
    }
    if (url.includes("/rest/v1/mcp_tokens") && method === "POST") {
      return Promise.resolve(Response.json({ message: "mint unavailable" }, { status: 503 }));
    }
    if (url.includes("/rest/v1/rpc/release_coach_turn_reservation")) {
      return Promise.resolve(Response.json("released"));
    }
    if (url.includes("api.anthropic.com")) providerCalls++;
    return Promise.resolve(Response.json([]));
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const res = await handleCoachRequest(coachRequest());
    assertEquals(res.status, 503);
    assertEquals(providerCalls, 0);
    const degraded = logged.find((l) => l.includes("coach_context_degraded"));
    assertEquals(degraded !== undefined, true, "the degraded context was not reported before the mint failed");
    assertEquals(degraded!.includes("adaptations"), true);
  } finally {
    globalThis.fetch = originalFetch;
    console.error = originalError;
  }
});

Deno.test("BE-051 holds an ambiguous generation marker and never refunds or calls the provider", async () => {
  configureCoachEnv();
  let reservationState = "missing";
  let releaseState = "generating";
  let releaseCalls = 0;
  let providerCalls = 0;
  let reserveCalls = 0;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input, init) => {
    const url = requestUrl(input);
    const method = init?.method ??
      (input instanceof Request ? input.method : "GET");
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: TEST_USER, aud: "authenticated" });
    }
    if (url.includes("/rest/v1/coach_usage?") && method === "GET") {
      return Response.json([]);
    }
    if (url.includes("/rest/v1/coach_access?")) {
      return Response.json({ enabled: true, reason: null });
    }
    if (url.includes("/rest/v1/coach_consent")) {
      return Promise.resolve(Response.json({ accepted: true }));
    }
    if (url.includes("/rest/v1/rpc/reserve_coach_turn")) {
      reserveCalls++;
      if (reservationState !== "missing") {
        return Response.json({ ok: false, reason: "duplicate_turn" });
      }
      reservationState = "reserved";
      return Response.json({ ok: true });
    }
    if (url.includes("/rest/v1/mcp_tokens") && method === "POST") {
      return Response.json([], { status: 201 });
    }
    if (url.includes("/rest/v1/rpc/begin_coach_turn_generation")) {
      // Model a response interruption after Postgres committed the marker.
      reservationState = "generating";
      return Response.json({ message: "response interrupted" }, {
        status: 503,
      });
    }
    if (url.includes("/rest/v1/rpc/release_coach_turn_reservation")) {
      releaseCalls++;
      return Response.json(releaseState);
    }
    if (url.includes("/rest/v1/mcp_tokens?") && method === "PATCH") {
      return Response.json([]);
    }
    if (url.includes("api.anthropic.com")) providerCalls++;
    return Response.json([]);
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const response = await handleCoachRequest(coachRequest());
    assertEquals(response.status, 503);
    assertEquals(
      (await response.json()).error.includes("held conservatively"),
      true,
    );
    assertEquals(reservationState, "generating");
    assertEquals(releaseCalls, 1);
    assertEquals(providerCalls, 0);
    assertEquals(reserveCalls, 1);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

// ST-140 (audit D-2) and ST-39 (BE-055): the coach's tool surface is named in
// the request the provider actually receives, not only in a constant. The
// toolset is OFF by default and turns on only the reviewed allowlist, so a tool
// the server registers later is not offered until someone lists it. forget and
// update_memory are named off, and remember is on (it only adds a line).
Deno.test("ST-39: the provider request is a positive allowlist; disabled and unlisted tools are off", async () => {
  configureCoachEnv();
  const { COACH_ALLOWED_TOOLS, COACH_DISABLED_TOOLS, connectorEnables } = await import(
    "./lib/disabledTools.ts"
  );
  const allowed = Object.keys(COACH_ALLOWED_TOOLS);
  const disabled = Object.keys(COACH_DISABLED_TOOLS);
  // deno-lint-ignore no-explicit-any
  let providerBody: any = null;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input, init) => {
    const url = requestUrl(input);
    const method = init?.method ??
      (input instanceof Request ? input.method : "GET");
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: TEST_USER, aud: "authenticated" });
    }
    if (url.includes("/rest/v1/coach_access?")) {
      return Response.json({ enabled: true, reason: null });
    }
    if (url.includes("/rest/v1/coach_consent")) {
      return Promise.resolve(Response.json({ accepted: true }));
    }
    if (url.includes("/rest/v1/rpc/reserve_coach_turn")) {
      return Response.json({ ok: true });
    }
    if (url.includes("/rest/v1/mcp_tokens") && method === "POST") {
      return Response.json([], { status: 201 });
    }
    if (url.includes("/rest/v1/rpc/begin_coach_turn_generation")) {
      return Response.json(true);
    }
    if (url.includes("api.anthropic.com")) {
      const text = typeof init?.body === "string"
        ? init.body
        : input instanceof Request
        ? await input.clone().text()
        : "";
      providerBody = JSON.parse(text);
      return Response.json({
        type: "error",
        error: { type: "invalid_request_error", message: "stop here" },
      }, { status: 400 });
    }
    return Response.json([]);
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const response = await handleCoachRequest(
      coachRequest("00000000-0000-4000-8000-000000000140"),
    );
    await response.text();
    assertEquals(providerBody !== null, true, "the turn reached the provider");
    const toolset = providerBody.tools.find(
      (t: { type: string }) => t.type === "mcp_toolset",
    );
    assertEquals(toolset.mcp_server_name, "strength-log");
    assertEquals(
      toolset.mcp_server_name,
      providerBody.mcp_servers[0].name,
      "the toolset names the server the request connects to",
    );
    // The default is what makes it an allowlist: anything not named is off.
    assertEquals(toolset.default_config, { enabled: false });
    assertEquals(
      Object.keys(toolset.configs).sort(),
      [...allowed, ...disabled].sort(),
      "the configs name exactly the reviewed tools",
    );
    for (const name of allowed) {
      assertEquals(toolset.configs[name], { enabled: true }, name);
    }
    for (const name of disabled) {
      assertEquals(toolset.configs[name], { enabled: false }, name);
    }
    assertEquals(toolset.configs.forget, { enabled: false });
    assertEquals(toolset.configs.update_memory, { enabled: false });
    assertEquals(toolset.configs.remember, { enabled: true });
    // Read the request the way the connector does: an unlisted tool (one
    // registered on the server after this list was reviewed) is not offered.
    assertEquals(connectorEnables(toolset, "zz_unreviewed_new_tool"), false);
    for (const name of disabled) {
      assertEquals(connectorEnables(toolset, name), false, name);
    }
    for (const name of allowed) {
      assertEquals(connectorEnables(toolset, name), true, name);
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});
