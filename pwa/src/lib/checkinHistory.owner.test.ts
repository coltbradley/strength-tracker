import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  owner: "A" as string | null,
  result: { data: [] as any[], error: null as any },
  filters: [] as Array<[string, unknown]>,
  tables: [] as string[],
  cache: new Map<string, unknown>(),
  cacheSet: vi.fn(),
  cacheGet: vi.fn(),
  queryDeferred: null as Promise<any> | null,
  cacheBarrier: null as Promise<void> | null,
  liveSession: true,
  persistedOwner: null as string | null,
  pageResults: new Map<number, any[]>(),
  ownerListeners: new Set<(id: string | null) => void>(),
}));

vi.mock("./currentUser", () => ({
  getCurrentUserId: () => h.owner,
  onUserChange: (listener: (id: string | null) => void) => {
    h.ownerListeners.add(listener);
    return () => h.ownerListeners.delete(listener);
  },
}));
vi.mock("./persistedSession", () => ({ readPersistedUserId: () => h.persistedOwner }));
vi.mock("./db", () => ({
  cacheEpochFor: () => 4,
  cacheGet: async (key: string) => { h.cacheGet(key); return h.cache.get(key); },
  cacheSet: async (key: string, value: unknown, shouldWrite?: () => boolean) => {
    h.cacheSet(key);
    if (h.cacheBarrier) await h.cacheBarrier;
    if (shouldWrite?.() !== false) h.cache.set(key, value);
  },
}));
vi.mock("./data", () => ({
  hasLiveSessionForReads: () => h.liveSession,
  makeFetchWithCache: (deps: any) => async (key: string, fetcher: () => Promise<unknown>) => {
    const data = await fetcher();
    await deps.cacheSet(key, data);
    return { data, fromCache: false, stale: null };
  },
  QueryError: class QueryError extends Error { code: string | null = null; },
  staleReason: () => "offline",
  throwIf: (error: unknown) => { if (error) throw error; },
}));
vi.mock("./errors", () => ({ reportError: vi.fn() }));
vi.mock("./supabase", () => ({
  supabase: {
    from: (table: string) => {
      h.tables.push(table);
      let pageOffset = 0;
      const query = {
        select: () => query,
        eq: (key: string, value: unknown) => { h.filters.push([key, value]); return query; },
        gte: () => query,
        lt: () => query,
        range: (from: number) => { pageOffset = from; return query; },
        order: () => query,
        then: (resolve: (value: any) => unknown, reject: (reason: unknown) => unknown) => {
          const response = h.pageResults.has(pageOffset)
            ? { data: h.pageResults.get(pageOffset), error: null }
            : h.queryDeferred ?? h.result;
          return Promise.resolve(response).then(resolve, reject);
        },
      };
      return query;
    },
  },
}));

import { getOwnerWeekCheckins } from "./checkinHistory";
import { viWaitFor } from "../test-wait";

beforeEach(() => {
  h.owner = "A";
  h.result = { data: [], error: null };
  h.filters = [];
  h.tables = [];
  h.cache.clear();
  h.cacheSet.mockReset();
  h.cacheGet.mockReset();
  h.queryDeferred = null;
  h.cacheBarrier = null;
  h.liveSession = true;
  h.persistedOwner = null;
  h.pageResults.clear();
  h.ownerListeners.clear();
});
afterEach(() => vi.restoreAllMocks());
const switchOwner = (owner: string | null) => {
  h.owner = owner;
  for (const listener of h.ownerListeners) listener(owner);
};

