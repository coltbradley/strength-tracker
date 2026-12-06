import { describe, expect, it, vi } from "vitest";
import {
  ACTUALS_PAGE,
  LAST_RUN_CAP,
  QueryError,
  IncompleteLastActualsScanError,
  REPORT_WINDOW_MS,
  applyObservationDelete,
  makeFetchWithCache,
  historyReadCacheKey,
  staleReason,
  worstStale,
  currentTrainingMax,
  groupTrainingMaxes,
  orderLoggedExercises,
  resolveSessionSetCount,
  scanLastActuals,
  scanNewestFirst,
  scanLoggedExercises,
  summariseAdherence,
  type ActualsRow,
  type CoachObservationRow,
} from "./data";
import type { AdherenceRow, TrainingMaxRow } from "./types";

const row = (over: Partial<ActualsRow>): ActualsRow => ({
  id: "00000000-0000-4000-8000-000000000001",
  exercise_id: "squat",
  load_kg: 100,
  reps: 5,
  set_type: "working",
  performed_at: "2026-08-24T10:00:00.000Z",
  session_id: "s1",
  ...over,
});

describe("History metadata cache scope", () => {
  it("keeps narrow and broad reads in separate stable cache slots", () => {
    const narrow = historyReadCacheKey("setNotes", "owner-a", "squat", ["b"]);
    const broad = historyReadCacheKey("setNotes", "owner-a", "squat", ["a", "b"]);
    expect(narrow).not.toBe(broad);
    expect(historyReadCacheKey("setNotes", "owner-a", "squat", ["b", "a", "b"])).toBe(broad);
    expect(historyReadCacheKey("setNotes", "owner-b", "squat", ["a", "b"])).not.toBe(broad);
    expect(historyReadCacheKey("sessionMeta", "owner-a", "squat", ["a", "b"])).not.toBe(broad);
  });
});

/** desc-ordered rows, newest first, one second apart */
function series(specs: Array<Partial<ActualsRow>>): ActualsRow[] {
  return specs.map((sp, i) =>
    row({
      id: `00000000-0000-4000-8000-${(999999999999 - i).toString().padStart(12, "0")}`,
      performed_at: new Date(
        Date.UTC(2026, 7, 24, 10, 0, 1000 - i),
      ).toISOString(),
      ...sp,
    }),
  );
}

/** page a fixed desc-ordered list the way the real keyset query does */
function pager(all: ActualsRow[]) {
  let calls = 0;
  const fetchPage = async (cursor: { performed_at: string; id: string } | null) => {
    calls++;
    const rest =
      cursor === null
        ? all
        : all.filter((r) =>
            r.performed_at < cursor.performed_at ||
            (r.performed_at === cursor.performed_at && r.id < cursor.id)
          );
    return rest.slice(0, ACTUALS_PAGE);
  };
  return { fetchPage, pages: () => calls };
}

