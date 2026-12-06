// Cache invalidation is the one place in this app where forgetting something
// is silent. `End.tsx` used to carry a hand-copied prefix list, `History.tsx`
// two more, `Today.tsx` a fourth — and the asymmetry between them (a finished
// session dropped a different set of families than a discarded one) left the
// planned day reading as unfinished. `adherence:` appeared in none of them.
//
// These tests seed ONE kv entry per `cacheKeys` producer and pin the exact
// survivors of each verb. That is what makes the registry a registry: add a
// key and forget to place it in a family, and the survivor set no longer
// matches, so this fails rather than the app quietly serving stale data.

import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  cacheClearAll,
  claimCacheFor,
  cacheGet,
  cacheGetSessionSets,
  cacheDelete,
  cacheKeys,
  cacheKeysWithPrefix,
  cacheFamilies,
  cacheSet,
  cacheSetSessionSets,
  cacheCommitSessionClose,
  getDb,
  resetDbForTests,
} from "./db";
import { invalidateForSessionClose, invalidateForSetChange } from "./data";

const EX = "back_squat";
const SESS = "sess-1";
const PROG = "prog-1";
const PW = "pw-1";
/** the doneWorkouts prefix, taken from the producer so it cannot drift */
const P_DONE = cacheKeys.doneWorkouts("");
const SESSION_SETS_RECEIPT = `sessionSetsReceipt:${SESS}`;

/** One live kv entry for every key `cacheKeys` can produce. */
const ALL_KEYS: string[] = [
  cacheKeys.plannedWorkouts,
  cacheKeys.exercises,
  cacheKeys.activeSession,
  cacheKeys.lastActuals(),
  cacheKeys.lastActuals(SESS),
  cacheKeys.loggedExercises,
  cacheKeys.prescriptions(PW),
  cacheKeys.sessionRx(SESS),
  cacheKeys.sessionExtras(SESS),
  cacheKeys.sessionSets(SESS),
  SESSION_SETS_RECEIPT,
  cacheKeys.sessionVoids(SESS),
  cacheKeys.sessionSkips(SESS),
  cacheKeys.sessionSwaps(SESS),
  cacheKeys.sessionRest(SESS),
  cacheKeys.sessionSetNotes(SESS),
  cacheKeys.sessionEndDraft(SESS),
  cacheKeys.sessionPrefs("owner-a", SESS),
  cacheKeys.doneWorkouts(PROG),
  cacheKeys.e1rm(EX),
  cacheKeys.volume(EX),
  cacheKeys.goal(EX),
  cacheKeys.goals,
  cacheKeys.recordIndex,
  cacheKeys.recentSets(EX),
  cacheKeys.sessionMeta(EX),
  cacheKeys.setNotes(EX),
  cacheKeys.adherence(EX),
  cacheKeys.trainingMaxes,
  cacheKeys.exerciseDemo(EX),
  cacheKeys.trainingPlan,
  cacheKeys.bodyweight,
  cacheKeys.rateSkipped(SESS),
];

async function seedAll(): Promise<void> {
  for (const k of ALL_KEYS) await cacheSet(k, ["seeded"]);
}

async function survivors(): Promise<string[]> {
  const db = await getDb();
  return (await db.getAllKeys("kv"))
    .filter((k): k is string => typeof k === "string")
    .sort();
}

/** Session-scoped and plan-scoped entries: nothing set-derived. */
const UNTOUCHED = [
  cacheKeys.activeSession,
  cacheKeys.exercises,
  cacheKeys.plannedWorkouts,
  cacheKeys.prescriptions(PW),
  cacheKeys.sessionEndDraft(SESS),
  cacheKeys.sessionPrefs("owner-a", SESS),
  cacheKeys.sessionExtras(SESS),
  cacheKeys.sessionRest(SESS),
  cacheKeys.sessionRx(SESS),
  cacheKeys.sessionSets(SESS),
  SESSION_SETS_RECEIPT,
  cacheKeys.sessionSetNotes(SESS),
  cacheKeys.sessionSkips(SESS),
  cacheKeys.sessionSwaps(SESS),
  cacheKeys.sessionVoids(SESS),
  cacheKeys.trainingMaxes,
  cacheKeys.exerciseDemo(EX),
  cacheKeys.trainingPlan,
  cacheKeys.rateSkipped(SESS),
].sort();

beforeEach(async () => {
  globalThis.indexedDB = new IDBFactory();
  resetDbForTests();
  await seedAll();
});

