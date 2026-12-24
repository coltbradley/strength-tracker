import { assertEquals } from "jsr:@std/assert@^1";

const TEST_USER = "00000000-0000-4000-8000-000000000217";
const CHECKIN_ID = "00000000-0000-4000-8000-000000000218";

function configureEnv() {
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", TEST_USER);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  Deno.env.delete("SENTRY_DSN");
}

Deno.test({
  name: "BE-049 aggregates beyond the PostgREST page before extraction spend",
  sanitizeOps: false,
  async fn() {
    configureEnv();
    // The endpoint's default PostgREST page contains 799,000 weighted units;
    // a 1,001st row pushes the full owner aggregate over the existing limit.
    const usageRows = Array.from({ length: 1001 }, (_, i) => ({
      input_tokens: 0,
      output_tokens: i === 1000 ? 12_000 : (i < 999 ? 790 : 1_000),
    }));
    const visiblePage = usageRows.slice(0, 1000);
    let reservationCalls = 0;
    let finalized = 0;
    let providerCalls = 0;
    let sourceClaimed = false;
    let sourceProcessed = false;
    let loseCompleteResponse = false;
    let changeDuringProvider = false;
    let emptyResult = false;
    let sourceText = "My shoulder feels sore during pressing";
    let sourceVersion = "2026-10-04T10:00:00.000Z";
    let mode: "deny" | "allow" = "deny";
    let failSourceRead = false;
    let largeExistingMemory = false;
    let committedFacts: Record<string, unknown>[] = [];
    let lastCompletionBody: Record<string, unknown> | null = null;
    const originalFetch = globalThis.fetch;
    globalThis.fetch = async (input, init) => {
      const request = input instanceof Request ? input : new Request(input, init);
      const url = new URL(request.url);
      const method = request.method;
      if (url.pathname.endsWith("/auth/v1/user")) {
        return Response.json({ id: TEST_USER, aud: "authenticated" });
      }
      if (url.pathname.endsWith("/rest/v1/coach_access")) {
        return Response.json({ enabled: true, reason: null });
      }
      if (url.pathname.endsWith("/rest/v1/coach_consent")) return Response.json({ accepted: true });
      if (url.pathname.endsWith("/rest/v1/coach_usage") && method === "GET") {
        return Response.json(visiblePage);
      }
      if (url.pathname.endsWith("/rest/v1/checkins") && method === "GET") {
        if (failSourceRead) return Response.json({ message: "temporary source read failure" }, { status: 503 });
        return Response.json(sourceClaimed || sourceProcessed ? [] : [{
          id: CHECKIN_ID,
          note: sourceText,
          recorded_at: sourceVersion,
          memory_extracted_at: null,
        }]);
      }
      if (url.pathname.endsWith("/rest/v1/checkins") && method === "PATCH") {
        const body = await request.clone().json();
        if (body.memory_extracted_at) return Response.json([{ id: CHECKIN_ID }]);
        sourceClaimed = true;
        return Response.json([{ id: CHECKIN_ID, note: sourceText, recorded_at: sourceVersion, memory_claim_id: body.memory_claim_id }]);
      }
      if (url.pathname.endsWith("/rest/v1/coach_memory")) {
        if (method === "POST") return Response.json([{ id: "00000000-0000-4000-8000-000000000219" }]);
        if (largeExistingMemory) return Response.json([{ kind: "context", fact: "x".repeat(66_000) }]);
        return Response.json([]);
      }
      if (url.pathname.endsWith("/rest/v1/set_notes") || url.pathname.endsWith("/rest/v1/sessions")) {
        return Response.json([]);
      }
      if (url.pathname.endsWith("/rpc/reserve_coach_extraction")) {
        reservationCalls++;
        const fullWeightedUnits = usageRows.reduce(
          (sum, row) => sum + row.output_tokens + row.input_tokens / 5,
          0,
        );
        return Response.json(mode === "allow" ? { ok: true } : { ok: fullWeightedUnits < 800_000, reason: "monthly_limit" });
      }
      if (url.pathname.endsWith("/rpc/begin_coach_extraction")) return Response.json(true);
      if (url.pathname.endsWith("/rpc/complete_coach_extraction")) {
        finalized++;
        const body = await request.clone().json();
        lastCompletionBody = body;
        if (body.p_sources[0].text !== sourceText || body.p_sources[0].version !== sourceVersion) {
          return Response.json({ message: "source changed during extraction" }, { status: 409 });
        }
        committedFacts = body.p_facts;
        sourceProcessed = true;
        if (loseCompleteResponse) return Response.json({ message: "response lost after commit" }, { status: 503 });
        return Response.json({ ok: true, inserted: body.p_facts.length, replayed: false });
      }
      if (url.hostname === "api.anthropic.com") {
        providerCalls++;
        if (changeDuringProvider) {
          changeDuringProvider = false;
          sourceText = "My shoulder is now pain free during pressing";
          sourceVersion = "2026-10-04T10:05:00.000Z";
        }
        return Response.json({
          id: "msg-test",
          type: "message",
          role: "assistant",
          content: [{ type: "text", text: emptyResult ? "[]" : JSON.stringify([{ source_id: CHECKIN_ID, kind: "injury", fact: sourceText.includes("pain free") ? "Shoulder pain has resolved during pressing" : "Shoulder feels sore during pressing" }]) }],
          model: "claude-haiku-4-5-20251001",
          stop_reason: "end_turn",
          usage: { input_tokens: 100, output_tokens: 2 },
        });
      }
      return Response.json([]);
    };
    try {
      const { handleCoachRequest } = await import("./index.ts");
      const response = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(response.status, 429);
      assertEquals(reservationCalls, 1);
      assertEquals(providerCalls, 0);

      mode = "allow";
      sourceClaimed = false;
      const completed = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(completed.status, 200);
      assertEquals(await completed.json(), { complete: true, retryable: false, processed: 1, written: 1 });
      assertEquals(reservationCalls, 2);
      assertEquals(providerCalls, 1);

      sourceClaimed = false;
      sourceProcessed = false;
      loseCompleteResponse = true;
      const committedButUnacknowledged = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(committedButUnacknowledged.status, 503);
      assertEquals(await committedButUnacknowledged.json(), {
        complete: false,
        retryable: true,
        reason: "extraction_failed",
        processed: 0,
        written: 0,
      });
      assertEquals(providerCalls, 2);
      loseCompleteResponse = false;
      const recovered = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(recovered.status, 200);
      assertEquals(await recovered.json(), { complete: true, retryable: false, processed: 0, written: 0 });
      assertEquals(providerCalls, 2);
      assertEquals(finalized, 2);

      sourceClaimed = false;
      sourceProcessed = false;
      changeDuringProvider = true;
      const editedInFlight = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(editedInFlight.status, 503);
      assertEquals(await editedInFlight.json(), {
        complete: false,
        retryable: true,
        reason: "extraction_failed",
        processed: 0,
        written: 0,
      });
      assertEquals(sourceProcessed, false);
      sourceClaimed = false;
      const editedRetry = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(editedRetry.status, 200);
      assertEquals(await editedRetry.json(), { complete: true, retryable: false, processed: 1, written: 1 });
      assertEquals(providerCalls, 4);
      assertEquals(committedFacts[0].source_item_version, sourceVersion);
      assertEquals(committedFacts[0].fact, "Shoulder pain has resolved during pressing");

      sourceClaimed = false;
      sourceProcessed = false;
      emptyResult = true;
      Deno.env.set("COACH_LOG_CONTENT", "off");
      const noFacts = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(noFacts.status, 200);
      assertEquals(await noFacts.json(), { complete: true, retryable: false, processed: 1, written: 0 });
      assertEquals(committedFacts.length, 0);
      assertEquals((lastCompletionBody as Record<string, unknown> | null)?.["p_response"], null);
      assertEquals(providerCalls, 5);
      Deno.env.delete("COACH_LOG_CONTENT");

      failSourceRead = false;
      largeExistingMemory = true;
      sourceClaimed = false;
      sourceProcessed = false;
      const oversized = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(oversized.status, 413);
      assertEquals(await oversized.json(), {
        complete: false,
        retryable: false,
        reason: "prompt_too_large",
        processed: 0,
        written: 0,
      });
      assertEquals(reservationCalls, 6);
      assertEquals(providerCalls, 5);
      assertEquals(finalized, 5);

      failSourceRead = true;
      const unavailable = await handleCoachRequest(new Request("https://example.test/coach/checkin-memory", {
        method: "POST",
        headers: { authorization: "Bearer test-session-token" },
      }));
      assertEquals(unavailable.status, 503);
      assertEquals(await unavailable.json(), {
        complete: false,
        retryable: true,
        reason: "source_read_failed",
        processed: 0,
        written: 0,
      });
      assertEquals(providerCalls, 5);
    } finally {
      globalThis.fetch = originalFetch;
      Deno.env.delete("COACH_LOG_CONTENT");
    }
  },
});