describe("scanLastActuals", () => {
  it("takes the most recent working set per exercise", async () => {
    const p = pager(
      series([
        { exercise_id: "squat", load_kg: 140, reps: 3 },
        { exercise_id: "bench", load_kg: 90, reps: 5 },
        { exercise_id: "squat", load_kg: 120, reps: 5 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    // the top set is still the top set: prefill reads these two numbers and
    // nothing else, so they stay exactly where they were
    expect(out.squat).toMatchObject({ load_kg: 140, reps: 3 });
    expect(out.bench).toMatchObject({ load_kg: 90, reps: 5 });
  });

  it("carries what was typed so last time quotes it back", async () => {
    const p = pager(
      series([
        { exercise_id: "squat", load_kg: 102.06, reps: 5, load_entry: "total", entered_load: 225, entered_unit: "lb" },
        { exercise_id: "squat", load_kg: 100, reps: 5 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.squat).toMatchObject({ load_kg: 102.06, entered_load: 225, entered_unit: "lb", load_entry: "total" });
    expect(out.squat.run?.[1]).toEqual({ load_kg: 102.06, reps: 5, load_entry: "total", entered_load: 225, entered_unit: "lb" });
    expect(out.squat.run?.[0]).toEqual({ load_kg: 100, reps: 5 });
  });

  it("falls back to any set type when an exercise has no working set", async () => {
    const p = pager(
      series([
        { exercise_id: "curl", set_type: "warmup", load_kg: 15, reps: 12 },
        { exercise_id: "curl", set_type: "warmup", load_kg: 12, reps: 12 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.curl).toMatchObject({ load_kg: 15, reps: 12 });
  });

  it("prefers a working set over a more recent warmup", async () => {
    const p = pager(
      series([
        { exercise_id: "squat", set_type: "warmup", load_kg: 60, reps: 5 },
        { exercise_id: "squat", set_type: "working", load_kg: 140, reps: 3 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.squat).toMatchObject({ load_kg: 140, reps: 3 });
    // and the run is the WORKING sets, not the warmup that preceded them
    expect(out.squat.run).toEqual([{ load_kg: 140, reps: 3 }]);
  });

  it("skips the excluded session", async () => {
    const p = pager(
      series([
        { exercise_id: "squat", session_id: "current", load_kg: 999, reps: 1 },
        { exercise_id: "squat", session_id: "old", load_kg: 140, reps: 3 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage, "current");
    expect(out.squat).toMatchObject({ load_kg: 140, reps: 3 });
    expect(out.squat.run).toEqual([{ load_kg: 140, reps: 3 }]);
  });

  // "60 kg × 8" is the top of a shape and says nothing about whether the last
  // set was a grind. The run is what a lifter at the rack is deciding
  // against: repeat the day, or add weight.
  it("keeps the whole last session's working sets, in the order performed", async () => {
    const p = pager(
      series([
        { exercise_id: "squat", load_kg: 60, reps: 6 },
        { exercise_id: "squat", load_kg: 60, reps: 8 },
        { exercise_id: "squat", load_kg: 60, reps: 8 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.squat.run?.map((s) => s.reps)).toEqual([8, 8, 6]);
    expect(out.squat).toMatchObject({ load_kg: 60, reps: 6 });
  });

  it("stops at the session boundary — a run is ONE day", async () => {
    // rows either side of a session change would otherwise read back as a
    // single workout that never happened
    const p = pager(
      series([
        { exercise_id: "squat", session_id: "today", load_kg: 100, reps: 5 },
        { exercise_id: "squat", session_id: "today", load_kg: 100, reps: 5 },
        { exercise_id: "squat", session_id: "a_fortnight_ago", load_kg: 90 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.squat.run).toHaveLength(2);
  });

  it("caps a long session at the most recent six sets", async () => {
    const p = pager(
      series(
        Array.from({ length: 10 }, (_, i) => ({
          exercise_id: "squat",
          reps: 10 - i,
        })),
      ),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.squat.run).toHaveLength(LAST_RUN_CAP);
    // newest-first input, chronological output: the last six performed
    expect(out.squat.run?.map((s) => s.reps)).toEqual([5, 6, 7, 8, 9, 10]);
  });

  it("carries a run on the any-type fallback too", async () => {
    const p = pager(
      series([
        { exercise_id: "curl", set_type: "warmup", load_kg: 15, reps: 12 },
        { exercise_id: "curl", set_type: "warmup", load_kg: 12, reps: 12 },
      ]),
    );
    const out = await scanLastActuals(p.fetchPage);
    expect(out.curl.run).toEqual([
      { load_kg: 12, reps: 12 },
      { load_kg: 15, reps: 12 },
    ]);
  });

  // the regression this replaces: a single capped read stopped at 1000 sets,
  // so anything trained longer ago than ~35 sessions vanished from prefill
  // AND from History's exercise index, with no error anywhere
  it("walks past the page size to reach an old exercise", async () => {
    const filler = Array.from({ length: ACTUALS_PAGE * 2 }, (_, i) => ({
      exercise_id: `filler${i % 40}`,
    }));
    const p = pager(series([...filler, { exercise_id: "ancient_lift" }]));
    const out = await scanLastActuals(p.fetchPage);
    expect(out.ancient_lift).toBeDefined();
    expect(p.pages()).toBeGreaterThan(1);
  });

  it("stops on a short page instead of asking again", async () => {
    const p = pager(series([{ exercise_id: "squat" }]));
    await scanLastActuals(p.fetchPage);
    expect(p.pages()).toBe(1);
  });

  it("walks timestamp ties using the set id as a strict cursor", async () => {
    const stuck = Array.from({ length: ACTUALS_PAGE }, (_, i) =>
      row({
        id: `00000000-0000-4000-8000-${(ACTUALS_PAGE - i + 1).toString().padStart(12, "0")}`,
        exercise_id: `e${i}`,
        performed_at: "2026-08-24T10:00:00.000Z",
      }),
    );
    const p = pager([
      ...stuck,
      row({
        id: "00000000-0000-4000-8000-000000000001",
        exercise_id: "old-tied-row",
        performed_at: "2026-08-24T10:00:00.000Z",
      }),
    ]);
    const out = await scanLastActuals(p.fetchPage);
    expect(out["old-tied-row"]).toBeDefined();
    expect(p.pages()).toBe(2);
  });

  it("rejects a full 20-page scan because the tail is unknown", async () => {
    const rows = Array.from({ length: ACTUALS_PAGE * 20 }, (_, i) =>
      row({
        id: `00000000-0000-4000-8000-${(ACTUALS_PAGE * 20 - i).toString().padStart(12, "0")}`,
        exercise_id: `lift-${i}`,
        performed_at: new Date(Date.UTC(2026, 7, 24, 10, 0, 0) - i * 1000).toISOString(),
      }),
    );
    const p = pager(rows);
    await expect(scanLastActuals(p.fetchPage)).rejects.toThrow(/incomplete/i);
    expect(p.pages()).toBe(20);
  });

  it("deduplicates overlapping set ids before folding the run", async () => {
    const newest = row({
      id: "00000000-0000-4000-8000-000000000003",
      performed_at: "2026-08-24T10:00:03.000Z",
      session_id: "same-day",
      exercise_id: "squat",
      reps: 8,
    });
    const middle = row({
      id: "00000000-0000-4000-8000-000000000002",
      performed_at: "2026-08-24T10:00:02.000Z",
      session_id: "same-day",
      exercise_id: "filler",
    });
    const duplicate = { ...newest, reps: 99 };
    const older = row({
      id: "00000000-0000-4000-8000-000000000001",
      performed_at: "2026-08-24T10:00:01.000Z",
      session_id: "same-day",
      exercise_id: "squat",
      reps: 6,
    });
    let calls = 0;
    const out = await scanLastActuals(async () => {
      calls++;
      if (calls === 1) {
        return [newest, ...Array.from({ length: ACTUALS_PAGE - 2 }, (_, i) => ({
          ...middle,
          id: `00000000-0000-4000-8000-${(10000 + i).toString().padStart(12, "0")}`,
          performed_at: new Date(Date.UTC(2026, 7, 24, 10, 0, 2) - i).toISOString(),
          exercise_id: `filler-${i}`,
        })), middle];
      }
      return [duplicate, older];
    });
    expect(out.squat.run?.map((set) => set.reps)).toEqual([6, 8]);
  });

  it("returns nothing for an empty log", async () => {
    expect(await scanLastActuals(async () => [])).toEqual({});
  });
});

// Losing a real session from the End screen is unrecoverable in the UI, so
// "this session is empty" has to be a fact, not the absence of a cache.
describe("resolveSessionSetCount", () => {
  it("trusts a local count above zero without asking the server", () => {
    expect(resolveSessionSetCount(7, null)).toEqual({
      count: 7,
      authoritative: true,
    });
  });

  it("treats an unconfirmed local zero as unknown", () => {
    expect(resolveSessionSetCount(0, null)).toEqual({
      count: 0,
      authoritative: false,
    });
  });

  it("confirms empty only when the server agrees", () => {
    expect(resolveSessionSetCount(0, 0)).toEqual({
      count: 0,
      authoritative: true,
    });
  });

  it("uses the server count when the device cache is cold", () => {
    // the adopted-orphan case: real sets exist, this phone has never seen them
    expect(resolveSessionSetCount(0, 12)).toEqual({
      count: 12,
      authoritative: true,
    });
  });
});

// ---- training maxes --------------------------------------------------------

const tm = (
  id: string,
  effective_date: string,
  value_kg = 100,
  exercise_id = "squat",
): TrainingMaxRow => ({ id, exercise_id, value_kg, effective_date });

describe("currentTrainingMax", () => {
  it("takes the latest effective date, not the last row read", () => {
    // deliberately out of order: PostgREST ordering is not a guarantee the
    // resolver may lean on
    const rows = [tm("a", "2026-06-01", 130), tm("b", "2026-08-06", 137.5)];
    expect(currentTrainingMax(rows, "2026-08-27")?.id).toBe("b");
    expect(currentTrainingMax([...rows].reverse(), "2026-08-27")?.id).toBe("b");
  });

  it("ignores a future-dated value until its day arrives", () => {
    // the whole reason this is not `max(effective_date)`: a TM the user dated
    // for next Monday must not silently become today's number
    const rows = [
      tm("now", "2026-08-01", 137.5),
      tm("next", "2026-09-01", 145),
    ];
    expect(currentTrainingMax(rows, "2026-08-27")?.id).toBe("now");
    expect(currentTrainingMax(rows, "2026-09-01")?.id).toBe("next");
  });

  it("returns null when every value is still in the future", () => {
    expect(
      currentTrainingMax([tm("x", "2026-09-01")], "2026-08-27"),
    ).toBeNull();
  });

  it("returns null for an exercise with no rows", () => {
    expect(currentTrainingMax([], "2026-08-27")).toBeNull();
  });
});

describe("groupTrainingMaxes", () => {
  it("groups per exercise, newest effective date first", () => {
    const grouped = groupTrainingMaxes([
      tm("s1", "2026-06-01", 130, "squat"),
      tm("b1", "2026-07-01", 100, "bench"),
      tm("s2", "2026-08-01", 137.5, "squat"),
    ]);
    expect(grouped.get("squat")?.map((r) => r.id)).toEqual(["s2", "s1"]);
    expect(grouped.get("bench")?.map((r) => r.id)).toEqual(["b1"]);
  });
});

// ---- adherence -------------------------------------------------------------

const adh = (over: Partial<AdherenceRow>): AdherenceRow => ({
  set_id: "set-1",
  session_id: "sess-1",
  exercise_id: "squat",
  prescription_id: "rx-1",
  set_index: 0,
  performed_at: "2026-08-24T10:00:00.000Z",
  actual_load_kg: 100,
  actual_reps: 5,
  reps_min: 3,
  reps_max: 5,
  prescribed_load_kg: 100,
  load_delta_kg: 0,
  rep_outcome: "hit",
  actual_load_entry: "total",
  prescribed_load_entry: "total",
  actual_entered_load: null,
  actual_entered_unit: null,
  prescribed_entered_load: null,
  prescribed_entered_unit: null,
  ...over,
});

describe("summariseAdherence", () => {
  it("folds sets onto the prescription they answered", () => {
    const out = summariseAdherence({
      rows: [
        adh({ set_id: "a", set_index: 0 }),
        adh({ set_id: "b", set_index: 1 }),
      ],
      plannedSets: { "rx-1": 3 },
    });
    expect(out.get("sess-1")).toEqual([
      {
        prescriptionId: "rx-1",
        repsMin: 3,
        repsMax: 5,
        prescribedLoadKg: 100,
        prescribedEntry: "total",
        prescribedEnteredLoad: null,
        prescribedEnteredUnit: null,
        plannedSets: 3,
        loggedSets: 2,
        firstIndex: 0,
        entryAmbiguous: false,
      },
    ]);
  });

  it("orders a ramp by the set index each bracket first appeared at", () => {
    const out = summariseAdherence({
      rows: [
        adh({ set_id: "c", prescription_id: "rx-3", set_index: 5 }),
        adh({ set_id: "a", prescription_id: "rx-1", set_index: 1 }),
        adh({ set_id: "b", prescription_id: "rx-2", set_index: 3 }),
      ],
      plannedSets: {},
    });
    expect(out.get("sess-1")?.map((o) => o.prescriptionId)).toEqual([
      "rx-1",
      "rx-2",
      "rx-3",
    ]);
  });

  it("keeps sessions apart", () => {
    const out = summariseAdherence({
      rows: [adh({ session_id: "s1" }), adh({ session_id: "s2" })],
      plannedSets: {},
    });
    expect([...out.keys()].sort()).toEqual(["s1", "s2"]);
  });

  it("reports a per-side plan against an unasserted set as incomparable", () => {
    // NULL is "not asserted", never "total": the logged number may be per
    // hand, so the two loads may not be on the same scale
    const out = summariseAdherence({
      rows: [
        adh({ prescribed_load_entry: "per_side", actual_load_entry: null }),
      ],
      plannedSets: {},
    });
    expect(out.get("sess-1")?.[0].entryAmbiguous).toBe(true);
  });

  it("reports an unasserted plan against a per-side set as incomparable", () => {
    const out = summariseAdherence({
      rows: [
        adh({ prescribed_load_entry: null, actual_load_entry: "per_side" }),
      ],
      plannedSets: {},
    });
    expect(out.get("sess-1")?.[0].entryAmbiguous).toBe(true);
  });

  it("does not cry ambiguity when both sides assert the same convention", () => {
    for (const mode of ["total", "per_side"] as const) {
      const out = summariseAdherence({
        rows: [adh({ prescribed_load_entry: mode, actual_load_entry: mode })],
        plannedSets: {},
      });
      expect(out.get("sess-1")?.[0].entryAmbiguous).toBe(false);
    }
  });

  it("does not cry ambiguity when neither side asserts anything", () => {
    // both rows predate the convention; nothing is KNOWN to differ, so the
    // app says nothing rather than manufacturing a warning on every old row
    const out = summariseAdherence({
      rows: [adh({ prescribed_load_entry: null, actual_load_entry: null })],
      plannedSets: {},
    });
    expect(out.get("sess-1")?.[0].entryAmbiguous).toBe(false);
  });

  it("marks the group ambiguous if any one set in it is", () => {
    const out = summariseAdherence({
      rows: [
        adh({
          set_id: "a",
          prescribed_load_entry: "per_side",
          actual_load_entry: "per_side",
        }),
        adh({
          set_id: "b",
          set_index: 1,
          prescribed_load_entry: "per_side",
          actual_load_entry: null,
        }),
      ],
      plannedSets: {},
    });
    expect(out.get("sess-1")?.[0].entryAmbiguous).toBe(true);
  });

  it("leaves plannedSets null when the prescription's set count is unknown", () => {
    const out = summariseAdherence({ rows: [adh({})], plannedSets: {} });
    expect(out.get("sess-1")?.[0].plannedSets).toBeNull();
  });
});

// ---- logged-exercise index -------------------------------------------------
// History only ever wanted "which exercises have data". It used to get that
// by paging every set ever logged and throwing away all but the keys.

/** Page an exercise_id-ordered list the way the real keyset query does:
 *  `exercise_id > cursor`, so the cursor skips the rest of the id it ends on. */
function idPager(all: string[], pageSize = ACTUALS_PAGE) {
  const sorted = [...all].sort();
  let calls = 0;
  let rowsRead = 0;
  const fetchPage = async (cursor: string | null) => {
    calls++;
    const rest = cursor === null ? sorted : sorted.filter((id) => id > cursor);
    const page = rest
      .slice(0, pageSize)
      .map((exercise_id) => ({ exercise_id }));
    rowsRead += page.length;
    return page;
  };
  return { fetchPage, pages: () => calls, rowsRead: () => rowsRead };
}

describe("scanLoggedExercises", () => {
  it("returns each exercise once, however many sets it has", async () => {
    const p = idPager(["bench", "bench", "bench", "squat", "squat"]);
    expect((await scanLoggedExercises(p.fetchPage)).sort()).toEqual([
      "bench",
      "squat",
    ]);
  });

  it("returns nothing for an empty history", async () => {
    const p = idPager([]);
    expect(await scanLoggedExercises(p.fetchPage)).toEqual([]);
    expect(p.pages()).toBe(1);
  });

  it("reads one page when the history fits in one", async () => {
    const p = idPager(Array.from({ length: 300 }, () => "squat"));
    await scanLoggedExercises(p.fetchPage);
    expect(p.pages()).toBe(1);
  });

  it("SKIPS the rest of an exercise once seen — the point of the cursor", async () => {
    // 3 pages of squat then one deadlift: paging on exercise_id means the
    // second request starts past every squat row, not one row later
    const all = [
      ...Array.from({ length: ACTUALS_PAGE * 3 }, () => "squat"),
      "zdeadlift",
    ];
    const p = idPager(all);
    expect((await scanLoggedExercises(p.fetchPage)).sort()).toEqual([
      "squat",
      "zdeadlift",
    ]);
    expect(p.pages()).toBe(2);
    expect(p.rowsRead()).toBe(ACTUALS_PAGE + 1);
  });

  it("stops on a page that cannot advance the cursor", async () => {
    // a pathological server that keeps returning the same boundary row
    let calls = 0;
    const stuck = async () => {
      calls++;
      return Array.from({ length: ACTUALS_PAGE }, () => ({
        exercise_id: "squat",
      }));
    };
    expect(await scanLoggedExercises(stuck)).toEqual(["squat"]);
    expect(calls).toBe(2);
  });
});

describe("orderLoggedExercises", () => {
  it("puts the most recently trained lift first", async () => {
    expect(orderLoggedExercises(["bench", "row", "squat"], "squat")).toEqual([
      "squat",
      "bench",
      "row",
    ]);
  });

  it("leaves the order alone when there is no recent lift to lead with", () => {
    expect(orderLoggedExercises(["bench", "row"], null)).toEqual([
      "bench",
      "row",
    ]);
    expect(orderLoggedExercises(["bench", "row"], "curl")).toEqual([
      "bench",
      "row",
    ]);
  });
});

// The cache fallback used to swallow EVERY failure into "offline". A real
// user's diagnostics read "RECENT ERRORS: none" while the app was serving a
// cached plan because of a server error it never mentioned. These pin the rule
// that replaced it: serve the cache whenever it exists, but report a hidden
// error, once, and say which kind of stale this is.

describe("staleReason", () => {
  it("a PostgREST error with no code is a fetch that never got an answer", () => {
    // postgrest-js: `{ message: "TypeError: Failed to fetch", code: "", status: 0 }`
    expect(
      staleReason(new QueryError("TypeError: Failed to fetch", null)),
    ).toBe("offline");
  });

  it("a code means the server answered, so it is an error, not weather", () => {
    expect(
      staleReason(
        new QueryError(
          "column v_plan_workouts.exercise_count does not exist",
          "42703",
        ),
      ),
    ).toBe("error");
    expect(staleReason(new QueryError("JWT expired", "PGRST301"))).toBe(
      "error",
    );
  });

  it("anything that is not a PostgREST error is our own bug, not the network", () => {
    expect(staleReason(new TypeError("x is undefined"))).toBe("error");
    expect(staleReason("string")).toBe("error");
  });
});

describe("worstStale", () => {
  it("an error outranks offline, which outranks fresh", () => {
    expect(worstStale(null, null)).toBeNull();
    expect(worstStale(null, "offline", null)).toBe("offline");
    expect(worstStale("offline", "error", null)).toBe("error");
  });
});

describe("fetchWithCache", () => {
  function harness(seed: Record<string, unknown> = {}) {
    const cache: Record<string, unknown> = { ...seed };
    const report = vi.fn();
    let t = 0;
    const fetchWithCache = makeFetchWithCache({
      cacheGet: async <T,>(k: string) => cache[k] as T | undefined,
      cacheSet: async (k, v) => {
        cache[k] = v;
      },
      report,
      now: () => t,
    });
    return { fetchWithCache, cache, report, tick: (ms: number) => (t += ms) };
  }

  it("does not turn an incomplete last-actuals scan into a cached answer", async () => {
    const { fetchWithCache, cache, report } = harness({ history: { squat: { load_kg: 10, reps: 5 } } });
    await expect(fetchWithCache("history", async () => {
      throw new IncompleteLastActualsScanError();
    })).rejects.toThrow(/incomplete/i);
    expect(cache.history).toEqual({ squat: { load_kg: 10, reps: 5 } });
    expect(report).not.toHaveBeenCalled();
  });
  const offline = () => new QueryError("TypeError: Failed to fetch", null);
  const broken = () =>
    new QueryError(
      "column v_plan_workouts.exercise_count does not exist",
      "42703",
    );

  it("a good read is served fresh and written to the cache", async () => {
    const h = harness();
    const r = await h.fetchWithCache("k", async () => 42);
    expect(r).toEqual({ data: 42, fromCache: false, stale: null });
    expect(h.cache.k).toBe(42);
    expect(h.report).not.toHaveBeenCalled();
  });

  it.each(["cached", undefined])("keeps a fresh response when cache persistence fails (prior %s)", async (prior) => {
    const error = new Error("quota exceeded");
    const report = vi.fn();
    const cacheGet = vi.fn(async () => prior);
    const fetch = makeFetchWithCache({
      cacheGet: async <T,>() => await cacheGet() as T | undefined,
      cacheSet: async () => { throw error; },
      report,
    });
    expect(await fetch("k", async () => "fresh")).toEqual({ data: "fresh", fromCache: false, stale: null });
    expect(cacheGet).not.toHaveBeenCalled();
    expect(report).toHaveBeenCalledWith(error, "cache fresh response");
  });

  it("offline with a cache: serves it, says offline, reports nothing", async () => {
    const h = harness({ k: "cached" });
    const r = await h.fetchWithCache("k", async () => {
      throw offline();
    });
    expect(r).toEqual({ data: "cached", fromCache: true, stale: "offline" });
    expect(h.report).not.toHaveBeenCalled();
  });

  it("a server error with a cache: serves it, says error, and REPORTS it", async () => {
    const h = harness({ k: "cached" });
    const r = await h.fetchWithCache("k", async () => {
      throw broken();
    });
    expect(r).toEqual({ data: "cached", fromCache: true, stale: "error" });
    expect(h.report).toHaveBeenCalledTimes(1);
    expect(h.report.mock.calls[0][0]).toBeInstanceOf(QueryError);
  });

  it("one message is reported once per window, not once per view", async () => {
    const h = harness({ a: 1, b: 2, c: 3 });
    const fail = async (): Promise<number> => {
      throw broken();
    };
    await h.fetchWithCache("a", fail);
    await h.fetchWithCache("b", fail);
    await h.fetchWithCache("c", fail);
    expect(h.report).toHaveBeenCalledTimes(1);
    h.tick(REPORT_WINDOW_MS + 1);
    await h.fetchWithCache("a", fail);
    expect(h.report).toHaveBeenCalledTimes(2);
  });

  it("two different failures are two reports", async () => {
    const h = harness({ a: 1, b: 2 });
    await h.fetchWithCache("a", async () => {
      throw broken();
    });
    await h.fetchWithCache("b", async () => {
      throw new QueryError("permission denied for view v_e1rm", "42501");
    });
    expect(h.report).toHaveBeenCalledTimes(2);
  });

  it("with no cache the error propagates unreported here: the caller owns it", async () => {
    const h = harness();
    await expect(
      h.fetchWithCache("k", async () => {
        throw broken();
      }),
    ).rejects.toBeInstanceOf(QueryError);
    expect(h.report).not.toHaveBeenCalled();
  });

  describe("CORE-2: an empty answer with no live session", () => {
    function withSession(live: boolean, seed: Record<string, unknown> = {}) {
      const cache: Record<string, unknown> = { ...seed };
      const report = vi.fn();
      const fetchWithCache = makeFetchWithCache({
        cacheGet: async <T,>(k: string) => cache[k] as T | undefined,
        cacheSet: async (k, v) => {
          cache[k] = v;
        },
        report,
        sessionLive: () => live,
      });
      return { fetchWithCache, cache, report };
    }

    it("does not overwrite a good cache with the anon key's empty 200", async () => {
      const h = withSession(false, { plan: [{ id: 1 }] });
      const r = await h.fetchWithCache("plan", async () => []);
      expect(r).toEqual({ data: [{ id: 1 }], fromCache: true, stale: "offline" });
      expect(h.cache.plan).toEqual([{ id: 1 }]);
      expect(h.report).not.toHaveBeenCalled();
    });

    it("a null single-row answer is just as empty", async () => {
      const h = withSession(false, { one: { id: 1 } });
      const r = await h.fetchWithCache("one", async () => null);
      expect(r.data).toEqual({ id: 1 });
      expect(h.cache.one).toEqual({ id: 1 });
    });

    it("with no cache yet it returns the empty answer but does not store it", async () => {
      const h = withSession(false);
      const r = await h.fetchWithCache("plan", async () => []);
      expect(r).toEqual({ data: [], fromCache: false, stale: null });
      expect("plan" in h.cache).toBe(false);
    });

    it("a signed-in empty answer is still a real answer and is cached", async () => {
      const h = withSession(true, { plan: [{ id: 1 }] });
      const r = await h.fetchWithCache("plan", async () => []);
      expect(r).toEqual({ data: [], fromCache: false, stale: null });
      expect(h.cache.plan).toEqual([]);
    });

    it("a non-empty answer is cached whatever the session says", async () => {
      const h = withSession(false, { plan: [{ id: 1 }] });
      await h.fetchWithCache("plan", async () => [{ id: 2 }]);
      expect(h.cache.plan).toEqual([{ id: 2 }]);
    });

    it("a server error is still an answer of no: reported, not relabelled offline", async () => {
      const h = withSession(false, { plan: [{ id: 1 }] });
      const r = await h.fetchWithCache("plan", async () => {
        throw broken();
      });
      expect(r.stale).toBe("error");
      expect(h.report).toHaveBeenCalledTimes(1);
    });
  });

  describe("CORE-3: a read in flight across an invalidation", () => {
    it("checks the epoch again when cache storage is ready to write", async () => {
      let epoch = 0;
      const writes: unknown[] = [];
      const fetch = makeFetchWithCache({
        cacheGet: async <T,>() => undefined as T | undefined,
        cacheSet: async (_key, value, shouldWrite) => {
          epoch++; // ownership clear while cacheSet awaits its database
          if (!shouldWrite || shouldWrite()) writes.push(value);
        },
        epoch: () => epoch,
        report: vi.fn(),
      });
      expect(await fetch("k", async () => "fresh")).toEqual({ data: "fresh", fromCache: false, stale: null });
      expect(writes).toEqual([]);
    });
    it("does not write its stale answer back after its key was invalidated", async () => {
      const cache: Record<string, unknown> = {};
      let epoch = 0;
      const fetchWithCache = makeFetchWithCache({
        cacheGet: async <T,>(k: string) => cache[k] as T | undefined,
        cacheSet: async (k, v) => {
          cache[k] = v;
        },
        report: vi.fn(),
        epoch: () => epoch,
      });
      let release!: (v: string) => void;
      const slow = new Promise<string>((r) => (release = r));
      const read = fetchWithCache("k", () => slow);
      epoch += 1; // a set was logged / the user changed while it was in flight
      release("pre-change");
      const r = await read;
      expect(r.data).toBe("pre-change"); // the caller still gets its answer
      expect("k" in cache).toBe(false); // but the cache is not repopulated
    });

    it("writes normally when nothing was invalidated", async () => {
      const cache: Record<string, unknown> = {};
      const fetchWithCache = makeFetchWithCache({
        cacheGet: async <T,>(k: string) => cache[k] as T | undefined,
        cacheSet: async (k, v) => {
          cache[k] = v;
        },
        report: vi.fn(),
        epoch: () => 7,
      });
      await fetchWithCache("k", async () => "fresh");
      expect(cache.k).toBe("fresh");
    });
  });
});

describe("applyObservationDelete", () => {
  const rows: CoachObservationRow[] = [
    { id: "a", topic: "bodyweight", observation: "x", check_back_on: null },
    { id: "b", topic: "fueling", observation: "y", check_back_on: null },
  ];

  it("removes the matching row from a cached list", () => {
    expect(applyObservationDelete(rows, "a")).toEqual([rows[1]]);
  });

  it("is a no-op when the id is not present", () => {
    expect(applyObservationDelete(rows, "z")).toEqual(rows);
  });

  it("leaves nothing to patch when there was no cache", () => {
    expect(applyObservationDelete(undefined, "a")).toBeUndefined();
  });
});

describe("scanNewestFirst (R7)", () => {
  type R = { id: string; performed_at: string };
  const mk = (id: string, t: string): R => ({ id, performed_at: t });
  /** inclusive cursor, id-desc inside a timestamp, like the real query */
  const pageOf = (all: R[], size: number) => async (cursor: string | null, strict: boolean) =>
    (cursor === null
      ? all
      : all.filter((r) => (strict ? r.performed_at < cursor : r.performed_at <= cursor))
    ).slice(0, size);

  it("does not lose rows that share the boundary millisecond", async () => {
    // page size 3: the page ends on a timestamp shared with the next page, and the
    // second of them is the ONLY row of its exercise
    const all = [mk("a", "T3"), mk("b", "T2"), mk("c", "T2"), mk("d", "T1")];
    const { rows, truncated } = await scanNewestFirst(pageOf(all, 3), (r) => r.id, 3, 10);
    expect(rows.map((r) => r.id).sort()).toEqual(["a", "b", "c", "d"]);
    expect(truncated).toBe(false);
  });

  it("reports truncation when the page cap runs out, and when a whole page ties", async () => {
    const many = Array.from({ length: 10 }, (_, i) => mk(`r${i}`, `T${String(99 - i).padStart(2, "0")}`));
    expect((await scanNewestFirst(pageOf(many, 2), (r) => r.id, 2, 3)).truncated).toBe(true);
    const tie = [mk("x", "T1"), mk("y", "T1"), mk("z", "T1")];
    expect((await scanNewestFirst(pageOf(tie, 2), (r) => r.id, 2, 10)).truncated).toBe(true);
  });
});
