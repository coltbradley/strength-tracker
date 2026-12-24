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
  // #189: a warned rule's frozen evidence is citable.
  await t.run({ kind: "advance", to_phase_id: P_INT, reason: "Gates met", evidence_ids: ["concurrent.race_week"] });
  const ins = t.calls.find((c) => c.table === "phase_transitions" && c.insert)!.insert as Record<string, unknown>;
  const snap = ins.snapshot as Record<string, unknown>;
  assertEquals(snap.guardrail_evidence, { "concurrent.race_week": RACE_WEEK });
  assertEquals(ins.cited_evidence_ids, ["concurrent.race_week"]);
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
  // The fixture's fatigue flag cites its own rule (#184): one call asks for both.
  // Catalogue calls only: the tool also reads app_tz once per request (BE-037),
  // which these assertions used to miss only because an earlier test had
  // cached the zone at module scope.
  assertEquals(t.rpcCalls.filter((c) => c.name === "guardrail_rules_evidence"), [
    { name: "guardrail_rules_evidence", args: { p_rules: ["detraining", "strength.fatigue_flags"] } },
  ], "asked once, for the cited rules");
  assertEquals(body.data.rule_evidence, [
    { rule: "detraining", ...FAKE_RULE_EVIDENCE },
    { rule: "strength.fatigue_flags", ...FAKE_RULE_EVIDENCE },
  ]);
});

Deno.test("TP-13 get_adaptation_evidence: nothing cites a rule, so nothing is asked", async () => {
  const t = toolHarness(
    registerGetAdaptationEvidence,
    "get_adaptation_evidence",
    listening({ v_training_gaps: [], v_strength_fatigue_flags: [] }),
  );
  const body = payload(await t.run({}));
  assertEquals(t.rpcCalls.filter((c) => c.name === "guardrail_rules_evidence"), []);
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

// --- #184: fatigue flags cite strength.fatigue_flags ----------------------------------
//
// Since #155 the catalogue has the rule. The listening loop's fatigue-flag items
// name it, so its evidence is read from guardrail_rules_evidence (one row per rule,
// each guardrail_evidence(rule)) with the other cited rules, and TP-9's freezing
// path keeps it on any proposal that keeps a flag. The harness answers with what
// guardrail_evidence('strength.fatigue_flags') returns (migration 20261209060000;
// tag and source pinned by vectors/server/guardrails.json): distinct from
// FAKE_RULE_EVIDENCE, so a frozen copy can only have come from that answer.

const FATIGUE_FLAGS = {
  tag: "CONVENTION",
  source: "Bell 2023 (coach consensus)",
  population: "Not studied as a threshold; a Delphi consensus of strength and physique coaches on deloading",
  risk: "fitness",
};
const CATALOGUE: Record<string, Record<string, string>> = {
  detraining: { ...FAKE_RULE_EVIDENCE },
  "strength.fatigue_flags": FATIGUE_FLAGS,
};
const catalogueRpc = {
  rpc: {
    guardrail_rules_evidence: (a: unknown) => ({
      data: (a as { p_rules: string[] }).p_rules.filter((r) => r in CATALOGUE).map((rule) => ({ rule, ...CATALOGUE[rule] })),
    }),
  },
};
const SQUAT_FLAGS = [
  {
    exercise_id: "Barbell_Squat", flag: "e1rm_down", latest_session_id: "s3",
    latest_performed_at: `${day(-2)}T18:00:00Z`, load_kg: null, reps: null,
    evidence: [{ best_e1rm_kg: 142 }, { best_e1rm_kg: 139 }, { best_e1rm_kg: 136 }],
  },
  {
    exercise_id: "Barbell_Squat", flag: "rpe_up_at_load", latest_session_id: "s3",
    latest_performed_at: `${day(-2)}T18:00:00Z`, load_kg: 120, reps: 5,
    evidence: [{ rpe: 7 }, { rpe: 8.5 }],
  },
];
type Item = Record<string, unknown>;
const flagItems = (items: Item[]) => items.filter((i) => i.source === "v_strength_fatigue_flags");

Deno.test("#184 get_adaptation_evidence: every fatigue-flag item names strength.fatigue_flags, its evidence read from the catalogue", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence",
    listening({ v_strength_fatigue_flags: SQUAT_FLAGS }), TEST_USER, undefined, catalogueRpc);
  const body = payload(await t.run({}));
  const flags = flagItems(body.data.items);
  assertEquals(flags.map((f) => [f.id, f.rule]), [
    ["flag.barbell_squat.e1rm_down", "strength.fatigue_flags"],
    ["flag.barbell_squat.rpe_up_at_load", "strength.fatigue_flags"],
  ]);
  // Asked of the catalogue once, with the gap's rule, each rule once.
  assertEquals(t.rpcCalls.filter((c) => c.name === "guardrail_rules_evidence"), [
    { name: "guardrail_rules_evidence", args: { p_rules: ["detraining", "strength.fatigue_flags"] } },
  ]);
  assertEquals(
    (body.data.rule_evidence as Item[]).find((r) => r.rule === "strength.fatigue_flags"),
    { rule: "strength.fatigue_flags", ...FATIGUE_FLAGS },
  );
});

