//   deno test --allow-env --allow-net tools/update_planned_workout.test.ts

import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, toolHarness } from "../lib/testing.ts";
import { registerUpdatePlannedWorkout } from "./update_planned_workout.ts";

const DAY = "22222222-0000-4000-8000-000000000001";

const dayFixture = {
  planned_workouts: [
    {
      id: DAY,
      label: "Pull",
      scheduled_date: "2026-09-20",
      is_template: false,
      programs: { id: "p1", name: "Split", confirmed_at: null },
    },
  ],
};

const withRpcError = (error: {
  code: string;
  message: string;
  hint?: string;
}) =>
  toolHarness(
    registerUpdatePlannedWorkout,
    "update_planned_workout",
    dayFixture,
    undefined,
    undefined,
    {
      rpc: {
        replace_planned_workout_prescriptions: () => ({ error }),
      },
    },
  );

Deno.test(
  "MCP-3: an open-session lock (55000) is a ToolError carrying the DB hint",
  async () => {
    const t = withRpcError({
      code: "55000",
      message: "planned workout has an open session",
      hint: "Finish or discard the active session before changing the planned workout.",
    });
    const res = await t.run({ planned_workout_id: DAY, label: "Pull B" });
    assertEquals(res.isError, true);
    const text = res.content[0].text;
    assert(!text.includes("Unexpected server error"), text);
    assertStringIncludes(text, "open session");
    assertStringIncludes(text, "Finish or discard the active session");
  },
);

Deno.test(
  "MCP-3: a trained-history lock (23001) is a ToolError too",
  async () => {
    const t = withRpcError({
      code: "23001",
      message: "planned day is referenced by a session",
      hint: "Keep the planned day intact so any queued sets can sync against it, or edit a future day.",
    });
    const res = await t.run({ planned_workout_id: DAY, label: "Pull B" });
    const text = res.content[0].text;
    assert(!text.includes("Unexpected server error"), text);
    assertStringIncludes(text, "edit a future day");
  },
);

Deno.test(
  "MCP-3: an unrelated rpc error stays a generic server error",
  async () => {
    const t = withRpcError({ code: "XX000", message: "boom" });
    const res = await t.run({ planned_workout_id: DAY, label: "Pull B" });
    assertStringIncludes(res.content[0].text, "Unexpected server error");
  },
);

// --- ST-191: the confirm decision travels into the locked write -------------

const confirmedFixture = {
  planned_workouts: [
    {
      ...dayFixture.planned_workouts[0],
      programs: { id: "p1", name: "Split", confirmed_at: "2026-09-01T00:00:00Z" },
    },
  ],
};

const replaceArgs = (t: ReturnType<typeof toolHarness>) =>
  t.rpcCalls.find((c) => c.name === "replace_planned_workout_prescriptions")!
    .args as Record<string, unknown>;

Deno.test(
  "ST-191: the caller's confirm_change is passed to the replacement, which re-checks it under the lock",
  async () => {
    const draft = toolHarness(registerUpdatePlannedWorkout, "update_planned_workout", dayFixture);
    const r1 = await draft.run({ planned_workout_id: DAY, label: "Pull B" });
    assertEquals(r1.isError, undefined, r1.content[0].text);
    assertEquals(replaceArgs(draft).p_confirm_change, false, "a draft edit says false");

    const live = toolHarness(registerUpdatePlannedWorkout, "update_planned_workout", confirmedFixture);
    const r2 = await live.run({ planned_workout_id: DAY, label: "Pull B", confirm_change: true });
    assertEquals(r2.isError, undefined, r2.content[0].text);
    assertEquals(replaceArgs(live).p_confirm_change, true, "an approved edit says true");
  },
);

Deno.test(
  "ST-191: a confirm that lands between the lookup and the write is a retry instruction, not a server error",
  async () => {
    const t = withRpcError({
      code: "22023",
      message: "confirmed program requires confirm_change",
      hint: "The program is confirmed, so this edit would be live the moment it lands.",
    });
    const res = await t.run({ planned_workout_id: DAY, label: "Pull B" });
    assertEquals(res.isError, true);
    const text = res.content[0].text;
    assert(!text.includes("Unexpected server error"), text);
    assertStringIncludes(text, "was confirmed after this edit was checked");
    assertStringIncludes(text, "Nothing changed");
    assertStringIncludes(text, "confirm_change=true");
  },
);

Deno.test(
  "ST-191: a program deleted between the lookup and the write (42501) is a ToolError",
  async () => {
    const t = withRpcError({ code: "42501", message: "program not found" });
    const res = await t.run({ planned_workout_id: DAY, label: "Pull B" });
    const text = res.content[0].text;
    assert(!text.includes("Unexpected server error"), text);
    assertStringIncludes(text, "program not found");
  },
);

Deno.test(
  "#143: target_rpe reaches the whole-day replacement on every row, null where none was written, and comes back in the result",
  async () => {
    const t = toolHarness(registerUpdatePlannedWorkout, "update_planned_workout", {
      ...dayFixture,
      exercises: [
        { id: "Barbell_Squat", source: "curated", exercise_owners: null },
        { id: "Barbell_Row", source: "curated", exercise_owners: null },
      ],
    });
    const res = await t.run({
      planned_workout_id: DAY,
      prescriptions: [
        { exercise_id: "Barbell_Squat", sets: 3, reps_min: 5, reps_max: 5, target_rpe: 8.5 },
        { exercise_id: "Barbell_Row", sets: 3, reps_min: 8, reps_max: 8 },
      ],
    });
    assertEquals(res.isError, undefined, res.content[0].text);
    const rows = replaceArgs(t).p_rows as Record<string, unknown>[];
    assertEquals(rows.map((r) => r.target_rpe), [8.5, null], "the target, and a null that stays null");
    assertEquals(rows.every((r) => "target_rpe" in r), true, "every row names the key");
    assertEquals(
      payload(res).exercises.map((e: { target_rpe: number | null }) => e.target_rpe),
      [8.5, null],
    );
  },
);

Deno.test(
  "ST-191: the result reports the confirmed state the database saw under the lock",
  async () => {
    // Looked up as a draft; the user approved and a confirm landed before the
    // write, which carried confirm_change=true and so went through.
    const t = toolHarness(
      registerUpdatePlannedWorkout,
      "update_planned_workout",
      dayFixture,
      undefined,
      undefined,
      {
        rpc: {
          replace_planned_workout_prescriptions: () => ({
            data: { planned_workout_id: DAY, program_id: "p1", confirmed: true },
          }),
        },
      },
    );
    const res = await t.run({ planned_workout_id: DAY, label: "Pull B", confirm_change: true });
    assertEquals(res.isError, undefined, res.content[0].text);
    const body = payload(res);
    assertEquals(body.program.confirmed, true);
    assertStringIncludes(body.note, "Live on the user's calendar now");
  },
);
