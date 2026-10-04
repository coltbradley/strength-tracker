import { assertEquals } from "jsr:@std/assert@1";

Deno.test("BE-117: Coach JSON size guard trusts declared Content-Length", async () => {
  const userId = "00000000-0000-4000-8000-000000000117";
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", userId);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");

  let modelCalls = 0;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (input) => {
    const url = String(input);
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
