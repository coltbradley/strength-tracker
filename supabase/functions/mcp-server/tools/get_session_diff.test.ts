//   deno test --allow-env --allow-net tools/get_session_diff.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetSessionDiff } from "./get_session_diff.ts";

const SESSION_ID = "44444444-0000-4000-8000-000000000001";
const RX_SQUAT = "33333333-0000-4000-8000-000000000001"; // prescribed working
const RX_WARMUP = "33333333-0000-4000-8000-000000000002"; // prescribed warmup

const h = (fixtures = {}) =>
  toolHarness(registerGetSessionDiff, "get_session_diff", fixtures);

const baseFixtures = (): Record<string, unknown[]> => ({
  sessions: [
    {
      id: SESSION_ID,
      planned_workout_id: "22222222-0000-4000-8000-000000000001",
    },
  ],
  prescriptions: [
    {
      id: RX_SQUAT,
      exercise_id: "Barbell_Squat",
      set_type: "working",
      reps_min: 5,
      reps_max: 5,
    },
    {
      id: RX_WARMUP,
      exercise_id: "Barbell_Squat",
      set_type: "warmup",
      reps_min: 8,
      reps_max: 10,
    },
  ],
  exercises: [
    { id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] },
  ],
  v_live_sets: [],
  v_adherence: [],
  session_skips: [],
  v_prescriptions_not_logged: [],
});

Deno.test(
  "unknown or foreign session_id is a ToolError naming get_recent_sessions",
  async () => {
    const t = h({ sessions: [] });
    const result = await t.run({ session_id: SESSION_ID });
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, "get_recent_sessions");
  },
);

Deno.test("a session with no plan returns every set as unplanned", async () => {
  const t = h({
    sessions: [{ id: SESSION_ID, planned_workout_id: null }],
    v_live_sets: [
      {
        id: "s1",
        exercise_id: "Barbell_Squat",
        prescription_id: null,
        set_index: 0,
        set_type: "working",
        load_kg: 100,
        reps: 5,
        performed_at: "2026-09-16T10:00:00Z",
      },
    ],
    v_adherence: [],
    session_skips: [],
    v_prescriptions_not_logged: [],
  });
  const body = payload(await t.run({ session_id: SESSION_ID }));
  assertEquals(body.data.had_plan, false);
  assertEquals(body.data.prescriptions, []);
  assertEquals(body.data.unplanned_sets.length, 1);
  assertEquals(body.data.unplanned_sets[0].exercise_id, "Barbell_Squat");
});

Deno.test(
  "a swapped exercise is reported against the prescription that named the original",
  async () => {
    const f = baseFixtures();
    f.v_live_sets = [
      {
        id: "s1",
        exercise_id: "Leg_Press",
        prescription_id: RX_SQUAT,
        set_index: 0,
        set_type: "working",
        load_kg: 150,
        reps: 5,
        performed_at: "2026-09-16T10:00:00Z",
      },
    ];
    const t = h(f);
    const body = payload(await t.run({ session_id: SESSION_ID }));
    const squat = body.data.prescriptions.find(
      (p: any) => p.prescription_id === RX_SQUAT,
    );
    assertEquals(squat.exercise_swapped, { to_exercise_id: "Leg_Press" });
    assertEquals(squat.performed, true);
  },
);

Deno.test(
  "a warmup prescription logged as working is taken_as_working",
  async () => {
    const f = baseFixtures();
    f.v_live_sets = [
      {
        id: "s1",
        exercise_id: "Barbell_Squat",
        prescription_id: RX_WARMUP,
        set_index: 0,
        set_type: "working",
        load_kg: 60,
        reps: 10,
        performed_at: "2026-09-16T10:00:00Z",
      },
    ];
    const t = h(f);
    const body = payload(await t.run({ session_id: SESSION_ID }));
    const warmup = body.data.prescriptions.find(
      (p: any) => p.prescription_id === RX_WARMUP,
    );
    assertEquals(warmup.taken_as_working, true);
    assertEquals(warmup.taken_as_warmup, false);
  },
);

Deno.test(
  "a working prescription logged only as warmup is taken_as_warmup",
  async () => {
    const f = baseFixtures();
    f.v_live_sets = [
      {
        id: "s1",
        exercise_id: "Barbell_Squat",
        prescription_id: RX_SQUAT,
        set_index: 0,
        set_type: "warmup",
        load_kg: 60,
        reps: 10,
        performed_at: "2026-09-16T10:00:00Z",
      },
    ];
    const t = h(f);
    const body = payload(await t.run({ session_id: SESSION_ID }));
    const squat = body.data.prescriptions.find(
      (p: any) => p.prescription_id === RX_SQUAT,
    );
    assertEquals(squat.taken_as_warmup, true);
    assertEquals(squat.sets, [], "the warmup set carries no load/rep delta");
  },
);