describe("cache families", () => {
  it("every cacheKeys producer writes a distinct key", () => {
    expect(new Set(ALL_KEYS).size).toBe(ALL_KEYS.length);
  });

  it("invalidateForSetChange drops every set-derived family and nothing else", async () => {
    await invalidateForSetChange();
    expect(await survivors()).toEqual(
      [...UNTOUCHED, cacheKeys.doneWorkouts(PROG), cacheKeys.bodyweight].sort(),
    );
  });

  it("invalidateForSessionClose additionally drops the week's DONE state", async () => {
    await invalidateForSessionClose();
    expect(await survivors()).toEqual(UNTOUCHED);
  });

  it("adherence: is invalidated — it used to be in no list at all", async () => {
    await invalidateForSetChange();
    expect(await cacheGet(cacheKeys.adherence(EX))).toBeUndefined();
  });

  it("FINISH and DISCARD leave identical survivors except doneWorkouts:", async () => {
    // the regression test for the bug End.tsx's comment records
    await invalidateForSetChange(); // what finish() does
    const afterFinish = await survivors();

    globalThis.indexedDB = new IDBFactory();
    resetDbForTests();
    await seedAll();
    await invalidateForSessionClose(); // what discard() does
    const afterDiscard = await survivors();

    const extra = afterFinish.filter((k) => !afterDiscard.includes(k));
    const missing = afterDiscard.filter((k) => !afterFinish.includes(k));
    // bodyweight rides with doneWorkouts: both are patched by a finish and
    // dropped by a discard, because a discarded session's weigh-in leaves
    // v_bodyweight with it.
    expect(extra.sort()).toEqual(
      [cacheKeys.doneWorkouts(PROG), cacheKeys.bodyweight].sort(),
    );
    expect(missing).toEqual([]);
  });

  it("finish PATCHES the done-workout cache rather than dropping it", async () => {
    // dropping is a no-op offline: the refetch that would rebuild it is
    // exactly what cannot run, and the day keeps reading as unfinished
    await cacheSet(cacheKeys.doneWorkouts(PROG), ["pw-other"]);
    await invalidateForSetChange();
    // The family holds the bodyweight series too, and finish patches that
    // separately with a weigh-in rather than a workout id. What this test is
    // about is the DONE state, so it walks that prefix alone — reusing the
    // whole family here would append a planned-workout id to the bodyweight
    // array and pass while proving nothing.
    const keys = await cacheKeysWithPrefix([P_DONE]);
    expect(keys).toEqual([cacheKeys.doneWorkouts(PROG)]);
    expect(await cacheGet(cacheKeys.bodyweight)).toBeDefined();
    for (const key of keys) {
      const ids = (await cacheGet<string[]>(key)) ?? [];
      await cacheSet(key, [...ids, PW]);
    }
    expect(await cacheGet(cacheKeys.doneWorkouts(PROG))).toEqual([
      "pw-other",
      PW,
    ]);
  });

  it("no prefix in one family is a prefix of a key in another", async () => {
    // e.g. adding "session:" would silently swallow sessionRx/sessionSets
    const families = Object.values(cacheFamilies).flat();
    for (const key of ALL_KEYS) {
      const hits = families.filter((p) => key.startsWith(p));
      expect(hits.length, `${key} matched ${hits.join(", ")}`).toBeLessThan(2);
    }
  });
});

