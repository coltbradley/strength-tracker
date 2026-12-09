//   deno test --allow-env --allow-net tools/repeat_planned_workout.test.ts

import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { toolHarness } from "../lib/testing.ts";
import { payload } from "../lib/testing.ts";
import { registerRepeatPlannedWorkout } from "./repeat_planned_workout.ts";

const DAY = "22222222-0000-4000-8000-000000000001";

const invalidStoredPair = (exercise_id: string) => ({
  exercise_id,
  position: 0,
  sets: 3,
  reps_min: 8,
  reps_max: 8,
  load_kg: null,
  load_pct_tm: null,
  load_entry: null,
  rest_seconds: null,
  notes: null,
  superset_group: 1,
  section: null,
  set_type: "working",
  tracking: "reps",
});

Deno.test(
  "repeat refuses an invalid stored superset before inserting a new day",
  async () => {
    const t = toolHarness(
      registerRepeatPlannedWorkout,
      "repeat_planned_workout",
      {
        planned_workouts: [{
          id: DAY,
          label: "Pull",
          notes: null,
          scheduled_date: "2026-09-20",
          is_template: false,
          programs: {
            id: "33333333-0000-4000-8000-000000000001",
            name: "Four Day Split",
            confirmed_at: null,
          },
          day_index: 2,
        }],
        prescriptions: [
          invalidStoredPair("Barbell_Row"),
          invalidStoredPair("Barbell_Row"),
        ],
        exercises: [{
          id: "Barbell_Row",
          source: "curated",
          exercise_owners: null,
        }],
        sessions: [],
      },
    );

    const result = await t.run({
      planned_workout_id: DAY,
      scheduled_date: "2026-09-23",
    });

    assertEquals(
      t.calls.some((call) => call.table === "planned_workouts" && call.insert),
      false,
      "the invalid stored group must be rejected before creating the repeated day",
    );
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, "two distinct exercises");
  },
);

