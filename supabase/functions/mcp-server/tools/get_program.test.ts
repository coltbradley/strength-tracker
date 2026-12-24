//   deno test --allow-env --allow-net tools/get_program.test.ts

import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetProgram } from "./get_program.ts";

Deno.test("MCP-13: get_program returns every prescription of a long program (past the 1000-row cap, and 100 day ids per request)", async () => {
  const days = Array.from({ length: 130 }, (_, i) => ({
    id: `d-${i}`,
    day_index: i,
    label: `Day ${i}`,
    scheduled_date: null,
    notes: null,
    plan_note: null,
  }));
  // 130 days x 8 = 1040 rows: more than one PostgREST page.
  const rx = days.flatMap((d) =>
    Array.from({ length: 8 }, (_, p) => ({
      id: `${d.id}-r${p}`,
      planned_workout_id: d.id,
      position: p,
      exercise_id: "Barbell_Squat",
    }))
  );
  const t = toolHarness(registerGetProgram, "get_program", {
    programs: [{
      id: "prog-1",
      name: "Long",
      source_note: null,
      created_at: "2026-01-01T00:00:00Z",
      confirmed_at: "2026-01-01T00:00:00Z",
      phase_id: null,
      training_plan_phases: null,
    }],
    v_plan_workouts: days,
    v_resolved_prescriptions: rx,
  });
  const body = payload(await t.run({}));
  assertEquals(body.metadata.workout_count, 130);
  assertEquals(body.metadata.prescription_count, 1040);
  const rxCalls = t.calls.filter((c) => c.table === "v_resolved_prescriptions");
  for (const c of rxCalls) {
    const f = c.filters.find((x) => x.startsWith("in:"))!;
    assertEquals(f.slice(f.indexOf("=") + 1).split(",").length <= 100, true);
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true);
  }
});

Deno.test("#98: get_program names only exercises this caller can see, and keeps every exercise_id as stored", async () => {
  // One of the caller's own prescriptions names another account's private
  // exercise (a row written before ST-137). v_resolved_prescriptions joins
  // `exercises` with no visibility check, so the view hands back its name.
  const rx = (position: number, exercise_id: string, exercise_name: string) => ({
    id: `rx-${position}`,
    planned_workout_id: "d-1",
    position,
    exercise_id,
    exercise_name,
    set_type: "working",
    sets: 3,
    reps_min: 5,
    reps_max: 5,
  });
  const t = toolHarness(registerGetProgram, "get_program", {
    programs: [{
      id: "prog-1",
      name: "Split",
      source_note: null,
      created_at: "2026-01-01T00:00:00Z",
      confirmed_at: "2026-01-01T00:00:00Z",
      phase_id: null,
      plan_phases: null,
    }],
    v_plan_workouts: [{
      id: "d-1",
      day_index: 0,
      label: "Day 1",
      scheduled_date: "2026-09-16",
      notes: null,
      plan_note: null,
    }],
    v_resolved_prescriptions: [
      rx(0, "Barbell_Squat", "Barbell Squat"),
      rx(1, "My_Lift", "My Lift"),
      rx(2, "Their_Lift", "Their Secret Lift"),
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
    body.data.workouts[0].prescriptions.map((p: { exercise_id: string; exercise_name: string | null }) => [p.exercise_id, p.exercise_name]),
    [["Barbell_Squat", "Barbell Squat"], ["My_Lift", "My Lift"], ["Their_Lift", null]],
  );
  assertEquals(body.metadata.prescription_count, 3, "the row is still returned, only unnamed");
  assertEquals(JSON.stringify(result).includes("Their Secret Lift"), false, "the private name is nowhere in the answer");
  const exCall = t.calls.find((c) => c.table === "exercises")!;
  assertStringIncludes(exCall.columns, "exercise_owners(user_id)");
  assertStringIncludes(exCall.columns, "source");
});

Deno.test("#143: get_program reads target_rpe and returns it as stored, null staying null", async () => {
  const rx = (position: number, target_rpe: number | null) => ({
    id: `rx-${position}`,
    planned_workout_id: "d-1",
    position,
    exercise_id: "Barbell_Squat",
    exercise_name: "Barbell Squat",
    set_type: "working",
    sets: 3,
    reps_min: 5,
    reps_max: 5,
    target_rpe,
  });
  const t = toolHarness(registerGetProgram, "get_program", {
    programs: [{
      id: "prog-1",
      name: "Split",
      source_note: null,
      created_at: "2026-01-01T00:00:00Z",
      confirmed_at: "2026-01-01T00:00:00Z",
      phase_id: null,
      plan_phases: null,
    }],
    v_plan_workouts: [{ id: "d-1", day_index: 0, label: "Day 1", scheduled_date: "2026-09-16", notes: null, plan_note: null }],
    v_resolved_prescriptions: [rx(0, 8), rx(1, null)],
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] }],
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.workouts[0].prescriptions.map((p: { target_rpe: number | null }) => p.target_rpe), [8, null]);
  const rxCall = t.calls.find((c) => c.table === "v_resolved_prescriptions")!;
  assertStringIncludes(rxCall.columns, "target_rpe");
  assertStringIncludes(t.meta.description, "target_rpe");
});
