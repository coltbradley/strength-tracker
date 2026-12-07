// The client half of the mutation contract (native spec section 4; server:
// supabase/migrations/20261207010000 and 20261207010100).
//
// Called by the outbox transport (mutationTransport.ts) for every queued
// write that has a mutation (sessions, sets, voids, notes, skips, new
// weigh-ins, exercise prefs and notes) while `mutationsEnabled()` is true
// (the default). data.ts does NOT route anything through it yet: the online
// plan edits still call their RPCs (`apply_plan_edit_with_delete`, ...)
// directly, and a weigh-in edit or delete is still a direct `bodyweight_log`
// update/delete. The server already publishes those mutations
// (`apply_plan_edit`, `swap_day_order`, `create_planned_workout`,
// `edit_bodyweight`, `delete_bodyweight`); moving data.ts onto them is the
// remaining step before M5 (docs/superpowers/plans/2026-12-07-m5-grant-revoke-
// and-legacy-drain.md). It is also the Swift port's reference for the
// envelope and the result handling.
//
// One mutation per request, through the single PostgREST door
// `rpc("apply_mutation", { p_envelope })`. The server answers with a status:
//   accepted     final; the server holds this exact mutation id ("Saved")
//   rejected     final; the entry goes DEAD, stays visible and exportable
//   retry        not cached; back off and send the SAME envelope again
//   unsupported  not cached; this build cannot send it (too old, too new, or
//                unknown to the server); HOLD it and ask for an update
// A transport failure (no response, 5xx, a statement timeout) is a retry too:
// "we could not find out" is never "no".

export type MutationStatus = "accepted" | "rejected" | "retry" | "unsupported";

export interface SessionFieldStamps {
  ended_at?: string;
  session_rpe?: string;
  bodyweight_kg?: string;
  notes?: string;
  discarded_at?: string;
}

/** Every mutation this client knows, by name, with its current version. */
export interface MutationArgs {
  start_session: {
    session_id: string;
    started_at: string;
    planned_workout_id?: string | null;
  };
  patch_session: {
    session_id: string;
    patch: { session_rpe?: number | null; bodyweight_kg?: number | null; notes?: string | null };
    field_timestamps: Pick<SessionFieldStamps, "session_rpe" | "bodyweight_kg" | "notes">;
  };
  finish_session: {
    session_id: string;
    patch: { ended_at: string; session_rpe?: number | null; bodyweight_kg?: number | null; notes?: string | null };
    field_timestamps: Omit<SessionFieldStamps, "discarded_at"> & { ended_at: string };
    precondition?: "none" | "ended_at_null";
  };
  discard_session: {
    session_id: string;
    patch: { discarded_at: string };
    field_timestamps: { discarded_at: string };
    precondition?: "none" | "open";
  };
  // The queued record mutations take the outbox payload as it is
  // (mutationOps.ts); their exact shapes are the server's (20261207070100).
  log_set: Record<string, unknown> & { id: string; session_id: string };
  void_set: { set_id: string; replacement_set_id?: string };
  set_set_note: { set_id: string; note: string; updated_at: string };
  skip_entries: { session_id: string; skips: Record<string, unknown>[] };
  log_bodyweight: { id: string; measured_at: string; weight_kg: number };
  edit_bodyweight: { id: string; weight_kg: number };
  delete_bodyweight: { id: string };
  set_exercise_pref: Record<string, unknown> & { exercise_id: string; updated_at: string };
  set_exercise_note: { exercise_id: string; note: string; updated_at: string };
  // Online plan wrappers (20261207070200): the RPCs' parameters, unprefixed.
  apply_plan_edit: {
    planned_workout_id: string;
    ordered_ids: string[];
    target_id?: string | null;
    patch?: Record<string, unknown>;
    section_ids?: string[];
    section?: string | null;
    apply_section?: boolean;
    delete_id?: string | null;
  };
  swap_day_order: { first_id: string; second_id: string };
  create_planned_workout: {
    operation_id: string;
    program_id?: string | null;
    create_confirmed_program: boolean;
    workout: unknown;
    prescriptions: unknown;
  };
}

export type MutationName = keyof MutationArgs;

