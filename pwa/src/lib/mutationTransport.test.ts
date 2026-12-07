import { describe, expect, it, vi } from "vitest";
import { createMutationTransport, statusForRejection, type RawMutationRpc } from "./mutationTransport";
import { classify, deadKind, type OutboxTransport } from "./outbox";
import type { SetInsert } from "./types";

const T = "2026-12-07T10:00:00.000Z";
const MID = "00000000-0000-4000-8000-0000000d0001";
const set = {
  id: "22222222-2222-4222-8222-222222222222",
  session_id: "11111111-1111-4111-8111-111111111111",
  exercise_id: "Squat",
  prescription_id: null,
  set_index: 0,
  set_type: "working",
  load_kg: 100,
  reps: 5,
  performed_at: T,
  rest_seconds_actual: null,
} as SetInsert;

function setup(answer: Awaited<ReturnType<RawMutationRpc["rpc"]>>, enabled = true) {
  const legacy: OutboxTransport = {
    insert: vi.fn(async () => null),
    update: vi.fn(async () => null),
    refreshAuth: vi.fn(async () => true),
  };
  const rpc = vi.fn(async () => answer);
  const onFallback = vi.fn();
  const t = createMutationTransport({
    legacy,
    client: { rpc } as unknown as RawMutationRpc,
    enabled: () => enabled,
    clientInfo: () => ({ platform: "pwa", build: "test" }),
    onFallback,
  });
  return { t, legacy, rpc, onFallback };
}

const ctx = { createdAt: T, mutationId: MID };

describe("mutation transport", () => {
  it("sends the op as a mutation under the item's id and reads accepted as synced", async () => {
    const { t, legacy, rpc } = setup({ data: { status: "accepted", mutation_id: MID, data: {} }, error: null });
    expect(await t.insert("sets", set, ctx)).toBeNull();
    expect(legacy.insert).not.toHaveBeenCalled();
    expect(rpc).toHaveBeenCalledWith("apply_mutation", {
      p_envelope: {
        mutation_id: MID, name: "log_set", version: 1,
        client: { platform: "pwa", build: "test" }, issued_at: T, args: set,
      },
    });
  });

  it("surfaces a rejection exactly as the direct write's constraint error", async () => {
    const { t } = setup({ data: { status: "rejected", code: "23514", message: 'violates check constraint "sets_reps_check"', mutation_id: MID }, error: null });
    const err = await t.insert("sets", set, ctx);
    expect(err).toEqual({ message: 'violates check constraint "sets_reps_check"', code: "23514", status: 400 });
    expect(classify({ kind: "insert", table: "sets", payload: set }, err!)).toBe("dead");
    expect(deadKind(err!.code, err!.status)).toBe("rejected");
  });

  it("reads a named refusal as a judgement on the row", async () => {
    const { t } = setup({ data: { status: "rejected", code: "set_id_taken", message: "taken", mutation_id: MID }, error: null });
    const err = await t.insert("sets", set, ctx);
    expect(err).toEqual({ message: "taken", code: "set_id_taken", status: 422 });
    expect(deadKind(err!.code, err!.status)).toBe("rejected");
  });

  it("reads parent_missing as blocked, so Retry re-runs it", async () => {
    const { t } = setup({ data: { status: "retry", code: "parent_missing", mutation_id: MID }, error: null });
    const err = await t.insert("sets", set, ctx);
    expect(err?.code).toBe("parent_missing");
    expect(classify({ kind: "insert", table: "sets", payload: set }, err!)).toBe("dead");
    expect(deadKind(err!.code, err!.status)).toBe("blocked");
  });

  it("keeps any other retry pending", async () => {
    const { t } = setup({ data: { status: "retry", code: "40001", mutation_id: MID }, error: null });
    const err = await t.insert("sets", set, ctx);
    expect(classify({ kind: "insert", table: "sets", payload: set }, err!)).toBe("retry");
  });

  it("passes a 401 through so the outbox refreshes", async () => {
    const { t } = setup({ data: null, error: { message: "JWT expired" }, status: 401 });
    const err = await t.insert("sets", set, ctx);
    expect(err).toEqual({ message: "JWT expired", code: null, status: 401 });
    expect(classify({ kind: "insert", table: "sets", payload: set }, err!)).toBe("auth");
  });

  it("falls back to the direct write when the server has no contract or no such version", async () => {
    for (const answer of [
      { data: null, error: { message: "not found", code: "PGRST202" }, status: 404 },
      { data: { status: "unsupported", code: "version_too_new", mutation_id: MID }, error: null },
    ]) {
      const { t, legacy, onFallback } = setup(answer);
      expect(await t.insert("sets", set, ctx)).toBeNull();
      expect(legacy.insert).toHaveBeenCalledTimes(1);
      expect(onFallback).toHaveBeenCalledTimes(1);
    }
  });

  it("writes directly when the flag is off, the op has no mutation, or the item has no id", async () => {
    const off = setup({ data: null, error: null }, false);
    await off.t.insert("sets", set, ctx);
    expect(off.rpc).not.toHaveBeenCalled();
    const unmapped = setup({ data: null, error: null });
    await unmapped.t.insert("checkins", { id: MID } as never, ctx);
    expect(unmapped.rpc).not.toHaveBeenCalled();
    const noId = setup({ data: null, error: null });
    await noId.t.insert("sets", set, { createdAt: T });
    expect(noId.rpc).not.toHaveBeenCalled();
    expect(noId.legacy.insert).toHaveBeenCalledTimes(1);
  });

  it("refuses an answer about another mutation", async () => {
    const { t } = setup({ data: { status: "accepted", mutation_id: "00000000-0000-4000-8000-0000000d0002" }, error: null });
    expect(await t.insert("sets", set, ctx)).not.toBeNull();
  });

  it("maps Postgres classes to PostgREST's statuses", () => {
    expect(statusForRejection("42501")).toBe(403);
    expect(statusForRejection("23503")).toBe(409);
    expect(statusForRejection("23514")).toBe(400);
    expect(statusForRejection("22P02")).toBe(400);
    expect(statusForRejection("mutation_id_reused")).toBe(422);
  });
});
