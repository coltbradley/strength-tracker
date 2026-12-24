// TP-8 (ST-127): get_training_state. The document itself (what it reads,
// what it withholds, its size and its shape) is proven against Postgres in
// scripts/validate-db.mjs ("TP-8"). Here: the tool asks for the owner only,
// refuses a version it does not know, and drops every entry naming an
// exercise the caller may not see, wherever the document names it, an
// outcome's frozen measures included (#188).
//
//   deno test --allow-env --allow-net tools/training_state.test.ts
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetTrainingState } from "./training_state.ts";
import { exerciseIdsIn, parseTrainingState, withoutHiddenExercises } from "../lib/trainingState.ts";

const OTHER = "00000000-0000-4000-8000-0000000000ff";

const OUTCOMES = [
  {
    proposal_id: "p3", kind: "deload", modality: "strength", evaluated_on: "2026-12-08",
    measures: { e1rm: [{ exercise_id: "secret", before_best_kg: 50, vs_band: "inside" }] },
  },
  {
    proposal_id: "p2", kind: "load_adjustment", modality: "strength", evaluated_on: "2026-12-01",
    measures: { rpe_at_load: [{ exercise_id: "Barbell_Squat", load_kg: 100 }], rep_floor: { during: { reached: 2, sets: 3 } } },
  },
  {
    proposal_id: "p1", kind: "illness_swap", modality: "strength", evaluated_on: "2026-11-20",
    measures: { lifting_sessions: { before: 2, during: 0, after: 1 }, feel: {} },
  },
];

function doc(extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    state_version: 1,
    as_of: "2026-12-09",
    tz: "UTC",
    strength: {
      lifts: [{ exercise_id: "Barbell_Squat", lift: "Barbell Squat" }, { exercise_id: "secret", lift: "Secret" }],
      benchmarks: [{ exercise_id: "secret", kind: "calf_raise" }],
    },
    flags: [{ exercise_id: "secret", flag: "e1rm_down" }, { exercise_id: "Barbell_Squat", flag: "missed_reps" }],
    adaptations: [{ id: "a1", kind: "deload", exercise_id: "secret" }, { id: "a2", kind: "deload" }],
    // #188: the last three outcomes, as stored; one names the private lift
    // deep inside its measures.
    outcomes: OUTCOMES,
    allowed_today: {
      strength: {
        lifts: [
          { exercise_id: "Barbell_Squat", actions: [{ id: "Barbell_Squat.next", load_kg: [100, 102.5] }] },
          { exercise_id: "secret", actions: [{ id: "secret.next", load_kg: [50, 50] }] },
        ],
        not_evaluable: [{ exercise_id: "secret", rule: "progression.unrated" }],
      },
      running: { actions: [{ id: "long_run", max_km: 12 }] },
    },
    evidence: [],
    ...extra,
  };
}

const EXERCISES = [
  { id: "Barbell_Squat", source: "free-exercise-db", exercise_owners: [] },
  { id: "secret", source: "custom", exercise_owners: [{ user_id: OTHER }] },
];

function harness(state: unknown, fail = false) {
  return toolHarness(
    registerGetTrainingState,
    "get_training_state",
    { exercises: EXERCISES },
    TEST_USER,
    { requestId: "t", ephemeral: true },
    { rpc: { coach_state: () => (fail ? { error: { message: "boom" } } : { data: state }) } },
  );
}

Deno.test("TP-8 get_training_state: a read of coach_state for the owner only, the in-app coach included", async () => {
  const t = harness(doc());
  assertEquals([t.meta.readOnly, t.meta.destructive], [true, false]);
  const body = payload(await t.run({}));
  assertEquals(t.rpcCalls, [{ name: "coach_state", args: { p_user: TEST_USER } }]);
  assertEquals(t.calls.map((c) => c.table), ["exercises"], "the library read is the visibility check, nothing else");
  assertEquals(body.data.state_version, 1);
  assertEquals(body.data.allowed_today.running.actions[0].max_km, 12, "numbers pass through untouched");
  assertStringIncludes(body.metadata.note, "choose among allowed_today");
});

Deno.test("TP-8 get_training_state: another account's private lift is dropped wherever it is named", async () => {
  const body = payload(await harness(doc()).run({}));
  const text = JSON.stringify(body.data);
  assert(!text.includes("secret") && !text.includes("Secret"), text);
  assertEquals(body.data.strength.lifts.map((l: { exercise_id: string }) => l.exercise_id), ["Barbell_Squat"]);
  assertEquals(body.data.flags.length, 1);
  assertEquals(body.data.adaptations, [{ id: "a1", kind: "deload" }, { id: "a2", kind: "deload" }]);
  assertEquals(body.data.allowed_today.strength.lifts.length, 1);
  assertEquals(body.data.allowed_today.strength.not_evaluable, []);
  // #188: an outcome naming it anywhere in its measures is dropped whole.
  assertEquals(body.data.outcomes, OUTCOMES.slice(1));
});

Deno.test("#188 get_training_state: outcomes pass as stored; 'none' stays; a list left empty reads 'none'", async () => {
  const shown = payload(await harness(doc({ outcomes: OUTCOMES.slice(1) })).run({}));
  assertEquals(shown.data.outcomes, OUTCOMES.slice(1), "the frozen numbers, untouched");
  const none = payload(await harness(doc({ outcomes: "none" })).run({}));
  assertEquals(none.data.outcomes, "none");
  const onlyHidden = payload(await harness(doc({ outcomes: OUTCOMES.slice(0, 1) })).run({}));
  assertEquals(onlyHidden.data.outcomes, "none", "never an empty list read as nothing happened");
});

