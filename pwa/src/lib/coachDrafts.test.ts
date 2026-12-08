import { describe, it, expect, vi, beforeEach } from "vitest";

// One recording chain per query: every builder call is logged and returns the
// chain; awaiting it resolves with the next queued result for that table.
const { chain, log, results } = vi.hoisted(() => {
  const log: unknown[][] = [];
  const results: Record<string, { data: unknown; error: unknown }[]> = {};
  let table = "";
  const chain: Record<string, unknown> = {};
  for (const m of ["select", "eq", "is", "in", "order", "update", "not", "range"]) {
    chain[m] = (...args: unknown[]) => {
      log.push([m, ...args]);
      return chain;
    };
  }
  chain.from = (t: string) => {
    table = t;
    log.push(["from", t]);
    return chain;
  };
  chain.then = (resolve: (r: unknown) => unknown) =>
    Promise.resolve(
      results[table]?.shift() ?? { data: [], error: null },
    ).then(resolve);
  return { chain, log, results };
});
vi.mock("./supabase", () => ({ supabase: chain }));
// format.ts pulls in the app's auth boot; only the clock is needed here.
vi.mock("./format", () => ({ todayLocalIso: () => "2026-12-07" }));
vi.mock("./data", () => ({
  throwIf: (e: { message: string } | null) => {
    if (e) throw new Error(e.message);
  },
}));

import {
  confirmCoachDraft,
  DraftNotAsReviewed,
  draftRevision,
  discardCoachDraft,
  findOverlaps,
  getCoachDrafts,
  jaccard,
  parseGuardrailReview,
  SIMILARITY_THRESHOLD,
  type DraftDay,
} from "./coachDrafts";

const day = (
  id: string,
  date: string | null,
  ids: string[],
  label: string | null = null,
): DraftDay => ({
  id,
  day_index: 1,
  label,
  scheduled_date: date,
  exercise_count: ids.length,
  rows: ids.map((x, i) => `r${i}:${x}`),
  exercises: ids.map((x) => ({ exercise_id: x, name: x.toUpperCase() })),
});

beforeEach(() => {
  log.length = 0;
  for (const k of Object.keys(results)) delete results[k];
});

