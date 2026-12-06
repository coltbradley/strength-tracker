import "fake-indexeddb/auto";
import { beforeEach, describe, expect, it, vi } from "vitest";

const selects = vi.fn();
const queries = vi.fn();
let nextResult: (query: Query) => { data: unknown; error: unknown } = () => ({
  data: [],
  error: null,
});

interface Query {
  table: string;
  columns: string;
  filters: Array<[string, ...unknown[]]>;
  orders: Array<[string, unknown]>;
  range: [number, number] | null;
  limit: number | null;
}

vi.mock("./supabase", () => ({
  supabase: {
    from: (table: string) => {
      const q: Query = {
        table,
        columns: "",
        filters: [],
        orders: [],
        range: null,
        limit: null,
      };
      const builder: Record<string, unknown> = {
        select: (cols: string) => {
          q.columns = cols;
          selects(cols);
          return builder;
        },
        eq: (key: string, value: unknown) => {
          q.filters.push(["eq", key, value]);
          return builder;
        },
        order: (key: string, options?: unknown) => {
          q.orders.push([key, options]);
          return builder;
        },
        range: (from: number, to: number) => {
          q.range = [from, to];
          return builder;
        },
        limit: (value: number) => {
          q.limit = value;
          return builder;
        },
        maybeSingle: async () => {
          queries(q);
          return nextResult(q);
        },
        then: (resolve: (value: unknown) => unknown, reject?: (error: unknown) => unknown) => {
          queries(q);
          return Promise.resolve(nextResult(q)).then(resolve, reject);
        },
      };
      return builder;
    },
  },
}));
vi.mock("./sync", () => ({ outbox: {} }));
const live = vi.hoisted(() => ({ value: true }));
vi.mock("./persistedSession", async (orig) => ({
  ...(await orig<typeof import("./persistedSession")>()),
  storedSessionIsLive: () => live.value,
  readPersistedUserId: () => "alice",
}));
vi.mock("./currentUser", () => ({
  getCurrentUserId: () => "alice",
  onUserChange: () => () => undefined,
}));
const report = vi.hoisted(() => vi.fn());
vi.mock("./errors", () => ({ reportError: report }));

import {
  countServerSessionSets,
  getServerSessionSets,
  readServerSessionSets,
  SESSION_SET_PAGE_SIZE,
} from "./data";
import { cacheClearAll, cacheGet, cacheGetSessionSets, cacheKeys, cacheSet, cacheSetSessionSets } from "./db";
import * as dbModule from "./db";
import type { SetInsert } from "./types";

const row = (id: string, performed_at = "2026-10-01T10:00:00.000Z"): SetInsert => ({
  id,
  session_id: "s1",
  exercise_id: "squat",
  prescription_id: null,
  set_index: Number(id.slice(1)) - 1 || 0,
  set_type: "working",
  load_kg: 100,
  reps: 5,
  performed_at,
  rest_seconds_actual: null,
});

beforeEach(async () => {
  live.value = true;
  selects.mockClear();
  queries.mockClear();
  report.mockClear();
  nextResult = () => ({ data: [], error: null });
  await cacheClearAll();
});

describe("getServerSessionSets", () => {
  it("SESS-6: the projection carries duration_seconds", async () => {
    await getServerSessionSets("s1");
    expect(selects.mock.calls[0]![0]).toContain("duration_seconds");
  });

  it("SESS-4: a failed read with no cache is null for orNull callers, never []", async () => {
    nextResult = () => ({ data: null, error: { message: "boom", code: "" } });
    expect(await getServerSessionSets("s2", { orNull: true })).toBeNull();
  });
});