Deno.test("#206 get_training_state: not_yet passes as SQL said it, and the reading says what it asks", async () => {
  const notYet = [
    { on: "2026-12-06", track: "strength", phase_id: "ph-1" },
    { on: "2026-12-05", track: "running", phase_id: "ph-2", gates_since: "withheld" },
  ];
  const t = harness(doc({ not_yet: notYet }));
  const body = payload(await t.run({}));
  assertEquals(body.data.not_yet, notYet, "names no exercise: untouched");
  assertEquals(payload(await harness(doc({ not_yet: "none" })).run({})).data.not_yet, "none");
  assertStringIncludes(body.metadata.note, "Do not propose advancing from a listed phase unless they ask to move on");
  assertStringIncludes(t.meta.description, "standing 'Not yet' to moving on from a current phase (not_yet)");
});

Deno.test("#205 get_training_state: fuel passes as coach_fuel said it, and the reading says how to take it", async () => {
  const fuel = {
    long_runs: [
      { on: "2026-12-03", carbs_g: 111, g_per_h: "withheld", gut_0_3: 0 },
      { on: "2026-11-26", carbs_g: "not_reported", g_per_h: "not_reported", gut_0_3: 1 },
    ],
    gut_training: {
      actions: [
        { id: "gut_training.next", move: "up", default: true, bounded_by: ["fuel.gut_training", "ultra.fuelling"], target_g_per_h: 54.5 },
        { id: "gut_training.hold", move: "hold", bounded_by: ["fuel.gut_training"], target_g_per_h: 44.5 },
      ],
      race_on: "2027-01-08", median_n: 3, from_g_per_h: 44.5, last_gut_0_3: 0, ceiling_g_per_h: 90,
    },
  };
  const t = harness(doc({ fuel }));
  const body = payload(await t.run({}));
  assertEquals(body.data.fuel, fuel, "names no exercise: untouched, withheld and not_reported as SQL said them");
  const empty = { long_runs: [], gut_training: "none" };
  assertEquals(payload(await harness(doc({ fuel: empty })).run({})).data.fuel, empty);
  assertStringIncludes(body.metadata.note, "choose gut_training.next or the hold beside it, never another g/h");
  assertStringIncludes(body.metadata.note, "'not_reported' is a blank, never zero");
  assertStringIncludes(body.metadata.note, "get_fuelling");
  assertStringIncludes(t.meta.description, "the gut-training target when one is active (fuel, as get_fuelling returns it)");
});

Deno.test("#179 get_training_state: the 10k and marathon lenses pass as coach_goal_lens says them", async () => {
  // Shapes as coach_goal_lens (20261209232000) returns them beside the goal.
  const ten = {
    goal: { kind: "race", on: "2027-03-01", km: 10, from: "events" },
    lens: "10k",
    protect: ["quality_sessions", "cs_retests"],
    key_sessions: ["intervals_at_cs", "threshold"],
    intensity: "pyramidal",
    strength: "heavy >=80% 1RM 1-2x/wk",
    measures: ["cs", "10k_tt", "heavy_min", "severe_min"],
    rules: ["quality_cap"],
  };
  const marathon = {
    goal: { kind: "race", on: "2027-04-20", km: 42.2, from: "season" },
    lens: "marathon",
    protect: ["long_run_to_3h", "marathon_pace_work"],
    key_sessions: ["long_run_with_mp_blocks", "threshold"],
    intensity: "pyramidal, mostly easy",
    strength: "heavy maintenance",
    measures: ["long_run_min", "heavy_min", "fuel_g_per_h_gut", "decoupling"],
    rules: ["quality_cap", "spike_cap"],
  };
  for (const lens of [ten, marathon]) {
    const body = payload(await harness(doc({ goal_lens: lens })).run({}));
    assertEquals(body.data.goal_lens, lens, `${lens.lens}: names no exercise, untouched`);
  }
});

Deno.test("TP-8 get_training_state: an unknown version or a failed read is an error, never a guessed document", async () => {
  for (const [state, fail] of [[doc({ state_version: 2 }), false], [null, false], [doc(), true]] as const) {
    const res = await harness(state, fail).run({});
    assertEquals(res.isError, true, JSON.stringify(res));
  }
});

Deno.test("TP-8 trainingState helpers: ids from every place, and the input is never mutated", () => {
  const state = parseTrainingState(doc());
  assertEquals(exerciseIdsIn(state).sort(), ["Barbell_Squat", "secret"]);
  // #188: an id only an outcome's measures name is found too.
  const deep = parseTrainingState({
    state_version: 1, as_of: "2026-12-09", tz: "UTC",
    outcomes: [{ proposal_id: "p", measures: { e1rm: [{ exercise_id: "only_here" }] } }],
  });
  assertEquals(exerciseIdsIn(deep), ["only_here"]);
  const before = JSON.stringify(state);
  withoutHiddenExercises(state, (id) => id === "secret");
  assertEquals(JSON.stringify(state), before);
  // A truncated or unknown section is a string and passes through.
  const cut = withoutHiddenExercises(
    parseTrainingState(doc({ strength: "truncated", flags: "truncated", outcomes: "truncated" })),
    () => true,
  );
  assertEquals([cut.strength, cut.flags, cut.outcomes], ["truncated", "truncated", "truncated"]);
});
