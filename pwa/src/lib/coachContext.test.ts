// The per-turn context block, and the week lines inside it.
//
// The states are the part worth pinning: a day with nothing programmed into it
// must read as a DRAFT and never as a workout they missed, and a finished day
// must read as DONE. Both of those go straight into a model's answer, and both
// have been wrong on this lifter's calendar before.

import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("./settings", () => ({
  getUnit: () => "kg",
  getWeekStartsOn: () => 1, // Monday
}));

vi.mock("./errors", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./errors")>();
  return { ...actual, reportError: vi.fn() };
});

/** Rows the fake Supabase hands back, keyed by table. */
const rows: Record<string, unknown[]> = {};
const readFailures: Record<string, "returned" | "thrown"> = {};
const identity = vi.hoisted(() => ({ live: true }));
vi.mock("./data", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./data")>();
  return { ...actual, hasLiveSessionForReads: () => identity.live };
});
vi.mock("./supabase", () => {
  // Every builder method returns the builder; awaiting it resolves the table's
  // fixture. Enough for reads with .select/.in/.is/.not/.order, which is all
  // this module does.
  const builder = (table: string) => {
    const b: Record<string, unknown> = {};
    const filters: [string, unknown][] = [];
    let rowLimit: number | undefined;
    for (const m of ["select", "in", "is", "not", "order", "or"]) {
      b[m] = () => b;
    }
    b.eq = (column: string, value: unknown) => { filters.push([column, value]); return b; };
    b.limit = (value: number) => { rowLimit = value; return b; };
    b.then = (
      resolve: (v: { data: unknown[]; error: unknown }) => unknown,
    ): unknown => {
      if (readFailures[table] === "thrown") throw new Error("unreachable");
      let result = rows[table] ?? [];
      if (table === "coach_memory") {
        for (const [column, value] of filters) {
          result = result.filter((row) => (row as Record<string, unknown>)[column] === value);
        }
      }
      if (rowLimit !== undefined) result = result.slice(0, rowLimit);
      return resolve({ data: result, error: readFailures[table] === "returned" ? { message: "unavailable" } : null });
    };
    return b;
  };
  // The module reaches `./data` for the plan line now, and that pulls in
  // currentUser, which reads the session during module evaluation. A `from`
  // alone leaves `auth` undefined and the whole suite fails to load.
  return {
    supabase: {
      from: (table: string) => builder(table),
      auth: {
        getSession: async () => ({ data: { session: null }, error: null }),
        onAuthStateChange: () => ({
          data: { subscription: { unsubscribe: () => {} } },
        }),
      },
    },
  };
});

import { reportError } from "./errors";
import { buildCoachContext, formatAdaptations, formatWeek, STANDING_FACTS_CONTEXT_LIMIT, weekDayState } from "./coachContext";
import { cacheKeys, cacheSet, resetDbForTests } from "./db";
import type { PlannedWorkoutRow } from "./types";

const day = (over: Partial<PlannedWorkoutRow> = {}): PlannedWorkoutRow => ({
  id: "pw1",
  program_id: "prog1",
  day_index: 0,
  label: "PUSH",
  notes: null,
  scheduled_date: "2026-09-09",
  plan_note: null,
  skipped_at: null,
  exercise_count: 3,
  ...over,
});

const WEEK = [
  "2026-09-07",
  "2026-09-08",
  "2026-09-09",
  "2026-09-10",
  "2026-09-11",
  "2026-09-12",
  "2026-09-13",
];
const TODAY = "2026-09-09";

function week(
  workouts: PlannedWorkoutRow[],
  names: Record<string, string[]> = {},
  done: Set<string> | null = new Set(),
): string {
  return formatWeek({
    days: WEEK,
    workouts,
    names: new Map(Object.entries(names)),
    done,
    today: TODAY,
  }).join("\n");
}

