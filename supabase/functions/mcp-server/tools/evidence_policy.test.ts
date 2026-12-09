// TP-13 (ST-132): the evidence policy wired into the tools. Spec section 7:
// "Every rule in tool output and in `evidence` carries {tag, source,
// population, risk}." The labels themselves are proven against Postgres
// (scripts/guardrail-vectors.test.mjs, validate-db "TP-13"); these tests prove
// each tool passes the engine's evidence on, freezes it where it writes a
// snapshot, and never lets the model type a label itself.
//
//   deno test --allow-env --allow-net tools/evidence_policy.test.ts
import { assert, assertEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert@^1";
import { FAKE_RULE_EVIDENCE, payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { describeEvidence, evidenceByRule, readRuleEvidence } from "../lib/evidence.ts";
import { guardrailSummary } from "../lib/guardrails.ts";
import { freezeEvidence } from "../lib/adaptation.ts";
import { fakeDb } from "../lib/testing.ts";
import { registerGetGuardrails } from "./guardrails.ts";
import { registerProposePhaseChange, registerProposeSeason } from "./seasons.ts";
import { registerUpsertProgram } from "./upsert_program.ts";
import { registerGetAdaptationEvidence, registerProposeDeload } from "./adaptation.ts";
import { registerCoachObservations } from "./coach_observations.ts";

const TAPER = {
  tag: "STRONG",
  source: "Bosquet 2007; Wang 2023",
  population: "Trained endurance athletes, 5k to marathon; meta-analyses",
  risk: "race",
};
const NOVICE = {
  tag: "MODERATE",
  source: "Nielsen 2014",
  population: "Novice runners; one prospective cohort",
  risk: "tissue",
};
const RACE_WEEK = {
  tag: "CONVENTION",
  source: "research.md maintenance floor",
  population: "Not studied; maintenance practice before an A race",
  risk: "race",
};

const verdict = (rule: string, outcome: string, evidence: Record<string, string>, extra = {}) => ({
  rule, tag: evidence.tag, precedence: 3, outcome, reason: `${rule} said so.`, evidence, ...extra,
});

const SQUAT = { id: "Barbell_Squat", source: "curated", exercise_owners: [] };
const season = {
  objective: "Spring half",
  phases: [{
    name: "Build", kind: "build", modality: "running", starts_on: "2027-01-04", ends_on: "2027-03-14",
    rules: { target_long_run_km: 18 },
  }],
  events: [{ kind: "race", name: "Spring half", event_on: "2027-03-21", priority: "A", distance_km: 21.1 }],
  goals: [{ kind: "race", priority: "A", label: "Spring half", event_index: 0 }],
};

// --- lib/evidence.ts (pure) ----------------------------------------------------

Deno.test("TP-13 evidenceByRule: one entry per rule, first verdict wins, verdicts without evidence skipped", () => {
  assertEquals(
    evidenceByRule([
      { rule: "taper", evidence: TAPER },
      { rule: "taper", evidence: { ...TAPER, risk: "fitness" } },
      { rule: "novice_ramp" },
      { rule: "spike_cap", evidence: null },
    ]),
    { taper: TAPER },
  );
});

Deno.test("TP-13 describeEvidence names all four", () => {
  assertEquals(
    describeEvidence("taper", TAPER),
    "taper: STRONG; source Bosquet 2007; Wang 2023; population Trained endurance athletes, 5k to marathon; meta-analyses; risk race",
  );
});

Deno.test("TP-13 readRuleEvidence asks the catalogue once, de-duplicated, and skips the call for none", async () => {
  const { db } = fakeDb();
  const calls: unknown[] = [];
  const spy = {
    ...db,
    client: {
      ...db.client,
      rpc: (name: string, args: unknown) => {
        calls.push({ name, args });
        return db.client.rpc(name, args);
      },
    },
  } as typeof db;
  assertEquals(await readRuleEvidence(spy, []), []);
  assertEquals(calls.length, 0);
  const got = await readRuleEvidence(spy, ["taper", "taper", "spike_cap"]);
  assertEquals(calls, [{ name: "guardrail_rules_evidence", args: { p_rules: ["taper", "spike_cap"] } }]);
  assertEquals(got.map((r) => r.rule), ["taper", "spike_cap"]);
});

Deno.test("TP-13 readRuleEvidence: a failed read is an error, never an empty label", async () => {
  const { db } = fakeDb({}, { rpc: { guardrail_rules_evidence: () => ({ data: null }) } });
  await assertRejects(() => readRuleEvidence(db, ["taper"]), Error, "rule evidence");
});

// --- guardrail verdicts in tool output ------------------------------------------

Deno.test("TP-13 guardrailSummary: each warned rule's evidence rides beside the warning strings", () => {
  const s = guardrailSummary({
    refused: false,
    verdicts: [verdict("novice_ramp", "warn", NOVICE)] as never,
  });
  assertEquals(s.warnings, ["WARN novice_ramp [MODERATE]: novice_ramp said so."]);
  assertEquals(s.evidence, { novice_ramp: NOVICE });
  assertEquals("evidence" in guardrailSummary({ refused: false, verdicts: [] }), false, "no warnings, no map");
});

Deno.test("TP-13 propose_season: a refusal lists each refusing rule's tag, source, population and risk", async () => {
  const t = toolHarness(registerProposeSeason, "propose_season", { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER, undefined, {
      rpc: {
        guardrail_check_season: () => ({
          data: { refused: true, verdicts: [verdict("taper", "block", TAPER, { phase: "Build" })] },
        }),
      },
    });
  const res = await t.run(season);
  assertEquals(res.isError, true);
  const text = res.content[0].text;
  assertStringIncludes(text, "BLOCK taper [STRONG] (Build)");
  assertStringIncludes(text, "Evidence (tag; source; population; risk):");
  assertStringIncludes(text, describeEvidence("taper", TAPER));
  assertEquals(t.calls.filter((c) => c.insert !== undefined), [], "nothing written");
});

Deno.test("TP-13 propose_season: warnings carry their rule's evidence in the result", async () => {
  const t = toolHarness(registerProposeSeason, "propose_season", { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER, undefined, {
      rpc: {
        guardrail_check_season: () => ({ data: { refused: false, verdicts: [verdict("novice_ramp", "warn", NOVICE)] } }),
      },
    });
  const body = payload(await t.run(season));
  assertEquals(body.metadata.guardrails.evidence, { novice_ramp: NOVICE });
});

Deno.test("TP-13 upsert_program: a human coach's warned program returns and stores the rule's evidence", async () => {
  let stored: { guardrail_review?: { warnings: { evidence?: unknown }[] } } | null = null;
  const t = toolHarness(registerUpsertProgram, "upsert_program", { exercises: [SQUAT] }, TEST_USER, undefined, {
    rpc: {
      guardrail_check_program: () => ({
        data: {
          refused: false,
          verdicts: [verdict("concurrent.race_week", "warn", RACE_WEEK, { downgraded_from: "block" })],
        },
      }),
      write_program_atomic: (a) => {
        stored = (a as { p_program: typeof stored }).p_program;
        return {
          data: {
            program_id: "00000000-0000-4000-8000-000000000098", name: "Race week", confirmed: false,
            added_to_existing: false, phase_id: null, workouts: 1, day_index_map: [], replayed: false,
            replaced_unconfirmed: 0,
          },
        };
      },
    },
  });
  const res = await t.run({
    program: {
      name: "Race week",
      workouts: [{ day_index: 0, scheduled_date: "2027-03-18", prescriptions: [{ exercise_id: "Barbell_Squat", sets: 5, reps_min: 5, reps_max: 5 }] }],
    },
    authored_by: "human_coach",
  });
  assertEquals(payload(res).guardrails.evidence, { "concurrent.race_week": RACE_WEEK });
  // The confirm card's review is a frozen copy of what the engine said, label included.
  assertEquals(stored!.guardrail_review!.warnings[0].evidence, RACE_WEEK);
});

Deno.test("TP-13 propose_phase_change: the snapshot freezes the warned rules' evidence", async () => {
  const PLAN = "11111111-1111-4111-8111-111111111111";
  const P_ACC = "22222222-2222-4222-8222-000000000001";
  const P_INT = "22222222-2222-4222-8222-000000000002";
  const t = toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    {
      training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
      plan_phases: [
        { id: P_ACC, name: "Accumulation", position: 0, modality: "strength", starts_on: "2027-01-04", ends_on: "2027-02-14" },
        { id: P_INT, name: "Intensification", position: 1, modality: "strength", starts_on: "2027-02-15", ends_on: "2027-03-28" },
      ],
      v_phase_state: [
        { track: "strength", phase_id: P_ACC, phase_name: "Accumulation", days_in_phase: 30, current_ends_on: "2027-02-14" },
      ],
      phase_transitions: [],
    },
    TEST_USER,
    { requestId: "t", ephemeral: true },
    {
      rpc: {
        guardrail_check_phase_change: () => ({
          data: { refused: false, verdicts: [verdict("concurrent.race_week", "warn", RACE_WEEK)] },
        }),
      },
    },
  );
  await t.run({ kind: "advance", to_phase_id: P_INT, reason: "Gates met" });
  const ins = t.calls.find((c) => c.table === "phase_transitions" && c.insert)!.insert as Record<string, unknown>;
  const snap = ins.snapshot as Record<string, unknown>;
  assertEquals(snap.guardrail_evidence, { "concurrent.race_week": RACE_WEEK });
});

Deno.test("TP-13 get_guardrails tells the model what population, risk and an override's basis mean", async () => {
  const t = toolHarness(registerGetGuardrails, "get_guardrails", {}, TEST_USER, undefined, {
    rpc: {
      guardrail_status: () => ({
        data: {
          rules: { taper: { tag: "STRONG", source: TAPER.source, population: TAPER.population, risk: TAPER.risk } },
        },
      }),
    },
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.rules.taper.population, TAPER.population, "passed through as the engine said it");
  for (const word of ["population", "risk", "basis", "personal_evidence", "athlete_choice"]) {
    assertStringIncludes(body.metadata.note, word);
  }
});

// --- adaptation evidence ---------------------------------------------------------

const today = new Date().toISOString().slice(0, 10);
const day = (n: number) => {
  const d = new Date(`${today}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const listening = (over: Record<string, unknown[]> = {}) => ({
  v_training_gaps: [{
    today, last_lift_on: day(-2), days_since_lift: 2, strength_band: "up_to_7",
    last_run_on: day(-12), days_since_run: 12, running_band: "8_14", logged_gap: "running_gap",
  }],
  v_weekly_session_load: [
    { week_start: day(-7), modality: "strength", sessions: 3, rated_sessions: 3, load_au: 900, duration_min: 180, over_4h_sessions: 0 },
  ],
  v_strength_fatigue_flags: [{
    exercise_id: "Barbell_Squat", flag: "e1rm_down", latest_session_id: "s3",
    latest_performed_at: `${day(-2)}T18:00:00Z`, load_kg: null, reps: null, evidence: [],
  }],
  v_weekly_fractional_sets: [], v_disruptions: [], v_symptom_episode_state: [], pain_checks: [],
  v_wellbeing_signals: [], v_checkin_tag_counts: [], v_phase_state: [], v_active_adaptations: [],
  adaptation_proposals: [], plan_phases: [], disruptions: [],
  exercises: [SQUAT],
  ...over,
});

Deno.test("TP-13 get_adaptation_evidence: a gap's band names its rule, and the rule's evidence comes from the catalogue", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", listening());
  const body = payload(await t.run({}));
  const gaps = (body.data.items as Record<string, unknown>[]).filter((i) => i.source === "v_training_gaps" && i.side);
  assertEquals(gaps.map((g) => g.rule), ["detraining", "detraining"]);
  assertEquals(t.rpcCalls, [{ name: "guardrail_rules_evidence", args: { p_rules: ["detraining"] } }], "asked once, for the cited rule");
  assertEquals(body.data.rule_evidence, [{ rule: "detraining", ...FAKE_RULE_EVIDENCE }]);
});

Deno.test("TP-13 get_adaptation_evidence: nothing cites a rule, so nothing is asked", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", listening({ v_training_gaps: [] }));
  const body = payload(await t.run({}));
  assertEquals(t.rpcCalls, []);
  assertEquals(body.data.rule_evidence, []);
});

Deno.test("TP-13 propose_deload: the frozen evidence carries the cited rule's evidence as it was", async () => {
  const t = toolHarness(registerProposeDeload, "propose_deload", listening());
  await t.run({ modality: "running", explanation: "Twelve days without a run; ease back in.", evidence_ids: ["gap.running"] });
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  const ev = ins.evidence as Record<string, unknown>;
  assertEquals(ev.frozen, true);
  assertEquals(ev.rule_evidence, [{ rule: "detraining", ...FAKE_RULE_EVIDENCE }]);
});

Deno.test("TP-13 freezeEvidence: a rule no kept item cites is not frozen, including after trimming", () => {
  const detraining = { rule: "detraining", ...FAKE_RULE_EVIDENCE };
  const other = { rule: "illness.fever", ...FAKE_RULE_EVIDENCE, tag: "CONVENTION" };
  const gap = { source: "v_training_gaps", side: "running", band: "8_14", rule: "detraining" };
  const lift = { source: "v_strength_fatigue_flags", side: "strength", exercise_id: "Barbell_Squat" };
  const base = { as_of: today, not_evaluable: [], reference: {} as never, rule_evidence: [detraining, other] };
  // A strength snapshot keeps no running gap, so it cites no rule.
  assertEquals("rule_evidence" in freezeEvidence({ ...base, items: [gap, lift] }, "strength"), false);
  assertEquals(freezeEvidence({ ...base, items: [gap, lift] }, "running").rule_evidence, [detraining]);
  // The citing item is trimmed away (it is last and the snapshot is over the byte cap).
  const pad = Array.from({ length: 40 }, (_, i) => ({ source: "pain_checks", i, pad: "y".repeat(1000) }));
  const trimmed = freezeEvidence({ ...base, items: [...pad, gap] }, "both");
  assert(typeof trimmed.trimmed_items === "number");
  assertEquals("rule_evidence" in trimmed, false);
});

// --- coach_observations ------------------------------------------------------------

const obs = (opts = {}) =>
  toolHarness(registerCoachObservations, "record_observation", { coach_observations: [{ id: "o1" }] }, TEST_USER, undefined, opts);
const evidenceRpc = (rows: Record<string, unknown>[]) => ({
  rpc: {
    guardrail_rules_evidence: (a: unknown) => ({
      data: rows.filter((r) => ((a as { p_rules: string[] }).p_rules).includes(r.rule as string)),
    }),
  },
});
const UNDER = { rule: "fuel.under_fuelling", tag: "CONVENTION", source: "Unconfirmed placeholder (ST-181)", population: "Not studied as a threshold", risk: "health" };
const ULTRA = { rule: "ultra.fuelling", tag: "MODERATE", source: "research.md", population: "Endurance athletes", risk: "race" };

Deno.test("TP-13 record_observation: cited rules are stamped from the catalogue into the frozen evidence", async () => {
  const t = obs(evidenceRpc([UNDER, ULTRA]));
  const body = payload(await t.run({
    topic: "fueling",
    observation: "3 of the last 5 long runs were under 30 g/h.",
    evidence: { g_per_h: [24, 28, 41, 26, 55] },
    rules: ["fuel.under_fuelling"],
  }));
  assertEquals(t.rpcCalls, [{ name: "guardrail_rules_evidence", args: { p_rules: ["fuel.under_fuelling"] } }]);
  const insert = t.calls.find((c) => c.insert)!.insert as Record<string, unknown>;
  assertEquals(insert.evidence, { g_per_h: [24, 28, 41, 26, 55], rule_evidence: [UNDER] });
  assertEquals(body.data.rule_evidence, [UNDER]);
});

Deno.test("TP-13 record_observation: an unknown rule key is refused by name and nothing is written", async () => {
  const t = obs(evidenceRpc([UNDER]));
  const res = await t.run({ topic: "fueling", observation: "x", rules: ["fuel.under_fuelling", "fuel.magic"] });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "fuel.magic");
  assertEquals(t.calls.filter((c) => c.insert !== undefined), []);
});

Deno.test("TP-13 record_observation: the model cannot type a rule's label or a basis into evidence", async () => {
  for (const key of ["rule_evidence", "basis", "exposures"]) {
    const t = obs(evidenceRpc([UNDER]));
    const res = await t.run({ topic: "fueling", observation: "x", evidence: { [key]: "STRONG" } });
    assertEquals(res.isError, true, key);
    assertStringIncludes(res.content[0].text, `evidence.${key}`);
    assertEquals(t.calls.length + t.rpcCalls.length, 0, `${key}: refused before any read or write`);
  }
});

Deno.test("TP-13 record_observation: PERSONAL is the athlete's response over >= 3 exposures, tuning a CONVENTION rule", async () => {
  const t = obs(evidenceRpc([UNDER]));
  await t.run({
    topic: "fueling",
    observation: "Gut fine at 70 g/h on 4 long runs.",
    rules: ["fuel.under_fuelling"],
    basis: "personal_evidence",
    exposures: 4,
  });
  const insert = t.calls.find((c) => c.insert)!.insert as Record<string, unknown>;
  assertEquals(insert.evidence, { rule_evidence: [UNDER], basis: "personal_evidence", exposures: 4 });
});

Deno.test("TP-13 record_observation: PERSONAL never overrides STRONG, MODERATE or NEGATIVE", async () => {
  const t = obs(evidenceRpc([UNDER, ULTRA]));
  const res = await t.run({
    topic: "fueling",
    observation: "Felt fine at 40 g/h.",
    rules: ["ultra.fuelling"],
    basis: "personal_evidence",
    exposures: 3,
  });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "ultra.fuelling is MODERATE");
  assertEquals(t.calls.filter((c) => c.insert !== undefined), []);
});

Deno.test("TP-13 record_observation: a basis needs its exposures and rules; exposures need a basis; under 3 is refused", async () => {
  const noExposures = obs();
  const a = await noExposures.run({ topic: "fueling", observation: "x", rules: ["fuel.under_fuelling"], basis: "personal_evidence" });
  assertStringIncludes(a.content[0].text, "needs exposures");
  const noRules = obs();
  const b = await noRules.run({ topic: "fueling", observation: "x", basis: "personal_evidence", exposures: 3 });
  assertStringIncludes(b.content[0].text, "needs exposures");
  const noBasis = obs();
  const c = await noBasis.run({ topic: "fueling", observation: "x", exposures: 3 });
  assertStringIncludes(c.content[0].text, "only meaningful with basis");
  for (const t of [noExposures, noRules, noBasis]) assertEquals(t.calls.length + t.rpcCalls.length, 0);
  // Two exposures are not a pattern: the schema refuses before the tool runs.
  await assertRejects(() =>
    obs().run({ topic: "fueling", observation: "x", rules: ["fuel.under_fuelling"], basis: "personal_evidence", exposures: 2 })
  );
});
