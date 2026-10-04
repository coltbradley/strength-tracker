//   deno test --allow-env --allow-net tools/search_exercises.test.ts

import { assertEquals } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerSearchExercises } from "./search_exercises.ts";

Deno.test(
  "MCP-6: a trained variant past the alphabetical cut is ranked in, not dropped",
  async () => {
    const library = Array.from({ length: 30 }, (_, i) => ({
      id: `Press_${String(i).padStart(2, "0")}`,
      name: `Press ${String(i).padStart(2, "0")}`,
      primary_muscles: ["chest"],
      equipment: "barbell",
      mechanic: null,
      category: "strength",
    }));
    const t = toolHarness(registerSearchExercises, "search_exercises", {
      exercise_owners: [],
      exercises: library,
      // The lifter trains the 25th variant alphabetically.
      v_live_sets: [
        { exercise_id: "Press_24", performed_at: "2026-09-30T10:00:00Z" },
      ],
      exercise_notes: [],
      set_notes: [],
    });
    const body = payload(await t.run({ query: "press", limit: 20 }));
    const exCall = t.calls.find((c) => c.table === "exercises")!;
    assertEquals((exCall.limit ?? 0) > 20, true, "ranked before the cut");
    assertEquals(body.count, 20);
    assertEquals(body.exercises[0].id, "Press_24");
    assertEquals(body.exercises[0].logged_sets, 1);
    const trainedCall = t.calls.find((c) => c.table === "v_live_sets")!;
    assertEquals(trainedCall.filters.includes(`eq:user_id=${TEST_USER}`), true);
  },
);

Deno.test("BE-031: a candidate missing from a full trained-history chunk is unknown", async () => {
  const t = toolHarness(registerSearchExercises, "search_exercises", {
    exercise_owners: [],
    exercises: [
      {
        id: "Press_A",
        name: "Press A",
        primary_muscles: [],
        equipment: "barbell",
        mechanic: null,
        category: "strength",
      },
      {
        id: "Press_B",
        name: "Press B",
        primary_muscles: [],
        equipment: "barbell",
        mechanic: null,
        category: "strength",
      },
    ],
    v_live_sets: Array.from({ length: 401 }, (_, i) => ({
      id: `set-${i}`,
      exercise_id: "Press_A",
      performed_at: new Date(Date.UTC(2026, 8, 30 - i)).toISOString(),
    })),
    exercise_notes: [],
    set_notes: [],
  });

  const body = payload(await t.run({ query: "press", limit: 10 }));
  const pressA = body.exercises.find((row: { id: string }) =>
    row.id === "Press_A"
  );
  const pressB = body.exercises.find((row: { id: string }) =>
    row.id === "Press_B"
  );
  assertEquals(pressA.trained, true);
  assertEquals(pressA.logged_sets, 400);
  assertEquals(pressA.logged_sets_complete, false);
  assertEquals(pressB.trained, null);
  assertEquals(pressB.training_history_complete, false);
  assertEquals(body.training_history_complete, false);
  const read = t.calls.find((call) => call.table === "v_live_sets")!;
  assertEquals(read.range, [0, 400]);
  assertEquals(read.filters.includes(`eq:user_id=${TEST_USER}`), true);
});