// The authored pair of a replaced load comes from lib/setLoad.ts, the one
// derivation (byte-identical to the PWA's), not from a hand division. 33 lb a
// side is 29.94 kg total; the old hand-rolled quotient wrote 33.001.
Deno.test(
  "repeat re-derives a replaced load's authored pair through buildSetLoad",
  async () => {
    const NEW_DAY = "22222222-0000-4000-8000-0000000000aa";
    const row = (load_kg: number, entered_load: number) => ({
      exercise_id: "Dumbbell_Row",
      position: 0,
      sets: 3,
      reps_min: 8,
      reps_max: 8,
      load_kg,
      load_pct_tm: null,
      load_entry: "per_side",
      entered_load,
      entered_unit: "lb",
      rest_seconds: null,
      notes: null,
      superset_group: null,
      section: null,
      set_type: "working",
      tracking: "reps",
    });
    const t = toolHarness(
      registerRepeatPlannedWorkout,
      "repeat_planned_workout",
      {
        planned_workouts: [{
          id: NEW_DAY,
          label: "Pull",
          notes: null,
          scheduled_date: "2026-09-20",
          is_template: false,
          programs: {
            id: "33333333-0000-4000-8000-000000000001",
            name: "Four Day Split",
            confirmed_at: null,
          },
          day_index: 2,
        }],
        // 30 lb a side = 27.22 kg total
        prescriptions: [row(27.22, 30)],
        exercises: [{
          id: "Dumbbell_Row",
          source: "curated",
          exercise_owners: null,
        }],
        sessions: [{
          id: "44444444-0000-4000-8000-000000000001",
          planned_workout_id: NEW_DAY,
          started_at: "2026-09-20T10:00:00Z",
          ended_at: null,
          session_rpe: null,
          notes: null,
        }],
        v_session_set_counts: [{
          session_id: "44444444-0000-4000-8000-000000000001",
        }],
        v_live_sets: [{
          id: "55555555-0000-4000-8000-000000000001",
          session_id: "44444444-0000-4000-8000-000000000001",
          exercise_id: "Dumbbell_Row",
          set_index: 0,
          set_type: "working",
          // 33 lb a side, as the PWA stores it
          load_kg: 29.94,
          load_entry: "per_side",
          reps: 8,
          performed_at: "2026-09-20T10:05:00Z",
          entered_load: 33,
          entered_unit: "lb",
        }],
      },
      undefined,
      undefined,
      { rpc: { lookup_plan_creation_receipt: () => ({ data: { found: false } }), repeat_planned_workout_atomic: (args) => ({ data: {
        planned_workout_id: "66666666-0000-4000-8000-000000000001",
        program_id: "33333333-0000-4000-8000-000000000001",
        day_index: 3,
        confirmed: false,
        tool_details: (args as { p_workout: { tool_details: unknown } }).p_workout.tool_details,
        replayed: false,
      } }) } },
    );

    const result = await t.run({
      planned_workout_id: NEW_DAY,
      scheduled_date: "2026-09-27",
      operation_id: "00000000-0000-4000-8000-000000000088",
    });
    assertEquals(result.isError ?? false, false, result.content[0].text);
    const rpc = t.rpcCalls.find((call) => call.name === "repeat_planned_workout_atomic")!;
    const [written] = (rpc.args as { p_prescriptions: Record<string, unknown>[] }).p_prescriptions;
    assertEquals(written.load_kg, 29.94);
    assertEquals(written.load_entry, "per_side");
    assertEquals(written.entered_unit, "lb");
    assertEquals(written.entered_load, 33);
    const firstArgs = rpc.args as Record<string, unknown>;
    assertEquals(firstArgs.p_operation_id, "00000000-0000-4000-8000-000000000088");
    assertEquals(t.calls.some((call) => call.insert !== undefined), false);

    await t.run({
      planned_workout_id: NEW_DAY,
      scheduled_date: "2026-09-27",
      operation_id: "00000000-0000-4000-8000-000000000088",
    });
    const retryArgs = t.rpcCalls.filter((call) => call.name === "repeat_planned_workout_atomic")[1]!.args as Record<string, unknown>;
    assertEquals(retryArgs.p_operation_id, firstArgs.p_operation_id);
    assertEquals(retryArgs.p_workout, firstArgs.p_workout);
    assertEquals(retryArgs.p_prescriptions, firstArgs.p_prescriptions);
  },
);

Deno.test("caller operation receipt replays after source day is deleted", async () => {
  const sourceDays = [{
    id: DAY,
    label: "Pull",
    notes: null,
    scheduled_date: "2026-09-20",
    is_template: false,
    programs: {
      id: "33333333-0000-4000-8000-000000000001",
      name: "Four Day Split",
      confirmed_at: null,
    },
  }];
  const prescriptions = [{
    exercise_id: "Barbell_Row",
    position: 0,
    sets: 3,
    reps_min: 8,
    reps_max: 8,
    load_kg: 40,
    load_pct_tm: null,
    load_entry: null,
    entered_load: null,
    entered_unit: null,
    rest_seconds: null,
    notes: null,
    superset_group: null,
    section: null,
    set_type: "working",
    tracking: "reps",
  }];
  let committed: Record<string, unknown> | null = null;
  const operationId = "00000000-0000-4000-8000-0000000000c1";
  const t = toolHarness(
    registerRepeatPlannedWorkout,
    "repeat_planned_workout",
    {
      planned_workouts: sourceDays,
      prescriptions,
      exercises: [{ id: "Barbell_Row", source: "curated", exercise_owners: null }],
      sessions: [],
      v_session_set_counts: [],
      v_live_sets: [],
    },
    undefined,
    undefined,
    {
      rpc: {
        lookup_plan_creation_receipt: () => ({ data: committed ? { ...committed, found: true } : { found: false } }),
        repeat_planned_workout_atomic: (args) => {
          const value = args as {
            p_workout: { tool_details: Record<string, unknown> };
            p_program_id: string;
          };
          committed = {
            planned_workout_id: "66666666-0000-4000-8000-0000000000c1",
            program_id: value.p_program_id,
            day_index: 3,
            confirmed: false,
            replayed: false,
            tool_details: value.p_workout.tool_details,
          };
          // Model commit followed by a lost response.
          return { error: { message: "response lost after commit" } };
        },
      },
    },
  );

  const first = await t.run({
    planned_workout_id: DAY,
    scheduled_date: "2026-09-27",
    operation_id: operationId,
  });
  assertEquals(first.isError, true);
  assertEquals(committed !== null, true);

  sourceDays.splice(0);
  prescriptions.splice(0);
  const callsBeforeRetry = t.calls.length;
  const retry = await t.run({
    planned_workout_id: DAY,
    scheduled_date: "2026-09-27",
    operation_id: operationId,
  });
  assertEquals(retry.isError ?? false, false, retry.content[0].text);
  assertEquals(payload(retry).replayed, true);
  assertEquals(payload(retry).planned_workout_id, "66666666-0000-4000-8000-0000000000c1");
  assertEquals(t.calls.length, callsBeforeRetry, "receipt hit must precede all source reads");
  const lookup = t.rpcCalls.filter((call) => call.name === "lookup_plan_creation_receipt");
  assertEquals(lookup.length, 2);
  assertEquals((lookup[1]!.args as Record<string, unknown>).p_request, {
    planned_workout_id: DAY,
    scheduled_date: "2026-09-27",
    confirm_change: false,
  });
});

