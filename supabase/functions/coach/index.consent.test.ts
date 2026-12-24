import { assert, assertEquals } from "jsr:@std/assert@1";

// ST-172, through the real handler: without this person's yes, neither the
// chat nor the after-check-in read reserves quota, mints a token, reads a note
// or reaches Anthropic.

const TEST_USER = "00000000-0000-4000-8000-000000000417";
const TURN_ID = "00000000-0000-4000-8000-000000000418";

interface World {
  /** the coach_consent row, or null for none */
  consent: { accepted: boolean } | null;
  consentFails?: boolean;
  /** ids of past coach turns */
  past?: string[];
}

/** Runs one request and returns the answer and every path it touched. */
async function run(path: string, world: World): Promise<{ status: number; body: Record<string, unknown>; seen: string[] }> {
  Deno.env.set("ANTHROPIC_API_KEY", "test-key");
  Deno.env.set("COACH_ALLOWED_USERS", TEST_USER);
  Deno.env.set("SUPABASE_URL", "https://supabase.example.test");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-key");
  Deno.env.delete("SENTRY_DSN");
  const seen: string[] = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const name = url.hostname === "api.anthropic.com" ? "anthropic" : url.pathname.split("/").pop()!;
    seen.push(name);
    const answer = (() => {
      if (name === "user") return Response.json({ id: TEST_USER, aud: "authenticated" });
      if (name === "coach_access") return Response.json({ enabled: true, reason: null });
      if (name === "coach_consent") {
        assertEquals(url.searchParams.get("user_id"), `eq.${TEST_USER}`);
        return world.consentFails
          ? Response.json({ message: "down" }, { status: 500 })
          : Response.json(world.consent);
      }
      if (name === "coach_usage") {
        // The history read asks for prompts; the consent read asks for an id.
        if (url.searchParams.get("select") !== "id") return Response.json([]);
        assertEquals(url.searchParams.get("user_id"), `eq.${TEST_USER}`);
        assertEquals(url.searchParams.get("kind"), "eq.turn");
        return Response.json((world.past ?? []).map((id) => ({ id })));
      }
      // Far enough to prove the gate let it through, and no further.
      if (name === "reserve_coach_turn") return Response.json({ ok: false, reason: "test stop" });
      return Response.json([]);
    })();
    return Promise.resolve(answer);
  };
  try {
    const { handleCoachRequest } = await import("./index.ts");
    const response = await handleCoachRequest(
      new Request(`https://example.test${path}`, {
        method: "POST",
        headers: { authorization: "Bearer test-session-token", "content-type": "application/json" },
        body: JSON.stringify({ turn_id: TURN_ID, turns: [{ role: "user", text: "How was squat?" }] }),
      }),
    );
    return { status: response.status, body: await response.json(), seen };
  } finally {
    globalThis.fetch = originalFetch;
  }
}

const SPENDS = ["reserve_coach_turn", "mcp_tokens", "anthropic", "checkins", "set_notes", "sessions"];
const untouched = (seen: string[]) => assertEquals(seen.filter((s) => SPENDS.includes(s)), []);

Deno.test("ST-172: a turn is refused, and costs nothing, after a no or with no answer", async () => {
  const no = await run("/coach", { consent: { accepted: false }, past: ["t1"] });
  assertEquals([no.status, no.body.code], [403, "coach_consent_declined"]);
  untouched(no.seen);

  const none = await run("/coach", { consent: null });
  assertEquals([none.status, none.body.code], [403, "coach_consent_unanswered"]);
  untouched(none.seen);
});

Deno.test("ST-172: a yes goes on to the quota, and so does an account that used the coach before", async () => {
  for (const world of [{ consent: { accepted: true } }, { consent: null, past: ["t1"] }]) {
    const r = await run("/coach", world);
    assertEquals(r.status, 429);
    assert(r.seen.includes("reserve_coach_turn"));
  }
});

Deno.test("ST-172: after a check-in, no note is read without a yes, and nothing asks the person to retry", async () => {
  for (const world of [{ consent: { accepted: false }, past: ["t1"] }, { consent: null }]) {
    const r = await run("/coach/checkin-memory", world);
    assertEquals([r.status, r.body.complete, r.body.reason], [200, true, "not_accepted"]);
    untouched(r.seen);
  }
  const yes = await run("/coach/checkin-memory", { consent: { accepted: true } });
  assert(yes.seen.includes("checkins"));
});

Deno.test("ST-172: a consent read that fails is 503 on both paths, never a yes", async () => {
  for (const path of ["/coach", "/coach/checkin-memory"]) {
    const r = await run(path, { consent: null, consentFails: true });
    assertEquals(r.status, 503);
    untouched(r.seen);
  }
});
