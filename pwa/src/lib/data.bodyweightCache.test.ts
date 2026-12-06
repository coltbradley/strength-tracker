import { beforeEach, describe, expect, it, vi } from "vitest";
import "fake-indexeddb/auto";

vi.mock("./supabase", () => ({ supabase: { from: vi.fn() } }));
vi.mock("./currentUser", () => ({ getCurrentUserId: () => "owner-a", onUserChange: () => () => undefined }));
vi.mock("./persistedSession", () => ({ readPersistedUserId: () => "owner-a", storedSessionIsLive: () => true }));
vi.mock("./sessionCleanup", () => ({
  captureSessionCleanupFence: (ownerId: string | null) => ({
    ownerId,
    isCurrent: () => ownerId === "owner-a",
    release: () => undefined,
  }),
  cleanupClosedSessionCaches: vi.fn(),
}));
vi.mock("./sync", () => ({ outbox: { enqueue: vi.fn() } }));
vi.mock("./errors", () => ({ reportError: vi.fn() }));

import { cacheBodyweightPoint } from "./data";
import { cacheGet, cacheKeys, cacheSet, resetDbForTests } from "./db";
import type { BodyweightPoint } from "./data";

beforeEach(async () => {
  await resetDbForTests();
});

describe("bodyweight cache updates", () => {
  it("replaces an existing point with the same source id in the real IndexedDB cache", async () => {
    const old: BodyweightPoint = {
      source: "log", source_id: "same-id", measured_at: "2026-10-03T10:00:00.000Z", weight_kg: 70,
    };
    const updated: BodyweightPoint = { ...old, weight_kg: 71 };
    const unrelated: BodyweightPoint = {
      source: "log", source_id: "other-id", measured_at: "2026-10-02T10:00:00.000Z", weight_kg: 69,
    };
    await cacheSet(cacheKeys.bodyweight, [old, unrelated]);

    await cacheBodyweightPoint(updated);

    expect(await cacheGet<BodyweightPoint[]>(cacheKeys.bodyweight)).toEqual([updated, unrelated]);
  });
});
