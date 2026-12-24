// The client half of the mutation contract: the names and versions this
// build sends, the envelope and result types, and the result parser (native
// spec section 4; server: supabase/migrations/20261207010000 and
// 20261207010100).
//
// The outbox transport (mutationTransport.ts) is the one caller, and it is
// the reference for a port: it sends every queued write that has a mutation
// (sessions, sets, voids, notes, skips, new weigh-ins, exercise prefs and
// notes) while `mutationsEnabled()` is true (the default), and turns the
// server's answer back into the `TransportError` the outbox already reads, so
// `classify()` and `deadKind()` decide what happens next exactly as they do
// for a direct write. data.ts does NOT route anything through it yet: the
// online plan edits still call their RPCs (`apply_plan_edit_with_delete`,
// ...) directly, and a weigh-in edit or delete is still a direct
// `bodyweight_log` update/delete. The server already publishes those
// mutations (`apply_plan_edit`, `swap_day_order`, `create_planned_workout`,
// `edit_bodyweight`, `delete_bodyweight`); moving data.ts onto them is the
// remaining step before M5 (docs/superpowers/plans/2026-12-07-m5-grant-revoke-
// and-legacy-drain.md).
//
// One mutation per request, through the single PostgREST door
// `rpc("apply_mutation", { p_envelope })`. The server answers with a status:
//   accepted     final; the server holds this exact mutation id ("Saved")
//   rejected     final; the entry goes DEAD, stays visible and exportable
//   retry        not cached; back off and send the SAME envelope again
//                (`parent_missing` and server faults are the exceptions the
//                transport turns dead, so they cannot stall the queue)
//   unsupported  not cached; the server will not run this name and version
//                (too old, too new, unknown, or switched off by deleting its
//                `mutation_versions` row). The PWA does NOT hold it: the
//                transport sends the same write straight to the table, as it
//                did before mutations. So the server-side kill switch
//                REROUTES PWA writes around a broken mutation function; it
//                does not stop them. That is intended while the table grants
//                exist (docs/decisions.md 2026-12-07, "Kill switch") and ends
//                at M5. The native apps have no direct path and HOLD instead
//                (docs/rules/offline.md, "unsupported: the PWA falls back,
//                native holds").
// A PostgREST error never reaches these statuses: the transport hands its
// code and HTTP status to `classify()`/`deadKind()`, so a lost response or a
// timeout retries while a 42501 or another 4xx goes dead and visible. "We
// could not find out" is never "no", and "no" is never "try again".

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
  // Check-ins and injuries (20261224010000): the outbox payload as it is.
  open_symptom_episode: Record<string, unknown> & { id: string; body_region: string; opened_on: string };
  close_symptom_episode: { id: string; closed_on: string };
  log_checkin: Record<string, unknown> & { id: string; kind: string; recorded_at: string };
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
  // Online (20261224010000), sent by onlineMutation.ts.
  add_prescriptions: { planned_workout_id: string; prescriptions: unknown[] };
  confirm_program_draft: { program_id: string; revision: number };
  discard_program_draft: { program_id: string };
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
  open_symptom_episode: 1,
  close_symptom_episode: 1,
  log_checkin: 1,
  add_prescriptions: 1,
  confirm_program_draft: 1,
  discard_program_draft: 1,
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

export function isMutationName(name: string): name is MutationName {
  return Object.prototype.hasOwnProperty.call(MUTATION_VERSIONS, name);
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
