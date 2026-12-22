// App-level outbox singleton wired to the real Supabase client. The transport
// surfaces the PostgREST error code and HTTP status so the outbox can
// classify failures (retry vs dead-letter vs fix-and-retry).

import { isAuthRetryableFetchError } from "@supabase/supabase-js";
import { supabase } from "./supabase";
import { getDb, type OutboxOp } from "./db";
import { getCurrentUserId, onUserChange } from "./currentUser";
import { readPersistedUserId } from "./persistedSession";
import { notifyCheckinMemory } from "./checkinMemory";
import { dropRefusedExercisePref } from "./settings";
import {
  createOutbox,
  type OutboxTransport,
  type OutboxTransportContext,
  type TransportError,
} from "./outbox";
import { createMutationTransport } from "./mutationTransport";
import { bearerForOwner, type OwnerBearer } from "./ownerToken";
import { mutationsEnabled } from "./mutations";
import { buildStamp } from "./build";
import { reportError } from "./errors";

function toTransportError(
  error: { message: string; code?: string } | null,
  status: number | null,
): TransportError | null {
  if (!error) return null;
  return {
    message: error.message,
    code: error.code && error.code.length > 0 ? error.code : null,
    status,
  };
}

/**
 * A direct write's answer. postgrest-js reports a 404 with an EMPTY body as
 * success (it rewrites it to 204 with no error), so a gateway's bare 404 would
 * take a queued write out of the queue although nothing was saved (ST-30).
 * PostgREST itself answers these two writes with 200 or 201, never 204, and
 * its own 404 has a body, so a 204 here is that rewritten 404: hand it back as
 * the 404 it was. The outbox then keeps the item, as for any other 404.
 */
function directWriteError(
  error: { message: string; code?: string } | null,
  status: number | null | undefined,
): TransportError | null {
  if (!error && status === 204) {
    return { message: "The server's answer was an empty 404, so this was not saved", code: null, status: 404 };
  }
  return toTransportError(error, status ?? null);
}

/**
 * The token for this write's owner, read NOW, and checked against them
 * (ownerToken.ts, audit A-7): the request is then sent with exactly this
 * token, so a session that flips after the outbox's identity check can never
 * carry one account's queued write as another's.
 */
function ownerBearer(ownerId: string | null | undefined): Promise<OwnerBearer> {
  return bearerForOwner(ownerId, () => supabase.auth.getSession(), isAuthRetryableFetchError);
}

/** Sends with the checked token; supabase-js leaves an explicit Authorization
 *  header alone. `null` (no owner given) leaves the client's own token. */
function withBearer<Q extends { setHeader(name: string, value: string): Q }>(
  query: Q,
  authorization: string | null,
): Q {
  return authorization === null ? query : query.setHeader("Authorization", authorization);
}

