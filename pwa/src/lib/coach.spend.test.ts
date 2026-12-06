import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const f = vi.hoisted(() => ({ owner: "A", nextOwner: null as string | null, day: "2026-10-03", clockError: null as unknown, calls: [] as string[] }));
vi.mock("./supabase", () => ({ supabase: {
  auth: { getSession: async () => ({ data: { session: { user: { id: f.owner } } }, error: null }) },
  from: (table: string) => {
    f.calls.push(table);
    const query = {
      select: () => query,
      eq: () => query,
      maybeSingle: async () => ({ data: { user_id: "A", day: f.day }, error: f.clockError }),
      gte: async () => {
        if (f.nextOwner) f.owner = f.nextOwner;
        return { data: [
        { day: "2026-10-03", turns: 3, cost_usd: 0.3 },
        { day: "2026-10-04", turns: 7, cost_usd: 0.7 },
      ], error: null };
      },
    };
    return query;
  },
} }));
vi.mock("./settings", () => ({ getUnit: () => "kg" }));
vi.mock("./coachContext", () => ({ buildCoachContext: vi.fn() }));
vi.mock("./errors", () => ({ reportError: vi.fn() }));
import { getCoachSpend } from "./coach";

beforeEach(() => {
  f.owner = "A"; f.nextOwner = null; f.day = "2026-10-03"; f.clockError = null; f.calls = [];
  vi.useFakeTimers(); vi.setSystemTime(new Date("2026-10-04T00:30:00Z"));
});
afterEach(() => vi.useRealTimers());

describe("PL-COACH-SPEND-DAY", () => {
  it("uses the server's account-local day during Pacific evening across UTC midnight", async () => {
    expect(await getCoachSpend()).toEqual({ turnsToday: 3, costToday: 0.3, costMonth: 1 });
    expect(f.calls).toContain("v_coach_spend_clock");
  });
  it("uses the account day even when it differs from the device calendar", async () => {
    vi.setSystemTime(new Date("2026-10-03T23:30:00Z"));
    f.day = "2026-10-04";
    expect((await getCoachSpend())?.turnsToday).toBe(7);
  });
  it("reports unknown spend when the authoritative account clock is unavailable", async () => {
    f.clockError = new Error("offline");
    expect(await getCoachSpend()).toBeNull();
  });
  it("rejects a clock row that belongs to a different account", async () => {
    f.owner = "B";
    expect(await getCoachSpend()).toBeNull();
  });
  it("doesn't publish spend after the account changes during the read", async () => {
    f.nextOwner = "B";
    expect(await getCoachSpend()).toBeNull();
  });
});