Deno.test(
  "repeat keeps the kg total and drops the authored pair when no typed number reproduces it",
  async () => {
    const DAY2 = "22222222-0000-4000-8000-0000000000bb";
    const t = toolHarness(
      registerRepeatPlannedWorkout,
      "repeat_planned_workout",
      {
        planned_workouts: [{
          id: DAY2,
          label: "Pull",
          notes: null,
          scheduled_date: "2026-09-20",
          is_template: false,
          programs: {
            id: "33333333-0000-4000-8000-000000000001",
            name: "Four Day Split",
            confirmed_at: null,
          },
          day_index: 2,
        }],
        prescriptions: [{
          exercise_id: "Dumbbell_Row",
          position: 0,
          sets: 3,
          reps_min: 8,
          reps_max: 8,
          load_kg: 27.22,
          load_pct_tm: null,
          load_entry: "per_side",
          entered_load: 30,
          entered_unit: "lb",
          rest_seconds: null,
          notes: null,
          superset_group: null,
          section: null,
          set_type: "working",
          tracking: "reps",
        }],
        exercises: [{
          id: "Dumbbell_Row",
          source: "curated",
          exercise_owners: null,
        }],
        sessions: [{
          id: "44444444-0000-4000-8000-000000000002",
          planned_workout_id: DAY2,
          started_at: "2026-09-20T10:00:00Z",
          ended_at: null,
          session_rpe: null,
          notes: null,
        }],
        v_session_set_counts: [{
          session_id: "44444444-0000-4000-8000-000000000002",
        }],
        // a total that is not a one-decimal lb number per side
        v_live_sets: [{
          id: "55555555-0000-4000-8000-000000000002",
          session_id: "44444444-0000-4000-8000-000000000002",
          exercise_id: "Dumbbell_Row",
          set_index: 0,
          set_type: "working",
          load_kg: 30.01,
          load_entry: "total",
          reps: 8,
          performed_at: "2026-09-20T10:05:00Z",
          entered_load: null,
          entered_unit: null,
        }],
      },
      undefined,
      undefined,
      { rpc: { lookup_plan_creation_receipt: () => ({ data: { found: false } }), repeat_planned_workout_atomic: (args) => ({ data: {
        planned_workout_id: "66666666-0000-4000-8000-000000000002",
        program_id: "33333333-0000-4000-8000-000000000001",
        day_index: 3,
        confirmed: false,
        tool_details: (args as { p_workout: { tool_details: unknown } }).p_workout.tool_details,
        replayed: false,
      } }) } },
    );
    const result = await t.run({
      planned_workout_id: DAY2,
      scheduled_date: "2026-09-27",
    });
    assertEquals(result.isError ?? false, false, result.content[0].text);
    const rpc = t.rpcCalls.find((call) => call.name === "repeat_planned_workout_atomic")!;
    const [written] = (rpc.args as { p_prescriptions: Record<string, unknown>[] }).p_prescriptions;
    assertEquals(written.load_kg, 30.01);
    assertEquals(written.entered_load, null);
    assertEquals(written.entered_unit, null);
  },
);

