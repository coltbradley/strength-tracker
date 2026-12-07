import { assertEquals } from "jsr:@std/assert@^1";

// ST-71: liveness with no database read and no provider call. Importing
// index.ts must not start a server (Deno.serve is behind import.meta.main).
Deno.test("endurance-sync /health answers without network", async () => {
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  const realFetch = globalThis.fetch;
  globalThis.fetch = () => {
    throw new Error("health must not make a request");
  };
  try {
    const { handleSyncRequest } = await import("./index.ts");
    const res = await handleSyncRequest(
      new Request("https://example.test/functions/v1/endurance-sync/health"),
    );
    assertEquals(res.status, 200);
    assertEquals(await res.json(), { status: "ok", function: "endurance-sync" });
  } finally {
    globalThis.fetch = realFetch;
  }
});

Deno.test("endurance-sync /health is 503 when unconfigured", async () => {
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");
  try {
    const { enduranceHealth } = await import("./index.ts");
    assertEquals(enduranceHealth().status, 503);
  } finally {
    if (key !== undefined) Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", key);
  }
});