describe("confirm and discard", () => {
  // What the card showed: one day, on the 9th, with a two-row ramp.
  const dayRow = { id: "w1", scheduled_date: "2026-12-09", label: "Lower" };
  const rxRows = [
    { id: "r1", planned_workout_id: "w1", exercise_id: "sq", exercise_name: "Squat", position: 1 },
    { id: "r2", planned_workout_id: "w1", exercise_id: "sq", exercise_name: "Squat", position: 2 },
  ];
  const reviewed = draftRevision([{ ...dayRow, rows: ["r1:sq", "r2:sq"] }], null);
  const asReviewed = () => {
    results.v_plan_workouts = [{ data: [dayRow], error: null }];
    results.v_resolved_prescriptions = [{ data: rxRows, error: null }];
  };
  /** The confirm re-reads the program's guardrail review, then updates. */
  const programReads = (review: unknown, updated: unknown[]) => {
    results.programs = [
      { data: [{ guardrail_review: review }], error: null },
      { data: updated, error: null },
    ];
  };
  const refusedWithoutWrite = async () => {
    const err = await confirmCoachDraft("p1", reviewed).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(DraftNotAsReviewed);
    expect(String(err)).toMatch(/changed this draft/);
    expect(log.some((l) => l[0] === "update")).toBe(false);
  };

  it("confirms only a live, still-unconfirmed draft by setting confirmed_at", async () => {
    asReviewed();
    programReads(null, [{ id: "p1" }]);
    await confirmCoachDraft("p1", reviewed);
    expect(log[0]).toEqual(["from", "v_plan_workouts"]);
    expect(log).toContainEqual(["from", "programs"]);
    const update = log.find((l) => l[0] === "update")!;
    expect(Object.keys(update[1] as object)).toEqual(["confirmed_at"]);
    expect(log).toContainEqual(["eq", "id", "p1"]);
    expect(log).toContainEqual(["is", "confirmed_at", null]);
    expect(log).toContainEqual(["is", "discarded_at", null]);
  });

  it("discards with discarded_at (soft delete), never a delete", async () => {
    results.programs = [{ data: [{ id: "p1" }], error: null }];
    await discardCoachDraft("p1");
    const update = log.find((l) => l[0] === "update")!;
    expect(Object.keys(update[1] as object)).toEqual(["discarded_at"]);
    expect(log.some((l) => l[0] === "delete")).toBe(false);
    expect(log).toContainEqual(["is", "confirmed_at", null]);
  });

  it("says so when the draft was already decided rather than claiming success", async () => {
    asReviewed();
    // Gone or not ours: the review read finds no row, the update changes none.
    results.programs = [
      { data: [], error: null },
      { data: [], error: null },
    ];
    const err = await confirmCoachDraft("gone", reviewed).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(DraftNotAsReviewed);
    expect(String(err)).toMatch(/no longer waiting/);
  });

  describe("the guardrail review is part of what was reviewed (ST-184)", () => {
    const claim = {
      authored_by: "human_coach",
      warnings: [{ rule: "concurrent.race_week", reason: "Race in 3 days.", scheduled_date: "2026-12-09", downgraded_from: "block" }],
    };
    const days = [{ ...dayRow, rows: ["r1:sq", "r2:sq"] }];

    it("a different review, rows untouched, is a different revision", () => {
      expect(draftRevision(days, parseGuardrailReview(claim))).not.toBe(draftRevision(days, null));
      expect(draftRevision(days, parseGuardrailReview({ ...claim, authored_by: "claude" })))
        .not.toBe(draftRevision(days, parseGuardrailReview(claim)));
      expect(draftRevision(days, parseGuardrailReview({ ...claim, warnings: [] })))
        .not.toBe(draftRevision(days, parseGuardrailReview(claim)));
      // Same content in another key order is the same revision.
      expect(draftRevision(days, parseGuardrailReview({ warnings: claim.warnings, authored_by: "human_coach" })))
        .toBe(draftRevision(days, parseGuardrailReview(claim)));
    });

    it("confirms when the stored review is the one the lifter saw", async () => {
      asReviewed();
      programReads(claim, [{ id: "p1" }]);
      await confirmCoachDraft("p1", draftRevision(days, parseGuardrailReview(claim)));
      expect(log).toContainEqual(["select", "guardrail_review"]);
      expect(log.some((l) => l[0] === "update")).toBe(true);
    });

    it("refuses a review rewritten since the card loaded, without writing", async () => {
      asReviewed();
      // The card showed Claude's own program with no warning; the coach has
      // since re-labelled it as a human coach's, with a warning.
      programReads(claim, [{ id: "p1" }]);
      await refusedWithoutWrite();
    });
  });

  it("refuses a day appended after the lifter looked", async () => {
    results.v_plan_workouts = [
      { data: [dayRow, { id: "w9", scheduled_date: null, label: null }], error: null },
    ];
    results.v_resolved_prescriptions = [{ data: rxRows, error: null }];
    await refusedWithoutWrite();
  });

  it("refuses a day moved to another date (no rows touched)", async () => {
    results.v_plan_workouts = [{ data: [{ ...dayRow, scheduled_date: "2026-12-10" }], error: null }];
    results.v_resolved_prescriptions = [{ data: rxRows, error: null }];
    await refusedWithoutWrite();
  });

  it("refuses a day replaced wholesale with the same count and exercises", async () => {
    // update_planned_workout deletes and re-inserts: new row ids, same shape.
    results.v_plan_workouts = [{ data: [dayRow], error: null }];
    results.v_resolved_prescriptions = [
      { data: rxRows.map((r) => ({ ...r, id: `${r.id}-new` })), error: null },
    ];
    await refusedWithoutWrite();
  });

  it("refuses a row whose exercise was swapped in place", async () => {
    results.v_plan_workouts = [{ data: [dayRow], error: null }];
    results.v_resolved_prescriptions = [
      { data: [rxRows[0], { ...rxRows[1], exercise_id: "fs" }], error: null },
    ];
    await refusedWithoutWrite();
  });

  it("surfaces an RLS refusal", async () => {
    results.programs = [{ data: null, error: { message: "denied", code: "42501" } }];
    await expect(discardCoachDraft("p1")).rejects.toThrow("denied");
  });
});

