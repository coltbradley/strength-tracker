// Who is calling, and are they allowed to.
//
// MCP clients (Claude Desktop, claude.ai, ChatGPT, anything speaking the
// protocol) authenticate with a static `Authorization: Bearer <token>` header.
// They have no Supabase session to offer, so the token IS the identity: it is
// hashed and looked up in `mcp_tokens`, which maps it to a user id. Every tool
// then filters and stamps that id.
//
// Only the SHA-256 of a token is ever stored. A database leak yields digests,
// not working credentials. Tokens are minted by scripts/issue-mcp-token.mjs.
//
// OAUTH: clients that sign in (ChatGPT, claude.ai) send a Supabase OAuth access
// token instead. lib/oauth.ts verifies it and yields the same Caller, so nothing
// past this file can tell the two apart. See docs/decisions.md 2026-09-13.

import { getClient } from "./db.ts";
import { log } from "./log.ts";
import {
  looksLikeJwt,
  resourceMetadataUrl,
  verifyOAuthToken,
} from "./oauth.ts";

/** The authenticated caller. `label` is for logs only, never for authorization. */
export interface Caller {
  userId: string;
  label: string;
  ephemeral: boolean;
  /**
   * TP-9: what the in-app coach wrote on the turn's short-lived token: its
   * PROMPT_VERSION and the model it called. Null on every other credential
   * (a long-lived token cannot carry them: mcp_tokens_provenance_short_lived).
   */
  promptVersion?: string | null;
  modelId?: string | null;
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/** 401 that tells a client HOW to authenticate, per RFC 9110 and RFC 9728.
 *  `resource_metadata` is how ChatGPT and claude.ai find the sign-in flow; a
 *  client holding a static token never sees this unless its token is bad. */
function unauthorized(detail: string): Response {
  return new Response(JSON.stringify({ error: "Unauthorized", detail }), {
    status: 401,
    headers: {
      "content-type": "application/json",
      "www-authenticate": `Bearer realm="strength-tracker", resource_metadata="${resourceMetadataUrl()}"`,
    },
  });
}

function bearerToken(req: Request): string {
  const header = req.headers.get("authorization") ?? "";
  // Scheme is case-insensitive per RFC 9110. Some clients send the token in
  // x-api-key instead (ChatGPT custom connectors, a few MCP hosts), so accept
  // that too rather than failing a caller that is doing nothing wrong.
  const match = /^Bearer\s+(.+)$/i.exec(header);
  if (match) return match[1].trim();
  return (req.headers.get("x-api-key") ?? "").trim();
}

/**
 * Resolve the caller, or return a ready-to-send 401/500.
 *
 * The token lookup and the `last_used_at` stamp are ONE statement: an UPDATE
 * that returns the row it matched. That keeps authentication to a single round
 * trip while still leaving an audit trail of which credential is live.
 */
export async function resolveCaller(
  req: Request,
  requestId: string,
): Promise<Caller | Response> {
  const token = bearerToken(req);
  if (token.length === 0) {
    return unauthorized("Send Authorization: Bearer <token>.");
  }

  // Supabase OAuth access token (ChatGPT, claude.ai, any client that signed in).
  // Checked before the mcp_tokens lookup: a JWT is
  // never in mcp_tokens, so looking it up would only spend a round trip.
  if (looksLikeJwt(token)) {
    const result = await verifyOAuthToken(token, requestId);
    if (result === "rejected") {
      return unauthorized("Sign in again, or use an MCP token.");
    }
    if (result === "unavailable") {
      return new Response(
        JSON.stringify({
          error: "Could not verify credentials",
          request_id: requestId,
        }),
        { status: 503, headers: { "content-type": "application/json" } },
      );
    }
    return result;
  }

  let client;
  try {
    client = getClient();
  } catch (err) {
    log("error", "auth_misconfigured", {
      request_id: requestId,
      error: err instanceof Error ? err.message : String(err),
    });
    return new Response(JSON.stringify({ error: "Server is not configured" }), {
      status: 500,
      headers: { "content-type": "application/json" },
    });
  }

  const hash = await sha256Hex(token);
  const now = new Date().toISOString();
  const { data, error } = await client
    .from("mcp_tokens")
    .update({ last_used_at: now })
    .eq("token_sha256", hash)
    .is("revoked_at", null)
    // expires_at is NULL for every token a person pastes into an MCP client,
    // and set only on the short-lived ones the coach function mints per turn.
    // A permanent token must keep working exactly as before, so the filter has
    // to accept null rather than compare it.
    .or(`expires_at.is.null,expires_at.gt.${now}`)
    .select("user_id, label, expires_at, prompt_version, model_id")
    .maybeSingle();

  if (error) {
    // A lookup failure is a server problem, not a credential problem. Saying
    // "unauthorized" here would send someone hunting a token that is fine.
    log("error", "auth_lookup_failed", {
      request_id: requestId,
      error: error.message,
    });
    return new Response(
      JSON.stringify({
        error: "Could not verify credentials",
        request_id: requestId,
      }),
      { status: 503, headers: { "content-type": "application/json" } },
    );
  }

  if (!data) {
    log("warn", "auth_rejected", { request_id: requestId });
    return unauthorized("Unknown or revoked token.");
  }

  const row = data as {
    user_id: string;
    label: string;
    expires_at: string | null;
    prompt_version?: string | null;
    model_id?: string | null;
  };
  return {
    userId: row.user_id,
    label: row.label,
    ephemeral: row.expires_at != null,
    promptVersion: row.prompt_version ?? null,
    modelId: row.model_id ?? null,
  };
}
