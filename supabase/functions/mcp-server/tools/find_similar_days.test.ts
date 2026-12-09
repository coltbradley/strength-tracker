//   deno test --allow-env --allow-net tools/find_similar_days.test.ts

import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerFindSimilarDays } from "./find_similar_days.ts";

Deno.test("MCP-4: find_similar_days chunks its day-id reads and still matches across chunks", async () => {
  const days = Array.from({ length: 250 }, (_, i) => ({
    id: `d-${i}`,
    program_id: "prog-1",
    day_index: i,
    label: `Day ${i}`,
    scheduled_date: null,
    notes: null,
    exercise_count: 1,
  }));
  const t = toolHarness(registerFindSimilarDays, "find_similar_days", {
    v_plan_workouts: days,
    // The match lives in the LAST chunk, so a read that dropped later chunks
    // would find nothing.
    prescriptions: [{
      planned_workout_id: "d-249",
      exercise_id: "Barbell_Squat",
      position: 0,
    }],
    programs: [{ id: "prog-1", name: "Split", confirmed_at: null }],
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat" }],
    sessions: [],
  });
  const body = payload(await t.run({ exercise_ids: ["Barbell_Squat"] }));
  assertEquals(body.data.matches.length, 1);
  assertEquals(body.data.matches[0].planned_workout_id, "d-249");
  const rxCalls = t.calls.filter((c) => c.table === "prescriptions");
  assertEquals(rxCalls.length, 3);
  for (const c of rxCalls) {
    const f = c.filters.find((x) => x.startsWith("in:"))!;
    assertEquals(f.slice(f.indexOf("=") + 1).split(",").length <= 100, true);
  }
});

Deno.test("trained matches outrank recent clones before the output limit", async () => {
  const days = Array.from({ length: 7 }, (_, i) => ({
    id: `d-${i}`,
    program_id: "prog-1",
    day_index: 7 - i,
    label: `Day ${i}`,
    scheduled_date: `2026-09-${String(30 - i).padStart(2, "0")}`,
    notes: null,
    exercise_count: 1,
  }));
  const t = toolHarness(registerFindSimilarDays, "find_similar_days", {
    v_plan_workouts: days,
    prescriptions: days.map((d) => ({
      planned_workout_id: d.id,
      exercise_id: "Barbell_Squat",
      position: 0,
    })),
    programs: [{ id: "prog-1", name: "Split", confirmed_at: null }],
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat" }],
    sessions: [{
      id: "trained-session",
      planned_workout_id: "d-6",
      started_at: "2026-09-01T09:00:00Z",
      ended_at: null,
      session_rpe: null,
      notes: null,
    }],
    v_session_set_counts: [{ session_id: "trained-session" }],
    v_live_sets: [{
      id: "trained-set",
      session_id: "trained-session",
      exercise_id: "Barbell_Squat",
      set_index: 0,
      set_type: "working",
      load_kg: 100,
      load_entry: "total",
      entered_load: null,
      entered_unit: null,
      reps: 5,
      performed_at: "2026-09-01T09:05:00Z",
    }],
  });
  const body = payload(
    await t.run({ exercise_ids: ["Barbell_Squat"], limit: 1 }),
  );
  assertEquals(body.data.matches[0].planned_workout_id, "d-6");
  assertEquals(body.data.matches[0].last_time_status, "trained");
  assertEquals(body.metadata.matches_truncated, true);
  assertEquals(body.metadata.total_matches, 7);
});

Deno.test("a match outside the 300-day scan is not called new", async () => {
  const days = Array.from({ length: 301 }, (_, i) => ({
    id: `d-${i}`,
    program_id: "prog-1",
    day_index: 301 - i,
    label: `Day ${i}`,
    scheduled_date: `2026-09-${String(30 - (i % 30)).padStart(2, "0")}`,
    notes: null,
    exercise_count: 1,
  }));
  const t = toolHarness(registerFindSimilarDays, "find_similar_days", {
    v_plan_workouts: days,
    prescriptions: [{
      planned_workout_id: "d-300",
      exercise_id: "Barbell_Squat",
      position: 0,
    }],
  });
  const body = payload(await t.run({ exercise_ids: ["Barbell_Squat"] }));
  assertEquals(body.data.matches.length, 0);
  assertEquals(body.metadata.days_truncated, true);
  assertEquals(body.metadata.note.includes("Older days may still match"), true);
});

Deno.test("#98: find_similar_days names only exercises this caller can see, never another account's custom lift", async () => {
  const t = toolHarness(registerFindSimilarDays, "find_similar_days", {
    v_plan_workouts: [{
      id: "d-1",
      program_id: "prog-1",
      day_index: 0,
      label: "Day 1",
      scheduled_date: "2026-09-16",
      notes: null,
      exercise_count: 3,
    }],
    // One of the caller's own planned days names another account's private
    // exercise: a row written before ST-137, or by a path that skipped
    // requireExercise.
    prescriptions: [
      { planned_workout_id: "d-1", exercise_id: "Barbell_Squat", position: 0 },
      { planned_workout_id: "d-1", exercise_id: "My_Lift", position: 1 },
      { planned_workout_id: "d-1", exercise_id: "Their_Lift", position: 2 },
    ],
    programs: [{ id: "prog-1", name: "Split", confirmed_at: null }],
    exercises: [
      { id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] },
      { id: "My_Lift", name: "My Lift", source: "custom", exercise_owners: [{ user_id: TEST_USER }] },
      { id: "Their_Lift", name: "Their Secret Lift", source: "custom", exercise_owners: [{ user_id: "someone-else" }] },
    ],
    sessions: [{
      id: "trained-session",
      planned_workout_id: "d-1",
      started_at: "2026-09-16T09:00:00Z",
      ended_at: "2026-09-16T10:00:00Z",
      session_rpe: null,
      notes: null,
    }],
    v_session_set_counts: [{ session_id: "trained-session" }],
    v_live_sets: ["Barbell_Squat", "My_Lift", "Their_Lift"].map((exercise_id, i) => ({
      id: `set-${i}`,
      session_id: "trained-session",
      exercise_id,
      set_index: i,
      set_type: "working",
      load_kg: 100,
      load_entry: "total",
      entered_load: null,
      entered_unit: null,
      reps: 5,
      performed_at: `2026-09-16T09:0${i}:00Z`,
    })),
  });
  const result = await t.run({ exercise_ids: ["Barbell_Squat", "My_Lift", "Their_Lift"] });
  const body = payload(result);
  const pairs = (list: { exercise_id: string; exercise_name: string | null }[]) =>
    list.map((e) => [e.exercise_id, e.exercise_name]);
  const expected = [["Barbell_Squat", "Barbell Squat"], ["My_Lift", "My Lift"], ["Their_Lift", null]];
  assertEquals(pairs(body.data.matches[0].planned_order), expected);
  assertEquals(pairs(body.data.matches[0].last_time.performed_order), expected);
  assertEquals(JSON.stringify(result).includes("Their Secret Lift"), false, "the private name is nowhere in the answer");
  for (const c of t.calls.filter((c) => c.table === "exercises")) {
    assertStringIncludes(c.columns, "exercise_owners(user_id)");
    assertStringIncludes(c.columns, "source");
  }
});
