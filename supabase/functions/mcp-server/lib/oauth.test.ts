import { assertEquals } from "jsr:@std/assert@^1";

Deno.env.set("SUPABASE_URL", "https://ref.supabase.co");
Deno.env.set("SUPABASE_ANON_KEY", "anon-not-used-here");

const {
  callerFromClaims,
  decodeJwtPayload,
  looksLikeJwt,
  protectedResourceMetadata,
  resourceMetadataUrl,
  verifyOAuthToken,
} = await import("./oauth.ts");

const USER = "00000000-0000-4000-8000-000000000002";

function jwt(payload: Record<string, unknown>): string {
  const enc = (v: unknown) =>
    btoa(JSON.stringify(v))
      .replaceAll("+", "-")
      .replaceAll("/", "_")
      .replace(/=+$/, "");
  return `${enc({ alg: "ES256", typ: "JWT" })}.${enc(payload)}.signature`;
}

Deno.test("existing credential shapes are never mistaken for a JWT", () => {
  assertEquals(looksLikeJwt("stl_" + "A".repeat(43)), false);
  assertEquals(looksLikeJwt(crypto.randomUUID() + crypto.randomUUID()), false);
  assertEquals(looksLikeJwt("test-secret-do-not-use"), false);
  assertEquals(looksLikeJwt(jwt({ sub: USER })), true);
});

Deno.test("a payload that is not JSON decodes to null, not a throw", () => {
  assertEquals(decodeJwtPayload("aaa.bm90IGpzb24.sig"), null);
  assertEquals(decodeJwtPayload(jwt({ sub: USER }))?.sub, USER);
});

Deno.test(
  "only an OAuth token with a client and a user becomes a caller",
  () => {
    assertEquals(
      callerFromClaims({ sub: USER, role: "authenticated", aud: "authenticated", client_id: "c1" }),
      { userId: USER, label: "oauth client c1", ephemeral: false },
    );
    // A plain PWA session token: no client_id. Refused on purpose.
    assertEquals(callerFromClaims({ sub: USER, role: "authenticated", aud: "authenticated" }), null);
    assertEquals(
      callerFromClaims({ sub: USER, role: "anon", aud: "authenticated", client_id: "c1" }),
      null,
    );
    assertEquals(
      callerFromClaims({ sub: "", role: "authenticated", aud: "authenticated", client_id: "c1" }),
      null,
    );
  },
);

Deno.test("a token the auth server accepts resolves to its user", async () => {
  const token = jwt({ sub: USER, role: "authenticated", aud: "authenticated", client_id: "c1" });
  const result = await verifyOAuthToken(token, "req-1", () =>
    Promise.resolve({ data: { user: { id: USER } }, error: null }),
  );
  assertEquals(result, {
    userId: USER,
    label: "oauth client c1",
    ephemeral: false,
  });
});

Deno.test(
  "a token whose claims disagree with the auth server is rejected",
  async () => {
    const token = jwt({ sub: USER, role: "authenticated", aud: "authenticated", client_id: "c1" });
    const result = await verifyOAuthToken(token, "req-2", () =>
      Promise.resolve({ data: { user: { id: "someone-else" } }, error: null }),
    );
    assertEquals(result, "rejected");
  },
);

Deno.test(
  "an auth server that says no is rejected; one we cannot reach is unavailable",
  async () => {
    const token = jwt({ sub: USER, role: "authenticated", aud: "authenticated", client_id: "c1" });
    assertEquals(
      await verifyOAuthToken(token, "req-3", () =>
        Promise.resolve({
          data: { user: null },
          error: { status: 401, name: "AuthApiError" },
        }),
      ),
      "rejected",
    );
    assertEquals(
      await verifyOAuthToken(token, "req-4", () =>
        Promise.resolve({
          data: { user: null },
          error: { status: 0, name: "AuthRetryableFetchError" },
        }),
      ),
      "unavailable",
    );
    assertEquals(
      await verifyOAuthToken(token, "req-5", () =>
        Promise.reject(new Error("socket hang up")),
      ),
      "unavailable",
    );
  },
);

