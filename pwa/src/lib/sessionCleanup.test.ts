import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { cacheGet, cacheKeys, cacheSet, resetDbForTests } from "./db";

const identity = vi.hoisted(() => ({
  ownerId: "owner-a" as string | null,
  persistedOwnerId: null as string | null,
  listeners: new Set<(id: string | null) => void>(),
}));
vi.mock("./currentUser", () => ({
  getCurrentUserId: () => identity.ownerId,
  onUserChange: (listener: (id: string | null) => void) => {
    identity.listeners.add(listener);
    return () => identity.listeners.delete(listener);
  },
}));

import { captureSessionCleanupFence, cleanupClosedSessionCaches } from "./sessionCleanup";
vi.mock("./persistedSession", () => ({ readPersistedUserId: () => identity.persistedOwnerId }));

describe("closed session cache retention", () => {
  beforeEach(() => {
    globalThis.indexedDB = new IDBFactory();
    resetDbForTests();
    identity.ownerId = "owner-a";
    identity.persistedOwnerId = null;
    identity.listeners.clear();
  });

  it("removes draft-only keys but preserves session proof and commits summary with pointer", async () => {
    const id = "session-a";
    await cacheSet(cacheKeys.activeSession, { id });
    const retained = [
      cacheKeys.sessionSets(id), `sessionSetsReceipt:${id}`,
      cacheKeys.sessionFinish("owner-a", id), cacheKeys.rateSkipped(id),
    ];
    const removed = [
      cacheKeys.sessionRx(id), cacheKeys.sessionExtras(id), cacheKeys.sessionVoids(id),
      cacheKeys.sessionSkips(id), cacheKeys.sessionSwaps(id), cacheKeys.sessionRest(id),
      cacheKeys.sessionSetNotes(id), cacheKeys.sessionEndDraft(id), cacheKeys.sessionPrefs("owner-a", id),
    ];
    for (const key of [...retained, ...removed]) await cacheSet(key, { key });
    const fence = captureSessionCleanupFence("owner-a");
    try {
      expect(await cleanupClosedSessionCaches({
        fence, sessionId: id, expectedActiveSessionId: id,
        disposition: "finished", clearActivePointer: true,
        plannedWorkoutId: "day-a", doneSummary: { setCount: 4, durationSeconds: 90 },
        lastBodyweightKg: 75,
      })).toBe(true);
    } finally {
      fence.release();
    }
    expect(await cacheGet(cacheKeys.activeSession)).toBeUndefined();
    for (const key of removed) expect(await cacheGet(key)).toBeUndefined();
    for (const key of retained) expect(await cacheGet(key)).toEqual({ key });
    expect(await cacheGet("lastBodyweightKg")).toBe(75);
    expect(await cacheGet("doneSummary:day-a")).toEqual({ setCount: 4, durationSeconds: 90 });
    expect(await cacheGet(cacheKeys.doneWorkouts("program-a"))).toBeUndefined();
  });

  it("holds pending owner cleanup after an account switch, even if identity returns", async () => {
    const id = "session-a";
    await cacheSet(cacheKeys.activeSession, { id });
    await cacheSet(cacheKeys.sessionRx(id), ["draft"]);
    const fence = captureSessionCleanupFence("owner-a");
    identity.ownerId = "owner-b";
    for (const listener of identity.listeners) listener("owner-b");
    identity.ownerId = "owner-a";
    expect(await cleanupClosedSessionCaches({
      fence, sessionId: id, expectedActiveSessionId: id,
      disposition: "finished", clearActivePointer: true,
    })).toBe(false);
    expect(await cacheGet(cacheKeys.activeSession)).toEqual({ id });
    expect(await cacheGet(cacheKeys.sessionRx(id))).toEqual(["draft"]);
    fence.release();
  });

  it("can clean local closed-session drafts for a persisted offline owner", async () => {
    identity.ownerId = null;
    identity.persistedOwnerId = "owner-a";
    await cacheSet(cacheKeys.activeSession, { id: "offline-session" });
    const fence = captureSessionCleanupFence("owner-a");
    try {
      expect(await cleanupClosedSessionCaches({
        fence, sessionId: "offline-session", expectedActiveSessionId: "offline-session",
        disposition: "finished", clearActivePointer: true,
      })).toBe(true);
    } finally { fence.release(); }
    expect(await cacheGet(cacheKeys.activeSession)).toBeUndefined();
  });

  it("does not clean a replacement pointer for the same owner", async () => {
    await cacheSet(cacheKeys.activeSession, { id: "session-b" });
    await cacheSet(cacheKeys.sessionRx("session-a"), ["draft"]);
    const fence = captureSessionCleanupFence("owner-a");
    try {
      expect(await cleanupClosedSessionCaches({
        fence, sessionId: "session-a", expectedActiveSessionId: "session-a",
        disposition: "finished", clearActivePointer: true,
      })).toBe(false);
    } finally {
      fence.release();
    }
    expect(await cacheGet(cacheKeys.activeSession)).toEqual({ id: "session-b" });
    expect(await cacheGet(cacheKeys.sessionRx("session-a"))).toEqual(["draft"]);
  });
});