/** The version this build sends for each name. Bump with a new server function. */
export const MUTATION_VERSIONS: { readonly [K in MutationName]: number } = {
  start_session: 1,
  patch_session: 1,
  finish_session: 1,
  discard_session: 1,
  log_set: 1,
  void_set: 1,
  set_set_note: 1,
  skip_entries: 1,
  log_bodyweight: 1,
  edit_bodyweight: 1,
  delete_bodyweight: 1,
  set_exercise_pref: 1,
  set_exercise_note: 1,
  apply_plan_edit: 1,
  swap_day_order: 1,
  create_planned_workout: 1,
};

/**
 * Whether writes go through `apply_mutation`. On by default. Off in the demo
 * build (its in-memory server has no mutation contract) and, as a kill switch
 * that needs no deploy, when `VITE_PWA_MUTATIONS=off` at build time or
 * localStorage `strength-log.mutations` is `off` on one device. Off means the
 * direct table writes the PWA made before M2 step 5, which still work until
 * M5 revokes them.
 */
export function mutationsEnabled(): boolean {
  if (import.meta.env.VITE_DEMO === "1") return false;
  if (import.meta.env.VITE_PWA_MUTATIONS === "off") return false;
  try {
    if (typeof localStorage !== "undefined" && localStorage.getItem(MUTATIONS_FLAG_KEY) === "off") return false;
  } catch {
    // Storage blocked: the default stands.
  }
  return true;
}
export const MUTATIONS_FLAG_KEY = "strength-log.mutations";

/** What `parent_missing` means to the PWA queue: the row this write hangs
 *  off (a session, a set, a weigh-in) is not on the server for this caller. */
export const PARENT_MISSING = "parent_missing";

export interface MutationEnvelope<N extends MutationName = MutationName> {
  mutation_id: string;
  name: N;
  version: number;
  client: { platform: string; build: string };
  issued_at: string;
  args: MutationArgs[N];
}

export interface MutationResult {
  status: MutationStatus;
  mutation_id?: string;
  name?: string;
  version?: number;
  code?: string;
  message?: string;
  data?: Record<string, unknown>;
  replayed: boolean;
  min_version?: number;
  max_version?: number;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SESSION_PATCH_FIELDS: Partial<Record<MutationName, readonly string[]>> = {
  patch_session: ["session_rpe", "bodyweight_kg", "notes"],
  finish_session: ["ended_at", "session_rpe", "bodyweight_kg", "notes"],
  discard_session: ["discarded_at"],
};
/** Args that must be a uuid string whenever present, per name. */
const UUID_ARGS: Partial<Record<MutationName, readonly string[]>> = {
  log_set: ["id", "session_id"],
  void_set: ["set_id", "replacement_set_id"],
  set_set_note: ["set_id"],
  skip_entries: ["session_id"],
  log_bodyweight: ["id"],
  edit_bodyweight: ["id"],
  delete_bodyweight: ["id"],
  apply_plan_edit: ["planned_workout_id"],
  swap_day_order: ["first_id", "second_id"],
  create_planned_workout: ["operation_id"],
};

export function isMutationName(name: string): name is MutationName {
  return Object.prototype.hasOwnProperty.call(MUTATION_VERSIONS, name);
}

/**
 * Build an envelope. Checks locally what the server would reject as
 * `invalid_args`, so a malformed write throws at the call site, while the
 * lifter is still on the screen, instead of dying in the queue later (the
 * same reason sets pass `isAcceptedAuthoredLoad` before they are queued).
 */
export function buildEnvelope<N extends MutationName>(
  name: N,
  args: MutationArgs[N],
  opts: { mutationId: string; issuedAt: string; client: { platform: string; build: string } },
): MutationEnvelope<N> {
  if (!UUID.test(opts.mutationId)) throw new Error(`mutation id is not a uuid: ${opts.mutationId}`);
  if (Number.isNaN(Date.parse(opts.issuedAt))) throw new Error("issued_at is not a timestamp");
  const a = args as unknown as Record<string, unknown>;
  const uuidArgs = UUID_ARGS[name];
  if (uuidArgs) {
    for (const k of uuidArgs) {
      const v = a[k];
      if (v !== undefined && v !== null && (typeof v !== "string" || !UUID.test(v))) {
        throw new Error(`${name}: ${k} is not a uuid`);
      }
    }
  } else if (typeof a.session_id !== "string" || !UUID.test(a.session_id)) {
    throw new Error(`${name}: session_id is not a uuid`);
  }
  if (name === "start_session") {
    if (typeof a.started_at !== "string" || Number.isNaN(Date.parse(a.started_at))) {
      throw new Error("start_session: started_at is not a timestamp");
    }
    const day = a.planned_workout_id;
    if (day !== undefined && day !== null && (typeof day !== "string" || !UUID.test(day))) {
      throw new Error("start_session: planned_workout_id is not a uuid");
    }
  } else if (SESSION_PATCH_FIELDS[name]) {
    const patch = a.patch as Record<string, unknown> | undefined;
    const stamps = a.field_timestamps as Record<string, unknown> | undefined;
    if (!patch || !stamps) throw new Error(`${name}: patch and field_timestamps are required`);
    const allowed = SESSION_PATCH_FIELDS[name] ?? [];
    const keys = Object.keys(patch).sort();
    if (keys.length === 0) throw new Error(`${name}: empty patch`);
    for (const k of keys) {
      if (!allowed.includes(k)) throw new Error(`${name}: patch.${k} is not allowed`);
    }
    if (JSON.stringify(keys) !== JSON.stringify(Object.keys(stamps).sort())) {
      throw new Error(`${name}: every patched field needs exactly one timestamp`);
    }
    for (const k of keys) {
      if (typeof stamps[k] !== "string" || Number.isNaN(Date.parse(stamps[k] as string))) {
        throw new Error(`${name}: field_timestamps.${k} is not a timestamp`);
      }
    }
  }
  return {
    mutation_id: opts.mutationId,
    name,
    version: MUTATION_VERSIONS[name],
    client: opts.client,
    issued_at: opts.issuedAt,
    args,
  };
}

/** Narrow whatever the server sent back. Anything unrecognisable is a retry. */
export function parseMutationResult(raw: unknown): MutationResult {
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
    return { status: "retry", code: "unreadable_response", replayed: false };
  }
  const r = raw as Record<string, unknown>;
  const status = r.status;
  if (status !== "accepted" && status !== "rejected" && status !== "retry" && status !== "unsupported") {
    return { status: "retry", code: "unreadable_response", replayed: false };
  }
  const str = (v: unknown) => (typeof v === "string" ? v : undefined);
  const num = (v: unknown) => (typeof v === "number" ? v : undefined);
  return {
    status,
    mutation_id: str(r.mutation_id),
    name: str(r.name),
    version: num(r.version),
    code: str(r.code),
    message: str(r.message),
    data: r.data && typeof r.data === "object" && !Array.isArray(r.data) ? (r.data as Record<string, unknown>) : undefined,
    replayed: r.replayed === true,
    min_version: num(r.min_version),
    max_version: num(r.max_version),
  };
}