describe("atomic session close cache mutation", () => {
  it("keeps proof records and commits drafts, done state, summary, and pointer together", async () => {
    const sessionId = "closed-session";
    const ownerId = "owner-a";
    const keys = [
      cacheKeys.sessionRx(sessionId), cacheKeys.sessionExtras(sessionId),
      cacheKeys.sessionSets(sessionId), `sessionSetsReceipt:${sessionId}`,
      cacheKeys.sessionFinish(ownerId, sessionId),
      cacheKeys.rateSkipped(sessionId),
      cacheKeys.sessionPrefs(ownerId, sessionId), cacheKeys.doneWorkouts("program-a"),
      cacheKeys.activeSession,
    ];
    for (const key of keys) await cacheSet(key, key === cacheKeys.doneWorkouts("program-a") ? [] : { retained: key });
    await cacheSet(cacheKeys.activeSession, { id: sessionId });
    const committed = await cacheCommitSessionClose({
      sessionId, expectedActiveSessionId: sessionId, shouldCommit: () => true,
      deleteKeys: [cacheKeys.sessionRx(sessionId), cacheKeys.sessionExtras(sessionId), cacheKeys.sessionPrefs(ownerId, sessionId)],
      appendUniqueToPrefix: { prefix: cacheKeys.doneWorkouts(""), value: "program-a" },
      writes: [{ key: `doneSummary:program-a`, value: { setCount: 3 } }],
      clearActivePointer: true,
    });
    expect(committed).toBe(true);
    expect(await cacheGet(cacheKeys.activeSession)).toBeUndefined();
    expect(await cacheGet(cacheKeys.sessionRx(sessionId))).toBeUndefined();
    expect(await cacheGet(cacheKeys.sessionPrefs(ownerId, sessionId))).toBeUndefined();
    for (const key of [cacheKeys.sessionSets(sessionId), `sessionSetsReceipt:${sessionId}`, cacheKeys.sessionFinish(ownerId, sessionId), cacheKeys.rateSkipped(sessionId)])
      expect(await cacheGet(key)).toBeDefined();
    expect(await cacheGet(cacheKeys.doneWorkouts("program-a"))).toEqual(["program-a"]);
    expect(await cacheGet(`doneSummary:program-a`)).toEqual({ setCount: 3 });
  });

  it("aborts all mutations when the owner fence changes after the transaction reads", async () => {
    const sessionId = "closed-session";
    await cacheSet(cacheKeys.activeSession, { id: sessionId });
    await cacheSet(cacheKeys.sessionRx(sessionId), ["draft"]);
    let checks = 0;
    const committed = await cacheCommitSessionClose({
      sessionId, expectedActiveSessionId: sessionId,
      shouldCommit: () => ++checks < 2,
      deleteKeys: [cacheKeys.sessionRx(sessionId)],
      writes: [{ key: "doneSummary:program-a", value: { setCount: 1 } }],
      clearActivePointer: true,
    });
    expect(committed).toBe(false);
    expect(await cacheGet(cacheKeys.activeSession)).toEqual({ id: sessionId });
    expect(await cacheGet(cacheKeys.sessionRx(sessionId))).toEqual(["draft"]);
    expect(await cacheGet(`doneSummary:program-a`)).toBeUndefined();
  });

  it("rejects a replaced same-owner active pointer without touching close state", async () => {
    await cacheSet(cacheKeys.activeSession, { id: "replacement" });
    await cacheSet(cacheKeys.sessionRx("old"), ["draft"]);
    const committed = await cacheCommitSessionClose({
      sessionId: "old", expectedActiveSessionId: "old", shouldCommit: () => true,
      deleteKeys: [cacheKeys.sessionRx("old")], clearActivePointer: true,
    });
    expect(committed).toBe(false);
    expect(await cacheGet(cacheKeys.activeSession)).toEqual({ id: "replacement" });
    expect(await cacheGet(cacheKeys.sessionRx("old"))).toEqual(["draft"]);
  });

  it("aborts every cache mutation when one transaction write fails", async () => {
    const sessionId = "failed-close";
    await cacheSet(cacheKeys.activeSession, { id: sessionId });
    await cacheSet(cacheKeys.sessionRx(sessionId), ["draft"]);
    const storePrototype = Object.getPrototypeOf(
      (await getDb()).transaction("kv", "readwrite").store,
    );
    const originalPut = storePrototype.put;
    const putSpy = vi.spyOn(storePrototype, "put").mockImplementation(function (
      this: IDBObjectStore,
      ...args: unknown[]
    ) {
      const [value, key] = args;
      if (key === "doneSummary:program-a") throw new Error("quota/write failure");
      return originalPut.call(this, value, key as IDBValidKey);
    });
    try {
      await expect(cacheCommitSessionClose({
        sessionId, expectedActiveSessionId: sessionId, shouldCommit: () => true,
        deleteKeys: [cacheKeys.sessionRx(sessionId)],
        writes: [{ key: "doneSummary:program-a", value: { setCount: 1 } }],
        clearActivePointer: true,
      })).rejects.toThrow("quota/write failure");
    } finally {
      putSpy.mockRestore();
    }
    expect(await cacheGet(cacheKeys.activeSession)).toEqual({ id: sessionId });
    expect(await cacheGet(cacheKeys.sessionRx(sessionId))).toEqual(["draft"]);
    expect(await cacheGet("doneSummary:program-a")).toBeUndefined();
  });
});

