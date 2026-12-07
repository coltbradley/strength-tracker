// suggest_trim is a read plus the shared pure proposal (lib/trimSession.ts).
// Pinned here: both reads scoped to the caller, nothing written, and the role
// order (optional, prehab, accessory; never primary, never unspecified).
//
//   deno test --allow-env --allow-net tools/suggest_trim.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerSuggestTrim } from "./suggest_trim.ts";
import { proposeTrim, type TrimRow } from "../lib/trimSession.ts";

const DAY = "22222222-0000-4000-8000-0000000000aa";
const h = (fixtures = {}, owner: string = TEST_USER, opts = {}) =>
  toolHarness(registerSuggestTrim, "suggest_trim", fixtures, owner, undefined, opts);

const row = (position: number, exercise_id: string, role: TrimRow["role"], extra: Partial<TrimRow> = {}): TrimRow => ({
  exercise_id,
  exercise_name: exercise_id.replace(/_/g, " "),
  position,
  sets: 3,
  rest_seconds: 120,
  set_type: "working",
  tracking: "reps",
  superset_group: null,
  section: null,
  role,
  ...extra,
});

// 3 sets x (40 + 120) + 60 setup = 540 s = 9 min per plain entry.
const DAY_ROWS = [
  row(0, "Squat", "primary"),
  row(1, "RDL", "accessory"),
  row(2, "Copenhagen", "prehab"),
  row(3, "Curl", "optional"),
  row(4, "Calf", null),
];

const FIXTURES = {
  planned_workouts: [{ id: DAY, label: "Lower", scheduled_date: "2026-12-08" }],
  v_resolved_prescriptions: DAY_ROWS,
};

Deno.test("reads the day and its prescriptions, both scoped to the caller, and writes nothing", async () => {
  const t = h(FIXTURES);
  const res = await t.run({ planned_workout_id: DAY, minutes: 30 });
  assertEquals(res.isError, undefined);
  assertEquals(t.calls.map((c) => c.table), ["planned_workouts", "v_resolved_prescriptions"]);
  for (const call of t.calls) {
    assertEquals(call.filters[0], `eq:user_id=${TEST_USER}`, call.table);
  }
  assertEquals(t.rpcCalls, [], "no RPC");
  assertEquals(t.meta.readOnly, true);
});

Deno.test("drops optional, then prehab, then accessory; never primary or unspecified", async () => {
  // 5 entries x 9 min = 45. To fit 30: drop Curl (36), Copenhagen (27).
  let body = payload(await h(FIXTURES).run({ planned_workout_id: DAY, minutes: 30 }));
  assertEquals(body.data.estimated_minutes, 45);
  assertEquals(body.data.drop.map((d: { exercise_ids: string[] }) => d.exercise_ids[0]), ["Curl", "Copenhagen"]);
  assertEquals([body.data.minutes_after_trim, body.data.fits], [27, true]);

  // 10 minutes: everything droppable goes; Squat and the unlabelled Calf stay.
  body = payload(await h(FIXTURES).run({ planned_workout_id: DAY, minutes: 10 }));
  assertEquals(body.data.drop.map((d: { exercise_ids: string[] }) => d.exercise_ids[0]), ["Curl", "Copenhagen", "RDL"]);
  assertEquals(body.data.keep.map((d: { exercise_ids: string[] }) => d.exercise_ids[0]), ["Squat", "Calf"]);
  assertEquals([body.data.fits, body.data.shortfall_minutes, body.data.unspecified_kept], [false, 8, 1]);
});

Deno.test("keep_prehab keeps prehab and moves on to accessory", async () => {
  const body = payload(await h(FIXTURES).run({ planned_workout_id: DAY, minutes: 30, keep_prehab: true }));
  assertEquals(body.data.drop.map((d: { exercise_ids: string[] }) => d.exercise_ids[0]), ["Curl", "RDL"]);
});

Deno.test("an unknown day and a draft day are errors, not empty proposals", async () => {
  let res = await h({ planned_workouts: [], v_resolved_prescriptions: [] }).run({ planned_workout_id: DAY, minutes: 30 });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "No planned day");
  res = await h({ ...FIXTURES, v_resolved_prescriptions: [] }).run({ planned_workout_id: DAY, minutes: 30 });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "draft");
});

Deno.test("the description says it writes nothing and never drops primary", () => {
  const d = h().meta.description.toLowerCase();
  assertStringIncludes(d, "writes nothing");
  assertStringIncludes(d, "never drops a 'primary'");
});

Deno.test("proposeTrim: a superset holding a primary lift is never dropped, and a ramp goes whole", () => {
  const rows = [
    row(0, "Bench", "primary", { superset_group: 1 }),
    row(1, "Row", "optional", { superset_group: 1 }),
    row(2, "Fly", "optional", { set_type: "warmup", sets: 1 }),
    row(3, "Fly", "optional"),
  ];
  const p = proposeTrim(rows, 5);
  assertEquals(p.drop.map((d) => [d.exercise_ids, d.sets]), [[["Fly"], 4]], "the Fly ramp as one entry");
  assertEquals(p.keep.map((d) => [d.exercise_ids, d.role, d.superset]), [[["Bench", "Row"], "primary", true]]);
});
