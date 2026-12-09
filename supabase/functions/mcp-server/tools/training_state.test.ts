// TP-8 (ST-127): get_training_state. The document itself (what it reads,
// what it withholds, its size and its shape) is proven against Postgres in
// scripts/validate-db.mjs ("TP-8"). Here: the tool asks for the owner only,
// refuses a version it does not know, and drops every entry naming an
// exercise the caller may not see, wherever the document names it.
//
//   deno test --allow-env --allow-net tools/training_state.test.ts
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetTrainingState } from "./training_state.ts";
import { exerciseIdsIn, parseTrainingState, withoutHiddenExercises } from "../lib/trainingState.ts";

const OTHER = "00000000-0000-4000-8000-0000000000ff";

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
  const before = JSON.stringify(state);
  withoutHiddenExercises(state, (id) => id === "secret");
  assertEquals(JSON.stringify(state), before);
  // A truncated or unknown section is a string and passes through.
  const cut = withoutHiddenExercises(parseTrainingState(doc({ strength: "truncated", flags: "truncated" })), () => true);
  assertEquals([cut.strength, cut.flags], ["truncated", "truncated"]);
});