describe("session set completeness receipt", () => {
  it("keeps a complete marker coherent with the array and rejects a stale revision", async () => {
    await cacheDelete(cacheKeys.sessionSets(SESS));
    const rows = [{ id: "one", session_id: SESS }];
    const first = await cacheSetSessionSets(SESS, rows, {
      ownerId: "alice",
      mode: "server",
      expectedRevision: 0,
    });
    expect(first).toBe(1);
    expect(await cacheGetSessionSets(SESS, "alice")).toMatchObject({
      rows,
      complete: true,
      revision: 1,
    });

    const second = await cacheSetSessionSets(SESS, [...rows, { id: "two", session_id: SESS }], {
      ownerId: "alice",
      mode: "preserve",
      expectedRevision: 1,
    });
    expect(second).toBe(2);
    // A delayed write based on revision 1 cannot roll back revision 2.
    expect(await cacheSetSessionSets(SESS, rows, {
      ownerId: "alice",
      mode: "preserve",
      expectedRevision: 1,
    })).toBeNull();
    expect(await cacheGetSessionSets(SESS, "alice")).toMatchObject({
      rows: [...rows, { id: "two", session_id: SESS }],
      complete: true,
      revision: 2,
    });
  });

  it("admits only one overlapping receipt writer and fences an invalidated owner epoch", async () => {
    const base = [{ id: "base", session_id: SESS }];
    const firstRevision = await cacheSetSessionSets(SESS, base, {
      ownerId: "owner-a", mode: "server", expectedRevision: 0,
    });
    const contenders = await Promise.all([
      cacheSetSessionSets(SESS, [{ id: "a", session_id: SESS }], {
        ownerId: "owner-a", mode: "preserve", expectedRevision: firstRevision!,
      }),
      cacheSetSessionSets(SESS, [{ id: "b", session_id: SESS }], {
        ownerId: "owner-a", mode: "preserve", expectedRevision: firstRevision!,
      }),
    ]);
    expect(contenders.filter((revision) => revision !== null)).toHaveLength(1);
    const winner = await cacheGetSessionSets<{ id: string; session_id: string }>(SESS, "owner-a");
    expect(winner.complete).toBe(true);
    expect(["a", "b"]).toContain(winner.rows?.[0]?.id);
    const fenced = await cacheSetSessionSets(SESS, [{ id: "late", session_id: SESS }], {
      ownerId: "owner-a", mode: "preserve", expectedRevision: winner.revision,
      shouldWrite: () => false,
    });
    expect(fenced).toBeNull();
    expect((await cacheGetSessionSets<{ id: string; session_id: string }>(SESS, "owner-a")).rows?.[0]?.id)
      .toBe(winner.rows?.[0]?.id);
  });

  it("invalidates completeness atomically for legacy writes, owner changes, and deletion", async () => {
    await cacheDelete(cacheKeys.sessionSets(SESS));
    await cacheSetSessionSets(SESS, [{ id: "one", session_id: SESS }], {
      ownerId: "alice",
      mode: "server",
      expectedRevision: 0,
    });
    expect((await cacheGetSessionSets(SESS, "bob")).complete).toBe(false);

    await cacheSet(cacheKeys.sessionSets(SESS), [{ id: "legacy", session_id: SESS }]);
    expect(await cacheGetSessionSets(SESS, "alice")).toMatchObject({
      rows: [{ id: "legacy", session_id: SESS }],
      complete: false,
      revision: 2,
    });

    await cacheSetSessionSets(SESS, [{ id: "one", session_id: SESS }], {
      ownerId: "alice",
      mode: "server",
      expectedRevision: 2,
    });
    const beforeDelete = await cacheGetSessionSets(SESS, "alice");
    expect(beforeDelete.complete).toBe(true);
    await cacheDelete(cacheKeys.sessionSets(SESS));
    expect(await cacheGetSessionSets(SESS, "alice")).toMatchObject({
      rows: undefined,
      complete: false,
    });
  });

  it("rechecks a generic session-cache owner/epoch fence after reading its receipt", async () => {
    const before = [{ id: "before", session_id: SESS }];
    await cacheSetSessionSets(SESS, before, {
      ownerId: "owner-a", mode: "server", expectedRevision: 0,
    });
    let checks = 0;
    await cacheSet(cacheKeys.sessionSets(SESS), [{ id: "late", session_id: SESS }], () => ++checks === 1);
    expect(checks).toBeGreaterThanOrEqual(2);
    expect(await cacheGet(cacheKeys.sessionSets(SESS))).toEqual(before);
  });
});