Deno.test(
  "working sets carry the load/rep delta from v_adherence, joined by set_id",
  async () => {
    const f = baseFixtures();
    f.v_live_sets = [
      {
        id: "s1",
        exercise_id: "Barbell_Squat",
        prescription_id: RX_SQUAT,
        set_index: 0,
        set_type: "working",
        load_kg: 120,
        reps: 4,
        performed_at: "2026-09-16T10:00:00Z",
      },
    ];
    f.v_adherence = [
      {
        set_id: "s1",
        prescription_id: RX_SQUAT,
        actual_load_kg: 120,
        actual_reps: 4,
        prescribed_load_kg: 120,
        load_delta_kg: 0,
        rep_outcome: "missed",
      },
    ];
    const t = h(f);
    const body = payload(await t.run({ session_id: SESSION_ID }));
    const squat = body.data.prescriptions.find(
      (p: any) => p.prescription_id === RX_SQUAT,
    );
    assertEquals(squat.sets, [
      {
        set_id: "s1",
        load_kg: 120,
        reps: 4,
        prescribed_load_kg: 120,
        load_delta_kg: 0,
        rep_outcome: "missed",
      },
    ]);
  },
);

Deno.test("skips are returned as recorded, with reasons", async () => {
  const f = baseFixtures();
  f.session_skips = [
    {
      exercise_id: "Barbell_Deadlift",
      prescription_id: null,
      scope: "exercise",
      reason: "Equipment taken",
    },
  ];
  const t = h(f);
  const body = payload(await t.run({ session_id: SESSION_ID }));
  assertEquals(body.data.skips, f.session_skips);
});

Deno.test("#98: prescriptions name only exercises this caller can see, never another account's custom lift", async () => {
  const f = baseFixtures();
  // One of the caller's own prescriptions names another account's private
  // exercise (a row written before ST-137). Each row also carries what the
  // old `exercises(name)` embed returned, so a reader that trusts it fails.
  const rx = (id: string, exercise_id: string, name: string) => ({
    id,
    exercise_id,
    set_type: "working",
    reps_min: 5,
    reps_max: 5,
    exercises: { name },
  });
  f.prescriptions = [
    rx("33333333-0000-4000-8000-0000000000a1", "Barbell_Squat", "Barbell Squat"),
    rx("33333333-0000-4000-8000-0000000000a2", "My_Lift", "My Lift"),
    rx("33333333-0000-4000-8000-0000000000a3", "Their_Lift", "Their Secret Lift"),
  ];
  f.exercises = [
    { id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] },
    { id: "My_Lift", name: "My Lift", source: "custom", exercise_owners: [{ user_id: TEST_USER }] },
    { id: "Their_Lift", name: "Their Secret Lift", source: "custom", exercise_owners: [{ user_id: "someone-else" }] },
  ];
  const t = h(f);
  const result = await t.run({ session_id: SESSION_ID });
  const body = payload(result);
  assertEquals(
    body.data.prescriptions.map((p: { exercise_id: string; exercise_name: string | null }) => [p.exercise_id, p.exercise_name]),
    [["Barbell_Squat", "Barbell Squat"], ["My_Lift", "My Lift"], ["Their_Lift", null]],
  );
  assertEquals(JSON.stringify(result).includes("Their Secret Lift"), false, "the private name is nowhere in the answer");
  const exCall = t.calls.find((c) => c.table === "exercises")!;
  assertStringIncludes(exCall.columns, "exercise_owners(user_id)");
  assertStringIncludes(exCall.columns, "source");
});

Deno.test("every read is scoped to the owner", async () => {
  const t = h(baseFixtures());
  await t.run({ session_id: SESSION_ID });
  for (const call of t.calls) {
    if (
      call.table === "sessions" ||
      call.table === "prescriptions" ||
      call.table === "v_live_sets" ||
      call.table === "v_adherence" ||
      call.table === "session_skips"
    ) {
      assertEquals(
        call.filters.some((f) => f === `eq:user_id=${TEST_USER}`),
        true,
        `${call.table} was not scoped by owner`,
      );
    }
  }
});

Deno.test(
  "the description frames the output as change, not a completion score",
  () => {
    const d = h().meta.description.toLowerCase();
    assertStringIncludes(d, "what changed");
    assertStringIncludes(d, "never");
  },
);

Deno.test("is read-only", () => {
  assertEquals(h().meta.readOnly, true);
});

Deno.test("ST-80 not_logged marks only the prescriptions the view names, owner-scoped", async () => {
  const f = baseFixtures();
  f.v_prescriptions_not_logged = [{ prescription_id: RX_SQUAT }];
  const t = h(f);
  const body = payload(await t.run({ session_id: SESSION_ID }));
  assertEquals(body.data.prescriptions.map((p: any) => [p.prescription_id, p.not_logged]), [[RX_SQUAT, true], [RX_WARMUP, false]]);
  const call = t.calls.find((c) => c.table === "v_prescriptions_not_logged")!;
  assertEquals(call.filters.includes(`eq:user_id=${TEST_USER}`), true);
});
