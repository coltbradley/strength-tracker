// The outbox transport on the mutation contract (ST-88 M2 step 5).
//
// The outbox itself does not change what it means: same order, same holding
// of another account's items, same held correction voids, same `classify()`
// and `deadKind()`. Only the wire does. Each queued op becomes one envelope
// sent to `apply_mutation` under the item's own durable mutation id, and the
// server's answer is turned back into the `TransportError` shape the outbox
// already understands, so a refusal lands in OutboxSheet exactly as a direct
// write's constraint error did:
//
//   accepted                  -> null (synced); a `log_set` whose prescription
//                                the server dropped (`prescription_dropped`)
//                                tells the outbox, which reports the op to
//                                onSynced with `prescription_id: null`, as the
//                                direct path's fk-prescription rewrite did
//   rejected(SQLSTATE)        -> that code, with PostgREST's HTTP status for it
//                                (23514 -> 400, 23503 -> 409, 42501 -> 403)
//   rejected(server fault)    -> that code, 500: dead but 'unknown', so Retry
//                                is offered (outbox.ts isServerFaultCode). The
//                                dispatcher answers these as retry now; this
//                                is for a server that still ledgers them.
//   rejected(mutation_id_reused) -> that code: dead, 'blocked'; Retry
//                                (retryDead) sends it under a fresh id
//   rejected(named code)      -> that code, 422: a judgement on the row
//   retry(parent_missing)     -> code `parent_missing`: dead, 'blocked'. The
//                                queue is in order, so the parent is either
//                                dead, held, or was never queued here; Retry
//                                (retryDead) re-runs it once the parent lands,
//                                as it does for a direct write's 23503.
//   retry(server fault)       -> that SQLSTATE, 500: dead, 'unknown'. A bug in
//                                a mutation function will not fix itself
//                                between flushes, so it must not stall every
//                                write behind it; Retry re-runs it after the
//                                server is fixed (the dispatcher never
//                                ledgered it, and retryDead rotates the id).
//   retry(42501)              -> a missing GRANT (ST-150): the dispatcher
//                                answers retry/42501 only when the engine
//                                refused its own code a privilege; a policy's
//                                or a function's 42501 is `rejected`. 42501,
//                                403, the direct write's answer to the same
//                                missing grant: dead, so it does not stall the
//                                writes behind it, 'blocked', so Retry runs it
//                                once a migration restores the grant.
//   retry(anything else)      -> retryable: stays pending, flush stops
//   unsupported               -> the direct write, as before this change,
//                                but only while the signed-in account is still
//                                the one the item was sent as (else retryable:
//                                the outbox keeps it, held for its owner)
//   a transport error         -> passed through untouched (401 still refreshes;
//                                a server-fault SQLSTATE such as a failed
//                                ASSERT's P0004 is dead and 'unknown' too)
//   another account's token   -> nothing sent: `other_account`, retryable, so
//                                the outbox holds the item for its owner
//                                (ownerToken.ts, audit A-7). Checked right
//                                before the request, which carries exactly
//                                the token that was checked.
//
// `unsupported` and a missing `apply_mutation` (PGRST202) fall back to the
// direct write. That is safe while M5 has not revoked the table grants, and
// it is what lets this build ship ahead of, or behind, the migrations. It
// also means the server's kill switch reroutes these writes rather than
// stopping them (docs/decisions.md 2026-12-07, "Kill switch"). The native
// apps have no direct path and must not copy this: they hold `unsupported`
// (docs/rules/offline.md, "unsupported: the PWA falls back, native holds").

import type { OutboxOp } from "./db";
import { isServerFaultCode, MUTATION_ID_REUSED_CODE } from "./outbox";
import type { OutboxTransport, OutboxTransportContext, TransportError } from "./outbox";
import {
  MUTATION_VERSIONS,
  PARENT_MISSING,
  isMutationName,
  parseMutationResult,
  type MutationEnvelope,
} from "./mutations";
import { opToMutation } from "./mutationOps";
import type { OwnerBearer } from "./ownerToken";

type RawMutationResponse = {
  data: unknown;
  error: { message: string; code?: string } | null;
  status?: number | null;
};

export interface RawMutationRpc {
  rpc(fn: "apply_mutation", args: { p_envelope: MutationEnvelope }): PromiseLike<RawMutationResponse> & {
    /** postgrest-js's per-request header: how the checked token is attached
     *  (ownerToken.ts). The request is sent only when awaited. */
    setHeader(name: string, value: string): PromiseLike<RawMutationResponse>;
  };
}

export interface MutationTransportDeps {
  /** The direct-write transport: the fallback, and the path for ops with no
   *  mutation yet (feedback, prompts, pain checks, daily readiness). */
  legacy: OutboxTransport;
  client: RawMutationRpc;
  enabled: () => boolean;
  clientInfo: () => { platform: string; build: string };
  /** Told each time an op went the direct way although mutations are on. */
  onFallback?: (op: OutboxOp, reason: string) => void;
  /**
   * The signed-in account now. A fallback direct write is made AFTER the
   * `apply_mutation` round trip, and a direct write takes its owner from
   * whatever session is live when it is sent (`user_id` defaults to
   * `auth.uid()`), so it is only made while the account is still the one
   * the outbox sent the item as (`context.ownerId`). Otherwise the item is
   * answered retryable and the outbox keeps it, held for its owner.
   */
  currentUserId?: () => string | null;
  /**
   * The token to send `context.ownerId`'s write with, read at the moment it
   * is attached (`bearerForOwner`, audit A-7): another account's token sends
   * nothing and answers retryable `other_account`, so the outbox holds the
   * item for its owner. The direct path checks for itself (sync.ts).
   */
  bearerFor?: (ownerId: string | null | undefined) => Promise<OwnerBearer>;
}

