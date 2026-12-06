// PLAN-10: the History reads share data.ts's online-first helper, so a server
// ANSWER of no is reported and tagged, not passed off as "offline".
import { beforeEach, describe, expect, it, vi } from "vitest";

const { from, cache, report } = vi.hoisted(() => ({
  from: vi.fn(),
  cache: new Map<string, unknown>(),
  report: vi.fn(),
}));
vi.mock("./supabase", () => ({ supabase: { from, auth: { getSession: vi.fn(async () => ({ data: { session: null }, error: null })), onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })) } } }));
const live = vi.hoisted(() => ({ value: true }));
vi.mock("./persistedSession", async (orig) => ({
  ...(await orig<typeof import("./persistedSession")>()),
  storedSessionIsLive: () => live.value,
}));
vi.mock("./sync", () => ({ outbox: {} }));
vi.mock("./errors", () => ({ reportError: report, toast: vi.fn() }));
vi.mock("./db", async (orig) => ({
  ...(await orig<typeof import("./db")>()),
  cacheGet: async (k: string) => cache.get(k),
  cacheSet: async (k: string, v: unknown) => void cache.set(k, v),
}));

import { getSessionLog, getWeeklySummary } from "./sessionHistory";

function failing(error: { message: string; code?: string }) {
  const b: Record<string, unknown> = {};
  for (const m of ["select", "eq", "limit"]) b[m] = () => b;
  b.then = (res: (v: unknown) => unknown) =>
    Promise.resolve({ data: null, error }).then(res);
  return b;
}

beforeEach(() => {
  live.value = true;
  cache.clear();
  report.mockClear();
});

describe("PLAN-10: getWeeklySummary", () => {
  it("reports a server error behind a warm cache and tags it stale", async () => {
    cache.set("weekSummary:2026-09-28", { week_start: "2026-09-28" });
    from.mockReturnValue(failing({ message: "column gone", code: "42703" }));
    const r = await getWeeklySummary("2026-09-28");
    expect(r.fromCache).toBe(true);
    expect(r.stale).toBe("error");
    expect(report).toHaveBeenCalled();
  });

  it("an unreachable server is offline, and is not reported", async () => {
    cache.set("weekSummary:2026-09-28", { week_start: "2026-09-28" });
    from.mockReturnValue(failing({ message: "Failed to fetch", code: "" }));
    const r = await getWeeklySummary("2026-09-28");
    expect(r.stale).toBe("offline");
    expect(report).not.toHaveBeenCalled();
  });

  it("rethrows when there is no cache either", async () => {
    from.mockReturnValue(failing({ message: "down", code: "" }));
    await expect(getWeeklySummary("2026-09-28")).rejects.toThrow();
  });
});

describe("REVIEW-1: History reads carry the CORE-2 guard", () => {
  it("REVIEW-1: an empty answer without a live session serves the cache and does not overwrite it", async () => {
    const cached = { week_start: "2026-09-28" };
    cache.set("weekSummary:2026-09-28", cached);
    live.value = false;
    const b: Record<string, unknown> = {};
    for (const m of ["select", "eq", "limit", "maybeSingle"]) b[m] = () => b;
    b.then = (res: (v: unknown) => unknown) =>
      Promise.resolve({ data: null, error: null }).then(res);
    from.mockReturnValue(b);
    const r = await getWeeklySummary("2026-09-28");
    expect(r.fromCache).toBe(true);
    expect(r.stale).toBe("offline");
    expect(cache.get("weekSummary:2026-09-28")).toBe(cached);
  });
});

describe("session log paging and counts", () => {
  it("pages past queued discards and uses aggregate counts instead of a capped set scan", async () => {
    const ranges: Array<[number, number]> = [];
    const fromCalls: string[] = [];
    const sessions = Array.from({ length: 200 }, (_, i) => ({
      id: `s${String(i).padStart(3, "0")}`,
      started_at: new Date(Date.UTC(2026, 9, 4, 0, 0, -i)).toISOString(),
      ended_at: new Date(Date.UTC(2026, 9, 4, 1, 0, -i)).toISOString(),
      discarded_at: null,
      session_rpe: null,
      planned_workout_id: null,
    }));
    from.mockImplementation((table: string) => {
      fromCalls.push(table);
      const b: Record<string, any> = { table };
      for (const m of ["select", "eq", "is", "not", "order", "in", "limit"]) b[m] = () => b;
      b.range = (from: number, to: number) => { ranges.push([from, to]); b.from = from; b.to = to; return b; };
      b.then = (res: (v: unknown) => unknown) => {
        const data = table === "sessions"
          ? sessions.slice(b.from, b.to + 1)
          : table === "v_session_set_counts"
            ? [{ session_id: "s095", total_sets: "2500" }]
            : [];
        return Promise.resolve({ data, error: null }).then(res);
      };
      return b;
    });
    const pending = new Set(sessions.slice(0, 95).map((s) => s.id));
    const result = await getSessionLog(pending);
    expect(ranges).toEqual([[0, 99], [100, 199]]);
    expect(result.data).toHaveLength(20);
    expect(result.data[0]?.id).toBe("s095");
    expect(result.data[0]?.setCount).toBe(2500);
    expect(result.complete).toBe(true);
    expect(fromCalls).toContain("v_session_set_counts");
    expect(fromCalls).not.toContain("v_live_sets");
  });

  it("does not call a zero count authoritative if identity disappears during the aggregate query", async () => {
    const calls: string[] = [];
    from.mockImplementation((table: string) => {
      calls.push(table);
      const b: Record<string, any> = { table };
      for (const m of ["select", "eq", "is", "not", "order", "in", "limit", "range"]) b[m] = () => b;
      b.then = (res: (v: unknown) => unknown) => {
        if (table === "sessions") {
          return Promise.resolve({ data: [{ id: "s1", started_at: "2026-10-01T10:00:00Z", ended_at: "2026-10-01T11:00:00Z", discarded_at: null, session_rpe: null, planned_workout_id: null }], error: null }).then(res);
        }
        live.value = false;
        return Promise.resolve({ data: [], error: null }).then(res);
      };
      return b;
    });
    await expect(getSessionLog()).rejects.toThrow();
    expect(calls).toContain("v_session_set_counts");
  });

  it("marks a capped cached window incomplete after a queued discard reduces its visible rows", async () => {
    const rows = Array.from({ length: 20 }, (_, i) => ({
      id: `cached-${i}`,
      started_at: new Date(Date.UTC(2026, 9, 4, 0, 0, -i)).toISOString(),
      ended_at: new Date(Date.UTC(2026, 9, 4, 1, 0, -i)).toISOString(),
      session_rpe: null,
      label: null,
      setCount: 3,
    }));
    cache.set("sessionLog", { rows, exhausted: false });
    from.mockReturnValue(failing({ message: "Failed to fetch", code: "" }));

    const result = await getSessionLog(new Set(["cached-0"]));

    expect(result.data).toHaveLength(19);
    expect(result.complete).toBe(false);
  });
});