/** What the queue does with an entry after one attempt. */
export type MutationOutcome =
  | { kind: "acked"; result: MutationResult }
  | { kind: "dead"; code: string; message?: string }
  | { kind: "retry"; code: string }
  | { kind: "held"; code: string };

export function outcomeOf(result: MutationResult): MutationOutcome {
  switch (result.status) {
    case "accepted":
      return { kind: "acked", result };
    case "rejected":
      return { kind: "dead", code: result.code ?? "rejected", message: result.message };
    case "unsupported":
      return { kind: "held", code: result.code ?? "unsupported" };
    case "retry":
      return { kind: "retry", code: result.code ?? "retry" };
  }
}

/** The narrow slice of the Supabase client this needs, so tests need no network. */
export interface MutationRpc {
  rpc(
    fn: "apply_mutation",
    args: { p_envelope: MutationEnvelope },
  ): PromiseLike<{ data: unknown; error: { message: string; code?: string } | null; status?: number }>;
}

/**
 * Send one mutation. Never throws for a server or network failure: every
 * failure maps to an outcome, and only a FINAL server answer is `dead`.
 * A PostgREST error (no response, 5xx, auth) is `retry`: the mutation result
 * is only ever in the response body, so an error here means we never got it.
 */
export async function sendMutation(client: MutationRpc, envelope: MutationEnvelope): Promise<MutationOutcome> {
  let response: Awaited<ReturnType<MutationRpc["rpc"]>>;
  try {
    response = await client.rpc("apply_mutation", { p_envelope: envelope });
  } catch {
    return { kind: "retry", code: "network" };
  }
  if (response.error) {
    return { kind: "retry", code: response.error.code && response.error.code.length > 0 ? response.error.code : "network" };
  }
  const result = parseMutationResult(response.data);
  if (result.mutation_id !== undefined && result.mutation_id !== envelope.mutation_id) {
    // An answer about some other mutation proves nothing about this one.
    return { kind: "retry", code: "mismatched_response" };
  }
  return outcomeOf(result);
}
