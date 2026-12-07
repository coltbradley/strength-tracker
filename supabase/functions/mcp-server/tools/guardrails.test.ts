// ST-97: the guardrails engine wired into the tools. The rules themselves are
// proven against Postgres (scripts/guardrail-vectors.test.mjs and the "ST-97"
// checks in scripts/validate-db.mjs); these tests prove each tool asks the
// engine, for the token's owner only, and that a refusal writes nothing.
//
//   deno test --allow-env --allow-net tools/guardrails.test.ts
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerCalculateZones, registerGetGuardrails } from "./guardrails.ts";
import { registerProposeSeason } from "./seasons.ts";
import { registerRepeatPlannedWorkout } from "./repeat_planned_workout.ts";
import { registerUpsertProgram } from "./upsert_program.ts";
import { registerUpdatePlannedWorkout } from "./update_planned_workout.ts";

const SQUAT = { id: "Barbell_Squat", source: "curated", exercise_owners: [] };

const block = (rule: string, tag: string, precedence: number, reason: string, extra = {}) => ({
  rule, tag, precedence, outcome: "block", reason, ...extra,
});
const warn = (rule: string, tag: string, precedence: number, reason: string, extra = {}) => ({
  rule, tag, precedence, outcome: "warn", reason, ...extra,
});

const season = {
  objective: "Spring half",
  phases: [{
    name: "Build", kind: "build", modality: "running", starts_on: "2027-01-04", ends_on: "2027-03-14",
    rules: { target_long_run_km: 40 },
  }],
  events: [{ kind: "race", name: "Spring half", event_on: "2027-03-21", priority: "A", distance_km: 21.1 }],
  goals: [{ kind: "race", priority: "A", label: "Spring half", event_index: 0 }],
};

Deno.test("ST-97 propose_season: a draft the engine refuses is not written, and the reason names the rule", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_season: () => ({
          data: {
            refused: true,
            verdicts: [
              block("taper", "STRONG", 3, "An A race of 21.1 km needs a taper of 7-21 days; this season has none.",
                { phase: "Build" }),
              block("ramp_feasibility", "MODERATE", 2, "40 km from 16 km needs 12 weeks; 9 are available."),
            ],
          },
        }),
      },
    },
  );
  const res = await t.run(season);
  assertEquals(res.isError, true);
  const text = res.content[0].text;
  assertStringIncludes(text, "BLOCK taper [STRONG] (Build)");
  assertStringIncludes(text, "BLOCK ramp_feasibility [MODERATE]");
  assertStringIncludes(text, "you cannot change them");
  assertEquals(t.calls.filter((c) => c.insert !== undefined), [], "nothing written");
  const call = t.rpcCalls.find((c) => c.name === "guardrail_check_season")!;
  const args = call.args as { p_user: string; p_draft: { phases: unknown[]; events: unknown[]; goals: unknown[] } };
  assertEquals(args.p_user, TEST_USER, "evaluated for the token's owner, never a caller-supplied id");
  assertEquals([args.p_draft.phases.length, args.p_draft.events.length, args.p_draft.goals.length], [1, 1, 1]);
});

Deno.test("ST-97 propose_season: warnings ride along with the draft and are not refusals", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_season: () => ({
          data: {
            refused: false,
            verdicts: [warn("novice_ramp", "MODERATE", 6, "Weekly distance rose 44% in two weeks.")],
          },
        }),
      },
    },
  );
  const body = payload(await t.run(season));
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(body.metadata.guardrails.warnings, [
    "WARN novice_ramp [MODERATE]: Weekly distance rose 44% in two weeks.",
  ]);
});

Deno.test("ST-97 guardrails: an engine that answers nothing fails the tool closed, never open", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    undefined,
    { rpc: { guardrail_check_season: () => ({ data: null }) } },
  );
  const res = await t.run(season);
  assertEquals(res.isError, true);
  assertEquals(t.calls.filter((c) => c.insert !== undefined), [], "nothing written");
});