export const transport: OutboxTransport = {
  async insert(table, payload, context) {
    const onConflict =
      table === "set_voids" || table === "set_notes"
        ? "set_id"
        : table === "exercise_prefs"
          ? "user_id,exercise_id"
          : "id";
    // set_notes MERGES on replay rather than ignoring the duplicate: a set
    // note is a last-write-wins edit, not an append-only training record.
    // The outbox lease serializes same-origin work while held. set_notes also
    // carries an enqueue-time stamp, and its trigger rejects a late older
    // request after a lease expires. exercise_prefs has its own equivalent
    // server-side guard.
    // exercise_prefs merges for the same reason; the `exercise_prefs_lww`
    // trigger drops a replay older than what the server already holds.
    const merges = table === "set_notes" || table === "exercise_prefs";
    const row = payload as Record<string, unknown>;
    // New note stamps are persisted at enqueue and survive retries. Legacy
    // rows have no payload stamp, so use their original queue creation time,
    // never the time this replay happens to reach the server.
    const stampedPayload = table === "set_notes"
      ? { ...row, updated_at: row.updated_at ?? context?.createdAt }
      : row;
    const bearer = await ownerBearer(context?.ownerId);
    if (!bearer.ok) return bearer.error;
    const { error, status } = await withBearer(
      supabase.from(table).upsert(stampedPayload, {
        onConflict,
        ignoreDuplicates: !merges,
      }),
      bearer.authorization,
    );
    return directWriteError(error, status);
  },
  async update(table, id, patch, context) {
    const bearer = await ownerBearer(context?.ownerId);
    if (!bearer.ok) return bearer.error;
    if (table === "sessions") {
      const patchFields = patch as Record<string, unknown>;
      const fieldTimestamps = Object.fromEntries(Object.keys(patchFields).map((field) => [
        field,
        context?.sessionPatchTimestamps?.[field as keyof NonNullable<OutboxTransportContext["sessionPatchTimestamps"]>] ??
          context?.createdAt,
      ]));
      const { data, error } = await withBearer(
        supabase.rpc("apply_session_patch", {
          p_session_id: id,
          p_patch: patchFields,
          p_field_timestamps: fieldTimestamps,
          p_precondition: "none",
        }),
        bearer.authorization,
      );
      if (error) return toTransportError(error, null);
      return data === true
        ? null
        : { message: "Session patch matched no owned row or precondition", code: "PGRST116", status: 406 };
    }
    const { error, status } = await withBearer(
      supabase
        .from(table)
        .update(patch as Record<string, unknown>)
        .eq("id", id)
        // Ask for the row back: without it a zero-row update reads as success
        // and the close leaves the queue while the server session stays open
        // (A-91). .single() makes PostgREST answer zero rows with PGRST116.
        .select("id")
        .single(),
      bearer.authorization,
    );
    return directWriteError(error, status);
  },
  async refreshAuth() {
    // getSession() refreshes an expired token when a refresh token exists.
    //
    // The distinction the outbox depends on: returning FALSE means the server
    // answered and there is no valid session, so the item is dead. THROWING
    // means we never found out. getSession() does not throw on a network
    // failure — it returns `session: null` with a retryable error, which is
    // the same shape as a real sign-out — so without this test the outbox's
    // "unreachable, keep it pending" branch could never fire and a timeout on
    // gym wifi dead-lettered a whole session's worth of sets.
    const { data, error } = await supabase.auth.getSession();
    if (data.session !== null) return true;
    if (error && isAuthRetryableFetchError(error)) throw error;
    return false;
  },
};

/**
 * What the outbox actually sends through (ST-88): each op as a mutation to
 * `apply_mutation`, falling back to `transport` above (the direct write) for
 * ops with no mutation yet, when the flag is off, or when the server does not
 * have the contract. `transport` stays exported as the direct path.
 */
const reportedFallbacks = new Set<string>();
export const mutationTransport: OutboxTransport = createMutationTransport({
  legacy: transport,
  client: supabase as never,
  enabled: mutationsEnabled,
  clientInfo: () => ({ platform: "pwa", build: buildStamp() }),
  currentUserId: getCurrentUserId,
  bearerFor: ownerBearer,
  onFallback: (op, reason) => {
    // The server lacks the contract or this version of a mutation: the write
    // still lands directly. Reported once per reason and table per page load.
    const key = `${reason}:${op.table}`;
    if (reportedFallbacks.has(key)) return;
    reportedFallbacks.add(key);
    reportError(new Error(`mutation fell back to a direct write (${reason}, ${op.table})`), "mutationTransport");
  },
});

export const outbox = createOutbox({
  getDb,
  transport: mutationTransport,
  // Queued writes leave `user_id` to the database default (auth.uid()), so
  // without this a set queued by one user and flushed after a different user
  // signed in would be stamped with the wrong owner — permanently, because
  // `sets` is append-only. Stamping the OWNER on the item lets the flusher
  // hold it for the person it belongs to instead.
  currentUserId: getCurrentUserId,
  // In the boot window the live identity is a token refresh away, but the
  // session on disk already says whose device this is (A-90).
  stampUserId: () => getCurrentUserId() ?? readPersistedUserId(),
  // Identity resolves asynchronously, and the flusher holds every stamped
  // item until it does. This is what un-holds them.
  onIdentityChange: onUserChange,
  // A checkins row with a note, once the SERVER has it, is worth reading for
  // a standing fact. Fire-and-forget and best-effort by design (see
  // notifyCheckinMemory): the check-in already saved, this rides along after.
  onSynced: (op: OutboxOp, ownerId: string | null) => {
    if (op.kind === "insert" && op.table === "checkins" && op.payload.note) {
      notifyCheckinMemory(ownerId);
    }
  },
  // The server refused a pref for good (the exercise is gone or not this
  // person's to see): forget it locally, or every reconcile would send it
  // again.
  onDiscarded: (op: OutboxOp) => {
    if (op.kind === "insert" && op.table === "exercise_prefs") {
      dropRefusedExercisePref(op.payload.exercise_id, op.payload.updated_at);
    }
  },
});
