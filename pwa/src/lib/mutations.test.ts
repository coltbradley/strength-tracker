import { describe, expect, it, vi } from "vitest";
import {
  buildEnvelope,
  MUTATION_VERSIONS,
  outcomeOf,
  parseMutationResult,
  sendMutation,
  type MutationEnvelope,
  type MutationRpc,
} from "./mutations";

const MID = "00000000-0000-4000-8000-0000000d0001";
const SID = "00000000-0000-4000-8000-0000000e0001";
const DAY = "22222222-0000-4000-8000-000000000001";
const T = "2026-12-07T10:00:00.000Z";
const opts = { mutationId: MID, issuedAt: T, client: { platform: "web", build: "test" } };

describe("buildEnvelope", () => {
  it("builds the envelope the server reads, at this build's version", () => {
    const e = buildEnvelope("start_session", { session_id: SID, started_at: T, planned_workout_id: DAY }, opts);
    expect(e).toEqual({
      mutation_id: MID,
      name: "start_session",
      version: MUTATION_VERSIONS.start_session,
      client: { platform: "web", build: "test" },
      issued_at: T,
      args: { session_id: SID, started_at: T, planned_workout_id: DAY },
    });
  });

  it("allows a start with no planned day", () => {
    expect(buildEnvelope("start_session", { session_id: SID, started_at: T, planned_workout_id: null }, opts).args)
      .toEqual({ session_id: SID, started_at: T, planned_workout_id: null });
  });

  it("refuses what the server would reject as invalid_args, before it is queued", () => {
    expect(() => buildEnvelope("start_session", { session_id: "nope", started_at: T }, opts)).toThrow(/session_id/);
    expect(() => buildEnvelope("start_session", { session_id: SID, started_at: "later" }, opts)).toThrow(/started_at/);
    expect(() => buildEnvelope("start_session", { session_id: SID, started_at: T }, { ...opts, mutationId: "x" })).toThrow(/mutation id/);
    expect(() =>
      buildEnvelope("patch_session", { session_id: SID, patch: { notes: "a" }, field_timestamps: {} }, opts),
    ).toThrow(/exactly one timestamp/);
    expect(() =>
      buildEnvelope(
        "patch_session",
        // ended_at is finish_session's, never a plain patch
        { session_id: SID, patch: { ended_at: T } as never, field_timestamps: { ended_at: T } as never },
        opts,
      ),
    ).toThrow(/patch.ended_at is not allowed/);
    expect(() =>
      buildEnvelope("discard_session", { session_id: SID, patch: { discarded_at: T }, field_timestamps: { discarded_at: "soon" } }, opts),
    ).toThrow(/field_timestamps.discarded_at/);
  });

  it("accepts finish with its optional fields, each stamped", () => {
    const e = buildEnvelope(
      "finish_session",
      {
        session_id: SID,
        patch: { ended_at: T, session_rpe: 8, notes: "good" },
        field_timestamps: { ended_at: T, session_rpe: T, notes: T },
        precondition: "ended_at_null",
      },
      opts,
    );
    expect(e.name).toBe("finish_session");
    expect(e.args.precondition).toBe("ended_at_null");
  });
});

describe("parseMutationResult and outcomeOf", () => {
  it("maps the four server statuses to the queue's four states", () => {
    expect(outcomeOf(parseMutationResult({ status: "accepted", mutation_id: MID, data: { created: true }, replayed: false })))
      .toMatchObject({ kind: "acked", result: { data: { created: true } } });
    expect(outcomeOf(parseMutationResult({ status: "accepted", mutation_id: MID, replayed: true })))
      .toMatchObject({ kind: "acked", result: { replayed: true } });
    expect(outcomeOf(parseMutationResult({ status: "rejected", code: "23514", message: "cannot discard" })))
      .toEqual({ kind: "dead", code: "23514", message: "cannot discard" });
    expect(outcomeOf(parseMutationResult({ status: "retry", code: "parent_missing" })))
      .toEqual({ kind: "retry", code: "parent_missing" });
    expect(outcomeOf(parseMutationResult({ status: "unsupported", code: "version_too_old", min_version: 2 })))
      .toEqual({ kind: "held", code: "version_too_old" });
  });

  it("treats anything unreadable as a retry, never as a final answer", () => {
    for (const raw of [null, "accepted", [], {}, { status: "ok" }]) {
      expect(outcomeOf(parseMutationResult(raw))).toEqual({ kind: "retry", code: "unreadable_response" });
    }
  });
});

describe("sendMutation", () => {
  const envelope = buildEnvelope("start_session", { session_id: SID, started_at: T }, opts) as MutationEnvelope;
  const clientReturning = (response: Awaited<ReturnType<MutationRpc["rpc"]>>) => {
    const rpc = vi.fn(async () => response);
    return { client: { rpc } as unknown as MutationRpc, rpc };
  };

  it("sends one envelope through the single apply_mutation door", async () => {
    const { client, rpc } = clientReturning({ data: { status: "accepted", mutation_id: MID, replayed: false }, error: null });
    await expect(sendMutation(client, envelope)).resolves.toMatchObject({ kind: "acked" });
    expect(rpc).toHaveBeenCalledWith("apply_mutation", { p_envelope: envelope });
  });

  it("a thrown fetch or a PostgREST error is retry: we never got the answer", async () => {
    const thrower = { rpc: vi.fn(async () => { throw new TypeError("Failed to fetch"); }) } as unknown as MutationRpc;
    await expect(sendMutation(thrower, envelope)).resolves.toEqual({ kind: "retry", code: "network" });
    const { client } = clientReturning({ data: null, error: { message: "timeout", code: "57014" }, status: 500 });
    await expect(sendMutation(client, envelope)).resolves.toEqual({ kind: "retry", code: "57014" });
    const { client: blank } = clientReturning({ data: null, error: { message: "fetch failed", code: "" } });
    await expect(sendMutation(blank, envelope)).resolves.toEqual({ kind: "retry", code: "network" });
  });

  it("only a final server answer about THIS mutation can make it dead", async () => {
    const { client } = clientReturning({
      data: { status: "rejected", code: "23514", mutation_id: "00000000-0000-4000-8000-0000000d0999" },
      error: null,
    });
    await expect(sendMutation(client, envelope)).resolves.toEqual({ kind: "retry", code: "mismatched_response" });
    const { client: own } = clientReturning({ data: { status: "rejected", code: "23514", mutation_id: MID }, error: null });
    await expect(sendMutation(own, envelope)).resolves.toEqual({ kind: "dead", code: "23514", message: undefined });
  });
});
