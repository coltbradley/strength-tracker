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
// "direct" is the server without the mutation: every test above the ST-151
// ones below reads the fallback UPDATE.
const send = vi.hoisted(() => vi.fn());
vi.mock("./onlineMutation", () => ({ sendMutation: send }));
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
  discardCoachDraft,
  findOverlaps,
  getCoachDrafts,
  jaccard,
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
  exercises: ids.map((x) => ({ exercise_id: x, name: x.toUpperCase() })),
});

beforeEach(() => {
  send.mockReset().mockResolvedValue({ status: "direct" });
  log.length = 0;
  for (const k of Object.keys(results)) delete results[k];
});

describe("confirm and discard", () => {
  // #111: the card loaded revision 7 with what it showed. Which edits bump
  // it (day appended, moved, replaced; review rewritten) is the database's
  // job, proved in validate-db and scripts/plan-confirm-race.test.mjs.
  const reviewed = 7;
  /** The UPDATE answers `updated`; a refusal then reads the row back
   *  (`after`) only to choose its words. */
  const programs = (updated: unknown[], after?: unknown[]) => {
    results.programs = [
      { data: updated, error: null },
      ...(after === undefined ? [] : [{ data: after, error: null }]),
    ];
  };
  const updates = () => log.filter((l) => l[0] === "update");

  it("confirms a live, still-unconfirmed draft at the reviewed revision, in ONE statement", async () => {
    programs([{ id: "p1" }]);
    await confirmCoachDraft("p1", reviewed);
    // No read before the write: the comparison is the UPDATE's own.
    expect(log[0]).toEqual(["from", "programs"]);
    expect(log[1]![0]).toBe("update");
    expect(Object.keys(log[1]![1] as object)).toEqual(["confirmed_at"]);
    // Every filter belongs to that one statement, which ends in its select.
    expect(log.slice(2)).toEqual([
      ["eq", "id", "p1"],
      ["is", "confirmed_at", null],
      ["is", "discarded_at", null],
      ["eq", "revision", 7],
      ["select", "id"],
    ]);
  });

  it("refuses, writing nothing more, when the coach changed the draft since it was reviewed", async () => {
    // The UPDATE matched nothing and the row is still a pending draft: its
    // revision moved on.
    programs([], [{ confirmed_at: null, discarded_at: null }]);
    const err = await confirmCoachDraft("p1", reviewed).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(DraftNotAsReviewed);
    expect(String(err)).toMatch(/The coach changed this draft since you opened it/);
    expect(updates()).toHaveLength(1);
  });

  it("says so when the draft was already decided rather than claiming success", async () => {
    programs([], [{ confirmed_at: "2026-12-08T10:00:00Z", discarded_at: null }]);
    const decided = await confirmCoachDraft("p1", reviewed).catch((e: unknown) => e);
    expect(decided).toBeInstanceOf(DraftNotAsReviewed);
    expect(String(decided)).toMatch(/no longer waiting/);
    // Gone or not ours: the read-back finds no row either.
    programs([], []);
    const gone = await confirmCoachDraft("gone", reviewed).catch((e: unknown) => e);
    expect(gone).toBeInstanceOf(DraftNotAsReviewed);
    expect(String(gone)).toMatch(/no longer waiting/);
  });

  it("a read-back that fails is an error, never a success", async () => {
    results.programs = [
      { data: [], error: null },
      { data: null, error: { message: "offline" } },
    ];
    const err = await confirmCoachDraft("p1", reviewed).catch((e: unknown) => e);
    expect(err).not.toBeInstanceOf(DraftNotAsReviewed);
    expect(String(err)).toMatch(/offline/);
  });

  it("discards with discarded_at (soft delete), never a delete, whatever the revision", async () => {
    programs([{ id: "p1" }]);
    await discardCoachDraft("p1");
    const update = updates()[0]!;
    expect(Object.keys(update[1] as object)).toEqual(["discarded_at"]);
    expect(log.some((l) => l[0] === "delete")).toBe(false);
    expect(log).toContainEqual(["is", "confirmed_at", null]);
    expect(log.some((l) => l[0] === "eq" && l[1] === "revision")).toBe(false);
    programs([]);
    await expect(discardCoachDraft("p1")).rejects.toThrow(/no longer waiting/);
  });

  it("surfaces an RLS refusal", async () => {
    results.programs = [{ data: null, error: { message: "denied", code: "42501" } }];
    await expect(discardCoachDraft("p1")).rejects.toThrow("denied");
    results.programs = [{ data: null, error: { message: "denied", code: "42501" } }];
    await expect(confirmCoachDraft("p1", reviewed)).rejects.toThrow("denied");
  });
});

describe("confirm and discard through the mutation (ST-151)", () => {
  const refused = (code: string | null) =>
    send.mockResolvedValue({ status: "refused", error: { code, message: `refused ${code}` } });

  it("an accepted answer writes nothing directly", async () => {
    send.mockResolvedValue({ status: "accepted", data: {} });
    await confirmCoachDraft("p1", 7);
    await discardCoachDraft("p2");
    expect(send.mock.calls).toEqual([
      ["confirm_program_draft", { program_id: "p1", revision: 7 }],
      ["discard_program_draft", { program_id: "p2" }],
    ]);
    expect(log).toEqual([]);
  });

  it("a refusal says which it was, and is never retried as a direct write", async () => {
    refused("draft_changed");
    await expect(confirmCoachDraft("p1", 7)).rejects.toThrow(/The coach changed this draft/);
    refused("draft_not_pending");
    await expect(confirmCoachDraft("p1", 7)).rejects.toBeInstanceOf(DraftNotAsReviewed);
    await expect(discardCoachDraft("p1")).rejects.toThrow(/no longer waiting/);
    refused(null);
    const lost = await confirmCoachDraft("p1", 7).catch((e: unknown) => e);
    expect(lost).not.toBeInstanceOf(DraftNotAsReviewed);
    expect(String(lost)).toMatch(/refused null/);
    expect(log).toEqual([]);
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
          { id: "d1", name: "Block B", created_at: "2", confirmed_at: null, revision: 3 },
          { id: "c1", name: "block b ", created_at: "1", confirmed_at: "t", revision: 0 },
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
    // #111: the revision a confirm sends, read with the program and BEFORE
    // any day or row, so an edit landing mid-load can only make it stale.
    expect(draft.revision).toBe(3);
    expect(log[0]).toEqual(["from", "programs"]);
    expect(log[1]).toEqual(["select", "id,name,created_at,confirmed_at,guardrail_review,revision"]);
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