Deno.test("ST-97 red_flag.bone_stress: a referral refusal tells the model to send the athlete to a clinician", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_season: () => ({
          data: {
            refused: true,
            verdicts: [{
              rule: "red_flag.bone_stress", tag: "STRONG", precedence: 1, outcome: "refer",
              reason: "Focal bone tenderness reported: stop running and see a clinician.",
            }],
          },
        }),
      },
    },
  );
  const text = (await t.run(season)).content[0].text;
  assertStringIncludes(text, "REFER red_flag.bone_stress [STRONG]");
  assertStringIncludes(text, "clinician");
  assertStringIncludes(text, "Do not diagnose");
});

const program = (authored_by?: string) => ({
  program: {
    name: "Race week",
    workouts: [
      { day_index: 0, scheduled_date: "2027-03-18", prescriptions: [{ exercise_id: "Barbell_Squat", sets: 5, reps_min: 5, reps_max: 5 }] },
      { day_index: 1, prescriptions: [{ exercise_id: "Barbell_Squat", sets: 9, reps_min: 5, reps_max: 5 }] },
    ],
  },
  ...(authored_by ? { authored_by } : {}),
});

Deno.test("ST-97 concurrent.race_week: upsert_program refuses Claude's heavy race-week legs and writes nothing", async () => {
  const t = toolHarness(
    registerUpsertProgram,
    "upsert_program",
    { exercises: [SQUAT] },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_program: () => ({
          data: {
            refused: true,
            verdicts: [block("concurrent.race_week", "CONVENTION", 3,
              "5 lower-body sets 3 days before the A race; at most 3 maintenance sets in the last 5 days.")],
          },
        }),
      },
    },
  );
  const res = await t.run(program());
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "BLOCK concurrent.race_week");
  assertEquals(t.rpcCalls.map((c) => c.name), ["guardrail_check_program"], "no write RPC");
  const args = t.rpcCalls[0].args as { p_user: string; p_human_coach: boolean; p_days: { scheduled_date: string }[] };
  assertEquals(args.p_user, TEST_USER);
  assertEquals(args.p_human_coach, false, "Claude-authored by default");
  assertEquals(args.p_days.map((d) => d.scheduled_date), ["2027-03-18"], "only dated days are checked");
});

Deno.test("ST-97 concurrent.race_week: a human coach's program is checked as the coach's and written with the warning", async () => {
  const written = {
    program_id: "00000000-0000-4000-8000-000000000098", name: "Race week", confirmed: false,
    added_to_existing: false, phase_id: null, workouts: 2,
    day_index_map: [
      { given: 0, written: 0, planned_workout_id: "00000000-0000-4000-8000-000000000097" },
      { given: 1, written: 1, planned_workout_id: "00000000-0000-4000-8000-000000000096" },
    ],
    replayed: false, replaced_unconfirmed: 0,
  };
  let humanCoach: unknown = null;
  const t = toolHarness(
    registerUpsertProgram,
    "upsert_program",
    { exercises: [SQUAT] },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_program: (a) => {
          humanCoach = (a as { p_human_coach: boolean }).p_human_coach;
          return {
            data: {
              refused: false,
              verdicts: [warn("concurrent.race_week", "CONVENTION", 3, "5 lower-body sets 3 days before the A race.")],
            },
          };
        },
        write_program_atomic: () => ({ data: written }),
      },
    },
  );
  const res = await t.run(program("human_coach"));
  assertEquals(res.isError, undefined);
  assertEquals(humanCoach, true);
  assertStringIncludes(res.content[0].text, "Guardrail warnings");
  assertEquals(payload(res).guardrails.warnings.length, 1);
});

const DAY = "22222222-0000-4000-8000-000000000001";