Deno.test(
  "a session token without client_id is rejected before any network call",
  async () => {
    let called = false;
    const result = await verifyOAuthToken(
      jwt({ sub: USER, role: "authenticated", aud: "authenticated" }),
      "req-6",
      () => {
        called = true;
        return Promise.resolve({ data: { user: { id: USER } }, error: null });
      },
    );
    assertEquals(result, "rejected");
    assertEquals(called, false);
  },
);

Deno.test("metadata names this resource and the project's auth server", () => {
  const doc = protectedResourceMetadata();
  assertEquals(doc.resource, "https://ref.supabase.co/functions/v1/mcp-server");
  assertEquals(doc.authorization_servers, ["https://ref.supabase.co/auth/v1"]);
  assertEquals(doc.bearer_methods_supported, ["header"]);
  assertEquals(
    resourceMetadataUrl(),
    "https://ref.supabase.co/functions/v1/mcp-server/.well-known/oauth-protected-resource",
  );
});

// --- BE-012 (ST-36): what a token has to say about WHERE it is for ---
//
// These run the real verifier, supabase-js included, against a stand-in for
// Supabase Auth's GET /user. The stand-in checks what supabase/auth v2.200.0
// checks there and nothing more: signature, expiry, an audience, a live session
// (internal/api/auth.go and user.go at 59ac1a4). It does not look at the
// issuer, scope or resource, because the real one does not. Keys, users and
// sessions are made up here.

const CLIENT = "00000000-0000-4000-8000-0000000000c1";
const SESSION = "00000000-0000-4000-8000-0000000000e1";
const RESOURCE = "https://ref.supabase.co/functions/v1/mcp-server";
const ES256 = { name: "ECDSA", namedCurve: "P-256" };
const SIGN = { name: "ECDSA", hash: "SHA-256" };

const projectKey = await crypto.subtle.generateKey(ES256, true, [
  "sign",
  "verify",
]);
const strangerKey = await crypto.subtle.generateKey(ES256, true, [
  "sign",
  "verify",
]);

function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

/** The claims Supabase documents for an OAuth access token. A key set to
 *  undefined in `over` is left out of the token. */
function oauthClaims(
  over: Record<string, unknown> = {},
): Record<string, unknown> {
  const now = Math.floor(Date.now() / 1000);
  return {
    iss: "https://ref.supabase.co/auth/v1",
    aud: "authenticated",
    sub: USER,
    role: "authenticated",
    iat: now,
    exp: now + 3600,
    aal: "aal1",
    session_id: SESSION,
    is_anonymous: false,
    client_id: CLIENT,
    scope: "email",
    ...over,
  };
}

async function signed(
  claims: Record<string, unknown>,
  key: CryptoKeyPair = projectKey,
): Promise<string> {
  const text = new TextEncoder();
  const head = base64url(
    text.encode(JSON.stringify({ alg: "ES256", typ: "JWT" })),
  );
  const body = base64url(text.encode(JSON.stringify(claims)));
  const signature = await crypto.subtle.sign(
    SIGN,
    key.privateKey,
    text.encode(`${head}.${body}`),
  );
  return `${head}.${body}.${base64url(new Uint8Array(signature))}`;
}

async function authUserEndpoint(
  token: string,
  sessions: Set<string>,
): Promise<Response> {
  const refuse = (status: number, code: string) =>
    Response.json({ code: status, error_code: code, msg: code }, { status });
  const [head, body, signature] = token.split(".");
  const valid = await crypto.subtle.verify(
    SIGN,
    projectKey.publicKey,
    Uint8Array.from(
      atob(signature.replaceAll("-", "+").replaceAll("_", "/")),
      (c) => c.charCodeAt(0),
    ),
    new TextEncoder().encode(`${head}.${body}`),
  );
  const claims = decodeJwtPayload(token) ?? {};
  if (!valid || Number(claims.exp) <= Date.now() / 1000) {
    return refuse(403, "bad_jwt");
  }
  if (!sessions.has(String(claims.session_id))) {
    return refuse(403, "session_not_found");
  }
  if (!claims.aud) return refuse(400, "validation_failed");
  return Response.json({ id: claims.sub, aud: "authenticated" });
}