describe("REVIEW-2: an empty answer without a live session is not an answer", () => {
  it("does not overwrite cached rows or claim they are complete", async () => {
    await cacheSet(cacheKeys.sessionSets("s3"), [row("x1")]);
    live.value = false;
    nextResult = () => ({ data: [], error: null });
    const result = await readServerSessionSets("s3");
    expect(result.data).toEqual([row("x1")]);
    expect(result.complete).toBe(false);
    expect(result.emptyConfirmed).toBe(false);
    expect(await cacheGet(cacheKeys.sessionSets("s3"))).toEqual([row("x1")]);
  });

  it("with no cache is unknown, not confirmed empty", async () => {
    live.value = false;
    nextResult = () => ({ data: [], error: null });
    expect(await readServerSessionSets("s4")).toMatchObject({
      data: [],
      complete: false,
      emptyConfirmed: false,
    });
  });

  it("a live-session empty answer is complete and confirms empty", async () => {
    const result = await readServerSessionSets("s5");
    expect(result).toMatchObject({
      data: [],
      complete: true,
      emptyConfirmed: true,
      fromCache: false,
    });
    expect((await cacheGetSessionSets<SetInsert>("s5", "alice")).complete).toBe(true);
  });
});

describe("SS-SESSION-PAGINATION", () => {
  it("reads beyond one response page and uses id to order equal timestamps", async () => {
    const ordered = Array.from({ length: SESSION_SET_PAGE_SIZE + 1 }, (_, i) =>
      row(`s${i + 1}`, "2026-10-01T10:00:00.000Z")
    );
    nextResult = (query) => {
      const start = query.range?.[0] ?? 0;
      return {
        data: ordered.slice(start, start + SESSION_SET_PAGE_SIZE),
        error: null,
      };
    };
    const result = await readServerSessionSets("s1");
    expect(result.data.map((r) => r.id)).toEqual(ordered.map((r) => r.id));
    const pages = queries.mock.calls.map(([q]) => q as Query).filter((q) => q.table === "v_live_sets");
    expect(pages.map((q) => q.range)).toEqual([
      [0, SESSION_SET_PAGE_SIZE - 1],
      [SESSION_SET_PAGE_SIZE, SESSION_SET_PAGE_SIZE * 2 - 1],
    ]);
    expect(pages[0]!.orders.map(([field]) => field)).toEqual(["performed_at", "id"]);
  });

  it("deduplicates UUIDs when offset pages overlap during a concurrent insert", async () => {
    const firstPage = Array.from({ length: SESSION_SET_PAGE_SIZE }, (_, i) => row(`s${i + 1}`));
    const last = row(`s${SESSION_SET_PAGE_SIZE + 1}`);
    nextResult = (query) => ({
      data: query.range?.[0] === 0 ? firstPage : [firstPage.at(-1)!, last],
      error: null,
    });

    const result = await readServerSessionSets("s1");

    expect(result.complete).toBe(true);
    expect(result.data).toHaveLength(SESSION_SET_PAGE_SIZE + 1);
    expect(new Set(result.data.map((set) => set.id)).size).toBe(result.data.length);
    expect((await cacheGetSessionSets<SetInsert>("s1", "alice")).rows).toHaveLength(SESSION_SET_PAGE_SIZE + 1);
  });

  it("does not cache a partial second page, but returns a complete receipt fallback", async () => {
    const full = Array.from({ length: SESSION_SET_PAGE_SIZE + 1 }, (_, i) =>
      row(`s${i + 1}`)
    );
    await cacheSetSessionSets("s1", full, {
      ownerId: "alice",
      mode: "server",
      expectedRevision: 0,
    });
    nextResult = (query) =>
      query.range?.[0] === 0
        ? { data: full.slice(0, SESSION_SET_PAGE_SIZE), error: null }
        : { data: null, error: { message: "offline", code: "" } };
    const result = await readServerSessionSets("s1");
    expect(result.data).toEqual(full);
    expect(result.complete).toBe(true);
    expect(result.fromCache).toBe(true);
    expect(result.stale).toBe("offline");
    expect(report).not.toHaveBeenCalled();
    expect((await cacheGetSessionSets<SetInsert>("s1", "alice")).rows).toEqual(full);
  });

  it("does not turn a legacy cache or uncached later-page failure into a complete log", async () => {
    const legacy = [row("s1")];
    await cacheSet(cacheKeys.sessionSets("s1"), legacy);
    nextResult = (query) =>
      query.range?.[0] === 0
        ? { data: Array.from({ length: SESSION_SET_PAGE_SIZE }, (_, i) => row(`s${i + 1}`)), error: null }
        : { data: null, error: { message: "column failed", code: "42703" } };
    const cached = await readServerSessionSets("s1");
    expect(cached.complete).toBe(false);
    expect(cached.emptyConfirmed).toBe(false);
    expect(cached.data).toEqual(legacy);

    await cacheClearAll();
    const uncached = await readServerSessionSets("s1");
    expect(uncached.data).toEqual([]);
    expect(uncached.complete).toBe(false);
    expect(uncached.emptyConfirmed).toBe(false);
    expect(uncached.stale).toBe("error");
  });

  it("distinguishes a cached zero from a server-confirmed empty", async () => {
    await cacheSetSessionSets("s1", [], {
      ownerId: "alice",
      mode: "server",
      expectedRevision: 0,
    });
    nextResult = () => ({ data: null, error: { message: "offline", code: "" } });
    const cached = await readServerSessionSets("s1");
    expect(cached).toMatchObject({
      complete: true,
      emptyConfirmed: false,
      fromCache: true,
      data: [],
    });
  });

  it("keeps fresh server rows when writing their receipt fails over an older complete cache", async () => {
    const old = [row("s1")];
    const fresh = [row("s2")];
    await cacheSetSessionSets("s1", old, { ownerId: "alice", mode: "server", expectedRevision: 0 });
    nextResult = () => ({ data: fresh, error: null });
    vi.spyOn(dbModule, "cacheSetSessionSets").mockRejectedValueOnce(new Error("disk full"));
    const result = await readServerSessionSets("s1");
    expect(result.data).toEqual(fresh);
    expect(result.fromCache).toBe(false);
    expect(result.complete).toBe(true);
    expect(result.stale).toBeNull();
    expect(await cacheGet(cacheKeys.sessionSets("s1"))).toEqual(old);
  });

  it("does not return a completed page after session generation changes during CAS readback", async () => {
    const old = [row("s1")];
    await cacheSetSessionSets("s1", old, { ownerId: "alice", mode: "server", expectedRevision: 0 });
    const fresh = [row("s2")];
    nextResult = () => ({ data: fresh, error: null });
    vi.spyOn(dbModule, "cacheSetSessionSets").mockResolvedValueOnce(null);
    const actualGet = dbModule.cacheGetSessionSets;
    let reads = 0;
    let current = true;
    vi.spyOn(dbModule, "cacheGetSessionSets").mockImplementation(async (...args) => {
      const result = await actualGet(...args);
      reads++;
      if (reads === 2) current = false;
      return result;
    });
    const result = await readServerSessionSets("s1", { isCurrent: () => current });
    expect(result).toMatchObject({ data: [], complete: false, fromCache: false });
    expect(result.data).not.toEqual(fresh);
  });
});

describe("countServerSessionSets", () => {
  it("uses the exact owner-scoped session aggregate instead of capped set ids", async () => {
    nextResult = () => ({ data: { session_id: "s1", total_sets: 2501 }, error: null });
    expect(await countServerSessionSets("s1")).toBe(2501);
    expect((queries.mock.calls[0]![0] as Query).table).toBe("v_session_set_counts");
    expect(selects.mock.calls[0]![0]).toContain("total_sets");
  });

  it("does not treat an empty aggregate response as zero without a live session", async () => {
    live.value = false;
    nextResult = () => ({ data: null, error: null });
    await expect(countServerSessionSets("s6")).rejects.toThrow();
  });

  it("uses a genuine zero from an authenticated session", async () => {
    nextResult = () => ({ data: null, error: null });
    expect(await countServerSessionSets("s7")).toBe(0);
  });
});
