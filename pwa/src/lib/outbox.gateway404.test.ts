// ST-30: what a bare 403/404 that is not PostgREST's does to a queued write.
//
// Runs the real supabase-js and the real transport over a fake fetch, because
// the defect was in what postgrest-js makes of the response: a 404 with an
// EMPTY body becomes `{ error: null, status: 204 }`, which read as "saved".
// (A captive portal's own page never gets this far in a browser: without CORS
// headers it is a network error, which is retried. The response has to come
// from something that answers with them.)
import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { OutboxOp } from "./db";

const net = vi.hoisted(() => ({ answer: (() => new Response(null)) as () => Response, sent: 0 }));

vi.mock("./supabase", async () => {
  const { createClient } = await import("@supabase/supabase-js");
  return {
    supabase: createClient("https://gateway.invalid", "anon", {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { fetch: async () => (net.sent++, net.answer()) },
    }),
  };
});
vi.mock("./currentUser", () => ({ getCurrentUserId: () => null, onUserChange: () => () => {} }));

import { getDb, resetDbForTests } from "./db";
import { createOutbox } from "./outbox";
import { transport } from "./sync";

const checkin = {
  kind: "insert", table: "checkins", payload: { id: "33333333-3333-4333-8333-333333333333", note: "slept badly" },
} as unknown as OutboxOp;
const closeEpisode = {
  kind: "update", table: "symptom_episodes", id: "44444444-4444-4444-8444-444444444444", patch: { closed_on: "2026-12-22" },
} as unknown as OutboxOp;

async function flushOnce(op: OutboxOp, answer: () => Response) {
  net.answer = answer;
  let online = false;
  const box = createOutbox({ getDb, transport, isOnline: () => online });
  await box.enqueue(op);
  await box.flush();
  online = true;
  net.sent = 0;
  await box.flush();
  return { box, entries: await box.inspect() };
}

describe("ST-30: a 403 or 404 that is not PostgREST's never loses a queued write", () => {
  beforeEach(() => {
    globalThis.indexedDB = new IDBFactory();
    resetDbForTests();
  });

  for (const [name, op] of [["insert", checkin], ["update", closeEpisode]] as const) {
    it(`keeps an ${name} answered with an empty 404, and Retry sends it`, async () => {
      const { box, entries } = await flushOnce(op, () => new Response("", { status: 404 }));
      expect(entries).toHaveLength(1);
      expect(entries[0]).toMatchObject({ state: "dead", last_status: 404, last_code: null, cause: "unknown", retryable: true });
      expect(net.sent).toBe(1); // parked, not retried forever

      net.answer = () => name === "insert"
        ? new Response("", { status: 201 })
        : new Response(JSON.stringify({ id: "x" }), { status: 200 });
      expect(await box.retryDead()).toEqual({ requeued: 1, stuck: 0 });
      await box.flush();
      expect(await box.inspect()).toHaveLength(0);
    });
  }

  for (const [status, cause] of [[403, "blocked"], [404, "unknown"]] as const) {
    it(`keeps a write answered with a ${status} web page, with Retry offered`, async () => {
      const { entries } = await flushOnce(checkin, () => new Response("<html>Blocked</html>", { status }));
      expect(entries).toHaveLength(1);
      expect(entries[0]).toMatchObject({ state: "dead", last_status: status, cause, retryable: true });
    });
  }

  for (const status of [200, 201]) {
    it(`an empty ${status}, PostgREST's real answer to an upsert, is still a save`, async () => {
      const { entries } = await flushOnce(checkin, () => new Response("", { status }));
      expect(entries).toHaveLength(0);
    });
  }
});
