// One mutation sent now, for a write made looking at the screen (ST-151).
//
// Not the outbox: a plan edit or a yes to a coach's draft is refused in front
// of the person, never replayed later. The answer is one of three:
//   accepted  the server holds it
//   refused   an error in the shape a direct write gives, so a caller reads
//             the same SQLSTATE either way. `retry` is one of these too: there
//             is no queue here, so the person tries again
//   direct    the server cannot run it (`unsupported`, or no contract yet), or
//             mutations are off: the caller makes the direct write it always
//             made. That ends at M5, as it does in mutationTransport.ts.
// A request that failed with no answer is `refused`, never `direct`: the write
// may have landed, and sending it twice is not this file's decision to make.
import { buildStamp } from "./build";
import { reportError } from "./errors";
import {
  MUTATION_VERSIONS,
  mutationsEnabled,
  parseMutationResult,
  type MutationArgs,
  type MutationName,
} from "./mutations";
import { supabase } from "./supabase";
import { uuid } from "./uuid";

export type OnlineAnswer =
  | { status: "accepted"; data: Record<string, unknown> }
  | { status: "refused"; error: { message: string; code: string | null } }
  | { status: "direct" };

const reported = new Set<string>();

function direct(name: MutationName, reason: string): OnlineAnswer {
  if (!reported.has(name)) {
    reported.add(name);
    reportError(
      new Error(`mutation fell back to a direct write (${reason}, ${name})`),
      "onlineMutation",
    );
  }
  return { status: "direct" };
}

export async function sendMutation<N extends MutationName>(
  name: N,
  args: MutationArgs[N],
): Promise<OnlineAnswer> {
  if (!mutationsEnabled()) return { status: "direct" };
  const mutation_id = uuid();
  const { data, error, status } = await supabase.rpc("apply_mutation", {
    p_envelope: {
      mutation_id,
      name,
      version: MUTATION_VERSIONS[name],
      client: { platform: "pwa", build: buildStamp() },
      issued_at: new Date().toISOString(),
      args,
    },
  });
  if (error) {
    if (error.code === "PGRST202" || (status === 404 && !error.code)) {
      return direct(name, "no_contract");
    }
    return {
      status: "refused",
      error: { message: error.message, code: error.code || null },
    };
  }
  const result = parseMutationResult(data);
  if (result.mutation_id !== undefined && result.mutation_id !== mutation_id) {
    return {
      status: "refused",
      error: { message: "The server answered about a different write", code: null },
    };
  }
  switch (result.status) {
    case "accepted":
      return { status: "accepted", data: result.data ?? {} };
    case "unsupported":
      return direct(name, result.code ?? "unsupported");
    case "retry":
      return {
        status: "refused",
        error: {
          message: result.message ?? "The server couldn't take that just now. Try again.",
          code: result.code ?? null,
        },
      };
    case "rejected":
      return {
        status: "refused",
        error: { message: result.message ?? result.code ?? "Refused", code: result.code ?? null },
      };
  }
}
