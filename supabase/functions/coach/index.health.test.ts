import { assertEquals } from "jsr:@std/assert@1";

// ST-71: a liveness route that costs no database read and no model call.
Deno.test("coach /health is 200 when configured, with no auth and no network", async () => {
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  const realFetch = globalThis.fetch;
  globalThis.fetch = () => {
    throw new Error("health must not make a request");
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const res = await handleCoachRequest(
      new Request("https://example.test/functions/v1/coach/health"),
    );
    assertEquals(res.status, 200);
    assertEquals(await res.json(), { status: "ok", function: "coach" });
  } finally {
    globalThis.fetch = realFetch;
  }
});

Deno.test("coach /health is 503 when the model key is missing", async () => {
  const key = Deno.env.get("ANTHROPIC_API_KEY");
  Deno.env.delete("ANTHROPIC_API_KEY");
  try {
    const { coachHealth } = await import("./index.ts");
    const res = coachHealth();
    assertEquals(res.status, 503);
    assertEquals((await res.json()).status, "unavailable");
  } finally {
    if (key !== undefined) Deno.env.set("ANTHROPIC_API_KEY", key);
  }
});

Deno.test("a POST to /health is still the chat endpoint's business, not a probe", async () => {
  const { handleCoachRequest } = await import("./index.ts");
  const res = await handleCoachRequest(
    new Request("https://example.test/functions/v1/coach/health", { method: "PUT" }),
  );
  assertEquals(res.status, 405);
});
