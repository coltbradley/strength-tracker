// The outbox's durable mutation ids (ST-88): one id per item for its life, so
// a lost response replays the server's first answer; a new one whenever the
// item's bytes change or a dead item is retried, because the server ledgers a
// refusal under the old id and refuses the same id with other args.
import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it } from "vitest";
import {
  createOutbox,
  type OutboxTransport,
  type OutboxTransportContext,
  type TransportError,
} from "./outbox";
import { getDb, resetDbForTests, type OutboxItem } from "./db";
import { createMutationTransport, type RawMutationRpc } from "./mutationTransport";
import { LOAD_MISMATCH_MESSAGE } from "./setLoad";
import type { SetInsert } from "./types";

const SID = "11111111-1111-4111-8111-111111111111";
const set = (id: string, prescription: string | null = null): SetInsert => ({
  id,
  session_id: SID,
  exercise_id: "Barbell_Squat",
  prescription_id: prescription,
  set_index: 0,
  set_type: "working",
  load_kg: 100,
  reps: 5,
  performed_at: "2026-12-07T10:00:00.000Z",
  rest_seconds_actual: null,
});
const A = set("22222222-2222-4222-8222-222222222222");
const REP = set("33333333-3333-4333-8333-333333333333");

function scripted(script: Array<TransportError | null>) {
  const seen: Array<{ table: string; context?: OutboxTransportContext }> = [];
  const transport: OutboxTransport = {
    async insert(table, _payload, context) {
      seen.push({ table, context });
      return script.shift() ?? null;
    },
    async update(table, _id, _patch, context) {
      seen.push({ table, context });
      return script.shift() ?? null;
    },
  };
  return { seen, transport };
}

const netErr: TransportError = { message: "network down", code: null, status: null };
const rlsErr: TransportError = { message: "new row violates row-level security policy", code: "42501", status: 403 };
const parentMissing: TransportError = { message: "not on the server yet", code: "parent_missing", status: null };
const idReused: TransportError = { message: "This mutation id was already used for a different write.", code: "mutation_id_reused", status: null };
const serverFault: TransportError = { message: 'column "nope" does not exist', code: "42703", status: 500 };

