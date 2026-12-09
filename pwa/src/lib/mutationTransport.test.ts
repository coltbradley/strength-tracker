import { describe, expect, it, vi } from "vitest";
import { createMutationTransport, statusForRejection, type RawMutationRpc } from "./mutationTransport";
import type { OutboxItem } from "./db";
import { classify, deadKind, isServerFaultCode, isRetryable, type OutboxTransport } from "./outbox";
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

  it("ST-137: a policy refusal for an exercise the caller cannot see reads as the direct write's 42501: dead and blocked", async () => {
    // log_set and skip_entries run under the insert policies (app_mutator is
    // a member of authenticated), so the server ledgers rejected/42501 with
    // the policy's wording, which must classify as the direct write did.
    const skip = { id: "55555555-5555-4555-8555-555555555555", session_id: set.session_id, prescription_id: null,
      exercise_id: "Their_Private_Lift", scope: "exercise" as const, reason: null };
    for (const [table, payload] of [["sets", { ...set, prescription_id: "33333333-3333-4333-8333-333333333333" }],
      ["session_skips", skip]] as const) {
      const message = `new row violates row-level security policy for table "${table}"`;
      const { t } = setup({ data: { status: "rejected", code: "42501", message, mutation_id: MID }, error: null });
      const err = await t.insert(table, payload, ctx);
      expect(err).toEqual({ message, code: "42501", status: 403 });
      const op = { kind: "insert", table, payload } as Parameters<typeof classify>[0];
      expect(classify(op, err!)).toBe("dead");
      expect(deadKind(err!.code, err!.status)).toBe("blocked");
      expect(isRetryable({ status: "dead", last_code: err!.code, last_status: err!.status } as OutboxItem)).toBe(true);
    }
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

  it("reads a server fault as dead but retryable, whether answered retry or rejected", async () => {
    const op = { kind: "insert", table: "sets", payload: set } as const;
    for (const code of ["42703", "42883", "42P01", "0A000", "38000", "39000", "2F005", "P0000", "P0003"]) {
      for (const status of ["retry", "rejected"] as const) {
        const { t } = setup({ data: { status, code, message: `boom ${code}`, mutation_id: MID }, error: null });
        const err = await t.insert("sets", set, ctx);
        expect(err).toEqual({ message: `boom ${code}`, code, status: 500 });
        // dead: a server bug must not stall every write behind it
        expect(classify(op, err!)).toBe("dead");
        // unknown: a fixed server answers differently, so Retry is offered
        expect(deadKind(err!.code, err!.status)).toBe("unknown");
        expect(isRetryable({ status: "dead", last_code: err!.code, last_status: err!.status } as OutboxItem)).toBe(true);
      }
    }
  });

  it("ST-150: reads a missing grant (retry/42501) as the direct write's 403: dead, blocked, retryable, never discarded", async () => {
    // The dispatcher answers retry/42501 only for the engine refusing its own
    // code a privilege (a verdict 42501 is `rejected`, above). It must not
    // stall the queue the way a transient retry does.
    for (const table of ["sets", "exercise_prefs"] as const) {
      const message = `permission denied for table ${table}`;
      const { t } = setup({ data: { status: "retry", code: "42501", message, mutation_id: MID }, error: null });
      const payload = table === "sets" ? set : { exercise_id: "Squat", bar_kg: 15, updated_at: T };
      const err = await t.insert(table, payload, ctx);
      expect(err).toEqual({ message, code: "42501", status: 403 });
      const op = { kind: "insert", table, payload } as Parameters<typeof classify>[0];
      // dead, not "discard": only the policy's wording drops an exercise pref
      expect(classify(op, err!)).toBe("dead");
      expect(deadKind(err!.code, err!.status)).toBe("blocked");
      expect(isRetryable({ status: "dead", last_code: err!.code, last_status: err!.status } as OutboxItem)).toBe(true);
    }
  });

  it("reads a failed ASSERT (P0004, uncatchable in plpgsql) from the RPC error as a server fault", async () => {
    const { t } = setup({ data: null, error: { message: "assertion failed", code: "P0004" }, status: 500 });
    const err = await t.insert("sets", set, ctx);
    expect(err).toEqual({ message: "assertion failed", code: "P0004", status: 500 });
    expect(classify({ kind: "insert", table: "sets", payload: set }, err!)).toBe("dead");
    expect(deadKind(err!.code, err!.status)).toBe("unknown");
  });

  it("keeps a judgement on the row final: 42501, P0001, P0002 and class 22/23 are not server faults", () => {
    for (const code of ["42501", "P0001", "P0002", "22023", "23514", "23503", "MRREJ", "PGRST116", "parent_missing"]) {
      expect(isServerFaultCode(code)).toBe(false);
    }
    expect(deadKind("P0001", statusForRejection("P0001"))).toBe("rejected");
    expect(deadKind("22023", statusForRejection("22023"))).toBe("rejected");
  });

  it("reads mutation_id_reused as blocked, so Retry sends it under a fresh id", async () => {
    const { t } = setup({ data: { status: "rejected", code: "mutation_id_reused", message: "used", mutation_id: MID }, error: null });
    const err = await t.insert("sets", set, ctx);
    expect(err).toEqual({ message: "used", code: "mutation_id_reused", status: null });
    expect(classify({ kind: "insert", table: "sets", payload: set }, err!)).toBe("dead");
    expect(deadKind(err!.code, err!.status)).toBe("blocked");
    // whatever status a server attaches, the code decides
    expect(deadKind("mutation_id_reused", 422)).toBe("blocked");
  });

  it("tells the outbox when the server kept a set without its deleted prescription", async () => {
    const linked = { ...set, prescription_id: "33333333-3333-4333-8333-333333333333" };
    const dropped = setup({ data: { status: "accepted", mutation_id: MID,
      data: { set_id: set.id, created: true, prescription_dropped: true } }, error: null });
    const onLanded = vi.fn();
    expect(await dropped.t.insert("sets", linked, { ...ctx, onLanded })).toBeNull();
    expect(onLanded).toHaveBeenCalledWith({ prescriptionDropped: true });
    const kept = setup({ data: { status: "accepted", mutation_id: MID,
      data: { set_id: set.id, created: true, prescription_dropped: false } }, error: null });
    const quiet = vi.fn();
    expect(await kept.t.insert("sets", linked, { ...ctx, onLanded: quiet })).toBeNull();
    expect(quiet).not.toHaveBeenCalled();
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

  it("never falls back to a direct write once the signed-in account changed during the round trip", async () => {
    const A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
    const B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
    for (const answer of [
      { data: null, error: { message: "not found", code: "PGRST202" }, status: 404 },
      { data: { status: "unsupported", code: "unknown_mutation", mutation_id: MID }, error: null },
    ]) {
      let who = A;
      const legacy: OutboxTransport = { insert: vi.fn(async () => null), update: vi.fn(async () => null) };
      const onFallback = vi.fn();
      const t = createMutationTransport({
        legacy,
        client: { rpc: vi.fn(async () => { who = B; return answer; }) } as unknown as RawMutationRpc,
        enabled: () => true,
        clientInfo: () => ({ platform: "pwa", build: "test" }),
        currentUserId: () => who,
        onFallback,
      });
      const bw = { id: MID, measured_at: T, weight_kg: 80 };
      const err = await t.insert("bodyweight_log", bw as never, { ...ctx, ownerId: A });
      expect(legacy.insert).not.toHaveBeenCalled();
      expect(onFallback).not.toHaveBeenCalled();
      expect(err).toMatchObject({ code: null, status: null });
      // retryable: the outbox keeps the item and holds it for A
      expect(classify({ kind: "insert", table: "bodyweight_log", payload: bw } as never, err!)).toBe("retry");
      // the same account still falls back
      who = A;
      const same = createMutationTransport({
        legacy,
        client: { rpc: vi.fn(async () => answer) } as unknown as RawMutationRpc,
        enabled: () => true,
        clientInfo: () => ({ platform: "pwa", build: "test" }),
        currentUserId: () => who,
      });
      expect(await same.insert("bodyweight_log", bw as never, { ...ctx, ownerId: A })).toBeNull();
      expect(legacy.insert).toHaveBeenCalledTimes(1);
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
    expect(statusForRejection("set_id_taken")).toBe(422);
    expect(statusForRejection("42703")).toBe(500);
    expect(statusForRejection("0A000")).toBe(500);
  });
});