Deno.test("repeat refuses when the bounded session probe cannot prove last time", async () => {
  const sessions = Array.from({ length: 11 }, (_, i) => ({
    id: `empty-${i}`,
    planned_workout_id: DAY,
    started_at: `2026-09-${String(30 - i).padStart(2, "0")}T09:00:00Z`,
    ended_at: null,
    session_rpe: null,
    notes: null,
  }));
  sessions.push({
    id: "older-trained",
    planned_workout_id: DAY,
    started_at: "2026-08-01T09:00:00Z",
    ended_at: null,
    session_rpe: null,
    notes: null,
  });
  const t = toolHarness(
    registerRepeatPlannedWorkout,
    "repeat_planned_workout",
    {
      planned_workouts: [{
        id: DAY,
        label: "Pull",
        notes: null,
        scheduled_date: "2026-09-20",
        is_template: false,
        programs: {
          id: "33333333-0000-4000-8000-000000000001",
          name: "Split",
          confirmed_at: null,
        },
      }],
      prescriptions: [{
        exercise_id: "Barbell_Row",
        position: 0,
        sets: 3,
        reps_min: 8,
        reps_max: 8,
        load_kg: 50,
        load_pct_tm: null,
        load_entry: "total",
        entered_load: null,
        entered_unit: null,
        rest_seconds: null,
        notes: null,
        superset_group: null,
        section: null,
        set_type: "working",
        tracking: "reps",
      }],
      exercises: [{
        id: "Barbell_Row",
        source: "curated",
        exercise_owners: null,
      }],
      sessions,
      v_session_set_counts: [{ session_id: "older-trained" }],
      v_live_sets: [{
        id: "old-set",
        session_id: "older-trained",
        exercise_id: "Barbell_Row",
        set_index: 0,
        set_type: "working",
        load_kg: 80,
        load_entry: "total",
        entered_load: null,
        entered_unit: null,
        reps: 8,
        performed_at: "2026-08-01T09:05:00Z",
      }],
    },
  );
  const result = await t.run({
    planned_workout_id: DAY,
    scheduled_date: "2026-10-01",
  });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "bounded read");
  assertEquals(
    t.calls.some((c) => c.table === "planned_workouts" && c.insert),
    false,
  );
  assertEquals(
    t.calls.some((c) => c.table === "prescriptions" && c.insert),
    false,
  );
});

