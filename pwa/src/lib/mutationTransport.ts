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
//   accepted                  -> null (synced)
//   rejected(SQLSTATE)        -> that code, with PostgREST's HTTP status for it
//                                (23514 -> 400, 23503 -> 409, 42501 -> 403)
//   rejected(named code)      -> that code, 422: a judgement on the row
//   retry(parent_missing)     -> code `parent_missing`: dead, 'blocked'. The
//                                queue is in order, so the parent is either
//                                dead, held, or was never queued here; Retry
//                                (retryDead) re-runs it once the parent lands,
//                                as it does for a direct write's 23503.
//   retry(anything else)      -> retryable: stays pending, flush stops
//   unsupported               -> the direct write, as before this change
//   a transport error         -> passed through untouched (401 still refreshes)
//
// `unsupported` and a missing `apply_mutation` (PGRST202) fall back to the
// direct write. That is safe while M5 has not revoked the table grants, and
// it is what lets this build ship ahead of, or behind, the migrations.

import type { OutboxOp } from "./db";
import type { OutboxTransport, OutboxTransportContext, TransportError } from "./outbox";
import {
  MUTATION_VERSIONS,
  PARENT_MISSING,
  isMutationName,
  parseMutationResult,
  type MutationEnvelope,
} from "./mutations";
import { opToMutation } from "./mutationOps";

export interface RawMutationRpc {
  rpc(
    fn: "apply_mutation",
    args: { p_envelope: MutationEnvelope },
  ): PromiseLike<{ data: unknown; error: { message: string; code?: string } | null; status?: number | null }>;
}

export interface MutationTransportDeps {
  /** The direct-write transport: the fallback, and the path for ops with no
   *  mutation yet (check-ins, symptoms, prompts, feedback). */
  legacy: OutboxTransport;
  client: RawMutationRpc;
  enabled: () => boolean;
  clientInfo: () => { platform: string; build: string };
  /** Told each time an op went the direct way although mutations are on. */
  onFallback?: (op: OutboxOp, reason: string) => void;
}

/** PostgREST's HTTP status for a Postgres error class, so `deadKind` reads a
 *  mutation's refusal the way it read the same refusal from a direct write. */
export function statusForRejection(code: string): number {
  if (code === "42501") return 403;
  if (code === "23503" || code === "23505") return 409;
  if (/^2[23][0-9A-Z]{3}$/.test(code)) return 400;
  return 422;
}

function isMissingContract(error: { code?: string }, status: number | null | undefined): boolean {
  return error.code === "PGRST202" || (status === 404 && !error.code);
}

export function createMutationTransport(deps: MutationTransportDeps): OutboxTransport {
  const { legacy, client, enabled, clientInfo, onFallback } = deps;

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
    const response = await client.rpc("apply_mutation", { p_envelope: envelope });
    if (response.error) {
      if (isMissingContract(response.error, response.status)) {
        onFallback?.(op, "no_contract");
        return direct();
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
        return null;
      case "unsupported":
        onFallback?.(op, result.code ?? "unsupported");
        return direct();
      case "retry":
        if (result.code === PARENT_MISSING) {
          return {
            message: "This write's session or set is not on the server yet",
            code: PARENT_MISSING,
            status: null,
          };
        }
        return { message: result.message ?? `Try again later (${result.code ?? "retry"})`, code: null, status: null };
      case "rejected": {
        const code = result.code ?? "rejected";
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
