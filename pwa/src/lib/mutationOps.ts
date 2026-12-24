// Which mutation an outbox op becomes (ST-88 M2 step 5; server: the
// mutations in supabase/migrations/20261207010100, 20261207070100 and
// 20261224010000).
//
// Pure, and type-only imports, so scripts/replay-payloads.mjs can import this
// file directly (Node strips the types) and replay a live run's captured
// queue through `apply_mutation` exactly as the app sends it.
//
// The mapping is deliberately literal: the payload the outbox already holds
// is the args, field for field. Nothing is defaulted or dropped here; a key
// the server does not know is refused there (`invalid_args`), the same way
// PostgREST refused an unknown column before. `null` means "this op has no
// mutation yet" and the transport writes it directly, as it always has.

import type { OutboxOp } from "./db";

export interface OpMutationContext {
  /** The queue item's created_at: the stamp legacy items fall back to. */
  createdAt: string;
  /** Per-field LWW stamps issued at enqueue (sessions updates). */
  sessionPatchTimestamps?: Partial<Record<string, string>>;
  /** A correction's void knows its replacement; the server then refuses to
   *  land the void before it (void_set `replacement_set_id`). */
  correctionLink?: { session_id: string; replacement_id: string; original_id: string };
}

export interface OpMutation {
  name:
    | "start_session"
    | "patch_session"
    | "finish_session"
    | "discard_session"
    | "log_set"
    | "void_set"
    | "set_set_note"
    | "skip_entries"
    | "log_bodyweight"
    | "set_exercise_pref"
    | "open_symptom_episode"
    | "close_symptom_episode"
    | "log_checkin";
  args: Record<string, unknown>;
}

const PATCH_ONLY = new Set(["session_rpe", "bodyweight_kg", "notes"]);

/** JSON drops undefined anyway; doing it here keeps the args hash stable
 *  between what is hashed in a test and what is sent. */
function defined(o: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined));
}

export function opToMutation(op: OutboxOp, ctx: OpMutationContext): OpMutation | null {
  if (op.kind === "update") {
    if (op.table === "symptom_episodes") {
      // The queue only ever closes one. Anything else is left to the direct path.
      const patch = defined(op.patch as unknown as Record<string, unknown>);
      return Object.keys(patch).length === 1 && typeof patch.closed_on === "string"
        ? { name: "close_symptom_episode", args: { id: op.id, closed_on: patch.closed_on } }
        : null;
    }
    if (op.table !== "sessions") return null;
    // The patch and its stamps are built from the SAME keys. A key whose
    // value is undefined (IndexedDB's structured clone keeps one) is not
    // sent, so it must not get a stamp either: the server refuses a stamp
    // with no patched field as `invalid_args`, a final refusal (ST-184, E-3).
    const patch = defined(op.patch as unknown as Record<string, unknown>);
    const fields = Object.keys(patch);
    if (fields.length === 0) return null;
    const field_timestamps = Object.fromEntries(fields.map((f) => [f, ctx.sessionPatchTimestamps?.[f] ?? ctx.createdAt]));
    const args = { session_id: op.id, patch, field_timestamps };
    // The queue's End and Discard are unconditional, as the direct path was
    // (`p_precondition: "none"`); reconciliation's conditional ones are online.
    if ("discarded_at" in patch) {
      // A discard is only ever its own patch; anything mixed is left to the
      // direct path rather than guessed at.
      return fields.length === 1 ? { name: "discard_session", args: { ...args, precondition: "none" } } : null;
    }
    if ("ended_at" in patch) {
      return fields.every((f) => f === "ended_at" || PATCH_ONLY.has(f))
        ? { name: "finish_session", args: { ...args, precondition: "none" } }
        : null;
    }
    return fields.every((f) => PATCH_ONLY.has(f)) ? { name: "patch_session", args } : null;
  }

  const p = op.payload as unknown as Record<string, unknown>;
  switch (op.table) {
    case "sessions":
      return {
        name: "start_session",
        args: defined({ session_id: p.id, started_at: p.started_at, planned_workout_id: p.planned_workout_id ?? null }),
      };
    case "sets":
      return { name: "log_set", args: defined({ ...p }) };
    case "set_voids": {
      const link = ctx.correctionLink;
      return {
        name: "void_set",
        args: link && link.original_id === p.set_id
          ? { set_id: p.set_id, replacement_set_id: link.replacement_id }
          : { set_id: p.set_id },
      };
    }
    case "set_notes":
      return {
        name: "set_set_note",
        // Legacy notes carry no stamp; their queue time is the one the direct
        // path used too, never the time this replay reaches the server.
        args: { set_id: p.set_id, note: p.note, updated_at: p.updated_at ?? ctx.createdAt },
      };
    case "session_skips": {
      const { session_id, ...skip } = p;
      return { name: "skip_entries", args: { session_id, skips: [defined(skip)] } };
    }
    case "bodyweight_log":
      return { name: "log_bodyweight", args: defined({ ...p }) };
    case "exercise_prefs":
      return { name: "set_exercise_pref", args: defined({ ...p }) };
    case "symptom_episodes":
      return { name: "open_symptom_episode", args: defined({ ...p }) };
    case "checkins":
      return { name: "log_checkin", args: defined({ ...p }) };
    default:
      return null;
  }
}