/** PostgREST's HTTP status for a Postgres error class, so `deadKind` reads a
 *  mutation's refusal the way it read the same refusal from a direct write. */
export function statusForRejection(code: string): number {
  if (isServerFaultCode(code)) return 500;
  if (code === "42501") return 403;
  if (code === "23503" || code === "23505") return 409;
  if (/^2[23][0-9A-Z]{3}$/.test(code)) return 400;
  return 422;
}

function isMissingContract(error: { code?: string }, status: number | null | undefined): boolean {
  return error.code === "PGRST202" || (status === 404 && !error.code);
}

export function createMutationTransport(deps: MutationTransportDeps): OutboxTransport {
  const { legacy, client, enabled, clientInfo, onFallback, currentUserId, bearerFor } = deps;

  /** The direct write after the round trip, only for the same account. */
  function fallBack(
    op: OutboxOp,
    reason: string,
    context: OutboxTransportContext,
    direct: () => Promise<TransportError | null>,
  ): Promise<TransportError | null> {
    if (currentUserId && context.ownerId !== undefined && currentUserId() !== context.ownerId) {
      return Promise.resolve({
        message: "The signed-in account changed while this write was being sent",
        code: null,
        status: null,
      });
    }
    onFallback?.(op, reason);
    return direct();
  }

  async function viaMutation(
    op: OutboxOp,
    context: OutboxTransportContext | undefined,
    direct: () => Promise<TransportError | null>,
  ): Promise<TransportError | null> {
    if (!enabled() || !context?.mutationId) return direct();
    const mutation = opToMutation(op, {
      createdAt: context.createdAt,
      sessionPatchTimestamps: context.sessionPatchTimestamps,
      correctionLink: context.correctionLink,
    });
    if (!mutation || !isMutationName(mutation.name)) return direct();
    const envelope: MutationEnvelope = {
      mutation_id: context.mutationId,
      name: mutation.name,
      version: MUTATION_VERSIONS[mutation.name],
      client: clientInfo(),
      // The queue time, fixed across retries; informational only (not hashed).
      issued_at: context.createdAt,
      args: mutation.args as MutationEnvelope["args"],
    };
    // A refusal is returned as is, never sent the direct way instead: that
    // would present the same token.
    const bearer = bearerFor ? await bearerFor(context.ownerId) : null;
    if (bearer && !bearer.ok) return bearer.error;
    const call = client.rpc("apply_mutation", { p_envelope: envelope });
    const response = await (bearer?.authorization ? call.setHeader("Authorization", bearer.authorization) : call);
    if (response.error) {
      if (isMissingContract(response.error, response.status)) {
        return fallBack(op, "no_contract", context, direct);
      }
      return {
        message: response.error.message,
        code: response.error.code && response.error.code.length > 0 ? response.error.code : null,
        status: response.status ?? null,
      };
    }
    const result = parseMutationResult(response.data);
    if (result.mutation_id !== undefined && result.mutation_id !== envelope.mutation_id) {
      return { message: "The server answered about a different write", code: null, status: null };
    }
    switch (result.status) {
      case "accepted":
        if (op.kind === "insert" && op.table === "sets" && result.data?.prescription_dropped === true) {
          context.onLanded?.({ prescriptionDropped: true });
        }
        return null;
      case "unsupported":
        return fallBack(op, result.code ?? "unsupported", context, direct);
      case "retry":
        if (result.code === PARENT_MISSING) {
          return {
            message: "This write's session or set is not on the server yet",
            code: PARENT_MISSING,
            status: null,
          };
        }
        if (isServerFaultCode(result.code) || result.code === "42501") {
          return {
            message: result.message ?? `The server could not apply this write (${result.code})`,
            code: result.code!,
            status: statusForRejection(result.code!),
          };
        }
        return { message: result.message ?? `Try again later (${result.code ?? "retry"})`, code: null, status: null };
      case "rejected": {
        const code = result.code ?? "rejected";
        if (code === MUTATION_ID_REUSED_CODE) {
          return { message: result.message ?? code, code, status: null };
        }
        return { message: result.message ?? code, code, status: statusForRejection(code) };
      }
    }
  }

  return {
    insert(table, payload, context) {
      const op = { kind: "insert", table, payload } as OutboxOp;
      return viaMutation(op, context, () => legacy.insert(table, payload, context));
    },
    update(table, id, patch, context) {
      const op = { kind: "update", table, id, patch } as OutboxOp;
      return viaMutation(op, context, () => legacy.update(table, id, patch, context));
    },
    refreshAuth: legacy.refreshAuth ? () => legacy.refreshAuth!() : undefined,
  };
}
