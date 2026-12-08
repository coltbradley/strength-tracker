import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { appTz } from "../lib/dates.ts";
import type { Db } from "../lib/db.ts";
import {
  addDays,
  applyWithheld,
  type ContinuityRow,
  mondayOf,
  registerGetWeeklyContinuity,
  summarize,
} from "./continuity.ts";

function week(start: string, o: Partial<ContinuityRow> = {}): ContinuityRow {
  return {
    week_start: start,
    week_end: addDays(start, 6),
    in_progress: false,
    lifts: 2,
    runs: 2,
    walks_hikes: 0,
    run_distance_m: 20000,
    runs_with_distance: 2,
    run_moving_s: 7200,
    min_lifts: 2,
    min_runs: 2,
    status: "met",
    disruption_kinds: null,
    streak_weeks: 1,
    prev_run_distance_m: 15000,
    prev_run_moving_s: 6000,
    run_distance_change_m: 5000,
    run_moving_change_s: 1200,
    distance_ramp_warning: false,
    time_ramp_warning: false,
    ...o,
  };
}

Deno.test("mondayOf snaps any day to its ISO week's Monday", () => {
  assertEquals(mondayOf("2026-12-07"), "2026-12-07"); // a Monday
  assertEquals(mondayOf("2026-12-13"), "2026-12-07"); // the Sunday after
  assertEquals(mondayOf("2026-12-06"), "2026-11-30"); // the Sunday before
});

Deno.test("summary is counts, never a ratio", () => {
  const rows = [
    week("2026-11-16", { status: "met", streak_weeks: 1 }),
    week("2026-11-23", { status: "below_minimum", streak_weeks: 0, lifts: 1, runs: 0 }),
    week("2026-11-30", { status: "excused", streak_weeks: 0, lifts: 0, runs: 0, disruption_kinds: ["illness"] }),
    week("2026-12-07", { status: "in_progress", in_progress: true, streak_weeks: 0, lifts: 1, runs: 0 }),
  ];
  const s = summarize(rows);
  assertEquals(
    [s.weeks, s.weeks_met, s.weeks_below_minimum, s.weeks_excused, s.lifts, s.runs, s.current_streak_weeks],
    [4, 1, 1, 1, 4, 2, 0],
  );
  assertEquals(s.weeks_below_minimum_without_reason, ["2026-11-23"]);
  const text = JSON.stringify(s);
  for (const word of ["pct", "percent", "ratio", "rate", "adherence"]) {
    assertEquals(text.includes(word), false, `summary must not carry a ${word}`);
  }
});

Deno.test("a withheld run hides its week's measurements and the next week's ramp, never the counts", () => {
  const rows = [
    week("2026-11-16"),
    week("2026-11-23", { distance_ramp_warning: true }),
    week("2026-11-30", { time_ramp_warning: true }),
  ];
  const out = applyWithheld(rows, new Map([["2026-11-23", 1]]));
  assertEquals(out[0].run_distance_m, 20000);
  assertEquals([out[1].runs, out[1].run_distance_m, out[1].distance_ramp_warning, out[1].withheld_runs], [2, null, null, 1]);
  assertEquals([out[2].run_distance_m, out[2].prev_run_distance_m, out[2].time_ramp_warning], [20000, null, null]);
  // The restricted week loses its time and both change fields, not only distance.
  assertEquals(
    [out[1].run_moving_s, out[1].prev_run_distance_m, out[1].prev_run_moving_s,
      out[1].run_distance_change_m, out[1].run_moving_change_s, out[1].time_ramp_warning],
    [null, null, null, null, null, null],
  );
  // The week after keeps its own measurements but loses everything measured against the withheld week.
  assertEquals(
    [out[2].run_moving_s, out[2].prev_run_moving_s, out[2].run_distance_change_m,
      out[2].run_moving_change_s, out[2].distance_ramp_warning],
    [7200, null, null, null, null],
  );
  // The summary is built from the withheld rows, so no withheld ramp leaks.
  assertEquals(summarize(out).ramp_warnings, []);
});

Deno.test("get_weekly_continuity reads the view for the owner over whole weeks", async () => {
  const t = toolHarness(registerGetWeeklyContinuity, "get_weekly_continuity", {
    v_weekly_continuity: [week("2026-11-30"), week("2026-12-07", { in_progress: true, status: "in_progress" })],
    v_live_activities: [{ id: "a1", started_at: "2026-12-01T15:00:00Z" }],
    v_activity_model_eligibility: [{ activity_id: "a1", model_eligible: true }],
  });
  const body = payload(await t.run({ from: "2026-12-03", to: "2026-12-09" }));
  const q = t.calls.find((c) => c.table === "v_weekly_continuity")!;
  assertEquals(q.filters, [`eq:user_id=${TEST_USER}`, "gte:week_start=2026-11-30", "lte:week_start=2026-12-07"]);
  const acts = t.calls.find((c) => c.table === "v_live_activities")!;
  assertEquals(acts.filters.includes(`eq:user_id=${TEST_USER}`), true);
  assertEquals(body.data.weeks.length, 2);
  assertEquals(body.data.weeks[0].withheld_runs, 0);
  assertEquals(body.metadata.withheld_runs, undefined);
});