// Signing out ended the Supabase session and nothing else: every cached
// program, session, set, training max and coach note stayed readable in
// IndexedDB for whoever opened the app next. The outbox must survive it —
// those sets exist nowhere else, and the sign-out flow asks about them in its
// own confirmation step. A cache drop must never be what discards them.
describe("cacheClearAll (sign-out)", () => {
  it("drops every cached key", async () => {
    for (const key of ALL_KEYS) await cacheSet(key, { seeded: true });
    const db = await getDb();
    expect((await db.getAllKeys("kv")).length).toBe(ALL_KEYS.length);

    await cacheClearAll();

    expect(await db.getAllKeys("kv")).toEqual([]);
    for (const key of ALL_KEYS) expect(await cacheGet(key)).toBeUndefined();
  });

  it("leaves the outbox alone — it is the only copy of unsynced sets", async () => {
    const db = await getDb();
    await db.add("outbox", {
      op: {
        kind: "insert",
        table: "sets",
        payload: { id: "set-1", session_id: "sess-1" },
      },
      created_at: "2026-08-27T00:00:00.000Z",
      retries: 0,
      last_error: null,
      status: "pending",
    } as never);
    await cacheSet(cacheKeys.plannedWorkouts, { seeded: true });

    await cacheClearAll();

    expect(await db.getAllKeys("kv")).toEqual([]);
    expect((await db.getAll("outbox")).length).toBe(1);
  });
});

// The device cache belongs to exactly ONE person. Signing out is not the only
// way that person changes: a refresh token can expire and someone else can sign
// in with no SIGNED_OUT in between, and that path would have handed one user
// the other's cached plan, sets and training maxes.
describe("claimCacheFor (whose device cache is this)", () => {
  const ALICE = "aaaaaaaa-1111-4111-8111-111111111111";
  const BOB = "bbbbbbbb-2222-4222-8222-222222222222";

  // node >=22 defines a global localStorage that is unavailable without a
  // backing file, so stub it the way settings.test.ts does.
  class MemoryStorage implements Storage {
    private map = new Map<string, string>();
    get length(): number {
      return this.map.size;
    }
    clear(): void {
      this.map.clear();
    }
    getItem(key: string): string | null {
      return this.map.get(key) ?? null;
    }
    key(index: number): string | null {
      return [...this.map.keys()][index] ?? null;
    }
    removeItem(key: string): void {
      this.map.delete(key);
    }
    setItem(key: string, value: string): void {
      this.map.set(key, value);
    }
  }

  beforeEach(() => {
    vi.stubGlobal("localStorage", new MemoryStorage());
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("clears when the user changes, and says that it did", async () => {
    await cacheSet(cacheKeys.plannedWorkouts, { owner: "alice" });
    expect(await claimCacheFor(ALICE)).toBe(true); // unclaimed -> Alice
    await cacheSet(cacheKeys.plannedWorkouts, { owner: "alice" });

    expect(await claimCacheFor(BOB)).toBe(true);
    expect(await cacheGet(cacheKeys.plannedWorkouts)).toBeUndefined();
  });

  it("is a no-op for the same user, so a reload keeps working offline", async () => {
    await claimCacheFor(ALICE);
    await cacheSet(cacheKeys.plannedWorkouts, { owner: "alice" });

    expect(await claimCacheFor(ALICE)).toBe(false);
    expect(await cacheGet(cacheKeys.plannedWorkouts)).toEqual({
      owner: "alice",
    });
  });

  it("clears on sign-out and again on the next sign-in", async () => {
    await claimCacheFor(ALICE);
    await cacheSet(cacheKeys.plannedWorkouts, { owner: "alice" });

    expect(await claimCacheFor(null)).toBe(true); // signed out
    expect(await cacheGet(cacheKeys.plannedWorkouts)).toBeUndefined();
    expect(await claimCacheFor(BOB)).toBe(true); // and Bob starts empty
  });

  it("never touches the outbox — that is unsynced work, not a cache", async () => {
    const db = await getDb();
    await claimCacheFor(ALICE);
    await db.add("outbox", {
      op: {
        kind: "insert",
        table: "sets",
        payload: { id: "s1", session_id: "x" },
      },
      created_at: "2026-08-27T00:00:00.000Z",
      retries: 0,
      last_error: null,
      status: "pending",
      user_id: ALICE,
    } as never);

    await claimCacheFor(BOB);

    const held = await db.getAll("outbox");
    expect(held.length).toBe(1);
    expect(held[0].user_id).toBe(ALICE);
  });
});