Deno.test("#184 propose_deload citing a fatigue flag freezes strength.fatigue_flags' four evidence fields as the catalogue returned them", async () => {
  // The harness's training state lists only `detraining`, so the rule cannot
  // reach the snapshot through the state's evidence: only the flag item cites it.
  for (const cite of ["flag.barbell_squat.e1rm_down", "strength.fatigue_flags"]) {
    const t = toolHarness(registerProposeDeload, "propose_deload",
      listening({ v_strength_fatigue_flags: SQUAT_FLAGS }), TEST_USER, undefined, catalogueRpc);
    const res = await t.run({
      modality: "strength",
      explanation: "Squat e1RM fell 142 -> 139 -> 136; RPE at 120x5 rose 7 -> 8.5.",
      evidence_ids: [cite],
    });
    assertEquals(res.isError ?? false, false, `${cite}: ${res.content[0].text}`);
    const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Item;
    assertEquals(ins.cited_evidence_ids, [cite]);
    const ev = ins.evidence as { items: Item[]; rule_evidence: Item[] };
    assertEquals(flagItems(ev.items).map((f) => f.rule), ["strength.fatigue_flags", "strength.fatigue_flags"], cite);
    const frozen = ev.rule_evidence.filter((r) => r.rule === "strength.fatigue_flags");
    // Once, exactly the rule and its four fields, byte for byte what the catalogue said.
    assertEquals(frozen, [{ rule: "strength.fatigue_flags", ...FATIGUE_FLAGS }], cite);
    assertEquals(Object.keys(frozen[0]).sort(), ["population", "risk", "rule", "source", "tag"]);
    // Read through the one evidence path (guardrail_rules_evidence), never a copy.
    assertEquals(
      t.rpcCalls.filter((c) => c.name === "guardrail_rules_evidence").map((c) => c.args),
      [{ p_rules: ["detraining", "strength.fatigue_flags"] }],
      `${cite}: asked once`,
    );
  }
});

Deno.test("#184 only fatigue-flag items gain the rule: every other evidence item is unchanged", async () => {
  const EPISODE = "55555555-5555-4555-8555-000000000001";
  // Every source the listening loop reads, so each kind of item is checked.
  const everySource = (flags: unknown[]) =>
    listening({
      v_strength_fatigue_flags: flags,
      v_weekly_fractional_sets: [{
        week_start: day(-7), muscle: "quads", fractional_sets: 3, direct_sets: 2, indirect_sets: 2, below_minimum_dose: true,
      }],
      v_disruptions: [{
        disruption_id: "66666666-6666-4666-8666-000000000001", kind: "travel", starts_on: day(-5), ends_on: day(-3),
        ongoing: false, days: 3, fever_days: 0, episode_id: null,
      }],
      v_symptom_episode_state: [{
        episode_id: EPISODE, body_region: "knee", side: "left", opened_on: day(-10), latest_severity: 12,
        latest_is_substantial: false, consecutive_weeks: 1, persistent: false,
      }],
      pain_checks: [{ episode_id: EPISODE, phase: "during", nrs_0_10: 2, captured_at: `${day(-1)}T08:00:00Z` }],
      v_wellbeing_signals: [{
        item: "energy_morning", recent_mean: 2.5, recent_n: 4, baseline_mean: 3.4, baseline_sd: 0.4, baseline_n: 20,
        history_days: 60, evaluable: true, lower: true,
      }],
      v_checkin_tag_counts: [{ tag: "slept_badly", last_7d: 2, prior_8w: 3 }],
      v_phase_state: [{
        track: "strength", phase_id: "p1", phase_name: "Build", phase_kind: "build", phase_started_on: day(-20),
        current_ends_on: day(20), days_in_phase: 20,
      }],
      v_active_adaptations: [{
        adaptation_id: "77777777-7777-4777-8777-000000000001", kind: "deload", modality: "running", exercise_id: null,
        starts_on: day(-1), ends_on: day(5), change: { volume_pct: -40 }, in_effect: true,
      }],
      // Above its band with energy lower: the wellness flag item, which has a
      // `flag` of its own and is not a strength fatigue flag.
      v_wellness_signals: [{
        item: "resting_hr_bpm", source: "garmin", origin: "garmin", attribution: "Garmin", model_eligible: true,
        recent_mean: 58, recent_n: 6, baseline_mean: 52, baseline_sd: 2, baseline_n: 25, band_low: 51, band_high: 53,
        history_days: 60, evaluable: true, position: "above", latest_day: day(-1), latest_value: 59,
      }],
    });
  const read = async (flags: unknown[]) =>
    payload(await toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", everySource(flags)).run({}))
      .data.items as Item[];
  const items = await read(SQUAT_FLAGS);
  assertEquals(items.some((i) => i.id === "wellness.wellness_and_energy"), true, "the wellness flag item is present");

  // Which items cite a rule: the gaps' bands and the strength fatigue flags, nothing else.
  assertEquals(items.filter((i) => "rule" in i).map((i) => [i.id, i.rule]), [
    ["gap.strength", "detraining"],
    ["gap.running", "detraining"],
    ["flag.barbell_squat.e1rm_down", "strength.fatigue_flags"],
    ["flag.barbell_squat.rpe_up_at_load", "strength.fatigue_flags"],
  ]);
  // A flag item is the view's row, its side and id, plus the rule: nothing else added or renamed.
  assertEquals(flagItems(items), SQUAT_FLAGS.map((f) => ({
    id: `flag.barbell_squat.${f.flag}`, source: "v_strength_fatigue_flags", side: "strength", ...f,
    rule: "strength.fatigue_flags",
  })));
  // Every other item is exactly what the same read gives with no flags at all.
  const others = items.filter((i) => i.source !== "v_strength_fatigue_flags");
  assertEquals(others, await read([]));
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
