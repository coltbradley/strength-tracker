import { assertEquals } from "jsr:@std/assert@^1";

// ST-71: liveness with no credential (JWT verification is off here) and no
// database round trip.
Deno.test("push-alerts /health answers without auth or network", async () => {
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  const realFetch = globalThis.fetch;
  globalThis.fetch = () => {
    throw new Error("health must not make a request");
  };
  try {
    const { handleRequest } = await import("./index.ts");
    const res = await handleRequest(
      new Request("https://example.test/functions/v1/push-alerts/health"),
    );
    assertEquals(res.status, 200);
    assertEquals(await res.json(), { status: "ok", function: "push-alerts" });
  } finally {
    globalThis.fetch = realFetch;
  }
});

Deno.test("push-alerts /health is 503 when unconfigured", async () => {
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");
  try {
    const { pushAlertsHealth } = await import("./index.ts");
    assertEquals(pushAlertsHealth().status, 503);
  } finally {
    if (key !== undefined) Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
  }
});