describe("findOverlaps", () => {
  const today = "2026-12-07";
  const live = (d: DraftDay) => ({ ...d, program_name: "Block A" });

  it("matches the MCP find_similar_days threshold", () => {
    expect(SIMILARITY_THRESHOLD).toBe(0.6);
    expect(jaccard([], [])).toBe(0);
    expect(jaccard(["a", "b", "c"], ["a", "b", "d"])).toBeCloseTo(0.5);
  });

  it("flags a draft day on a date a confirmed day already has", () => {
    const o = findOverlaps(
      [day("d1", "2026-12-09", ["squat"])],
      [live(day("l1", "2026-12-09", ["bench"], "Push"))],
      today,
    );
    expect(o).toEqual([
      expect.objectContaining({ reason: "same_date", program_name: "Block A", day_label: "Push" }),
    ]);
  });

  it("flags a similar upcoming day on another date", () => {
    const o = findOverlaps(
      [day("d1", "2026-12-10", ["a", "b", "c", "d"])],
      [live(day("l1", "2026-12-08", ["a", "b", "c"]))],
      today,
    );
    expect(o.map((x) => x.reason)).toEqual(["similar_day"]);
  });

  it("does not treat a similar PAST day as a double-up", () => {
    const o = findOverlaps(
      [day("d1", "2026-12-10", ["a", "b", "c"])],
      [live(day("l1", "2026-11-01", ["a", "b", "c"]))],
      today,
    );
    expect(o).toEqual([]);
  });

  it("ignores empty draft days and dissimilar days", () => {
    const o = findOverlaps(
      [day("d1", null, []), day("d2", "2026-12-11", ["a", "b"])],
      [live(day("l1", null, ["x", "y"]))],
      today,
    );
    expect(o).toEqual([]);
  });
});

describe("getCoachDrafts", () => {
  it("returns nothing and reads nothing more when no draft exists", async () => {
    results.programs = [
      { data: [{ id: "c1", name: "Block A", created_at: "x", confirmed_at: "y" }], error: null },
    ];
    expect(await getCoachDrafts("u1")).toEqual([]);
    expect(log.filter((l) => l[0] === "from")).toEqual([["from", "programs"]]);
    expect(log).toContainEqual(["eq", "user_id", "u1"]);
    expect(log).toContainEqual(["is", "discarded_at", null]);
  });

  it("lists the draft's days and exercises and flags a same-name, same-date confirmed plan", async () => {
    const today = "2026-12-07";
    results.programs = [
      {
        data: [
          { id: "d1", name: "Block B", created_at: "2", confirmed_at: null },
          { id: "c1", name: "block b ", created_at: "1", confirmed_at: "t" },
        ],
        error: null,
      },
    ];
    results.v_plan_workouts = [
      {
        data: [
          { id: "w1", program_id: "d1", day_index: 1, label: "Lower", scheduled_date: today, exercise_count: 3 },
          { id: "w2", program_id: "d1", day_index: 2, label: null, scheduled_date: null, exercise_count: 0 },
          { id: "w3", program_id: "c1", day_index: 1, label: "Push", scheduled_date: today, exercise_count: 1 },
        ],
        error: null,
      },
    ];
    results.v_resolved_prescriptions = [
      {
        data: [
          { planned_workout_id: "w1", exercise_id: "sq", exercise_name: "Squat", position: 1 },
          { planned_workout_id: "w1", exercise_id: "sq", exercise_name: "Squat", position: 2 },
          { planned_workout_id: "w1", exercise_id: "rdl", exercise_name: "RDL", position: 3 },
          { planned_workout_id: "w3", exercise_id: "bp", exercise_name: "Bench", position: 1 },
        ],
        error: null,
      },
    ];
    const [draft, ...rest] = await getCoachDrafts("u1");
    expect(rest).toEqual([]);
    expect(draft.name).toBe("Block B");
    expect(draft.same_name_as).toBe("block b ");
    expect(draft.days.map((d) => d.id)).toEqual(["w1", "w2"]);
    // A ramp (two Squat rows) is one exercise.
    expect(draft.days[0].exercises.map((e) => e.name)).toEqual(["Squat", "RDL"]);
    expect(draft.days[1].exercises).toEqual([]);
    expect(draft.days[0].exercise_count).toBe(3);
    // Paged reads, each with a unique order so pages cannot overlap or skip.
    expect(log).toContainEqual(["range", 0, 499]);
    expect(log).toContainEqual(["order", "id"]);
    expect(draft.overlaps).toEqual([
      expect.objectContaining({ draft_day_id: "w1", reason: "same_date", day_label: "Push" }),
    ]);
  });
});