Deno.test("ST-97 concurrent.race_week: moving a day re-checks its kept exercises on the new date", async () => {
  let checked: unknown = null;
  const t = toolHarness(
    registerUpdatePlannedWorkout,
    "update_planned_workout",
    {
      planned_workouts: [{
        id: DAY, label: "Legs", scheduled_date: "2027-03-10", is_template: false,
        programs: { id: "p1", name: "Split", confirmed_at: null },
      }],
      prescriptions: [{ exercise_id: "Barbell_Squat", sets: 5 }],
    },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_program: (a) => {
          checked = a;
          return { data: { refused: true, verdicts: [block("concurrent.race_week", "CONVENTION", 3, "Too close to the race.")] } };
        },
      },
    },
  );
  const res = await t.run({ planned_workout_id: DAY, scheduled_date: "2027-03-19" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "concurrent.race_week");
  assertEquals(checked, {
    p_user: TEST_USER,
    p_days: [{ scheduled_date: "2027-03-19", prescriptions: [{ exercise_id: "Barbell_Squat", sets: 5 }] }],
    p_human_coach: false,
  });
  assert(!t.rpcCalls.some((c) => c.name === "replace_planned_workout_prescriptions"), "the move is not written");
  const rxRead = t.calls.find((c) => c.table === "prescriptions")!;
  assert(rxRead.filters.some((f) => f.includes(TEST_USER)), "kept exercises read for the owner only");
});

Deno.test("ST-97 update_planned_workout: a rename touches no date or exercise and asks the engine nothing", async () => {
  const t = toolHarness(
    registerUpdatePlannedWorkout,
    "update_planned_workout",
    {
      planned_workouts: [{
        id: DAY, label: "Legs", scheduled_date: "2027-03-10", is_template: false,
        programs: { id: "p1", name: "Split", confirmed_at: null },
      }],
    },
  );
  await t.run({ planned_workout_id: DAY, label: "Legs A" });
  assertEquals(t.rpcCalls.map((c) => c.name), ["replace_planned_workout_prescriptions"]);
});

Deno.test("ST-97 get_guardrails reads the engine for the token's owner only", async () => {
  const t = toolHarness(registerGetGuardrails, "get_guardrails", {}, TEST_USER, undefined, {
    rpc: { guardrail_status: () => ({ data: { safety: { verdicts: [] }, phases: [] } }) },
  });
  const body = payload(await t.run({}));
  assertEquals(t.rpcCalls, [{ name: "guardrail_status", args: { p_user: TEST_USER } }]);
  assertEquals(body.data.phases, []);
  assertStringIncludes(body.metadata.note, "never a percentage");
});

Deno.test("ST-97 zones.power: calculate_zones passes the test to the engine and stores nothing", async () => {
  const t = toolHarness(registerCalculateZones, "calculate_zones", {}, TEST_USER, undefined, {
    rpc: {
      gr_zones_from: () => ({
        data: { anchor: null, zones: block("zones.power", "CONVENTION", 6, "CP efforts come from more than one power source.") },
      }),
    },
  });
  const body = payload(await t.run({ anchor: "power", cp_watts: 280, power_sources: ["stryd", "wrist"] }));
  assertEquals(t.rpcCalls[0].args, { p_input: { anchor: "power", cp_watts: 280, power_sources: ["stryd", "wrist"] } });
  assertEquals(body.data.zones.outcome, "block");
  assertEquals(t.calls.filter((c) => c.insert !== undefined || c.update !== undefined), []);
});

// --- ST-97 review fixes ----------------------------------------------------

Deno.test("ST-97 review: a human coach's program is stored with the claim and the downgraded warnings, for the confirm card", async () => {
  let payloadSeen: { guardrail_review?: { authored_by: string; warnings: { downgraded_from?: string }[] } } | null = null;
  const written = {
    program_id: "00000000-0000-4000-8000-000000000098", name: "Race week", confirmed: false,
    added_to_existing: false, phase_id: null, workouts: 2,
    day_index_map: [
      { given: 0, written: 0, planned_workout_id: "00000000-0000-4000-8000-000000000097" },
      { given: 1, written: 1, planned_workout_id: "00000000-0000-4000-8000-000000000096" },
    ],
    replayed: false, replaced_unconfirmed: 0,
  };
  const t = toolHarness(registerUpsertProgram, "upsert_program", { exercises: [SQUAT] }, TEST_USER, undefined, {
    rpc: {
      guardrail_check_program: () => ({
        data: {
          refused: false,
          verdicts: [warn("concurrent.race_week", "CONVENTION", 3, "5 sets 3 days out.", { downgraded_from: "block" })],
        },
      }),
      write_program_atomic: (a) => {
        payloadSeen = (a as { p_program: typeof payloadSeen }).p_program;
        return { data: written };
      },
    },
  });
  const res = await t.run(program("human_coach"));
  assertEquals(payloadSeen!.guardrail_review!.authored_by, "human_coach");
  assertEquals(payloadSeen!.guardrail_review!.warnings[0].downgraded_from, "block");
  const g = payload(res).guardrails;
  assertEquals([g.authored_by, g.downgraded], ["human_coach", 1]);
  assertStringIncludes(g.note, "attests");
});

