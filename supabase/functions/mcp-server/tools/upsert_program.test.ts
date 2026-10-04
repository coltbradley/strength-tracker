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