describe("owner-scoped check-in history cache", () => {
  it("filters server rows by owner and keeps cached copies under owner-specific keys", async () => {
    switchOwner("B");
    h.result = { data: [{ id: "b-row", recorded_at: "2026-09-09T10:00:00Z", note: null, energy: 4, tags: [], training_impact: null, episode_id: null }], error: null };
    const result = await getOwnerWeekCheckins("2026-09-07", "B");
    expect(h.filters).toContainEqual(["user_id", "B"]);
    expect(result.data.map((row) => row.id)).toEqual(["b-row"]);
    expect(h.cache.has("checkinWeek:B:2026-09-07")).toBe(true);
    expect(h.cache.has("checkinWeek:A:2026-09-07")).toBe(false);
  });

  it("owner-scopes injury labels as well as check-in rows", async () => {
    switchOwner("B");
    h.result = { data: [], error: null };
    const { getInjuries } = await import("./checkinHistory");
    await getInjuries("B");
    expect(h.tables).toContain("v_injury_state");
    expect(h.filters).toContainEqual(["user_id", "B"]);
    expect(h.cache.has("injuries:B")).toBe(true);
    expect(h.cache.has("injuries")).toBe(false);
  });

  it("uses a persisted owner for authenticated offline reads, only as cache identity", async () => {
    h.owner = null;
    h.persistedOwner = "A";
    h.liveSession = false;
    h.cache.set("injuries:A", [{ episode_id: "cached-A", reports: 1 }]);
    h.result = { data: [], error: null };
    const { getInjuries } = await import("./checkinHistory");
    const result = await getInjuries("A");
    expect(result.fromCache).toBe(true);
    expect(result.data[0].episode_id).toBe("cached-A");
  });

  it("does not turn anonymous empty injury RLS results into a known empty", async () => {
    h.owner = "A";
    h.liveSession = false;
    h.result = { data: [], error: null };
    const { getInjuries } = await import("./checkinHistory");
    await expect(getInjuries("A")).rejects.toThrow("unavailable until this account can be verified");
    expect(h.cache.has("injuries:A")).toBe(false);
  });

  it("does not write a delayed owner injury response into cache after account switch", async () => {
    let resolveRead!: (value: any) => void;
    h.queryDeferred = new Promise((resolve) => { resolveRead = resolve; });
    const { getInjuries } = await import("./checkinHistory");
    const pending = getInjuries("A");
    switchOwner("B");
    resolveRead({ data: [{ episode_id: "private-A", reports: "2" }], error: null });
    await expect(pending).rejects.toThrow("account changed");
    expect(h.cacheSet).not.toHaveBeenCalled();
    expect(h.cache.has("injuries:A")).toBe(false);
  });

  it("rechecks injury cache ownership after IndexedDB opens", async () => {
    let finishOpen!: () => void;
    h.cacheBarrier = new Promise<void>((resolve) => { finishOpen = resolve; });
    h.result = { data: [{ episode_id: "a-episode", reports: "1" }], error: null };
    const { getInjuries } = await import("./checkinHistory");
    const pending = getInjuries("A");
    await viWaitFor(() => expect(h.cacheSet).toHaveBeenCalled());
    switchOwner("B");
    finishOpen();
    await expect(pending).rejects.toThrow("account changed");
    expect(h.cache.has("injuries:A")).toBe(false);
  });

  it("does not publish or cache a delayed response after the owner changes", async () => {
    let resolveRead!: (value: any) => void;
    const gate = new Promise<any>((resolve) => { resolveRead = resolve; });
    h.queryDeferred = gate;
    const pending = getOwnerWeekCheckins("2026-09-07", "A");
    switchOwner("B");
    resolveRead({ data: [{ id: "private-a", recorded_at: "2026-09-09T10:00:00Z", note: null, energy: 5, tags: [], training_impact: null, episode_id: null }], error: null });
    await expect(pending).rejects.toThrow("account changed");
    expect(h.cacheSet).not.toHaveBeenCalled();
    expect(h.cache.has("checkinWeek:A:2026-09-07")).toBe(false);
  });

  it("rechecks account ownership after the delayed IndexedDB-open boundary", async () => {
    let finishOpen!: () => void;
    h.cacheBarrier = new Promise<void>((resolve) => { finishOpen = resolve; });
    h.result = { data: [{ id: "a-row", recorded_at: "2026-09-09T10:00:00Z", note: null, energy: 4, tags: [], training_impact: null, episode_id: null }], error: null };
    const pending = getOwnerWeekCheckins("2026-09-07", "A");
    await viWaitFor(() => expect(h.cacheSet).toHaveBeenCalled());
    switchOwner("B");
    finishOpen();
    await expect(pending).rejects.toThrow("account changed");
    expect(h.cache.has("checkinWeek:A:2026-09-07")).toBe(false);
  });

  it("pages beyond the PostgREST row cap before building the local week", async () => {
    h.pageResults.set(0, Array.from({ length: 1000 }, (_, i) => ({ id: `row-${i}`, recorded_at: "2026-09-09T10:00:00Z", note: null, energy: 4, tags: [], training_impact: null, episode_id: null })));
    h.pageResults.set(1000, [
      { id: "row-0", recorded_at: "2026-09-09T10:00:00Z", note: "overlap", energy: 1, tags: [], training_impact: null, episode_id: null },
      { id: "row-last", recorded_at: "2026-09-09T10:00:00Z", note: null, energy: 5, tags: [], training_impact: null, episode_id: null },
    ]);
    const { getOwnerWeekCheckins } = await import("./checkinHistory");
    const result = await getOwnerWeekCheckins("2026-09-07", "A");
    expect(result.data).toHaveLength(1001);
    expect(result.data.at(-1)?.id).toBe("row-last");
    expect(result.data[0].note).toBeNull();
  });
});