describe("outbox mutation ids", () => {
  let online: boolean;
  beforeEach(() => {
    globalThis.indexedDB = new IDBFactory();
    resetDbForTests();
    online = false;
  });
  const build = (transport: OutboxTransport) => createOutbox({ getDb, transport, isOnline: () => online });

  it("sends an item under one id across retries", async () => {
    const { seen, transport } = scripted([netErr]);
    const box = build(transport);
    await box.enqueue({ kind: "insert", table: "sets", payload: A });
    online = true;
    await box.flush();
    await box.flush();
    expect(seen).toHaveLength(2);
    expect(seen[0].context?.mutationId).toMatch(/^[0-9a-f-]{36}$/);
    expect(seen[1].context?.mutationId).toBe(seen[0].context?.mutationId);
  });

  it("gives an item queued before mutation ids one, durably, before its first send", async () => {
    const db = await getDb();
    const legacy: OutboxItem = {
      op: { kind: "insert", table: "sets", payload: A },
      created_at: "2026-12-07T10:00:00.000Z",
      revision: 0,
      retries: 0,
      last_error: null,
      status: "pending",
    };
    await db.add("outbox", legacy);
    const { seen, transport } = scripted([netErr]);
    const box = build(transport);
    online = true;
    await box.flush();
    const [stored] = await db.getAll("outbox");
    expect(stored.mutation_id).toBeDefined();
    expect(seen[0].context?.mutationId).toBe(stored.mutation_id);
  });

  it("passes a correction's link with its void", async () => {
    const { seen, transport } = scripted([]);
    const box = build(transport);
    await box.enqueueCorrection(SID, REP, A.id);
    online = true;
    await box.flush();
    const voidSend = seen.find((s) => s.table === "set_voids");
    expect(voidSend?.context?.correctionLink).toEqual({ session_id: SID, replacement_id: REP.id, original_id: A.id });
    expect(seen.find((s) => s.table === "sets")?.context?.correctionLink).toBeUndefined();
  });

  it("takes a new id when Retry re-queues a dead item", async () => {
    for (const refusal of [rlsErr, parentMissing, idReused, serverFault]) {
      globalThis.indexedDB = new IDBFactory();
      resetDbForTests();
      online = false;
      const { seen, transport } = scripted([refusal]);
      const box = build(transport);
      await box.enqueue({ kind: "insert", table: "sets", payload: A });
      online = true;
      await box.flush();
      expect(box.getStatus().dead).toBe(1);
      await box.retryDead();
      expect(seen).toHaveLength(2);
      expect(seen[1].context?.mutationId).not.toBe(seen[0].context?.mutationId);
      expect(box.getStatus().dead).toBe(0);
    }
  });

  it("parks a server fault as dead and keeps flushing the writes behind it", async () => {
    const B = set("55555555-5555-4555-8555-555555555555");
    const { seen, transport } = scripted([serverFault, null]);
    const box = build(transport);
    await box.enqueue({ kind: "insert", table: "sets", payload: A });
    await box.enqueue({ kind: "insert", table: "sets", payload: B });
    online = true;
    await box.flush();
    expect(seen).toHaveLength(2);
    const status = box.getStatus();
    expect([status.dead, status.pending]).toEqual([1, 0]);
    const [entry] = await box.inspect();
    expect(entry.retryable).toBe(true);
  });

  it("ST-150: parks a missing grant as dead, keeps flushing, and lands it on Retry once the grant is back", async () => {
    const B = set("55555555-5555-4555-8555-555555555555");
    let granted = false;
    const sent: Array<{ id: string; mutationId: string }> = [];
    const rpc = async (_fn: string, args: { p_envelope: { mutation_id: string; args: { id: string } } }) => {
      const { mutation_id, args: row } = args.p_envelope;
      sent.push({ id: row.id, mutationId: mutation_id });
      if (row.id === A.id && !granted)
        return { data: { status: "retry", code: "42501", message: "permission denied for table sets", mutation_id }, error: null };
      return { data: { status: "accepted", mutation_id, data: { set_id: row.id, created: true } }, error: null };
    };
    const transport = createMutationTransport({
      legacy: scripted([]).transport,
      client: { rpc } as unknown as RawMutationRpc,
      enabled: () => true,
      clientInfo: () => ({ platform: "pwa", build: "test" }),
    });
    const box = build(transport);
    await box.enqueue({ kind: "insert", table: "sets", payload: A });
    await box.enqueue({ kind: "insert", table: "sets", payload: B });
    online = true;
    await box.flush();
    expect(sent.map((s) => s.id)).toEqual([A.id, B.id]);
    expect([box.getStatus().dead, box.getStatus().pending]).toEqual([1, 0]);
    const [entry] = await box.inspect();
    expect([entry.cause, entry.retryable]).toEqual(["blocked", true]);
    granted = true;
    expect(await box.retryDead()).toEqual({ requeued: 1, stuck: 0 });
    expect(sent.map((s) => s.id)).toEqual([A.id, B.id, A.id]);
    expect([box.getStatus().dead, box.getStatus().pending]).toEqual([0, 0]);
  });

  it("reports a set the server kept without its deleted prescription as it landed", async () => {
    const rx = set("44444444-4444-4444-8444-444444444444", "99999999-9999-4999-8999-999999999999");
    const synced: unknown[] = [];
    const heard: unknown[] = [];
    const rpc = async (_fn: string, args: { p_envelope: { mutation_id: string } }) => ({
      data: { status: "accepted", mutation_id: args.p_envelope.mutation_id,
        data: { set_id: rx.id, created: true, prescription_dropped: true } },
      error: null,
    });
    const transport = createMutationTransport({
      legacy: scripted([]).transport,
      client: { rpc } as unknown as RawMutationRpc,
      enabled: () => true,
      clientInfo: () => ({ platform: "pwa", build: "test" }),
    });
    const box = createOutbox({ getDb, transport, isOnline: () => online, onSynced: (op) => synced.push(op) });
    box.subscribeSynced((op) => heard.push(op));
    await box.enqueue({ kind: "insert", table: "sets", payload: rx });
    online = true;
    await box.flush();
    const landed = { kind: "insert", table: "sets", payload: { ...rx, prescription_id: null } };
    expect(synced).toEqual([landed]);
    expect(heard).toEqual([landed]);
    expect(box.getStatus().pending).toBe(0);
  });

  it("takes a new id when the prescription link is dropped and the set resent", async () => {
    const rx = set("44444444-4444-4444-8444-444444444444", "99999999-9999-4999-8999-999999999999");
    const fk: TransportError = { message: "violates foreign key constraint sets_prescription_id_fkey", code: "23503", status: 409 };
    const { seen, transport } = scripted([fk]);
    const box = build(transport);
    await box.enqueue({ kind: "insert", table: "sets", payload: rx });
    online = true;
    await box.flush();
    expect(seen).toHaveLength(2);
    expect(seen[1].context?.mutationId).not.toBe(seen[0].context?.mutationId);
  });

  // OutboxSheet reads only inspect(): if a mutation's refusal and the direct
  // write's refusal give the same entry, the sheet shows them identically.
  it("shows a mutation's refusal exactly as the direct write's", async () => {
    const owner = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
    const cases: Array<{ direct: TransportError; mutation: { code: string; message: string } }> = [
      { direct: { message: LOAD_MISMATCH_MESSAGE, code: "23514", status: 400 }, mutation: { code: "23514", message: LOAD_MISMATCH_MESSAGE } },
      { direct: { message: 'violates check constraint "sets_reps_check"', code: "23514", status: 400 }, mutation: { code: "23514", message: 'violates check constraint "sets_reps_check"' } },
      { direct: { message: rlsErr.message, code: "42501", status: 403 }, mutation: { code: "42501", message: rlsErr.message } },
      { direct: { message: "violates foreign key constraint sets_session_id_fkey", code: "23503", status: 409 }, mutation: { code: "23503", message: "violates foreign key constraint sets_session_id_fkey" } },
    ];
    const run = async (transport: OutboxTransport) => {
      globalThis.indexedDB = new IDBFactory();
      resetDbForTests();
      online = false;
      const box = createOutbox({ getDb, transport, isOnline: () => online, currentUserId: () => owner });
      await box.enqueue({ kind: "insert", table: "sets", payload: A });
      online = true;
      await box.flush();
      const [entry] = await box.inspect();
      const { key: _k, created_at: _c, ...rest } = entry;
      return rest;
    };
    for (const c of cases) {
      const direct = await run(scripted([c.direct]).transport);
      const rpc = async () => ({ data: { status: "rejected", mutation_id: undefined, ...c.mutation }, error: null });
      const viaMutation = await run(createMutationTransport({
        legacy: scripted([]).transport,
        client: { rpc } as unknown as RawMutationRpc,
        enabled: () => true,
        clientInfo: () => ({ platform: "pwa", build: "test" }),
      }));
      expect(viaMutation).toEqual(direct);
      expect(viaMutation.state).toBe("dead");
    }
  });
});
