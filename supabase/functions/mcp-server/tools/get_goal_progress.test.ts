//   deno test --allow-env --allow-net tools/get_goal_progress.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetGoalProgress } from "./get_goal_progress.ts";

const h = (fixtures: Record<string, unknown[]> = {}) =>
  toolHarness(registerGetGoalProgress, "get_goal_progress", fixtures);

const goal = (exercise_id: string, exercise_name: string) => ({
  goal_id: `goal-${exercise_id}`,
  exercise_id,
  exercise_name,
  target_e1rm_kg: 150,
  target_date: null,
  recent_best_e1rm_kg: 120,
  alltime_best_e1rm_kg: 125,
  pct_of_target: 80,
});

Deno.test("reads v_goal_progress scoped to the owner", async () => {
  const t = h({ v_goal_progress: [] });
  const body = payload(await t.run({}));
  assertEquals(body, { count: 0, goals: [] });
  assertEquals(t.calls[0].table, "v_goal_progress");
  assertEquals(t.calls[0].filters[0], `eq:user_id=${TEST_USER}`);
});

Deno.test("#98: goals name only exercises this caller can see, never another account's custom lift", async () => {
  // One of the caller's own goals names another account's private exercise
  // (a goal written before 20261001010000). v_goal_progress joins `exercises`
  // with no visibility check, so the view hands back its name.
  const t = h({
    v_goal_progress: [
      goal("Barbell_Squat", "Barbell Squat"),
      goal("My_Lift", "My Lift"),
      goal("Their_Lift", "Their Secret Lift"),
    ],
    exercises: [
      { id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] },
      { id: "My_Lift", name: "My Lift", source: "custom", exercise_owners: [{ user_id: TEST_USER }] },
      { id: "Their_Lift", name: "Their Secret Lift", source: "custom", exercise_owners: [{ user_id: "someone-else" }] },
    ],
  });
  const result = await t.run({});
  const body = payload(result);
  assertEquals(
    body.goals.map((g: { exercise_id: string; exercise_name: string | null }) => [g.exercise_id, g.exercise_name]),
    [["Barbell_Squat", "Barbell Squat"], ["My_Lift", "My Lift"], ["Their_Lift", null]],
  );
  assertEquals(body.count, 3, "the goal is still returned, only unnamed");
  assertEquals(JSON.stringify(result).includes("Their Secret Lift"), false, "the private name is nowhere in the answer");
  const exCall = t.calls.find((c) => c.table === "exercises")!;
  assertStringIncludes(exCall.columns, "exercise_owners(user_id)");
  assertStringIncludes(exCall.columns, "source");
});
