import {
  assertEquals,
  assertRejects,
  assertStringIncludes,
} from "jsr:@std/assert@^1";
import { TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerSetGoal } from "./set_goal.ts";

const exercise = {
  id: "Barbell_Squat",
  name: "Barbell Squat",
  source: "free-exercise-db",
  exercise_owners: null,
};

Deno.test("BE-023: set_goal accepts numeric(6,2) boundaries and rejects overflow or rounding", async () => {
  for (
    const target of [
      0,
      0.001,
      1.234,
      10000,
      Number.POSITIVE_INFINITY,
      Number.NaN,
    ]
  ) {
    const t = toolHarness(registerSetGoal, "set_goal", {
      exercises: [exercise],
    }, TEST_USER);
    await assertRejects(() =>
      t.run({ exercise_id: exercise.id, target_e1rm_kg: target })
    );
    assertEquals(
      t.calls.length,
      0,
      `invalid target ${target} is rejected before DB access`,
    );
  }

  for (const target of [0.01, 2.55, 21.25, 9999.99]) {
    const t = toolHarness(registerSetGoal, "set_goal", {
      exercises: [exercise],
      goals: [{ id: "goal", target_e1rm_kg: target, target_date: null }],
    }, TEST_USER);
    const result = await t.run({
      exercise_id: exercise.id,
      target_e1rm_kg: target,
    });
    assertEquals(result.isError, undefined);
    const upsert = t.calls.find((call) => call.table === "goals" && call.insert)
      ?.insert as Record<string, unknown>;
    assertEquals(upsert.target_e1rm_kg, target);
  }
});

Deno.test("BE-023: set_goal rejects an impossible calendar date before reading or writing", async () => {
  const t = toolHarness(
    registerSetGoal,
    "set_goal",
    { exercises: [exercise] },
    TEST_USER,
  );
  const result = await t.run({
    exercise_id: exercise.id,
    target_e1rm_kg: 100,
    target_date: "2026-02-30",
  });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0]!.text, "target_date");
  assertEquals(t.calls.length, 0);
});