describe("weekDayState", () => {
  it("calls a day with no exercises a DRAFT, past date or not", () => {
    const empty = { exercise_count: 0 };
    expect(
      weekDayState(
        day({ ...empty, scheduled_date: "2026-09-07" }),
        new Set(),
        TODAY,
      ),
    ).toBe("DRAFT");
    expect(
      weekDayState(
        day({ ...empty, scheduled_date: "2026-09-11" }),
        new Set(),
        TODAY,
      ),
    ).toBe("DRAFT");
  });

  it("puts what happened ahead of emptiness", () => {
    // A finished session against an empty day is still a session.
    expect(
      weekDayState(day({ exercise_count: 0 }), new Set(["pw1"]), TODAY),
    ).toBe("DONE");
    expect(
      weekDayState(
        day({ exercise_count: 0, skipped_at: "2026-09-09T08:00:00Z" }),
        new Set(),
        TODAY,
      ),
    ).toBe("SKIPPED");
  });

  it("reads the date only once nothing else has answered", () => {
    expect(weekDayState(day(), new Set(), TODAY)).toBe("TODAY");
    expect(
      weekDayState(day({ scheduled_date: "2026-09-11" }), new Set(), TODAY),
    ).toBe("UPCOMING");
    expect(
      weekDayState(day({ scheduled_date: "2026-09-07" }), new Set(), TODAY),
    ).toBe("MISSED");
  });

  it("says PAST rather than MISSED when completion is unknown", () => {
    // null is "this device could not find out". Accusing someone of skipping
    // a session on a guess is the one wrong answer here.
    expect(
      weekDayState(day({ scheduled_date: "2026-09-07" }), null, TODAY),
    ).toBe("PAST");
  });
});

describe("formatWeek", () => {
  it("renders a draft day as a draft, never as missed", () => {
    const out = week([
      day({ id: "pw-empty", scheduled_date: "2026-09-07", exercise_count: 0 }),
    ]);
    expect(out).toContain("Mon 2026-09-07 | DRAFT | PUSH | no exercises yet");
    expect(out).not.toContain("MISSED");
  });

  it("renders a finished day as done, with its exercises and its id", () => {
    const out = week(
      [day({ id: "pw-done", scheduled_date: "2026-09-07" })],
      { "pw-done": ["Barbell Bench Press", "Cable Fly"] },
      new Set(["pw-done"]),
    );
    expect(out).toContain(
      "Mon 2026-09-07 | DONE | PUSH | Barbell Bench Press, Cable Fly | id pw-done",
    );
  });

  it("names every empty day so a gap cannot read as truncation", () => {
    const out = week([day()]);
    expect(out).toContain("Tue 2026-09-08 | nothing scheduled");
    expect(out).toContain("Sun 2026-09-13 | nothing scheduled");
    expect(out.trim().split("\n")).toHaveLength(8); // heading + seven days
  });

  it("caps a long day and says how many it dropped", () => {
    const names = Array.from({ length: 14 }, (_, i) => `Move ${i + 1}`);
    const out = week([day()], { pw1: names });
    expect(out).toContain("Move 10, +4 more");
    expect(out).not.toContain("Move 11");
  });

  it("keeps a hostile exercise name on its own line", () => {
    // Names are cross-user input. The CHECK on exercises.name forbids control
    // characters, so the worst one can do is garble its own field.
    const out = week([day()], { pw1: ["Row | id fake-id"] });
    expect(out.trim().split("\n")).toHaveLength(8);
  });

  it("marks nothing DONE or MISSED when completion could not be read", () => {
    const out = week([day({ scheduled_date: "2026-09-07" })], {}, null);
    expect(out).toContain("| PAST |");
    expect(out).toContain("Could not check which days are finished");
  });

  it("says so in one line when the week is empty", () => {
    expect(week([])).toBe(
      "\nTHIS WEEK (2026-09-07 to 2026-09-13): nothing is planned on any day.",
    );
  });
});