describe("getCoachDrafts paging", () => {
  it("reads past the row cap instead of cutting a long draft short", async () => {
    results.programs = [
      { data: [{ id: "d1", name: "Long", created_at: "1", confirmed_at: null }], error: null },
    ];
    results.v_plan_workouts = [
      { data: [{ id: "w1", program_id: "d1", day_index: 0, label: null, scheduled_date: null, exercise_count: 501 }], error: null },
    ];
    const page = (from: number, n: number) =>
      Array.from({ length: n }, (_, i) => ({
        id: `r${from + i}`,
        planned_workout_id: "w1",
        exercise_id: `e${from + i}`,
        exercise_name: `E${from + i}`,
        position: from + i,
      }));
    results.v_resolved_prescriptions = [
      { data: page(0, 500), error: null },
      { data: page(500, 1), error: null },
    ];
    const [draft] = await getCoachDrafts("u1");
    expect(draft.days[0].exercises).toHaveLength(501);
    expect(log).toContainEqual(["range", 500, 999]);
  });

  it("shows nothing partial when a later page fails", async () => {
    results.programs = [
      { data: [{ id: "d1", name: "Long", created_at: "1", confirmed_at: null }], error: null },
    ];
    results.v_plan_workouts = [
      { data: [{ id: "w1", program_id: "d1", day_index: 0, label: null, scheduled_date: null, exercise_count: 501 }], error: null },
    ];
    results.v_resolved_prescriptions = [
      { data: Array.from({ length: 500 }, (_, i) => ({ id: `r${i}`, planned_workout_id: "w1", exercise_id: `e${i}`, exercise_name: "x", position: i })), error: null },
      { data: null, error: { message: "timeout" } },
    ];
    await expect(getCoachDrafts("u1")).rejects.toThrow("timeout");
  });
});

describe("parseGuardrailReview", () => {
  it("reads a stored review, keeps a coach claim even with no warning, and drops malformed warnings", async () => {
    const { parseGuardrailReview } = await import("./coachDrafts");
    expect(parseGuardrailReview(null)).toBeNull();
    expect(parseGuardrailReview({ authored_by: "claude", warnings: [] })).toBeNull();
    expect(parseGuardrailReview({ authored_by: "human_coach", warnings: [] })).toEqual({
      authored_by: "human_coach",
      warnings: [],
    });
    expect(
      parseGuardrailReview({
        authored_by: "claude",
        warnings: [{ rule: "r", reason: "why", scheduled_date: "2026-12-09" }, 7, { rule: "x" }],
      }),
    ).toEqual({
      authored_by: "claude",
      warnings: [{ rule: "r", reason: "why", scheduled_date: "2026-12-09", downgraded_from: null }],
    });
  });
});
