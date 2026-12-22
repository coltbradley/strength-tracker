import {
  assertEquals,
  assertRejects,
  assertStringIncludes,
} from "jsr:@std/assert@^1";
import { toolHarness } from "../lib/testing.ts";
import {
  MAX_PROGRAM_WRITE_DAYS,
  MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY,
  MAX_PROGRAM_WRITE_PRESCRIPTIONS_TOTAL,
  programSchema,
  registerUpsertProgram,
} from "./upsert_program.ts";

const prescription = {
  exercise_id: "Barbell_Squat",
  sets: 1,
  reps_min: 1,
  reps_max: 1,
};

const workout = (day_index: number, count = 1) => ({
  day_index,
  prescriptions: Array.from({ length: count }, () => ({ ...prescription })),
});

const program = (workouts: ReturnType<typeof workout>[]) => ({
  name: "Bounded program",
  workouts,
});

Deno.test("BE-024: writer schema accepts all documented per-request limits", () => {
  const workouts = Array.from(
    { length: MAX_PROGRAM_WRITE_DAYS },
    (_, day) => workout(day, day < 118 ? 28 : 27),
  );
  // 118*28 + 248*27 = exactly 10,000 prescriptions.
  assertEquals(
    workouts.reduce((sum, day) => sum + day.prescriptions.length, 0),
    MAX_PROGRAM_WRITE_PRESCRIPTIONS_TOTAL,
  );
  assertEquals(
    workouts[0]!.prescriptions.length <=
      MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY,
    true,
  );
  assertEquals(programSchema.safeParse(program(workouts)).success, true);

  const perDayMaximum = programSchema.safeParse(
    program([workout(0, MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY)]),
  );
  assertEquals(perDayMaximum.success, true);
});

Deno.test("BE-024: more than 366 days or 100 prescriptions per day is rejected before DB", async () => {
  const tooManyDays = toolHarness(registerUpsertProgram, "upsert_program");
  await assertRejects(() =>
    tooManyDays.run({
      program: program(
        Array.from(
          { length: MAX_PROGRAM_WRITE_DAYS + 1 },
          (_, i) => workout(i),
        ),
      ),
    })
  );
  assertEquals(tooManyDays.calls.length, 0);

  const tooManyInOneDay = toolHarness(registerUpsertProgram, "upsert_program");
  await assertRejects(() =>
    tooManyInOneDay.run({
      program: program([
        workout(0, MAX_PROGRAM_WRITE_PRESCRIPTIONS_PER_DAY + 1),
      ]),
    })
  );
  assertEquals(tooManyInOneDay.calls.length, 0);
});

Deno.test("BE-024: total prescription count is bounded before DB even when each day is valid", async () => {
  const t = toolHarness(registerUpsertProgram, "upsert_program");
  const error = await assertRejects(() =>
    t.run({
      program: program(Array.from({ length: 101 }, (_, i) => workout(i, 100))),
    })
  );
  assertEquals(error instanceof Error, true);
  assertStringIncludes((error as Error).message, "maximum is 10000 total");
  assertEquals(t.calls.length, 0);
});

Deno.test("BE-024: upsert description states request caps and preserves long reads", () => {
  const description =
    toolHarness(registerUpsertProgram, "upsert_program").meta.description;
  assertStringIncludes(description, "366 days");
  assertStringIncludes(description, "100 prescriptions per day");
  assertStringIncludes(description, "10000 prescriptions total");
  assertStringIncludes(description, "get_program still pages");
});

Deno.test("BE-018: a valid upsert sends the entire program through one atomic RPC", async () => {
  const operationId = "00000000-0000-4000-8000-000000000099";
  const expected = {
    program_id: "00000000-0000-4000-8000-000000000098",
    name: "Atomic plan",
    confirmed: false,
    added_to_existing: false,
    phase_id: null,
    workouts: 1,
    day_index_map: [{ given: 0, written: 0, planned_workout_id: "00000000-0000-4000-8000-000000000097" }],
    replayed: false,
    replaced_unconfirmed: 0,
  };
  const t = toolHarness(
    registerUpsertProgram,
    "upsert_program",
    { exercises: [{ id: "Barbell_Squat", source: "curated", exercise_owners: null }] },
    undefined,
    undefined,
    { rpc: { write_program_atomic: () => ({ data: expected }) } },
  );
  const request = {
    program: {
      name: "Atomic plan",
      workouts: [{ day_index: 0, scheduled_date: "2026-10-12", prescriptions: [{
        exercise_id: "Barbell_Squat", sets: 3, reps_min: 5, reps_max: 5,
      }] }],
    },
    operation_id: operationId,
  };
  await t.run(request);
  await t.run(request);

  // The guardrails engine is read before each write (ST-97); the write
  // itself is still one atomic RPC per call.
  const writes = t.rpcCalls.filter((call) => call.name !== "guardrail_check_program");
  assertEquals(writes.length, 2);
  assertEquals(writes.map((call) => call.name), ["write_program_atomic", "write_program_atomic"]);
  const first = writes[0]!.args as Record<string, unknown>;
  const second = writes[1]!.args as Record<string, unknown>;
  assertEquals(first.p_operation_id, operationId);
  assertEquals(second.p_operation_id, operationId);
  assertEquals(first.p_program, second.p_program);
  assertEquals(t.calls.some((call) => call.insert !== undefined), false);
});