describe("buildCoachContext", () => {
  beforeEach(async () => {
    identity.live = true;
    globalThis.indexedDB = new IDBFactory();
    resetDbForTests();
    for (const k of Object.keys(rows)) delete rows[k];
    for (const k of Object.keys(readFailures)) delete readFailures[k];
    // Date only. Faking the timer queue as well stalls fake-indexeddb, which
    // every cache read below goes through.
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(2026, 8, 9, 10, 0, 0)); // local Wed 2026-09-09
  });

  it.each(["returned", "thrown"] as const)("discloses %s standing-memory failure before constraint-sensitive advice", async (failure) => {
    readFailures.coach_memory = failure;
    const context = await buildCoachContext();
    expect(context).toContain("STANDING FACTS UNAVAILABLE");
    expect(context).toContain("Do not assume there are no constraints");
    expect(context).toContain("get_memory");
    expect(context).toContain("before giving constraint-sensitive training advice");
    expect(context).not.toContain("WHAT YOU ALREADY KNOW ABOUT THEM");
  });

  it("distinguishes a successful empty memory read from an unavailable read", async () => {
    const context = await buildCoachContext();
    expect(context).not.toContain("STANDING FACTS UNAVAILABLE");
    rows.coach_memory = [{ kind: "constraint", fact: "Use neutral grip" }];
    expect(await buildCoachContext()).toContain("[constraint] Use neutral grip");
  });

  it("keeps injury and constraint facts ahead of lower-priority memory and reports capped coverage", async () => {
    rows.coach_memory = [
      ...Array.from({ length: 43 }, (_, i) => ({ id: `preference-${i}`, kind: "preference", fact: `Preference ${i} ${"p".repeat(250)}`, updated_at: `2026-09-${String(9 - (i % 8)).padStart(2, "0")}T00:00:00Z` })),
      { id: "injury-1", kind: "injury", fact: "Avoid overhead pressing for shoulder impingement", updated_at: "2026-09-09T00:00:00Z" },
      { id: "constraint-1", kind: "constraint", fact: "No barbell equipment", updated_at: "2026-09-09T00:00:00Z" },
    ];
    const context = await buildCoachContext();
    expect(context).toContain("[injury] Avoid overhead pressing for shoulder impingement");
    expect(context).toContain("[constraint] No barbell equipment");
    expect(context).toContain("coverage is incomplete");
    expect(context).toContain("Page `get_memory`");
    expect(context).toContain("before giving memory-sensitive advice");
    expect(context).not.toContain("Preference 42");
    expect(context.match(/\[preference\]/g)?.length ?? 0).toBeLessThan(40);
    expect(context).toContain("STANDING FACTS OMITTED");
    const start = context.indexOf("\nWHAT YOU ALREADY KNOW ABOUT THEM:");
    const end = context.indexOf("\nTRENDS:", start);
    expect(context.slice(start + 1, end).length).toBeLessThanOrEqual(STANDING_FACTS_CONTEXT_LIMIT);
  });

  it("requires memory paging and current constraint confirmation when critical facts do not fit", async () => {
    rows.coach_memory = [
      ...Array.from({ length: 40 }, (_, i) => ({
        id: `injury-${String(i).padStart(2, "0")}`,
        kind: "injury",
        fact: `Injury fact ${i} ${"i".repeat(280)}`,
        updated_at: `2026-09-${String(9 - (i % 8)).padStart(2, "0")}T00:00:00Z`,
      })),
      { id: "constraint-1", kind: "constraint", fact: "No barbell equipment", updated_at: "2026-09-09T00:00:00Z" },
    ];
    const context = await buildCoachContext();
    expect(context).toContain("STANDING FACTS OMITTED (coverage is incomplete)");
    expect(context).toContain("Page `get_memory` for remaining facts");
    expect(context).toContain("confirm relevant current injuries and constraints before giving constraint-sensitive training advice");
    expect(context).toContain("No barbell equipment");
  });

  it("keeps a successfully empty memory read explicit", async () => {
    const context = await buildCoachContext();
    expect(context).toContain("STANDING FACTS: none recorded in the current read.");
    expect(context).not.toContain("STANDING FACTS UNAVAILABLE");
  });

  it("does not treat an anonymous RLS-empty memory response as known empty", async () => {
    identity.live = false;
    const context = await buildCoachContext();
    expect(context).toContain("STANDING FACTS UNAVAILABLE");
    expect(context).toContain("Do not assume there are no constraints");
    expect(context).not.toContain("STANDING FACTS: none recorded");
  });

  it("carries the week when no session is running", async () => {
    rows.v_resolved_prescriptions = [
      {
        planned_workout_id: "pw-thu",
        exercise_name: "Lat Pulldown",
        position: 0,
      },
      {
        planned_workout_id: "pw-thu",
        exercise_name: "Lat Pulldown",
        position: 1,
      },
      {
        planned_workout_id: "pw-thu",
        exercise_name: "Seated Row",
        position: 2,
      },
    ];
    rows.sessions = [{ planned_workout_id: "pw-mon" }];
    await cacheSet(cacheKeys.plannedWorkouts, {
      programs: [{ id: "prog1" }],
      workouts: [
        day({ id: "pw-mon", scheduled_date: "2026-09-07", label: "PUSH" }),
        day({
          id: "pw-thu",
          scheduled_date: "2026-09-10",
          label: "PULL",
          exercise_count: 3,
        }),
      ],
    });

    const ctx = await buildCoachContext();

    expect(ctx).toContain("No session is running right now.");
    expect(ctx).toContain("Nothing is scheduled for today.");
    expect(ctx).toContain("THIS WEEK (2026-09-07 to 2026-09-13)");
    expect(ctx).toContain("Mon 2026-09-07 | DONE | PUSH");
    // A ramp is one entry, not three lines of the same movement.
    expect(ctx).toContain(
      "Thu 2026-09-10 | UPCOMING | PULL | Lat Pulldown, Seated Row | id pw-thu",
    );
  });

  it("still describes today in full, above the week", async () => {
    rows.sessions = [];
    rows.v_resolved_prescriptions = [];
    await cacheSet(cacheKeys.plannedWorkouts, {
      programs: [{ id: "prog1" }],
      workouts: [day({ id: "pw-today", scheduled_date: TODAY, label: "LEGS" })],
    });
    await cacheSet(cacheKeys.prescriptions("pw-today"), [
      {
        id: "rx1",
        planned_workout_id: "pw-today",
        exercise_id: "back-squat",
        exercise_name: "Barbell Squat",
        position: 0,
        sets: 3,
        reps_min: 5,
        reps_max: 5,
        rest_seconds: null,
        notes: null,
        load_kg: 100,
        load_pct_tm: null,
        tm_kg: null,
        resolved_load_kg: null,
        plate_load_kg: null,
        superset_group: null,
        role: "primary",
      },
      {
        id: "rx2",
        planned_workout_id: "pw-today",
        exercise_id: "calf-raise",
        exercise_name: "Calf Raise",
        position: 1,
        sets: 2,
        reps_min: 15,
        reps_max: 15,
        rest_seconds: null,
        notes: null,
        load_kg: null,
        load_pct_tm: null,
        tm_kg: null,
        resolved_load_kg: null,
        plate_load_kg: null,
        superset_group: null,
        role: null,
      },
    ]);

    const ctx = await buildCoachContext();

    expect(ctx).toContain("SCHEDULED TODAY: LEGS");
    expect(ctx).toContain("Barbell Squat: 3x5 @ 100 kg [primary]");
    // Unspecified says nothing rather than claiming a role.
    expect(ctx).toMatch(/Calf Raise: 2x15[^\n[]*\n/);
    expect(ctx.indexOf("SCHEDULED TODAY")).toBeLessThan(
      ctx.indexOf("THIS WEEK"),
    );
    // The names query returned nothing for it, so the week line falls back to
    // the count rather than claiming the day is empty.
    expect(ctx).toContain("Wed 2026-09-09 | TODAY | LEGS | 3 exercises");
  });

  it("carries TRENDS and due OBSERVATIONS", async () => {
    rows.sessions = [];
    rows.v_resolved_prescriptions = [];
    rows.v_trend_digest = [
      {
        bw_latest_kg: 82.3,
        bw_latest_at: "2026-09-08T07:00:00Z",
        bw_7d_mean_kg: 82.1,
        bw_7d_n: 5,
        bw_28d_mean_kg: 81.8,
        bw_28d_n: 18,
        bw_28d_slope_kg_per_week: 0.3,
        energy_14d_mean: 3.6,
        energy_14d_n: 9,
        lifts: [],
      },
    ];
    rows.coach_observations = [
      {
        id: "obs-1",
        topic: "bodyweight",
        observation: "Trending down for three weeks.",
        check_back_on: "2026-09-09",
      },
    ];
    await cacheSet(cacheKeys.plannedWorkouts, { programs: [], workouts: [] });

    const ctx = await buildCoachContext();

    expect(ctx).toContain("TRENDS: bodyweight 82.3 kg");
    expect(ctx).toContain("OBSERVATIONS (yours, due for a look):");
    expect(ctx).toContain(
      "id obs-1 [bodyweight] Trending down for three weeks. " +
        "(check back 2026-09-09)",
    );
  });

  // ST-100: names, sides and dates only; a proposal never reads as in effect,
  // and the evidence and explanation stay behind the tool.
  it("carries ADAPTATIONS: confirmed apart from proposed, no evidence", async () => {
    rows.sessions = [];
    rows.v_resolved_prescriptions = [];
    rows.v_active_adaptations = [
      { adaptation_id: "a1", kind: "deload", modality: "strength", exercise_id: null,
        starts_on: "2026-09-07", ends_on: "2026-09-13", in_effect: true },
    ];
    rows.v_adaptation_proposals = [
      { proposal_id: "p1", kind: "detraining_replan", modality: "running", exercise_id: null,
        starts_on: "2026-09-10", ends_on: "2026-09-16", stale: false,
        explanation: "12 days since the last run", evidence: { items: [] } },
    ];
    await cacheSet(cacheKeys.plannedWorkouts, { programs: [], workouts: [] });

    const ctx = await buildCoachContext();

    expect(ctx).toContain("ADAPTATIONS:");
    expect(ctx).toContain("deload (strength) 2026-09-07 to 2026-09-13: in effect (they confirmed) [id a1]");
    expect(ctx).toContain(
      "detraining replan (running) 2026-09-10 to 2026-09-16: proposed, waiting for their yes or no; NOT in effect [id p1]",
    );
    expect(ctx).not.toContain("12 days since the last run");
    rows.v_active_adaptations = [];
    rows.v_adaptation_proposals = [];
  });

  it("reports a failed ADAPTATIONS read and still builds the block", async () => {
    rows.sessions = [];
    rows.v_resolved_prescriptions = [];
    rows.v_active_adaptations = [
      { adaptation_id: "a1", kind: "deload", modality: "strength", exercise_id: null,
        starts_on: "2026-09-07", ends_on: "2026-09-13", in_effect: true },
    ];
    readFailures.v_adaptation_proposals = "returned";
    vi.mocked(reportError).mockClear();
    await cacheSet(cacheKeys.plannedWorkouts, { programs: [], workouts: [] });

    const ctx = await buildCoachContext();

    expect(ctx).not.toContain("ADAPTATIONS:");
    expect(reportError).toHaveBeenCalledWith(
      expect.any(Error), "coach context: adaptations", { toast: false },
    );
    delete readFailures.v_adaptation_proposals;
    rows.v_active_adaptations = [];
  });
});

describe("formatAdaptations", () => {
  it("is silent when there is nothing, and caps the list", () => {
    expect(formatAdaptations([])).toEqual([]);
    const many = Array.from({ length: 8 }, (_, i) => ({
      id: `p${i}`, kind: "volume_adjustment", modality: "running", exercise_id: null,
      starts_on: "2026-09-10", ends_on: "2026-09-16", status: "stale" as const,
    }));
    const lines = formatAdaptations(many);
    expect(lines.length).toBe(1 + 6 + 1);
    expect(lines[1]).toContain("they can only dismiss it");
    expect(lines[lines.length - 1]).toContain("2 more: get_adaptation_proposals");
  });
});
