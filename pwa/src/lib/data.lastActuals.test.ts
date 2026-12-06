import { beforeEach, describe, expect, it, vi } from "vitest";

const harness = vi.hoisted(() => ({
  rows: [] as Record<string, unknown>[],
  orders: [] as Array<{ column: string; ascending: boolean }>,
  filters: [] as string[],
  selected: "",
  cacheWrites: [] as Array<{ key: string; value: unknown }>,
}));

vi.mock("./supabase", () => ({
  supabase: {
    auth: {
      getSession: vi.fn(async () => ({ data: { session: null }, error: null })),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
    },
    from: vi.fn(() => {
      const query: Record<string, any> = {};
      let limit = 0;
      let cursor: { performed_at: string; id: string } | null = null;
      query.select = vi.fn((columns: string) => {
        harness.selected = columns;
        return query;
      });
      query.order = vi.fn((column: string, options: { ascending: boolean }) => {
        harness.orders.push({ column, ascending: options.ascending });
        return query;
      });
      query.limit = vi.fn((count: number) => {
        limit = count;
        return query;
      });
      query.or = vi.fn((expression: string) => {
        harness.filters.push(expression);
        const match = expression.match(
          /^performed_at\.lt\.(.+),and\(performed_at\.eq\.(.+),id\.lt\.([0-9a-f-]+)\)$/,
        );
        if (match) cursor = { performed_at: match[2]!, id: match[3]! };
        return query;
      });
      query.then = (resolve: (value: unknown) => unknown, reject: (reason: unknown) => unknown) => {
        const filtered = harness.rows.filter((raw) => {
          if (!cursor) return true;
          const row = raw as { performed_at: string; id: string };
          return row.performed_at < cursor!.performed_at ||
            (row.performed_at === cursor!.performed_at && row.id < cursor!.id);
        });
        filtered.sort((a, b) => {
          const left = a as { performed_at: string; id: string };
          const right = b as { performed_at: string; id: string };
          return right.performed_at.localeCompare(left.performed_at) || right.id.localeCompare(left.id);
        });
        return Promise.resolve({ data: filtered.slice(0, limit), error: null }).then(resolve, reject);
      };
      return query;
    }),
  },
}));

vi.mock("./db", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./db")>();
  return {
    ...actual,
    cacheGet: vi.fn(async () => undefined),
    cacheSet: vi.fn(async (key: string, value: unknown) => {
      harness.cacheWrites.push({ key, value });
    }),
    cacheEpochFor: vi.fn(() => 1),
  };
});
import { getLastActuals } from "./data";

function row(idNumber: number, exerciseId: string) {
  return {
    id: `00000000-0000-4000-8000-${idNumber.toString().padStart(12, "0")}`,
    exercise_id: exerciseId,
    load_kg: 100,
    reps: 5,
    set_type: "working",
    performed_at: "2026-08-24T10:00:00.000Z",
    session_id: `session-${exerciseId}`,
    load_entry: null,
    entered_load: null,
    entered_unit: null,
  };
}

describe("getLastActuals keyset query", () => {
  beforeEach(() => {
    harness.rows = Array.from({ length: 1001 }, (_, i) => row(1001 - i, i === 1000 ? "old-tied-lift" : `lift-${i}`));
    harness.orders = [];
    harness.filters = [];
    harness.selected = "";
    harness.cacheWrites = [];
  });

  it("reads all same-timestamp rows with stable id ordering and a strict composite cursor", async () => {
    const result = await getLastActuals();
    expect(result.data["old-tied-lift"]).toMatchObject({ load_kg: 100, reps: 5 });
    expect(harness.selected).toContain("id,");
    expect(harness.orders).toEqual([
      { column: "performed_at", ascending: false },
      { column: "id", ascending: false },
      { column: "performed_at", ascending: false },
      { column: "id", ascending: false },
    ]);
    expect(harness.filters).toEqual([
      "performed_at.lt.2026-08-24T10:00:00.000Z,and(performed_at.eq.2026-08-24T10:00:00.000Z,id.lt.00000000-0000-4000-8000-000000000002)",
    ]);
    expect(harness.cacheWrites).toHaveLength(1);
    expect(harness.cacheWrites[0]?.key).toBe("lastActuals:v2:all");
  });
});
