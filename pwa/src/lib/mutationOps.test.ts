import { describe, expect, it } from "vitest";
import { opToMutation } from "./mutationOps";
import type { OutboxOp } from "./db";

const T = "2026-12-07T10:00:00.000Z";
const SID = "11111111-1111-4111-8111-111111111111";
const SET = "22222222-2222-4222-8222-222222222222";
const REP = "33333333-3333-4333-8333-333333333333";

const op = (o: unknown) => o as OutboxOp;

describe("opToMutation", () => {
  it("maps a session insert to start_session", () => {
    expect(opToMutation(op({ kind: "insert", table: "sessions", payload: { id: SID, started_at: T, planned_workout_id: null } }), { createdAt: T }))
      .toEqual({ name: "start_session", args: { session_id: SID, started_at: T, planned_workout_id: null } });
  });

  it("maps session updates by what they change, with per-field stamps", () => {
    const stamps = { session_rpe: "2026-12-07T10:05:00.000Z" };
    expect(opToMutation(op({ kind: "update", table: "sessions", id: SID, patch: { session_rpe: 7 } }), { createdAt: T, sessionPatchTimestamps: stamps }))
      .toEqual({ name: "patch_session", args: { session_id: SID, patch: { session_rpe: 7 }, field_timestamps: stamps } });
    expect(opToMutation(op({ kind: "update", table: "sessions", id: SID, patch: { ended_at: T, notes: "x" } }), { createdAt: T }))
      .toEqual({ name: "finish_session", args: { session_id: SID, patch: { ended_at: T, notes: "x" }, field_timestamps: { ended_at: T, notes: T }, precondition: "none" } });
    expect(opToMutation(op({ kind: "update", table: "sessions", id: SID, patch: { discarded_at: T } }), { createdAt: T })?.name)
      .toBe("discard_session");
    // Mixed or unknown fields go the direct way, never guessed at.
    expect(opToMutation(op({ kind: "update", table: "sessions", id: SID, patch: { discarded_at: T, notes: "x" } }), { createdAt: T })).toBeNull();
    expect(opToMutation(op({ kind: "update", table: "sessions", id: SID, patch: { started_at: T } }), { createdAt: T })).toBeNull();
    expect(opToMutation(op({ kind: "update", table: "bodyweight_log", id: SID, patch: { weight_kg: 80 } }), { createdAt: T })).toBeNull();
  });

  it("sends a set's payload as its args, field for field", () => {
    const payload = { id: SET, session_id: SID, exercise_id: "Squat", set_index: 0, load_kg: 100, reps: 5, performed_at: T, prescription_id: null };
    expect(opToMutation(op({ kind: "insert", table: "sets", payload }), { createdAt: T })).toEqual({ name: "log_set", args: payload });
  });

  it("gives a correction's void its replacement, and a plain void none", () => {
    const link = { session_id: SID, original_id: SET, replacement_id: REP };
    expect(opToMutation(op({ kind: "insert", table: "set_voids", payload: { set_id: SET } }), { createdAt: T, correctionLink: link }))
      .toEqual({ name: "void_set", args: { set_id: SET, replacement_set_id: REP } });
    expect(opToMutation(op({ kind: "insert", table: "set_voids", payload: { set_id: SET } }), { createdAt: T }))
      .toEqual({ name: "void_set", args: { set_id: SET } });
    // A link that is about another set is not this void's.
    expect(opToMutation(op({ kind: "insert", table: "set_voids", payload: { set_id: REP } }), { createdAt: T, correctionLink: link }))
      .toEqual({ name: "void_set", args: { set_id: REP } });
  });

  it("stamps a legacy set note with its queue time, never the send time", () => {
    expect(opToMutation(op({ kind: "insert", table: "set_notes", payload: { set_id: SET, note: "grindy" } }), { createdAt: T }))
      .toEqual({ name: "set_set_note", args: { set_id: SET, note: "grindy", updated_at: T } });
  });

  it("wraps one skip as a one-entry skip_entries", () => {
    const skip = { id: REP, session_id: SID, exercise_id: "Squat", scope: "exercise", prescription_id: null };
    expect(opToMutation(op({ kind: "insert", table: "session_skips", payload: skip }), { createdAt: T }))
      .toEqual({ name: "skip_entries", args: { session_id: SID, skips: [{ id: REP, exercise_id: "Squat", scope: "exercise", prescription_id: null }] } });
  });

  it("maps weigh-ins and exercise prefs, and leaves the rest direct", () => {
    expect(opToMutation(op({ kind: "insert", table: "bodyweight_log", payload: { id: REP, measured_at: T, weight_kg: 80 } }), { createdAt: T })?.name)
      .toBe("log_bodyweight");
    expect(opToMutation(op({ kind: "insert", table: "exercise_prefs", payload: { exercise_id: "Squat", updated_at: T } }), { createdAt: T })?.name)
      .toBe("set_exercise_pref");
    expect(opToMutation(op({ kind: "insert", table: "checkins", payload: { id: REP } }), { createdAt: T })).toBeNull();
  });
});
