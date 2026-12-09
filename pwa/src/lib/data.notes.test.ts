import "fake-indexeddb/auto";
import { beforeEach, describe, expect, it, vi } from "vitest";

interface Query { table: string; columns: string; ids: string[] }
let nextResult: (query: Query) => { data: unknown; error: unknown } | Promise<{ data: unknown; error: unknown }> = () => ({ data: [], error: null });
const seen: Query[] = [];
const identity = vi.hoisted(() => ({
  owner: "owner-a" as string | null,
  persisted: null as string | null,
  live: true,
  listeners: new Set<(id: string | null) => void>(),
}));

vi.mock("./supabase", () => ({
  supabase: {
    from: (table: string) => {
      const q: Query = { table, columns: "", ids: [] };
      const builder: Record<string, unknown> = {
        select: (columns: string) => { q.columns = columns; return builder; },
        in: (_column: string, ids: string[]) => { q.ids = ids; return builder; },
        then: (resolve: (value: unknown) => unknown, reject?: (error: unknown) => unknown) => {
          seen.push(q);
          return Promise.resolve(nextResult(q)).then(resolve, reject);
        },
      };
      return builder;
    },
  },
}));
vi.mock("./sync", () => ({ outbox: {} }));
vi.mock("./currentUser", () => ({
  getCurrentUserId: () => identity.owner,
  onUserChange: (listener: (id: string | null) => void) => {
    identity.listeners.add(listener);
    return () => identity.listeners.delete(listener);
  },
}));
vi.mock("./persistedSession", async (original) => ({
  ...(await original<typeof import("./persistedSession")>()),
  storedSessionIsLive: () => identity.live,
  readPersistedUserId: () => identity.persisted,
}));
vi.mock("./errors", () => ({ reportError: vi.fn() }));

import { getSetNotesForExercise, getSessionMeta } from "./data";
import { cacheClearAll } from "./db";
import { viWaitFor } from "../test-wait";

beforeEach(async () => {
  nextResult = () => ({ data: [], error: null });
  seen.length = 0;
  identity.owner = "owner-a";
  identity.persisted = null;
  identity.live = true;
  identity.listeners.clear();
  await cacheClearAll();
});

describe("History note and metadata cache coverage", () => {
  it("keeps an anonymous empty note response unknown and preserves cached notes", async () => {
    nextResult = () => ({data:[{set_id:"set-a",note:"Known note"}],error:null});
    await getSetNotesForExercise("squat", ["set-a"]);
    identity.live = false;
    nextResult = () => ({data:[],error:null});
    const result = await getSetNotesForExercise("squat", ["set-a"]);
    expect(result).toMatchObject({data:{"set-a":"Known note"},fromCache:true,stale:"offline"});
  });

  it("rejects an owner A-B-A read instead of caching its late response", async () => {
    let resolve!: (result: {data: unknown; error: unknown}) => void;
    nextResult = () => new Promise((done) => {resolve = done;});
    const reading = getSetNotesForExercise("squat", ["set-a"]);
    const rejected = expect(reading).rejects.toThrow(/account|owner/i);
    await viWaitFor(() => expect(resolve).toBeDefined());
    for (const owner of ["owner-b", "owner-a"]) {
      identity.owner = owner;
      for (const listener of identity.listeners) listener(owner);
    }
    resolve({data:[{set_id:"set-a",note:"late"}],error:null});
    await rejected;
  });
  it("a narrow online note read does not overwrite broader offline coverage", async () => {
    nextResult = () => ({
      data: [
        { set_id: "set-a", note: "A" },
        { set_id: "set-b", note: "B" },
      ], error: null,
    });
    const broad = await getSetNotesForExercise("squat", ["set-a", "set-b"]);
    expect(broad.data).toEqual({ "set-a": "A", "set-b": "B" });

    nextResult = () => ({ data: [{ set_id: "set-a", note: "A newer" }], error: null });
    expect((await getSetNotesForExercise("squat", ["set-a"])).data)
      .toEqual({ "set-a": "A newer" });

    nextResult = () => ({ data: null, error: { message: "offline", code: null } });
    const offline = await getSetNotesForExercise("squat", ["set-a", "set-b"]);
    expect(offline).toMatchObject({
      data: { "set-a": "A", "set-b": "B" },
      fromCache: true,
      stale: "offline",
    });
  });

  it("session metadata has the same requested-session coverage boundary", async () => {
    nextResult = () => ({
      data: [
        { id: "session-a", session_rpe: 7, notes: "A", bodyweight_kg: null },
        { id: "session-b", session_rpe: 8, notes: "B", bodyweight_kg: null },
      ], error: null,
    });
    expect((await getSessionMeta("squat", ["session-a", "session-b"])).data)
      .toHaveProperty("session-b");
    nextResult = () => ({ data: [{ id: "session-a", session_rpe: 6, notes: "new A", bodyweight_kg: null }], error: null });
    await getSessionMeta("squat", ["session-a"]);
    nextResult = () => ({ data: null, error: { message: "offline", code: null } });
    const offline = await getSessionMeta("squat", ["session-a", "session-b"]);
    expect(offline.data).toHaveProperty("session-b");
    expect(offline.fromCache).toBe(true);
  });
});