Deno.test("#143: target_rpe reaches write_program_atomic on every row, null where the coach wrote none, and is shown for review", async () => {
  const t = toolHarness(
    registerUpsertProgram,
    "upsert_program",
    { exercises: [
      { id: "Barbell_Squat", source: "curated", exercise_owners: null },
      { id: "Barbell_Bench_Press", source: "curated", exercise_owners: null },
    ] },
    undefined,
    undefined,
    { rpc: { write_program_atomic: () => ({ data: {
      program_id: "00000000-0000-4000-8000-000000000098", name: "RPE plan", confirmed: false,
      added_to_existing: false, phase_id: null, workouts: 1,
      day_index_map: [{ given: 0, written: 0, planned_workout_id: "00000000-0000-4000-8000-000000000097" }],
      replayed: false, replaced_unconfirmed: 0,
    } }) } },
  );
  const res = await t.run({
    program: {
      name: "RPE plan",
      workouts: [{ day_index: 0, scheduled_date: "2026-10-12", prescriptions: [
        { exercise_id: "Barbell_Squat", sets: 3, reps_min: 5, reps_max: 5, target_rpe: 8 },
        { exercise_id: "Barbell_Bench_Press", sets: 3, reps_min: 8, reps_max: 10 },
      ] }],
    },
  });
  assertEquals(res.isError, undefined, res.content[0].text);
  const write = t.rpcCalls.find((c) => c.name === "write_program_atomic")!.args as {
    p_program: { workouts: { prescriptions: Record<string, unknown>[] }[] };
  };
  const rows = write.p_program.workouts[0]!.prescriptions;
  assertEquals(rows.map((r) => r.target_rpe), [8, null], "the target, and a null that stays null");
  assertEquals(rows.every((r) => "target_rpe" in r), true, "every row names the key (bulk-insert rule)");
  assertStringIncludes(res.content.map((c) => c.text).join("\n"), "| @8 |");

  // Off the half-point scale is refused by the input schema, before the database.
  await assertRejects(() =>
    t.run({
      program: { name: "RPE plan", workouts: [{ day_index: 0, prescriptions: [
        { exercise_id: "Barbell_Squat", sets: 3, reps_min: 5, reps_max: 5, target_rpe: 7.3 },
      ] }] },
    })
  );
  assertEquals(t.rpcCalls.filter((c) => c.name === "write_program_atomic").length, 1, "nothing written for it");
});

Deno.test("ST-191: a phase program confirmed between the check and the append is a retry instruction", async () => {
  const PHASE = "00000000-0000-4000-8000-0000000000f1";
  const t = toolHarness(
    registerUpsertProgram,
    "upsert_program",
    {
      exercises: [{ id: "Barbell_Squat", source: "curated", exercise_owners: null }],
      plan_phases: [{
        id: PHASE,
        name: "Base",
        training_plans: { id: "00000000-0000-4000-8000-0000000000f2", confirmed_at: "2026-09-01T00:00:00Z", superseded_at: null },
      }],
      // The pre-check sees the phase's program as a draft...
      programs: [{ id: "00000000-0000-4000-8000-0000000000f3", name: "Base block", confirmed_at: null }],
    },
    undefined,
    undefined,
    {
      rpc: {
        // ...and write_program_atomic, re-checking under the program lock,
        // finds it confirmed.
        write_program_atomic: () => ({
          error: { code: "22023", message: "confirmed phase program requires confirm_change" },
        }),
      },
    },
  );
  const res = await t.run({
    program: {
      name: "Base block",
      workouts: [{ day_index: 0, scheduled_date: "2026-10-12", prescriptions: [{
        exercise_id: "Barbell_Squat", sets: 3, reps_min: 5, reps_max: 5,
      }] }],
    },
    phase_id: PHASE,
  });
  assertEquals(res.isError, true);
  const text = res.content[0].text;
  assertEquals(text.includes("Unexpected server error"), false, text);
  assertStringIncludes(text, "was confirmed after this write was checked");
  assertStringIncludes(text, "confirm_change=true");
  const write = t.rpcCalls.find((c) => c.name === "write_program_atomic")!.args as Record<string, unknown>;
  assertEquals(write.p_confirm_change, false, "the decision was passed in");
});
