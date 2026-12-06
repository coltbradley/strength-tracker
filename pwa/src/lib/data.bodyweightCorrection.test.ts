import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  owner: "owner-a" as string | null,
  epoch: 0,
  listeners: new Set<(id: string | null) => void>(),
  from: vi.fn(),
  cache: new Map<string, unknown>(),
  cacheSetCalls: [] as Array<{ key: string; value: unknown; guard?: () => boolean }>,
  viewRows: [] as Array<Record<string, unknown>>,
  updateRows: [] as Array<Record<string, unknown>>,
  deleteRows: [] as Array<Record<string, unknown>>,
  updateGate: null as null | { promise: Promise<void>; resolve: () => void },
  filters: [] as Array<[string, string, unknown]>,
}));

vi.mock("./supabase", () => ({ supabase: { from: h.from } }));
vi.mock("./currentUser", () => ({
  getCurrentUserId: () => h.owner,
  onUserChange: (listener: (id: string | null) => void) => {
    h.listeners.add(listener);
    return () => h.listeners.delete(listener);
  },
}));
vi.mock("./persistedSession", () => ({
  readPersistedUserId: () => h.owner,
  storedSessionIsLive: () => true,
}));
vi.mock("./sessionCleanup", () => ({
  captureSessionCleanupFence: (ownerId: string | null) => {
    let valid = ownerId !== null && ownerId === h.owner;
    const listener = (next: string | null) => {
      if (next !== ownerId) valid = false;
    };
    h.listeners.add(listener);
    let released = false;
    return {
      ownerId,
      isCurrent: () => !released && valid && ownerId === h.owner,
      release: () => {
        released = true;
        h.listeners.delete(listener);
      },
    };
  },
  cleanupClosedSessionCaches: vi.fn(),
}));
vi.mock("./db", async (original) => ({
  ...(await original<typeof import("./db")>()),
  cacheGet: async (key: string) => h.cache.get(key),
  cacheSet: async (key: string, value: unknown, guard?: () => boolean) => {
    h.cacheSetCalls.push({ key, value, guard });
    if (!guard || guard()) h.cache.set(key, value);
  },
  cacheEpochFor: () => h.epoch,
}));
vi.mock("./sync", () => ({ outbox: { enqueue: vi.fn() } }));
vi.mock("./uuid", () => ({ uuid: () => "bodyweight-id" }));
vi.mock("./errors", () => ({ reportError: vi.fn() }));

import { correctBodyweight, removeBodyweight } from "./data";

function queryFor(table: string) {
  const filters: Record<string, unknown> = {};
  let operation: "select" | "update" | "delete" = "select";
  const query: Record<string, unknown> = {
    select: () => query,
    update: (_patch: Record<string, unknown>) => { operation = "update"; return query; },
    delete: () => { operation = "delete"; return query; },
    eq: (key: string, value: unknown) => {
      filters[key] = value;
      h.filters.push([table, key, value]);
      return query;
    },
    order: () => query,
    limit: () => query,
    maybeSingle: async () => {
      if (h.updateGate) await h.updateGate.promise;
      const rows = filters.id === "standalone-a" && filters.user_id === "owner-a"
        ? operation === "delete" ? h.deleteRows : h.updateRows
        : [];
      return { data: rows[0] ?? null, error: null };
    },
    then: async (resolve: (value: unknown) => unknown, reject?: (reason: unknown) => unknown) => {
      try {
        if (table === "v_bodyweight") return resolve({ data: h.viewRows, error: null });
        if (table === "bodyweight_log") {
          if (h.updateGate) await h.updateGate.promise;
          const rows = filters.id === "standalone-a" && filters.user_id === "owner-a"
            ? operation === "delete" ? h.deleteRows : h.updateRows
            : [];
          return resolve({ data: rows, error: null });
        }
        throw new Error(`unexpected table ${table}`);
      } catch (error) {
        return reject ? reject(error) : Promise.reject(error);
      }
    },
  };
  return query;
}

beforeEach(() => {
  vi.clearAllMocks();
  h.owner = "owner-a";
  h.epoch = 0;
  h.listeners.clear();
  h.cache.clear();
  h.cacheSetCalls = [];
  h.filters = [];
  h.updateRows = [{ id: "standalone-a", measured_at: "2026-10-01T10:00:00.000Z", weight_kg: 78 }];
  h.deleteRows = [{ id: "standalone-a" }];
  h.viewRows = [{ source: "log", source_id: "standalone-a", user_id: "owner-a", measured_at: "2026-10-01T10:00:00.000Z", weight_kg: 78 }];
  h.updateGate = null;
  h.from.mockImplementation((table: string) => queryFor(table));
  Object.defineProperty(navigator, "onLine", { configurable: true, value: true });
});

describe("standalone bodyweight correction", () => {
  it("updates only the exact owner's standalone row and confirms it from the union view", async () => {
    const result = await correctBodyweight("standalone-a", 78);
    expect(h.from).toHaveBeenCalledWith("bodyweight_log");
    expect(h.filters).toContainEqual(["bodyweight_log", "id", "standalone-a"]);
    expect(h.filters).toContainEqual(["bodyweight_log", "user_id", "owner-a"]);
    expect(result.data[0]).toMatchObject({ source_id: "standalone-a", weight_kg: 78 });
    expect(result.fromCache).toBe(false);
  });

  it("does not treat an RLS-filtered zero-row correction as success", async () => {
    h.updateRows = [];
    await expect(correctBodyweight("standalone-a", 78)).rejects.toThrow(/did not update/i);
    expect(h.cacheSetCalls).toEqual([]);
  });

  it("rejects invalid correction weights before making a database write", async () => {
    await expect(correctBodyweight("standalone-a", 401)).rejects.toThrow(/between 1 and 400/i);
    await expect(correctBodyweight("standalone-a", Number.NaN)).rejects.toThrow(/between 1 and 400/i);
    expect(h.from).not.toHaveBeenCalled();
  });

  it("removes only a confirmed standalone row and refreshes the union cache", async () => {
    h.viewRows = [];
    const result = await removeBodyweight("standalone-a");
    expect(h.filters).toContainEqual(["bodyweight_log", "id", "standalone-a"]);
    expect(h.filters).toContainEqual(["bodyweight_log", "user_id", "owner-a"]);
    expect(result.data).toEqual([]);
    expect(result.fromCache).toBe(false);
  });

  it("refuses writes with unknown identity or while offline", async () => {
    h.owner = null;
    await expect(correctBodyweight("standalone-a", 78)).rejects.toThrow(/known account/i);
    expect(h.from).not.toHaveBeenCalled();
    h.owner = "owner-a";
    Object.defineProperty(navigator, "onLine", { configurable: true, value: false });
    await expect(removeBodyweight("standalone-a")).rejects.toThrow(/requires a connection/i);
    expect(h.from).not.toHaveBeenCalled();
  });

  it("does not publish or cache a write after an intervening account switch", async () => {
    let resolve!: () => void;
    h.updateGate = { promise: new Promise<void>((r) => { resolve = r; }), resolve: () => resolve() };
    const pending = correctBodyweight("standalone-a", 78);
    await Promise.resolve();
    h.owner = "owner-b";
    for (const listener of h.listeners) listener("owner-b");
    resolve();
    await expect(pending).rejects.toThrow(/account changed/i);
    expect(h.cacheSetCalls).toEqual([]);
    expect(h.from).not.toHaveBeenCalledWith("v_bodyweight");
  });
});
