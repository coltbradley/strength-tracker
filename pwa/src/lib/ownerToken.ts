// A queued write goes out only with its owner's token (audit A-7, #124).
//
// The outbox checks the live identity before each send (`replayable` and the
// `requestOwner` captured in its send loop), but supabase-js reads the token
// later, inside the request. If the session flipped in between, one account's
// queued write would go out with another account's token and be recorded as
// theirs, on append-only tables. So both transports (the direct write in
// sync.ts and `apply_mutation` in mutationTransport.ts) read the session here,
// compare the access token's own `sub` with the write's owner, and send with
// EXACTLY that token, as an explicit Authorization header (supabase-js leaves
// one it is given alone): the token checked is the token used. The iPhone does
// the same in `HTTPClient.send(_:owner:)` (ST-160).
//
//   sub is the owner           -> sent with that token
//   sub is another account     -> nothing sent: `other_account`, retryable
//                                 (status null), so the outbox keeps the item
//                                 pending and its next pass HOLDS it for its
//                                 owner (outbox.ts `replayable`). Never dead,
//                                 never acknowledged.
//   not a readable JWT         -> sent with that token: the server, which
//                                 cannot authenticate it as anyone, answers
//   no session, could not ask  -> nothing sent; retryable, as a network failure
//   no session                 -> nothing sent; 401, what the server answers an
//                                 anonymous write, so classify() tries one
//                                 refresh exactly as before
//   no owner                   -> no check: only a single-user outbox (no
//                                 identity source, tests) sends unstamped items
//
// This is not authorization: the server still verifies the token. It only
// guarantees the client never PRESENTS one account's write under another's.

import type { TransportError } from "./outbox";

/** A queued write refused before sending because the live token is another
 *  account's. Retryable: the outbox's next pass holds it for its owner. */
export const OTHER_ACCOUNT_CODE = "other_account";

/**
 * The `sub` claim of a JWT (its account id), or null when the token is not a
 * readable JWT or carries no `sub`. Decoding only: the server verifies the
 * signature.
 */
export function jwtSubject(token: string): string | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const b64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const binary = atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4));
    const json = new TextDecoder().decode(Uint8Array.from(binary, (c) => c.charCodeAt(0)));
    const claims: unknown = JSON.parse(json);
    if (claims === null || typeof claims !== "object") return null;
    const sub = (claims as { sub?: unknown }).sub;
    return typeof sub === "string" ? sub : null;
  } catch {
    return null;
  }
}

/** What `supabase.auth.getSession()` answers, as far as this needs it. */
export interface SessionAnswer {
  data: { session: { access_token: string } | null };
  error: unknown;
}

/**
 * The Authorization header to send one queued write with, or the error that
 * stops it being sent. `authorization: null` means no owner was given, so
 * nothing is checked and the client attaches its own token, as before.
 */
export type OwnerBearer =
  | { ok: true; authorization: string | null }
  | { ok: false; error: TransportError };

/**
 * Reads the session NOW and decides whether a write owned by `owner` may be
 * sent with its token. Call it immediately before the request and send with
 * the returned header, never with a token read again later.
 */
export async function bearerForOwner(
  owner: string | null | undefined,
  readSession: () => Promise<SessionAnswer>,
  couldNotAsk: (error: unknown) => boolean,
): Promise<OwnerBearer> {
  if (typeof owner !== "string") return { ok: true, authorization: null };
  const { data, error } = await readSession();
  const token = data.session?.access_token;
  if (!token) {
    if (error && couldNotAsk(error)) {
      return {
        ok: false,
        error: { message: "Could not read the session, so this write was not sent", code: null, status: null },
      };
    }
    return { ok: false, error: { message: "Not signed in, so this write was not sent", code: null, status: 401 } };
  }
  const sub = jwtSubject(token);
  if (sub !== null && sub.toLowerCase() !== owner.toLowerCase()) {
    return {
      ok: false,
      error: {
        message: "The signed-in account is not this write's owner, so it was not sent. It waits for its owner.",
        code: OTHER_ACCOUNT_CODE,
        status: null,
      },
    };
  }
  return { ok: true, authorization: `Bearer ${token}` };
}