Deno.test("ST-97 review: Claude's own program with no warning stores no review", async () => {
  let payloadSeen: Record<string, unknown> | null = null;
  const t = toolHarness(registerUpsertProgram, "upsert_program", { exercises: [SQUAT] }, TEST_USER, undefined, {
    rpc: {
      guardrail_check_program: () => ({ data: { refused: false, verdicts: [] } }),
      write_program_atomic: (a) => {
        payloadSeen = (a as { p_program: Record<string, unknown> }).p_program;
        return {
          data: {
            program_id: "00000000-0000-4000-8000-000000000098", name: "Race week", confirmed: false,
            added_to_existing: false, phase_id: null, workouts: 2, day_index_map: [], replayed: false, replaced_unconfirmed: 0,
          },
        };
      },
    },
  });
  await t.run(program());
  assertEquals("guardrail_review" in payloadSeen!, false);
});

Deno.test("ST-97 repeat_planned_workout: a heavy-leg copy two days before an A race is refused and writes nothing", async () => {
  const SRC = "22222222-0000-4000-8000-000000000001";
  let checked: { p_days: { scheduled_date: string; prescriptions: { exercise_id: string; sets: number }[] }[] } | null = null;
  const t = toolHarness(
    registerRepeatPlannedWorkout,
    "repeat_planned_workout",
    {
      planned_workouts: [{
        id: SRC, label: "Legs", notes: null, scheduled_date: "2027-03-01", is_template: false,
        programs: { id: "33333333-0000-4000-8000-000000000001", name: "Split", confirmed_at: null },
        day_index: 0,
      }],
      prescriptions: [{
        exercise_id: "Barbell_Squat", position: 0, sets: 5, reps_min: 5, reps_max: 5, load_kg: 100, load_pct_tm: null,
        load_entry: "total", rest_seconds: null, notes: null, superset_group: null, section: null, set_type: "working",
        tracking: "reps",
      }],
      exercises: [SQUAT],
      sessions: [],
    },
    TEST_USER,
    undefined,
    {
      rpc: {
        guardrail_check_program: (a) => {
          checked = a as typeof checked;
          return {
            data: {
              refused: true,
              verdicts: [block("concurrent.race_week", "CONVENTION", 3, "5 lower-body sets 2 days before an A race.")],
            },
          };
        },
      },
    },
  );
  const res = await t.run({ planned_workout_id: SRC, scheduled_date: "2027-03-19" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "BLOCK concurrent.race_week");
  assertEquals(checked!.p_days[0].scheduled_date, "2027-03-19");
  assertEquals(checked!.p_days[0].prescriptions[0].exercise_id, "Barbell_Squat");
  assert(!t.rpcCalls.some((c) => c.name === "repeat_planned_workout_atomic" || c.name === "record_program_guardrail_review"),
    "nothing written, nothing recorded");
});

Deno.test("ST-97 phase rules: a mistyped or unknown key is a ToolError naming it, not a Postgres cast error", async () => {
  const t = toolHarness(registerProposeSeason, "propose_season", {});
  const withRules = (rules: Record<string, unknown>) => ({
    ...season,
    phases: [{ ...season.phases[0], rules }],
  });
  const bad = await t.run(withRules({ target_long_run_km: "forty" }));
  assertEquals(bad.isError, true);
  assertStringIncludes(bad.content[0].text, "target_long_run_km");
  const unknown = await t.run(withRules({ long_run: 30 }));
  assertEquals(unknown.isError, true);
  assertStringIncludes(unknown.content[0].text, "'long_run'");
  assertStringIncludes(unknown.content[0].text, "Recognised keys");
  assertEquals(t.rpcCalls.length, 0, "refused before the engine or any write");
});
