// get_strength_status reads three SQL views and computes nothing itself. What
// is worth pinning here is what goes OUT (every query scoped to the caller,
// the window it asks for) and the one choice the tool makes (the earliest
// baseline per lift), plus that counts arrive as counts and never as a ratio.
// The SQL itself is pinned in scripts/validate-db.mjs.
//
//   deno test --allow-env --allow-net tools/get_strength_status.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetStrengthStatus } from "./get_strength_status.ts";

const h = (fixtures = {}, owner: string = TEST_USER, opts = {}) =>
  toolHarness(
    registerGetStrengthStatus,
    "get_strength_status",
    fixtures,
    owner,
    undefined,
    opts,
  );

const todayUtc = () => new Date().toISOString().slice(0, 10);
const weeksAgo = (n: number) => {
  const d = new Date(`${todayUtc()}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() - n * 7);
  return d.toISOString().slice(0, 10);
};

const gate = (exercise_id: string, baseline_date: string, extra = {}) => ({
  exercise_id,
  baseline_session_id: `${exercise_id}-${baseline_date}`,
  baseline_date,
  latest_session_id: "latest",
  latest_date: "2026-11-14",
  sessions_after_baseline: 2,
  e1rm_best3_baseline_kg: 110,
  e1rm_best3_baseline_n: 1,
  e1rm_best3_latest_kg: 116.7,
  e1rm_best3_latest_n: 3,
  e1rm_change_pct: 6.1,
  rep_pr_at_load: false,
  rep_pr_evidence: [],
  rpe_comparable_n: 0,
  rpe_drop_at_load: null,
  rpe_evidence: [],
  working_sets_done: 11,
  working_sets_done_vs_plan: 11,
  planned_working_sets: 12,
  ...extra,
});

const bench = (exercise_id: string, kind: string, load_kg: number, baseline_date: string, extra = {}) => ({
  exercise_id,
  kind,
  unilateral: kind === "unilateral",
  load_kg,
  measure: "reps",
  baseline_session_id: `${exercise_id}-${kind}-${load_kg}-${baseline_date}`,
  baseline_date,
  baseline_value: 10,
  baseline_total: 10,
  baseline_sets: 1,
  latest_session_id: "latest",
  latest_date: "2026-11-16",
  latest_value: 12,
  sessions_after_baseline: 2,
  best_after_value: 12,
  improved: true,
  ...extra,
});

const FIXTURES = {
  v_weekly_fractional_sets: [
    { week_start: "2026-11-09", muscle: "chest", fractional_sets: 8, direct_sets: 8, indirect_sets: 0, below_minimum_dose: false },
    { week_start: "2026-11-09", muscle: "triceps", fractional_sets: 3.5, direct_sets: 0, indirect_sets: 7, below_minimum_dose: true },
  ],
  v_strength_fatigue_flags: [
    { exercise_id: "Barbell_Squat", flag: "e1rm_down", latest_session_id: "s4", latest_performed_at: "2026-11-14T12:00:00Z", load_kg: null, reps: null, evidence: [] },
  ],
  // As SQL returns them: ordered by exercise, then baseline date.
  v_strength_gate_inputs: [
    gate("Barbell_Bench_Press", "2026-11-03"),
    gate("Barbell_Bench_Press", "2026-11-07"),
    gate("Barbell_Squat", "2026-11-02"),
    gate("Barbell_Squat", "2026-11-06"),
  ],
  // As SQL returns them: exercise, kind, load, then baseline date.
  v_strength_benchmarks: [
    bench("Calf_Raise", "unilateral", 0, "2026-11-02", { baseline_value: 15, best_after_value: 18, improved: true }),
    bench("Calf_Raise", "unilateral", 0, "2026-11-09", { baseline_value: 18, best_after_value: null, improved: null, sessions_after_baseline: 0 }),
    bench("Plank", "hold_time", 0, "2026-11-02", { measure: "seconds", baseline_value: 45, best_after_value: 60, improved: true }),
    bench("Plank", "hold_time", 10, "2026-11-09", { measure: "seconds", baseline_value: 30, best_after_value: null, improved: null, sessions_after_baseline: 0 }),
    bench("Pogo", "hop_test", 0, "2026-11-02", { baseline_value: 20, baseline_total: 35 }),
  ],
};

Deno.test("reads all three strength views, each scoped to the caller", async () => {
  const t = h(FIXTURES);
  const res = await t.run({});
  assertEquals(res.isError, undefined);
  assertEquals(t.calls.map((c) => c.table), [
    "v_weekly_fractional_sets",
    "v_strength_fatigue_flags",
    "v_strength_gate_inputs",
    "v_strength_benchmarks",
  ]);
  for (const call of t.calls) {
    assertEquals(call.filters[0], `eq:user_id=${TEST_USER}`, call.table);
  }
});

Deno.test("another caller's queries carry THEIR id, never a cached one", async () => {
  const other = "00000000-0000-4000-8000-0000000000b2";
  const t = h(FIXTURES, other);
  await t.run({});
  for (const call of t.calls) {
    assertEquals(call.filters.includes(`eq:user_id=${other}`), true, call.table);
    assertEquals(call.filters.includes(`eq:user_id=${TEST_USER}`), false, call.table);
  }
});

Deno.test("gates: the earliest baseline per lift, nothing derived on top", async () => {
  const body = payload(await h(FIXTURES).run({ block_start: "2026-11-01" }));
  assertEquals(
    body.data.gates.map((g: Record<string, unknown>) => [g.exercise_id, g.baseline_date]),
    [["Barbell_Bench_Press", "2026-11-03"], ["Barbell_Squat", "2026-11-02"]],
  );
  // Counts pass through as counts; no ratio is added anywhere.
  const squat = body.data.gates[1];
  assertEquals([squat.working_sets_done, squat.planned_working_sets], [11, 12]);
  assertEquals(
    Object.keys(squat).filter((k) => /ratio|percent|pct_done|adherence|completion/.test(k)),
    [],
  );
  assertEquals(squat.rpe_drop_at_load, null, "not evaluable stays null");
  assertEquals(body.metadata.counts, { muscles: 2, fatigue_flags: 1, gates: 2, benchmarks: 4 });
});

Deno.test("block_start goes to Postgres as the baseline floor; default is the weeks window", async () => {
  const t = h(FIXTURES);
  await t.run({ block_start: "2026-10-05" });
  const gq = t.calls.find((c) => c.table === "v_strength_gate_inputs")!;
  assertEquals(gq.filters.includes("gte:baseline_date=2026-10-05"), true);
  assertEquals(gq.order.map((o) => o.column), ["exercise_id", "baseline_date", "baseline_session_id"]);

  const d = h(FIXTURES);
  const body = payload(await d.run({}));
  const mq = d.calls.find((c) => c.table === "v_weekly_fractional_sets")!;
  assertEquals(mq.filters.includes(`gte:week_start=${weeksAgo(4)}`), true);
  const dq = d.calls.find((c) => c.table === "v_strength_gate_inputs")!;
  assertEquals(dq.filters.includes(`gte:baseline_date=${weeksAgo(4)}`), true);
  assertEquals([body.metadata.since, body.metadata.block_start], [weeksAgo(4), weeksAgo(4)]);

  const w = h(FIXTURES);
  await w.run({ weeks: 8 });
  assertEquals(
    w.calls[0].filters.includes(`gte:week_start=${weeksAgo(8)}`),
    true,
  );
});

Deno.test("exercise_id narrows flags and gates, never the whole-body muscle view", async () => {
  const t = h(FIXTURES);
  await t.run({ exercise_id: "Barbell_Squat" });
  const byTable = Object.fromEntries(t.calls.map((c) => [c.table, c.filters]));
  assertEquals(byTable.v_weekly_fractional_sets.some((f: string) => f.startsWith("eq:exercise_id")), false);
  assertEquals(byTable.v_strength_fatigue_flags.includes("eq:exercise_id=Barbell_Squat"), true);
  assertEquals(byTable.v_strength_gate_inputs.includes("eq:exercise_id=Barbell_Squat"), true);
});

Deno.test("a malformed block_start is refused by name before any query", async () => {
  for (const bad of ["2026-02-30", "11/01/2026", "soon"]) {
    const t = h(FIXTURES);
    const res = await t.run({ block_start: bad });
    assertEquals(res.isError, true, bad);
    assertStringIncludes(res.content[0].text, "block_start");
    assertEquals(t.calls.length, 0);
  }
});

Deno.test("a view that fails is an error, not a partial status", async () => {
  const t = h(FIXTURES, TEST_USER, {
    errors: { v_strength_fatigue_flags: { message: "boom" } },
  });
  const res = await t.run({});
  assertEquals(res.isError, true);
  assertEquals(res.content[0].text.includes('"gates"'), false);
});

Deno.test("is read-only, and says RPE absence and the counts are never a verdict", () => {
  const t = h();
  assertEquals(t.meta.readOnly, true);
  const d = t.meta.description.toLowerCase();
  assertStringIncludes(d, "never a failure");
  assertStringIncludes(d, "never divide");
  assertStringIncludes(d, "propose");
});

Deno.test("benchmarks: the earliest baseline per lift, kind and load; measured values pass through", async () => {
  const t = h(FIXTURES);
  const body = payload(await t.run({ block_start: "2026-11-01" }));
  assertEquals(
    body.data.benchmarks.map((b: Record<string, unknown>) => [b.exercise_id, b.kind, b.load_kg, b.baseline_date]),
    [
      ["Calf_Raise", "unilateral", 0, "2026-11-02"],
      ["Plank", "hold_time", 0, "2026-11-02"],
      ["Plank", "hold_time", 10, "2026-11-09"],
      ["Pogo", "hop_test", 0, "2026-11-02"],
    ],
    "the 10 kg plank is its own series; the later calf baseline is not picked",
  );
  const plank10 = body.data.benchmarks[2];
  assertEquals([plank10.measure, plank10.improved], ["seconds", null], "nothing after: waits, never false");
  assertEquals(body.data.benchmarks[3].baseline_total, 35, "hop contacts total passes through");
  for (const b of body.data.benchmarks) {
    assertEquals(
      Object.keys(b).filter((k) => /ratio|percent|pct|adherence|rpe|score/.test(k)),
      [],
      "measured values and counts only",
    );
  }
  const bq = t.calls.find((c) => c.table === "v_strength_benchmarks")!;
  assertEquals(bq.filters.includes("gte:baseline_date=2026-11-01"), true);
  assertEquals(
    bq.order.map((o) => o.column),
    ["exercise_id", "kind", "load_kg", "baseline_date", "baseline_session_id"],
  );
});

Deno.test("benchmarks: exercise_id narrows them too", async () => {
  const t = h(FIXTURES);
  await t.run({ exercise_id: "Plank" });
  const bq = t.calls.find((c) => c.table === "v_strength_benchmarks")!;
  assertEquals(bq.filters.includes("eq:exercise_id=Plank"), true);
  assertEquals(bq.filters[0], `eq:user_id=${TEST_USER}`);
});