/** Verify through the default client. Also says whether Auth was asked. */
async function verifyAgainstAuth(
  token: string,
  sessions = new Set([SESSION]),
): Promise<{ accepted: boolean; result: unknown; asked: boolean }> {
  const realFetch = globalThis.fetch;
  let asked = false;
  globalThis.fetch = (input, init) => {
    const url = input instanceof Request ? input.url : String(input);
    assertEquals(url, "https://ref.supabase.co/auth/v1/user");
    asked = true;
    const bearer = new Headers(init?.headers).get("authorization") ?? "";
    return authUserEndpoint(bearer.replace("Bearer ", ""), sessions);
  };
  try {
    const result = await verifyOAuthToken(token, "req-be012");
    return { accepted: typeof result === "object", result, asked };
  } finally {
    globalThis.fetch = realFetch;
  }
}

Deno.test("BE-012: the token Supabase issues today is accepted", async () => {
  const { result } = await verifyAgainstAuth(await signed(oauthClaims()));
  assertEquals(result, {
    userId: USER,
    label: `oauth client ${CLIENT}`,
    ephemeral: false,
  });
});

Deno.test(
  "BE-012: a token addressed to this server is accepted, so an audience hook can be turned on",
  async () => {
    for (const aud of [RESOURCE, [RESOURCE], ["authenticated"]]) {
      const { accepted } = await verifyAgainstAuth(
        await signed(oauthClaims({ aud })),
      );
      assertEquals(accepted, true, JSON.stringify(aud));
    }
  },
);

Deno.test(
  "BE-012: a token addressed elsewhere, or nowhere, is rejected before Auth is asked",
  async () => {
    for (
      const aud of [
        "https://api.example.com",
        `${RESOURCE}/`,
        `${RESOURCE}-two`,
        "https://other.supabase.co/functions/v1/mcp-server",
        CLIENT, // what an ID token carries
        ["https://api.example.com"],
        "",
        [],
        null,
        undefined,
        { authenticated: true },
      ]
    ) {
      const { result, asked } = await verifyAgainstAuth(
        await signed(oauthClaims({ aud })),
      );
      assertEquals([result, asked], ["rejected", false], JSON.stringify(aud));
    }
  },
);

Deno.test("BE-012: an app session token is rejected", async () => {
  const { result, asked } = await verifyAgainstAuth(
    await signed(oauthClaims({ client_id: undefined, scope: undefined })),
  );
  assertEquals([result, asked], ["rejected", false]);
});

Deno.test("BE-012: expired, forged and revoked tokens are rejected", async () => {
  const past = Math.floor(Date.now() / 1000) - 60;
  const good = await signed(oauthClaims());
  const cases: [string, string, Set<string>][] = [
    ["expired", await signed(oauthClaims({ exp: past })), new Set([SESSION])],
    [
      "another issuer's key",
      await signed(
        oauthClaims({ iss: "https://other.supabase.co/auth/v1" }),
        strangerKey,
      ),
      new Set([SESSION]),
    ],
    // Disconnect deletes the client's sessions, so the token's own is gone.
    ["revoked", good, new Set()],
  ];
  for (const [name, token, sessions] of cases) {
    const { result, asked } = await verifyAgainstAuth(token, sessions);
    assertEquals([result, asked], ["rejected", true], name);
  }
});

// The gap that stays open. Supabase drops RFC 8707's `resource` after the code
// exchange and has no custom scopes, so today's tokens cannot say "for the MCP
// server" or "read only". These record that; requiring either claim would
// refuse every connected client. If Supabase starts sending one, change them.
Deno.test(
  "BE-012 KNOWN GAP: scope, resource and issuer claims do not narrow access",
  async () => {
    for (
      const over of [
        { scope: undefined },
        { scope: "" },
        { scope: "openid" },
        { resource: "https://api.example.com" },
        // Only this project's key can sign this, so it is not a forgery route.
        { iss: "https://other.supabase.co/auth/v1" },
        { client_id: "00000000-0000-4000-8000-0000000000c2" },
      ]
    ) {
      const { accepted } = await verifyAgainstAuth(
        await signed(oauthClaims(over)),
      );
      assertEquals(accepted, true, JSON.stringify(over));
    }
  },
);