Deno.test("ST-191: a program confirmed between the check and the repeat is a retry instruction", async () => {
  const SESSION = "44444444-0000-4000-8000-0000000000c1";
  const t = toolHarness(
    registerRepeatPlannedWorkout,
    "repeat_planned_workout",
    {
      // The pre-check sees a draft...
      planned_workouts: [{
        id: DAY,
        label: "Pull",
        notes: null,
        scheduled_date: "2026-09-20",
        is_template: false,
        programs: { id: "33333333-0000-4000-8000-000000000001", name: "Split", confirmed_at: null },
      }],
      prescriptions: [{
        exercise_id: "Barbell_Row", position: 0, sets: 3, reps_min: 8, reps_max: 8,
        load_kg: 50, load_pct_tm: null, load_entry: "total", entered_load: null, entered_unit: null,
        rest_seconds: null, notes: null, superset_group: null, section: null,
        set_type: "working", tracking: "reps",
      }],
      exercises: [{ id: "Barbell_Row", source: "curated", exercise_owners: null }],
      sessions: [{
        id: SESSION, planned_workout_id: DAY, started_at: "2026-09-20T09:00:00Z",
        ended_at: null, session_rpe: null, notes: null,
      }],
      v_session_set_counts: [{ session_id: SESSION }],
      v_live_sets: [{
        id: "55555555-0000-4000-8000-0000000000c1", session_id: SESSION, exercise_id: "Barbell_Row",
        set_index: 0, set_type: "working", load_kg: 52.5, load_entry: "total",
        entered_load: null, entered_unit: null, reps: 8, performed_at: "2026-09-20T09:05:00Z",
      }],
    },
    undefined,
    undefined,
    {
      rpc: {
        lookup_plan_creation_receipt: () => ({ data: { found: false } }),
        // ...and the atomic write, re-checking under the program lock, finds
        // it confirmed.
        repeat_planned_workout_atomic: () => ({
          error: { code: "22023", message: "confirmed program requires confirm_change" },
        }),
      },
    },
  );
  const result = await t.run({ planned_workout_id: DAY, scheduled_date: "2026-09-27" });
  assertEquals(result.isError, true);
  const text = result.content[0].text;
  assertEquals(text.includes("Unexpected server error"), false, text);
  assertStringIncludes(text, "was confirmed after this repeat was checked");
  assertStringIncludes(text, "confirm_change=true");
  const call = t.rpcCalls.find((c) => c.name === "repeat_planned_workout_atomic")!.args as Record<string, unknown>;
  assertEquals(call.p_confirm_change, false, "the decision was passed in");
});

Deno.test("#143: a repeated day carries each prescription's target_rpe forward, and a null stays null", async () => {
  const row = (exercise_id: string, position: number, target_rpe: number | null) => ({
    exercise_id, position, sets: 3, reps_min: 5, reps_max: 5,
    load_kg: 100, load_pct_tm: null, load_entry: "total", entered_load: null, entered_unit: null,
    rest_seconds: null, notes: null, superset_group: null, section: null,
    set_type: "working", tracking: "reps", role: null, target_rpe,
  });
  const t = toolHarness(
    registerRepeatPlannedWorkout,
    "repeat_planned_workout",
    {
      planned_workouts: [{
        id: DAY,
        label: "Lower",
        notes: null,
        scheduled_date: "2026-09-20",
        is_template: false,
        programs: { id: "33333333-0000-4000-8000-000000000001", name: "Split", confirmed_at: null },
      }],
      prescriptions: [row("Barbell_Squat", 0, 8), row("Romanian_Deadlift", 1, null)],
      exercises: [
        { id: "Barbell_Squat", source: "curated", exercise_owners: null },
        { id: "Romanian_Deadlift", source: "curated", exercise_owners: null },
      ],
      sessions: [],
      v_session_set_counts: [],
      v_live_sets: [],
    },
    undefined,
    undefined,
    {
      rpc: {
        lookup_plan_creation_receipt: () => ({ data: { found: false } }),
        repeat_planned_workout_atomic: (args) => ({ data: {
          planned_workout_id: "66666666-0000-4000-8000-0000000000d1",
          program_id: "33333333-0000-4000-8000-000000000001",
          day_index: 3,
          confirmed: false,
          tool_details: (args as { p_workout: { tool_details: unknown } }).p_workout.tool_details,
          replayed: false,
        } }),
      },
    },
  );
  const result = await t.run({ planned_workout_id: DAY, scheduled_date: "2026-09-27" });
  assertEquals(result.isError ?? false, false, result.content[0].text);
  const read = t.calls.find((c) => c.table === "prescriptions")!;
  assertStringIncludes(read.columns, "target_rpe");
  const rpc = t.rpcCalls.find((c) => c.name === "repeat_planned_workout_atomic")!;
  const written = (rpc.args as { p_prescriptions: Record<string, unknown>[] }).p_prescriptions;
  assertEquals(written.map((r) => [r.exercise_id, r.target_rpe]), [["Barbell_Squat", 8], ["Romanian_Deadlift", null]]);
  assertEquals(
    payload(result).exercises.map((e: { target_rpe: number | null }) => e.target_rpe),
    [8, null],
    "the result says what was copied",
  );
});
