import { assertEquals } from "jsr:@std/assert@1";

// Audit D-13 (ST-183), through the real handler: a throw after the generation
// marker but before generation (the context envelope, the model's copy of the
// thread) used to escape the stream's try, so the turn's MCP token stayed live
// until its 10-minute TTL and its row stayed `generating`. Now it is a failed
// turn like any other: recorded as a refusal, the token revoked in the finally,
// no provider call.

const TEST_USER = "00000000-0000-4000-8000-000000000183";
const TURN_ID = "00000000-0000-4000-8000-000000000184";

function configureEnv() {
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", TEST_USER);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  Deno.env.delete("SENTRY_DSN");
}

Deno.test({
  name: "D-13: a throw building the model's thread still revokes the turn's token",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    configureEnv();
    let mintedDigest: string | null = null;
    let minted: Record<string, unknown> | null = null;
    const revoked: string[] = [];
    const usageWrites: Record<string, unknown>[] = [];
    let providerCalls = 0;
    const originalFetch = globalThis.fetch;
    const originalStringify = JSON.stringify;
    const originalError = console.error;
    console.error = () => {};
    globalThis.fetch = async (input, init) => {
      const request = input instanceof Request ? input : new Request(input, init);
      const url = new URL(request.url);
      const path = url.pathname;
      const method = request.method;
      if (path.endsWith("/auth/v1/user")) return Response.json({ id: TEST_USER, aud: "authenticated" });
      if (path.endsWith("/rest/v1/coach_access")) return Response.json({ enabled: true, reason: null });
      if (path.endsWith("/rest/v1/coach_consent")) return Response.json({ accepted: true });
      if (path.endsWith("/rest/v1/rpc/reserve_coach_turn")) return Response.json({ ok: true });
      if (path.endsWith("/rest/v1/mcp_tokens") && method === "POST") {
        minted = JSON.parse(await request.text());
        mintedDigest = minted!.token_sha256 as string;
        return Response.json([], { status: 201 });
      }
      if (path.endsWith("/rest/v1/mcp_tokens") && method === "PATCH") {
        revoked.push(url.searchParams.get("token_sha256") ?? "");
        return Response.json([]);
      }
      if (path.endsWith("/rest/v1/rpc/begin_coach_turn_generation")) return Response.json(true);
      if (path.endsWith("/rest/v1/coach_usage") && method === "PATCH") {
        usageWrites.push(JSON.parse(await request.text()));
        return Response.json([]);
      }
      if (url.hostname === "api.anthropic.com") providerCalls++;
      return Response.json([]);
    };
    // The one deterministic way to make wrapCoachContext throw from outside:
    // refuse to serialise its envelope, and nothing else.
    JSON.stringify = ((value: unknown, ...rest: unknown[]) => {
      if (
        value !== null && typeof value === "object" &&
        (value as { source?: unknown }).source === "app_current_context"
      ) {
        throw new Error("envelope refused (test)");
      }
      // deno-lint-ignore no-explicit-any
      return (originalStringify as any)(value, ...rest);
    }) as typeof JSON.stringify;
    try {
      const { handleCoachRequest } = await import("./index.ts");
      const response = await handleCoachRequest(
        new Request("https://example.test/coach", {
          method: "POST",
          headers: { authorization: "Bearer test-session-token", "content-type": "application/json" },
          body: originalStringify({ turn_id: TURN_ID, turns: [{ role: "user", text: "How did that set look?" }] }),
        }),
      );
      assertEquals(response.status, 200, "the turn reached its stream");
      const text = await response.text();
      assertEquals(text.includes("event: error"), true, "the lifter is told the turn failed");
      assertEquals(providerCalls, 0, "no provider request");
      assertEquals(typeof mintedDigest, "string", "a token was minted");
      assertEquals(revoked, [`eq.${mintedDigest}`], "the minted token was revoked");
      assertEquals(usageWrites.length, 1, "the turn was recorded");
      assertEquals(typeof usageWrites[0].refused, "string", "as a refusal: nothing was generated");
      // TP-9: the turn's token carries the prompt version and the model, for
      // any proposal the turn makes; the usage row records the prompt version.
      const { PROMPT_VERSION } = await import("./prompt.ts");
      assertEquals([minted!.prompt_version, minted!.model_id], [PROMPT_VERSION, "claude-sonnet-5"]);
      assertEquals(usageWrites[0].prompt_version, PROMPT_VERSION);
    } finally {
      JSON.stringify = originalStringify;
      globalThis.fetch = originalFetch;
      console.error = originalError;
    }
  },
});