Deno.test("get_weekly_continuity withholds measurements of runs from an uncleared source", async () => {
  const t = toolHarness(registerGetWeeklyContinuity, "get_weekly_continuity", {
    v_weekly_continuity: [week("2026-11-30")],
    v_live_activities: [{ id: "g1", started_at: "2026-12-01T15:00:00Z" }],
    v_activity_model_eligibility: [{ activity_id: "g1", model_eligible: false }],
  });
  const body = payload(await t.run({ from: "2026-11-30", to: "2026-12-06" }));
  assertEquals([body.data.weeks[0].runs, body.data.weeks[0].run_distance_m], [2, null]);
  assertEquals(body.metadata.withheld_runs, 1);
  const scan = t.calls.find((c) => c.table === "v_live_activities")!;
  assertEquals(scan.range, [0, 999], "every run in the window is read, a page at a time");
});

Deno.test("get_weekly_continuity keys withheld runs by the zone read fresh, not the isolate's cached one", async () => {
  // The isolate cached UTC for this athlete; they have since moved to Los Angeles.
  const owner = "99999999-9999-4999-8999-999999999999";
  const stale = { ownerId: owner, client: { rpc: () => Promise.resolve({ data: "UTC", error: null }) } };
  assertEquals(await appTz(stale as unknown as Db), "UTC");
  const t = toolHarness(
    registerGetWeeklyContinuity,
    "get_weekly_continuity",
    {
      v_weekly_continuity: [week("2026-11-23"), week("2026-11-30")],
      // 03:00 UTC Monday 30 Nov is Sunday 29 Nov in Los Angeles: the week of 23 Nov, as SQL counts it.
      v_live_activities: [{ id: "g1", started_at: "2026-11-30T03:00:00Z" }],
      v_activity_model_eligibility: [{ activity_id: "g1", model_eligible: false }],
    },
    owner,
    { requestId: "test-request" },
    { rpc: { app_tz: () => ({ data: "America/Los_Angeles" }) } },
  );
  const body = payload(await t.run({ from: "2026-11-23", to: "2026-12-06" }));
  assertEquals(body.data.weeks.map((w: { withheld_runs: number }) => w.withheld_runs), [1, 0]);
  assertEquals([body.data.weeks[0].run_distance_m, body.data.weeks[1].run_distance_m], [null, 20000]);
  assertEquals(t.rpcCalls.filter((c) => c.name === "app_tz").length, 2, "read fresh, before and after the view");
});

Deno.test("get_weekly_continuity withholds under both zones when the athlete's zone changes mid-read", async () => {
  // The view may have used either zone: 03:00 UTC Monday 30 Nov is the week of
  // 30 Nov in UTC and the week of 23 Nov in Los Angeles. Withhold in both.
  const zones = ["UTC", "America/Los_Angeles"];
  let n = 0;
  const t = toolHarness(
    registerGetWeeklyContinuity,
    "get_weekly_continuity",
    {
      v_weekly_continuity: [week("2026-11-23"), week("2026-11-30"), week("2026-12-07")],
      v_live_activities: [{ id: "g1", started_at: "2026-11-30T03:00:00Z" }],
      v_activity_model_eligibility: [{ activity_id: "g1", model_eligible: false }],
    },
    TEST_USER,
    { requestId: "test-request" },
    { rpc: { app_tz: () => ({ data: zones[Math.min(n++, 1)] }) } },
  );
  const body = payload(await t.run({ from: "2026-11-23", to: "2026-12-13" }));
  assertEquals(body.data.weeks.map((w: { withheld_runs: number }) => w.withheld_runs), [1, 1, 0]);
  assertEquals(body.data.weeks.map((w: { run_distance_m: number | null }) => w.run_distance_m), [null, null, 20000]);
  assertEquals(body.data.weeks[2].prev_run_distance_m, null, "the week after loses its ramp too");
  assertEquals(body.metadata.withheld_runs, 1, "one run, counted once");
});

Deno.test("get_weekly_continuity finds a restricted run past the first page", async () => {
  const runs = Array.from({ length: 1001 }, (_, i) => ({ id: `r${i}`, started_at: "2026-12-01T15:00:00Z" }));
  const t = toolHarness(registerGetWeeklyContinuity, "get_weekly_continuity", {
    v_weekly_continuity: [week("2026-11-30"), week("2026-12-07")],
    v_live_activities: runs,
    v_activity_model_eligibility: runs.map((r, i) => ({ activity_id: r.id, model_eligible: i < 1000 })),
  });
  const body = payload(await t.run({ from: "2026-11-30", to: "2026-12-13" }));
  const scans = t.calls.filter((c) => c.table === "v_live_activities").map((c) => c.range);
  assertEquals(scans, [[0, 999], [1000, 1999], [1001, 2000]], "read on until an empty page, whatever the row cap");
  assertEquals([body.data.weeks[0].withheld_runs, body.data.weeks[0].run_distance_m], [1, null]);
  assertEquals([body.data.weeks[1].run_distance_m, body.data.weeks[1].prev_run_distance_m], [20000, null]);
});

Deno.test("get_weekly_continuity refuses a backwards or oversized range", async () => {
  const t = toolHarness(registerGetWeeklyContinuity, "get_weekly_continuity", {});
  assertStringIncludes((await t.run({ from: "2026-12-10", to: "2026-12-01" })).content[0].text, "on or before");
  assertStringIncludes((await t.run({ from: "2020-01-01", to: "2026-12-01" })).content[0].text, "At most");
});
