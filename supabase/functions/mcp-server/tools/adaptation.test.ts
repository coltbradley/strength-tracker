import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { FAKE_TRAINING_STATE, payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import type { GuardrailEngine } from "../lib/adaptation.ts";
import { freezeEvidence, isSummaryItem, specNotes } from "../lib/adaptation.ts";
import { type AllowedActions, describeAction, matchLiftLoad } from "../lib/guardrails.ts";
import { allowedActionsEngine } from "../lib/provenance.ts";
import { canonicalJson, stateDocSha256 } from "../lib/trainingState.ts";
import {
  registerGetAdaptationEvidence,
  registerGetAdaptationProposals,
  registerProposeAdjustment,
  registerProposeDeload,
  disruptionReaches,
} from "./adaptation.ts";

const today = new Date().toISOString().slice(0, 10);
const day = (n: number) => {
  const d = new Date(`${today}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const ILLNESS = "33333333-3333-4333-8333-000000000001";
const STRESS = "33333333-3333-4333-8333-000000000002";

/**
 * A proposal tool's harness. TP-9: every proposal cites evidence by id; a test
 * that is not about citing cites `detraining`, the rule the harness's training
 * state lists as evidence (and the gap items cite). Its own evidence_ids win.
 */
const proposeHarness = (...a: Parameters<typeof toolHarness>) => {
  const t = toolHarness(...a);
  return { ...t, run: (args: Record<string, unknown>) => t.run({ evidence_ids: ["detraining"], ...args }) };
};

/** A lifter and runner with four weeks of data, some of it unrated. */
const fixtures = (over: Record<string, unknown[]> = {}) => ({
  v_training_gaps: [{
    today,
    last_lift_on: day(-2),
    days_since_lift: 2,
    strength_band: "up_to_7",
    last_run_on: day(-12),
    days_since_run: 12,
    running_band: "8_14",
    logged_gap: "running_gap",
  }],
  v_weekly_session_load: [
    { week_start: day(-14), modality: "strength", sessions: 3, rated_sessions: 2, load_au: 900, duration_min: 180, over_4h_sessions: 1 },
    { week_start: day(-14), modality: "running", sessions: 2, rated_sessions: 0, load_au: null, duration_min: 95, over_4h_sessions: 0 },
  ],
  v_strength_fatigue_flags: [{
    exercise_id: "Barbell_Squat",
    flag: "e1rm_down",
    latest_session_id: "s3",
    latest_performed_at: `${day(-2)}T18:00:00Z`,
    load_kg: null,
    reps: null,
    evidence: [{ best_e1rm_kg: 142 }, { best_e1rm_kg: 139 }, { best_e1rm_kg: 136 }],
  }],
  v_weekly_fractional_sets: [],
  v_disruptions: [],
  v_symptom_episode_state: [],
  pain_checks: [],
  v_wellbeing_signals: [{
    item: "energy_morning",
    recent_mean: 2.5,
    recent_n: 2,
    baseline_mean: 3.4,
    baseline_sd: 0.6,
    baseline_n: 9,
    history_days: 20,
    evaluable: false,
    lower: null,
  }],
  v_checkin_tag_counts: [{ tag: "slept_badly", last_7d: 2, prior_8w: 3 }],
  v_phase_state: [],
  v_active_adaptations: [],
  adaptation_proposals: [],
  plan_phases: [],
  disruptions: [],
  exercises: [{ id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] }],
  ...over,
});

const NEVER_READ = ["cycle_context", "cycle_events", "readiness_fields", "daily_readiness"];

function assertOwnerScoped(calls: { table: string; filters: string[]; insert?: unknown }[]) {
  for (const c of calls) {
    if (c.insert !== undefined || c.table === "exercises") continue;
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} is owner-scoped`);
  }
  for (const c of calls) assertEquals(NEVER_READ.includes(c.table), false, `${c.table} must not be read`);
}

// ---------------------------------------------------------------------------
// get_adaptation_evidence

Deno.test("get_adaptation_evidence reads both sides, owner-scoped, with counts and what is not evaluable", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures());
  assertEquals(t.meta.readOnly, true);
  const body = payload(await t.run({}));
  assertOwnerScoped(t.calls);
  const items = body.data.items as Record<string, unknown>[];
  const gap = items.find((i) => i.source === "v_training_gaps" && i.side === "running")!;
  assertEquals([gap.days_since, gap.band], [12, "8_14"]);
  assertEquals(gap.reference, "Repeat the last completed week at 70-80% volume.");
  const lifts = items.find((i) => i.source === "v_training_gaps" && i.side === "strength")!;
  assertEquals(lifts.band, "up_to_7");
  // Load carries its rated count; an unrated week is null load, never zero.
  const run = items.find((i) => i.source === "v_weekly_session_load" && i.modality === "running")!;
  assertEquals([run.rated_sessions, run.load_au], [0, null]);
  // A lift whose clock ran over four hours is counted beside the load it inflates.
  const lift = items.find((i) => i.source === "v_weekly_session_load" && i.modality === "strength")!;
  assertEquals(lift.over_4h_sessions, 1);
  // An energy bucket below baseline but without enough answers is not judged.
  const energy = items.find((i) => i.source === "v_wellbeing_signals")!;
  assertEquals([energy.recent_n, energy.evaluable, energy.lower], [2, false, null]);
  const ne = (body.data.not_evaluable as string[]).join(" | ");
  assertStringIncludes(ne, "not evaluable against a baseline");
  // No wellness synced: the flag says why it cannot be judged, not that all is well.
  assertStringIncludes(ne, "Resting-HR / HRV flag: not evaluable. No resting HR or HRV");
  assertEquals(body.data.reference.source.tag, "CONVENTION");
  // No composite score anywhere in the payload.
  const text = JSON.stringify(body);
  for (const word of ["readiness_score", "composite", "score\":"]) {
    assertEquals(text.includes(word), false, `no ${word}`);
  }
});

Deno.test("get_adaptation_evidence on an empty log says so rather than inventing a gap", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures({
    v_training_gaps: [],
    v_weekly_session_load: [],
    v_strength_fatigue_flags: [],
    v_wellbeing_signals: [],
    v_checkin_tag_counts: [],
  }));
  const body = payload(await t.run({}));
  assertEquals(body.data.items, []);
  assertStringIncludes(body.data.not_evaluable.join(" "), "Nothing logged on either side yet");
});

// ---------------------------------------------------------------------------
// The resting-HR / HRV seam (ST-100), closed by v_wellness_signals (TP-4).

/** One v_wellness_signals row; evaluable and in its band unless said otherwise. */
const wellnessRow = (over: Record<string, unknown> = {}) => ({
  item: "resting_hr_bpm",
  source: "garmin",
  origin: "athlete_file",
  attribution: "Your own file",
  model_eligible: true,
  recent_mean: 51.2,
  recent_n: 6,
  baseline_mean: 51,
  baseline_sd: 1.1,
  baseline_n: 27,
  band_low: 50.45,
  band_high: 51.55,
  history_days: 90,
  evaluable: true,
  position: "within",
  latest_day: today,
  latest_value: 51,
  ...over,
});
const energyRow = (over: Record<string, unknown> = {}) => ({
  item: "energy_morning",
  recent_mean: 2.4,
  recent_n: 5,
  baseline_mean: 3.5,
  baseline_sd: 0.6,
  baseline_n: 30,
  history_days: 80,
  evaluable: true,
  lower: true,
  ...over,
});

Deno.test("get_adaptation_evidence reads wellness owner-scoped, each signal with its count, Garmin withheld unless cleared", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures({
    v_wellness_signals: [
      wellnessRow({ item: "hrv_overnight_ms", recent_mean: 61, recent_n: 2, evaluable: false, position: null }),
      wellnessRow(),
      // The same signal from Garmin, whose origin this athlete has not cleared.
      wellnessRow({ origin: "garmin_api", attribution: "Garmin", model_eligible: false, recent_mean: 58 }),
    ],
    v_wellbeing_signals: [energyRow({ lower: false })],
  }));
  const body = payload(await t.run({}));
  assertOwnerScoped(t.calls);
  const read = t.calls.find((c) => c.table === "v_wellness_signals")!;
  assertEquals(read.filters.includes(`eq:user_id=${TEST_USER}`), true);
  const items = (body.data.items as Record<string, unknown>[]).filter((i) => i.source === "v_wellness_signals");
  assertEquals(items.map((i) => [i.item, i.origin, i.recent_n]), [
    ["hrv_overnight_ms", "athlete_file", 2],
    ["resting_hr_bpm", "athlete_file", 6],
  ], "eligible rows only, each with its count");
  assertEquals(items.some((i) => "model_eligible" in i), false, "the policy column is not evidence");
  assertEquals(items.map((i) => [i.recorded_by, i.attribution]), [["garmin", "Your own file"], ["garmin", "Your own file"]],
    "the device and the attribution travel with each value");
  assertEquals((body.data.items as Record<string, unknown>[]).some((i) => i.origin === "garmin_api" || i.recent_mean === 58),
    false, "a withheld value is never described");
  const ne = (body.data.not_evaluable as string[]).join(" | ");
  assertStringIncludes(ne, "1 wellness signal(s)");
  assertStringIncludes(ne, "withheld, not normal");
  // Resting HR is evaluable and within its band: nothing to flag, nothing said.
  assertEquals(ne.includes("Resting-HR / HRV flag"), false);
  assertEquals(items.some((i) => i.flag === "wellness_and_energy"), false);
});

Deno.test("get_adaptation_evidence: resting HR above its band AND lower energy raise the section 9 flag", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures({
    v_wellness_signals: [wellnessRow({ recent_mean: 56.4, position: "above" }), wellnessRow({ item: "sleep_h", position: "below" })],
    v_wellbeing_signals: [energyRow(), energyRow({ item: "energy_evening", lower: false })],
  }));
  const body = payload(await t.run({}));
  const flag = (body.data.items as Record<string, unknown>[]).find((i) => i.flag === "wellness_and_energy")!;
  assertEquals(flag.objective, [{
    item: "resting_hr_bpm", position: "above", recent_mean: 56.4, recent_n: 6, band_low: 50.45, band_high: 51.55, baseline_n: 27,
  }], "sleep is not part of the flag; the item carries its count and band");
  assertEquals(flag.subjective, ["energy_morning"]);
  assertStringIncludes(flag.note as string, "never a gate");
  const text = JSON.stringify(body);
  for (const word of ["readiness_score", "composite", "score\":"]) assertEquals(text.includes(word), false, `no ${word}`);
});

Deno.test("get_adaptation_evidence: no flag without a worse subjective signal, and says so when energy cannot be judged", async () => {
  const moved = wellnessRow({ item: "hrv_overnight_ms", recent_mean: 41, position: "below" });
  const quiet = payload(await toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures({
    v_wellness_signals: [moved],
    v_wellbeing_signals: [energyRow({ lower: false })],
  })).run({}));
  assertEquals((quiet.data.items as Record<string, unknown>[]).some((i) => i.flag === "wellness_and_energy"), false, "energy fine: no flag");
  assertEquals((quiet.data.not_evaluable as string[]).some((s) => s.includes("Resting-HR / HRV flag")), false);
  const unjudged = payload(await toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures({
    v_wellness_signals: [moved],
  })).run({}));
  assertEquals((unjudged.data.items as Record<string, unknown>[]).some((i) => i.flag === "wellness_and_energy"), false);
  assertStringIncludes((unjudged.data.not_evaluable as string[]).join(" "),
    "hrv_overnight_ms is below its band, but check-in energy is not evaluable");
  const young = payload(await toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures({
    v_wellness_signals: [wellnessRow({ history_days: 20, evaluable: false, position: null })],
  })).run({}));
  assertStringIncludes((young.data.not_evaluable as string[]).join(" "), "Resting-HR / HRV flag: not evaluable yet");
});

// ---------------------------------------------------------------------------
// propose_deload

Deno.test("propose_deload writes an UNCONFIRMED coach row with server-built, frozen evidence", async () => {
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures());
  const body = payload(await t.run({
    modality: "strength",
    explanation: "Squat e1RM 142 -> 139 -> 136 over three sessions.",
  }));
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([ins.user_id, ins.proposed_by, ins.confirmed_at], [TEST_USER, "coach", null]);
  assertEquals(ins.kind, "deload");
  assertEquals(ins.change, { volume_pct: -40, intensity: "held" });
  assertEquals([ins.starts_on, ins.ends_on], [today, day(6)]);
  const ev = ins.evidence as Record<string, unknown>;
  assertEquals([ev.as_of, ev.frozen], [today, true]);
  const items = ev.items as Record<string, unknown>[];
  // The flag the explanation cites is in the frozen evidence, read by the server.
  assertEquals(items.some((i) => i.source === "v_strength_fatigue_flags" && i.exercise_id === "Barbell_Squat"), true);
  // A strength deload does not freeze running-only rows.
  assertEquals(items.some((i) => i.side === "running" || i.modality === "running"), false);
  // TP-9: checked against the strength side's allowed actions (nothing held),
  // so the stored verdict is the engine's, never not_evaluated.
  const g = ins.guardrail as Record<string, unknown>;
  assertEquals([g.status, g.engine, g.rules], ["passed", "guardrail_allowed_actions", []]);
  assertEquals("allowed_actions" in g, false, "the snapshot is its own column, not inside the verdict");
  assertStringIncludes(body.metadata.guardrail_note, "No catalogue action bounds a deload's numbers");
  assertStringIncludes(body.metadata.guardrail_note, "strength side: none held");
  assertOwnerScoped(t.calls);
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(body.metadata.spec_notes, []);
  // TP-9 provenance, every key on the row.
  assertEquals(/^[0-9a-f]{64}$/.test(ins.state_doc_sha256 as string), true);
  assertEquals([ins.state_version, ins.prompt_version, ins.model_id], [1, null, null]);
  assertEquals(ins.chosen_action_id, null);
  assertEquals(ins.allowed_actions, {
    on: today,
    sides: { strength: { scope: {}, actions: [], held: [], not_evaluable: [] } },
  });
  assertEquals([ins.cited_evidence_ids, ins.check_back_on, body.data.proposal.check_back_on], [["detraining"], day(13), day(13)]);
  assertEquals(items.every((i) => typeof i.id === "string"), true, "every frozen item has an id");
  assertStringIncludes(body.metadata.provenance_note, "not the in-app coach");
  assertEquals(t.rpcCalls.filter((c) => c.name === "coach_state").map((c) => c.args), [{ p_user: TEST_USER }]);
});

Deno.test("propose_deload: outside the spec's band is said back, not silently stored as fine", async () => {
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures());
  const body = payload(await t.run({
    modality: "running",
    volume_pct: -20,
    days: 10,
    explanation: "Twelve days without a run after travel; ease back in.",
  }));
  const notes = (body.metadata.spec_notes as string[]).join(" ");
  assertStringIncludes(notes, "-30 to -50%");
  assertStringIncludes(notes, "5-7 days");
});

Deno.test("propose_deload refuses when there is nothing on that side to cite", async () => {
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures({
    v_training_gaps: [],
    v_weekly_session_load: [],
    v_strength_fatigue_flags: [],
    v_wellbeing_signals: [],
    v_checkin_tag_counts: [],
  }));
  const res = await t.run({ modality: "strength", explanation: "Feels right." });
  assertStringIncludes(res.content[0].text, "no data on that side to cite");
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);
});

Deno.test("propose_deload: a guardrail refusal is returned to the model and nothing is written", async () => {
  const refusing: GuardrailEngine = {
    checkAdaptation: () =>
      Promise.resolve({
        status: "refused",
        engine: "test",
        rules: [{ rule_key: "deload.intensity_held", tag: "CONVENTION", outcome: "refused", message: "no" }],
      }),
  };
  const t = proposeHarness(
    (s, db, ctx) => registerProposeDeload(s, db, ctx, refusing),
    "propose_deload",
    fixtures(),
  );
  const res = await t.run({ modality: "strength", explanation: "x" });
  assertStringIncludes(res.content[0].text, "deload.intensity_held");
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);
});

Deno.test("propose_deload: an unknown or private exercise is unknown; a proposal already pending is not doubled", async () => {
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures({
    exercises: [{ id: "Their_Lift", name: "x", source: "custom", exercise_owners: [{ user_id: "someone-else" }] }],
  }));
  const res = await t.run({ modality: "strength", exercise_id: "Their_Lift", explanation: "x" });
  assertStringIncludes(res.content[0].text, "Unknown exercise_id");

  const pending = proposeHarness(registerProposeDeload, "propose_deload", fixtures({
    adaptation_proposals: [{
      id: "p1",
      kind: "deload",
      modality: "strength",
      exercise_id: null,
      phase_id: null,
      disruption_id: null,
      starts_on: today,
      ends_on: day(6),
      change: { intensity: "held", volume_pct: -40 },
    }],
  }));
  const body = payload(await pending.run({ modality: "strength", explanation: "x" }));
  assertEquals([body.data.proposal.proposal_id, body.metadata.already_proposed], ["p1", true]);
  assertEquals(pending.calls.some((c) => c.insert !== undefined), false);

  // Same scope, a different change: refused, never answered with the old row.
  const rival = await pending.run({ modality: "strength", volume_pct: -20, explanation: "x" });
  assertStringIncludes(rival.content[0].text, "already waiting for the athlete (p1");
  assertEquals(pending.calls.some((c) => c.insert !== undefined), false);
});

// ---------------------------------------------------------------------------
// propose_adjustment

Deno.test("propose_adjustment: a swap needs the disruption it answers", async () => {
  const none = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures());
  const res = await none.run({
    kind: "illness_swap",
    modality: "running",
    change: { swap: "easy_for_quality", easy_days: 2 },
    explanation: "Two fever days.",
  });
  assertStringIncludes(res.content[0].text, "needs the illness");

  // A coach-proposed disruption is not a fact until the athlete confirms it.
  const unconfirmed = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: ILLNESS, kind: "illness", confirmed_at: null, starts_on: day(-14), ends_on: null }],
  }));
  const refused = await unconfirmed.run({
    kind: "illness_swap",
    modality: "both",
    disruption_id: ILLNESS,
    change: { swap: "easy_for_quality", easy_days: 2 },
    explanation: "Fever for two days.",
  });
  assertStringIncludes(refused.content[0].text, "has not confirmed");
  assertEquals(unconfirmed.calls.some((c) => c.table === "adaptation_proposals" && c.insert), false);

  const t = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: ILLNESS, kind: "illness", confirmed_at: "2026-12-01T00:00:00Z", starts_on: day(-14), ends_on: null }],
  }));
  const body = payload(await t.run({
    kind: "illness_swap",
    modality: "both",
    disruption_id: ILLNESS,
    change: { swap: "easy_for_quality", easy_days: 2 },
    explanation: "Fever for two days (their words); one easy day per fever day.",
  }));
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(ins.disruption_id, ILLNESS);
  // The disruption is cited first, and it is a confirmed one.
  const cited = ((ins.evidence as Record<string, unknown>).items as Record<string, unknown>[])[0];
  assertEquals([cited.source, cited.disruption_id, cited.status], ["disruptions", ILLNESS, "confirmed"]);
  assertEquals(body.data.proposal.modality, "both");
  assertOwnerScoped(t.calls);

  const wrongKind = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: STRESS, kind: "travel", confirmed_at: "2026-12-01T00:00:00Z", starts_on: day(-14), ends_on: null }],
  }));
  const stress = await wrongKind.run({
    kind: "stress_swap",
    modality: "strength",
    disruption_id: STRESS,
    change: { swap: "shorter_session" },
    explanation: "x",
  });
  assertStringIncludes(stress.content[0].text, "needs the stress");
});

Deno.test("propose_adjustment: a replan needs a gap the log shows, or one the athlete reported", async () => {
  const t = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures());
  const noGap = await t.run({
    kind: "detraining_replan",
    modality: "strength",
    change: { first_session_pct: 90 },
    explanation: "x",
  });
  assertStringIncludes(noGap.content[0].text, "No gap over 7 days on strength");

  const body = payload(await t.run({
    kind: "detraining_replan",
    modality: "running",
    change: { repeat_last_week: true, volume_pct: -25 },
    explanation: "12 days since the last run (8-14 band): repeat the last full week at 75%.",
  }));
  assertEquals(body.data.proposal.kind, "detraining_replan");
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  const items = (ins.evidence as Record<string, unknown>).items as Record<string, unknown>[];
  assertEquals(items.some((i) => i.source === "v_training_gaps" && i.side === "running" && i.days_since === 12), true);
});

Deno.test("propose_adjustment: each kind says what it changes; dates stay sane", async () => {
  const t = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures());
  const res = await t.run({ kind: "load_adjustment", modality: "strength", change: { volume_pct: -10 }, explanation: "x" });
  assertStringIncludes(res.content[0].text, "needs one of: load_pct");
  const old = await t.run({
    kind: "volume_adjustment",
    modality: "running",
    change: { volume_pct: -10 },
    starts_on: day(-20),
    explanation: "x",
  });
  assertStringIncludes(old.content[0].text, "more than a week ago");
  const long = await t.run({
    kind: "volume_adjustment",
    modality: "running",
    change: { volume_pct: -10 },
    ends_on: day(120),
    explanation: "x",
  });
  assertStringIncludes(long.content[0].text, "phase change");
});

// ---------------------------------------------------------------------------
// get_adaptation_proposals

Deno.test("get_adaptation_proposals lists pending, active and decided, owner-scoped", async () => {
  const t = toolHarness(registerGetAdaptationProposals, "get_adaptation_proposals", {
    v_adaptation_proposals: [{ proposal_id: "p1", kind: "deload", stale: false }],
    v_active_adaptations: [{ adaptation_id: "a1", kind: "volume_adjustment", in_effect: true }],
    adaptation_proposals: [
      { id: "a1", kind: "volume_adjustment", confirmed_at: "2026-12-01T00:00:00Z", dismissed_at: null },
      { id: "d1", kind: "deload", confirmed_at: null, dismissed_at: "2026-12-02T00:00:00Z" },
    ],
  });
  assertEquals(t.meta.readOnly, true);
  const body = payload(await t.run({}));
  assertEquals(body.data.pending.length, 1);
  assertEquals(body.data.active.length, 1);
  assertEquals(body.data.decided.map((d: Record<string, unknown>) => d.decision), ["confirmed", "dismissed"]);
  assertOwnerScoped(t.calls);
});

// ---------------------------------------------------------------------------
// lib

Deno.test("specNotes and freezeEvidence: notes only, trimmed evidence says it was trimmed", () => {
  assertEquals(
    specNotes({
      kind: "deload",
      modality: "strength",
      starts_on: "2026-12-07",
      ends_on: "2026-12-13",
      change: { volume_pct: -40, intensity: "held" },
      exercise_id: null,
      phase_id: null,
      disruption_id: null,
    }),
    [],
  );
  const big = {
    as_of: "2026-12-07",
    items: Array.from({ length: 60 }, (_, i) => ({ source: "x", i, pad: "y".repeat(1000) })),
    not_evaluable: [],
    reference: {} as never,
  };
  const frozen = freezeEvidence(big, "both");
  assertEquals((frozen.items as unknown[]).length < 60, true);
  assertEquals(typeof frozen.trimmed_items, "number");
});

Deno.test("freezeEvidence: 75 small items are capped at the column's 60-item CHECK, and say so", () => {
  const many = {
    as_of: "2026-12-07",
    items: Array.from({ length: 75 }, (_, i) => ({ source: "x", i })),
    not_evaluable: [],
    reference: {} as never,
  };
  const frozen = freezeEvidence(many, "both");
  const items = frozen.items as { i: number }[];
  // Far under the byte cap, so only the item cap can have trimmed these.
  assertEquals(new TextEncoder().encode(JSON.stringify(frozen)).byteLength < 28_000, true);
  assertEquals(items.length, 60);
  assertEquals(items[59].i, 59, "the earliest (highest priority) items are the ones kept");
  assertEquals(frozen.trimmed_items, 15);
});

Deno.test("freezeEvidence: the item cap and the byte cap add up in trimmed_items", () => {
  const both = {
    as_of: "2026-12-07",
    items: Array.from({ length: 75 }, (_, i) => ({ source: "x", i, pad: "y".repeat(1000) })),
    not_evaluable: [],
    reference: {} as never,
  };
  const frozen = freezeEvidence(both, "both");
  const kept = (frozen.items as unknown[]).length;
  assertEquals(kept < 60, true);
  assertEquals(frozen.trimmed_items, 75 - kept);
});

// ---------------------------------------------------------------------------
// Review fixes (PR #62)

Deno.test("buildEvidence: a withheld run is never read as a running gap", async () => {
  const base = fixtures().v_training_gaps[0];
  const f = fixtures({ v_training_gaps: [{
    ...base,
    last_run_on: null,
    days_since_run: null,
    running_band: null,
    running_withheld: true,
    logged_gap: null,
  }] });
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", f);
  const body = payload(await t.run({}));
  const items = body.data.items as Record<string, unknown>[];
  assertEquals(items.some((i) => i.source === "v_training_gaps" && i.side === "running"), false);
  assertEquals(items.some((i) => i.source === "v_training_gaps" && i.side === "strength"), true);
  assertStringIncludes(body.data.not_evaluable.join(" "), "Running gap: not evaluable");
});

Deno.test("buildEvidence: withheld endurance sessions are counted and the totals called partial", async () => {
  const f = fixtures({ v_weekly_session_load: [
    ...fixtures().v_weekly_session_load.map((w) => ({ ...w, withheld_sessions: 0 })),
    { week_start: day(-7), modality: "running", sessions: 0, rated_sessions: 0, load_au: null, duration_min: null, over_4h_sessions: 0, withheld_sessions: 3 },
  ] });
  const body = payload(await toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", f).run({}));
  assertStringIncludes(body.data.not_evaluable.join(" "), "3 endurance session(s)");
  assertStringIncludes(body.data.not_evaluable.join(" "), "partial, not low");
  // The unfiltered endurance rollup is no longer read at all.
  assertEquals(
    (body.data.items as Record<string, unknown>[]).some((i) => i.source === "v_weekly_endurance"),
    false,
  );
});

Deno.test("a load week of withheld sessions only is context, never a citation", () => {
  const withheldOnly = { source: "v_weekly_session_load", modality: "running", sessions: 0, withheld_sessions: 3 };
  const real = { source: "v_weekly_session_load", modality: "running", sessions: 2, withheld_sessions: 1 };
  assertEquals(isSummaryItem(withheldOnly), true);
  assertEquals(isSummaryItem(real), false);
  assertEquals(isSummaryItem({ source: "v_training_gaps", logged_gap: "none" }), true);
  assertEquals(isSummaryItem({ source: "v_training_gaps", side: "running", last_on: day(-3) }), false);
});

Deno.test("disruptionReaches: a disruption explains a gap only if it reaches the last session", () => {
  const items = [{ source: "v_training_gaps", side: "running", last_on: day(-12) }];
  // Ended before the last run: it did not stop running.
  assertEquals(disruptionReaches({ starts_on: day(-60), ends_on: day(-40) }, "running", items, today), false);
  // Ran through the last run: it did.
  assertEquals(disruptionReaches({ starts_on: day(-14), ends_on: day(-5) }, "running", items, today), true);
  assertEquals(disruptionReaches({ starts_on: day(-14), ends_on: null }, "running", items, today), true);
  // Not started yet.
  assertEquals(disruptionReaches({ starts_on: day(2), ends_on: null }, "running", items, today), false);
  // No readable last session on that side: it must still be running.
  assertEquals(disruptionReaches({ starts_on: day(-30), ends_on: day(-20) }, "strength", items, today), false);
  assertEquals(disruptionReaches({ starts_on: day(-30), ends_on: null }, "strength", items, today), true);
});

Deno.test("freezeEvidence keeps an open injury episode whatever its laterality", () => {
  const ep = { source: "v_symptom_episode_state", episode_id: "e1", body_region: "knee", side: "left" };
  const lift = { source: "v_strength_fatigue_flags", side: "strength", exercise_id: "Barbell_Squat" };
  for (const m of ["running", "strength"] as const) {
    const out = freezeEvidence({ as_of: today, items: [ep, lift], not_evaluable: [], reference: {} as never }, m);
    assertEquals((out.items as Record<string, unknown>[]).some((i) => i.episode_id === "e1"), true, m);
  }
});

Deno.test("freezeEvidence keeps at most 60 items and never trims what is pinned", () => {
  const many = Array.from({ length: 90 }, (_, n) => ({ source: "pain_checks", n }));
  const pin = { source: "disruptions", disruption_id: ILLNESS };
  const out = freezeEvidence(
    { as_of: today, items: many, not_evaluable: [], reference: {} as never },
    "both",
    [pin],
  );
  const items = out.items as Record<string, unknown>[];
  assertEquals(items.length, 60);
  assertEquals(items[0], pin);
  assertEquals(out.trimmed_items, 31);
});

Deno.test("a replan's disruption must stop the side it changes; 'both' needs both sides", async () => {
  // Lifted two days ago; a running_gap says nothing about lifting.
  const t = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: ILLNESS, kind: "running_gap", confirmed_at: "2026-12-01T00:00:00Z", starts_on: day(-14), ends_on: null }],
  }));
  const strength = await t.run({
    kind: "detraining_replan",
    modality: "strength",
    disruption_id: ILLNESS,
    change: { first_session_pct: 90 },
    explanation: "x",
  });
  assertStringIncludes(strength.content[0].text, `running_gap disruption (${day(-14)} to ongoing) does not stop it`);

  // The log shows a running gap only: a 'both' replan would cut lifting for nothing.
  const both = await proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures()).run({
    kind: "detraining_replan",
    modality: "both",
    change: { volume_pct: -25 },
    explanation: "x",
  });
  assertStringIncludes(both.content[0].text, "No gap over 7 days on strength");
  assertStringIncludes(both.content[0].text, "propose only the side that has one");

  // Total inactivity stops both sides.
  const ti = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: ILLNESS, kind: "total_inactivity", confirmed_at: "2026-12-01T00:00:00Z", starts_on: day(-14), ends_on: null }],
  }));
  const okBody = payload(await ti.run({
    kind: "detraining_replan",
    modality: "both",
    disruption_id: ILLNESS,
    change: { volume_pct: -25 },
    explanation: "Two weeks off everything (their words).",
  }));
  assertEquals(okBody.data.proposal.modality, "both");
});

Deno.test("the log's overall gap label is not evidence; a reported illness is", async () => {
  // Only a recent run on record: a strength deload would cite nothing but the label.
  const onlyRun = fixtures({
    v_training_gaps: [{
      today, last_lift_on: null, days_since_lift: null, strength_band: null,
      last_run_on: day(-1), days_since_run: 1, running_band: "up_to_7", logged_gap: "none",
    }],
    v_weekly_session_load: [],
    v_strength_fatigue_flags: [],
    v_wellbeing_signals: [],
    v_checkin_tag_counts: [],
  });
  const t = proposeHarness(registerProposeDeload, "propose_deload", onlyRun);
  const res = await t.run({ modality: "strength", explanation: "x" });
  assertStringIncludes(res.content[0].text, "no data on that side to cite");

  // Nothing logged at all, but the athlete reported an illness: that is the evidence.
  const empty = fixtures({
    v_training_gaps: [],
    v_weekly_session_load: [],
    v_strength_fatigue_flags: [],
    v_wellbeing_signals: [],
    v_checkin_tag_counts: [],
    disruptions: [{ id: ILLNESS, kind: "illness", confirmed_at: "2026-12-01T00:00:00Z", starts_on: day(-14), ends_on: null }],
  });
  const ill = proposeHarness(registerProposeAdjustment, "propose_adjustment", empty);
  const body = payload(await ill.run({
    kind: "illness_swap",
    modality: "both",
    disruption_id: ILLNESS,
    change: { easy_days: 2 },
    explanation: "Fever for two days (their words).",
  }));
  assertEquals(body.data.proposal.evidence_items, 1);
});

Deno.test("a concurrent identical proposal is answered with the row that won", async () => {
  const winner = {
    id: "p9", kind: "deload", modality: "running", exercise_id: null, phase_id: null, disruption_id: null,
    starts_on: today, ends_on: day(6), change: { volume_pct: -40, intensity: "held" },
  };
  let lost = false;
  // The first pending read finds nothing; the insert then loses to the twin
  // (unique violation), and the re-read finds the twin's row.
  const fx = new Proxy(fixtures(), {
    get: (o, k) => (k === "adaptation_proposals" ? (lost ? [winner] : []) : (o as Record<string, unknown>)[k as string]),
  }) as Record<string, unknown[]>;
  const t = proposeHarness(
    (s, db, ctx) => {
      const from = db.client.from.bind(db.client);
      const client = {
        ...db.client,
        from: (table: string) => {
          const q = from(table);
          if (table !== "adaptation_proposals") return q;
          return Object.assign(q, {
            insert: () => ({
              select: () => {
                lost = true;
                return Promise.resolve({ data: null, error: { code: "23505", message: "duplicate key" } });
              },
            }),
          });
        },
      };
      registerProposeDeload(s, { ...db, client } as typeof db, ctx);
    },
    "propose_deload",
    fx,
  );
  const body = payload(await t.run({ modality: "running", explanation: "x" }));
  assertEquals([body.data.proposal.proposal_id, body.metadata.already_proposed], ["p9", true]);
});

Deno.test("get_adaptation_proposals with proposal_id returns the frozen evidence", async () => {
  const frozen = { as_of: day(-3), items: [{ source: "v_strength_fatigue_flags", exercise_id: "Barbell_Squat" }], frozen: true };
  const t = toolHarness(registerGetAdaptationProposals, "get_adaptation_proposals", fixtures({
    adaptation_proposals: [{
      id: "p1", kind: "deload", modality: "strength", evidence: frozen,
      confirmed_at: null, dismissed_at: null,
    }],
  }));
  const body = payload(await t.run({ proposal_id: "44444444-4444-4444-8444-000000000001" }));
  assertEquals(body.data.proposal.evidence, frozen);
  assertEquals(body.data.proposal.decision, "pending");
  assertOwnerScoped(t.calls);
});

// Audit D-8: ids are checked like every other tool's (.guid()), so an id that
// is valid hex but not RFC-versioned, which Postgres stores happily, is not
// refused at the schema.
Deno.test("D-8: an id without RFC version bits is accepted, as every other tool accepts it", async () => {
  const t = toolHarness(registerGetAdaptationProposals, "get_adaptation_proposals", fixtures({
    adaptation_proposals: [{
      id: "p1", kind: "deload", modality: "strength", evidence: { frozen: true },
      confirmed_at: null, dismissed_at: null,
    }],
  }));
  const body = payload(await t.run({ proposal_id: "00000000-0000-0000-0000-000000000001" }));
  assertEquals(body.data.proposal.decision, "pending");
  let refused = false;
  try {
    await t.run({ proposal_id: "not-a-uuid" });
  } catch {
    refused = true;
  }
  assertEquals(refused, true, "a malformed id is still refused at the schema");
});

// ---------------------------------------------------------------------------
// TP-7: a one-lift load change is matched against the allowed actions

const EVIDENCE = { tag: "CONVENTION", source: "test source", population: "test population", risk: "fitness" };
const squatAction = (o: Record<string, unknown>) => ({
  modality: "strength",
  exercise_id: "Barbell_Squat",
  exercise_name: "Barbell Squat",
  tag: "CONVENTION",
  precedence: 6,
  outcome: "ok",
  reason: "x",
  evidence: EVIDENCE,
  from_load_kg: 100,
  ...o,
});
/** What guardrail_allowed_actions answers for the squat: double progression, or hold. */
const SQUAT_ALLOWED = {
  kind: "strength",
  on: today,
  actions: [
    squatAction({
      id: "Barbell_Squat.next", rule: "progression.double", move: "add", default: true,
      load_kg: [102.5, 102.5], load_pct: [2.5, 2.5], bounded_by: ["progression.double", "progression.add", "detraining"],
    }),
    squatAction({
      id: "Barbell_Squat.hold", rule: "progression.hold", move: "hold", default: false,
      load_kg: [100, 100], load_pct: [0, 0], bounded_by: ["progression.hold"],
    }),
  ],
  held: [],
  not_evaluable: [],
  evidence: [],
  params: {},
};
const withAllowed = (answer: unknown) => ({
  rpc: { guardrail_allowed_actions: () => ({ data: answer }) },
});
const loadChange = (load_pct: number, exercise_id: string | null = "Barbell_Squat") => ({
  kind: "load_adjustment",
  modality: "strength",
  change: { load_pct },
  ...(exercise_id === null ? {} : { exercise_id }),
  explanation: "All three sets of five at 100 kg, unrated.",
});
const harness = (answer: unknown) =>
  proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures(), TEST_USER, undefined, withAllowed(answer));

Deno.test("TP-7 propose_adjustment: a load change inside the lift's allowed actions is proposed and names the action", async () => {
  const t = harness(SQUAT_ALLOWED);
  const body = payload(await t.run(loadChange(2.5)));
  const call = t.rpcCalls.find((c) => c.name === "guardrail_allowed_actions")!;
  // Owner-scoped, one lift, and no target RPE from the model: it cannot widen its own range.
  assertEquals(call.args, { p_user: TEST_USER, p_kind: "strength", p_scope: { exercise_id: "Barbell_Squat" } });
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([ins.kind, ins.exercise_id, ins.change], ["load_adjustment", "Barbell_Squat", { load_pct: 2.5 }]);
  assertEquals(body.data.proposal.allowed_action.id, "Barbell_Squat.next");
  assertEquals(body.data.proposal.allowed_action.load_kg, [102.5, 102.5]);
  assertStringIncludes(body.metadata.allowed_action_note, "inside the action named");
  // TP-9: the action is stored as chosen, with the list it was chosen from
  // (ids, bounds and rules; no names, no prose), and the verdict passed it.
  assertEquals(ins.chosen_action_id, "Barbell_Squat.next");
  const snap = ins.allowed_actions as { sides: { strength: { scope: unknown; actions: Record<string, unknown>[] } } };
  assertEquals(snap.sides.strength.scope, { exercise_id: "Barbell_Squat" });
  assertEquals(snap.sides.strength.actions[0], {
    id: "Barbell_Squat.next", modality: "strength", rule: "progression.double", tag: "CONVENTION", outcome: "ok",
    bounded_by: ["progression.double", "progression.add", "detraining"], default: true, exercise_id: "Barbell_Squat",
    move: "add", from_load_kg: 100, load_kg: [102.5, 102.5], load_pct: [2.5, 2.5],
  });
  const g = ins.guardrail as { status: string; rules: { rule_key: string; outcome: string }[] };
  assertEquals([g.status, g.rules.map((r) => [r.rule_key, r.outcome])], ["passed", [["progression.double", "passed"]]]);
  // The action's bounding rules are citable, and frozen with their evidence when cited.
  const cites = harness(SQUAT_ALLOWED);
  payload(await cites.run({ ...loadChange(2.5), evidence_ids: ["progression.add"] }));
  const citedIns = cites.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(citedIns.cited_evidence_ids, ["progression.add"]);
  const frozenRules = ((citedIns.evidence as Record<string, unknown>).rule_evidence as { rule: string }[]).map((r) => r.rule);
  assertEquals(frozenRules.includes("progression.add"), true, "the cited rule is present in the snapshot");

  // Holding is an allowed action too.
  assertEquals(payload(await harness(SQUAT_ALLOWED).run(loadChange(0))).data.proposal.allowed_action.id, "Barbell_Squat.hold");
});

Deno.test("TP-7 propose_adjustment: a load change outside every allowed action is refused, nothing written, the loads listed", async () => {
  for (const pct of [5, 2.51, -10]) {
    const t = harness(SQUAT_ALLOWED);
    const res = await t.run(loadChange(pct));
    assertEquals(res.isError, true, `${pct}% refused`);
    const text = res.content[0].text;
    assertStringIncludes(text, "This load adjustment was refused by the guardrails");
    assertStringIncludes(text, "BLOCK progression.double [CONVENTION]");
    assertStringIncludes(text, "outside every allowed action for this lift");
    assertStringIncludes(text, "Barbell_Squat.next 102.5 kg (+2.5%), progression.double [CONVENTION], the default");
    assertStringIncludes(text, "Barbell_Squat.hold 100 kg (0%)");
    assertStringIncludes(text, "progression.double: CONVENTION; source test source; population test population; risk fitness");
    assertEquals(t.calls.some((c) => c.insert !== undefined), false, `${pct}%: nothing written`);
  }
});

Deno.test("TP-7 propose_adjustment: a whole-side load increase is refused; a whole-side reduction and running are not matched", async () => {
  const t = harness(SQUAT_ALLOWED);
  const res = await t.run(loadChange(5, null));
  assertStringIncludes(res.content[0].text, "A strength load increase is per lift");
  assertEquals(t.rpcCalls.some((c) => c.name === "guardrail_allowed_actions"), false, "refused before asking");
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);

  // TP-9: a whole-side reduction is matched to no action, but the side's
  // allowed actions are read (safety holds) and stored with it.
  const down = harness(SQUAT_ALLOWED);
  const body = payload(await down.run(loadChange(-10, null)));
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals("allowed_action" in body.data.proposal, false, "no lift, no allowed action named");
  assertEquals(down.rpcCalls.filter((c) => c.name === "guardrail_allowed_actions").map((c) => c.args),
    [{ p_user: TEST_USER, p_kind: "strength", p_scope: {} }], "the whole side, no lift");
  const downIns = down.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(downIns.chosen_action_id, null);
  const side = (downIns.allowed_actions as { sides: Record<string, { actions: { id: string }[] }> }).sides.strength;
  assertEquals(side.actions.map((a) => a.id), ["Barbell_Squat.next", "Barbell_Squat.hold"], "the list as checked");

  const run = harness(SQUAT_ALLOWED);
  payload(await run.run({ kind: "load_adjustment", modality: "running", change: { load_pct: 5 }, explanation: "x" }));
  assertEquals(run.rpcCalls.filter((c) => c.name === "guardrail_allowed_actions").map((c) => (c.args as { p_kind: string }).p_kind),
    ["running"], "running is not a lift: only its safety holds are read");
});

Deno.test("TP-7 propose_adjustment: a lift held by a fever is refused in either direction", async () => {
  const fever = {
    ...SQUAT_ALLOWED,
    actions: [],
    held: [{
      rule: "illness.fever", tag: "CONVENTION", precedence: 1, outcome: "block",
      reason: "Fever or chest symptoms: no training. Return gradually once they clear.", evidence: EVIDENCE,
    }],
  };
  for (const pct of [2.5, -10]) {
    const t = harness(fever);
    const res = await t.run(loadChange(pct));
    assertStringIncludes(res.content[0].text, "BLOCK illness.fever [CONVENTION]: Fever or chest symptoms");
    assertEquals(t.calls.some((c) => c.insert !== undefined), false);
  }
});

Deno.test("TP-7 propose_adjustment: a lift the table cannot judge refuses an increase and lets a reduction through, said", async () => {
  const unjudged = {
    ...SQUAT_ALLOWED,
    actions: [],
    not_evaluable: [{
      rule: "progression.unrated", tag: "CONVENTION", precedence: 6, outcome: "ok", evidence: EVIDENCE,
      exercise_id: "Barbell_Squat", exercise_name: "Barbell Squat",
      reason: "No finished session with working sets logged at a reps prescription of this lift: nothing to progress from.",
    }],
  };
  const up = harness(unjudged);
  const res = await up.run(loadChange(2.5));
  assertStringIncludes(res.content[0].text, "BLOCK progression.unrated [CONVENTION]: No finished session");
  assertStringIncludes(res.content[0].text, "unknown is never read as ready");
  assertEquals(up.calls.some((c) => c.insert !== undefined), false);

  const body = payload(await harness(unjudged).run(loadChange(-10)));
  assertEquals(body.data.proposal.allowed_action, null, "no action matched");
  assertStringIncludes(body.metadata.allowed_action_note, "not checked against the progression table");
});

Deno.test("TP-7 propose_adjustment: no answer from the engine is an error, never a pass", async () => {
  const t = harness(null);
  const res = await t.run(loadChange(2.5));
  assertEquals(res.isError, true);
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);
});

Deno.test("TP-7 matchLiftLoad: both ends inclusive, a hair outside refused, another lift's actions never match", () => {
  const backOff = {
    ...SQUAT_ALLOWED,
    actions: [
      squatAction({
        id: "Barbell_Squat.next", rule: "progression.back_off", move: "reduce", default: true, outcome: "warn",
        load_kg: [85, 90], load_pct: [-15, -10], bounded_by: ["progression.back_off"],
      }),
      squatAction({
        id: "Bench.next", exercise_id: "Bench", rule: "progression.add", move: "add", default: true,
        load_kg: [102.5, 102.5], load_pct: [2.5, 2.5], bounded_by: ["progression.add"],
      }),
    ],
  } as unknown as AllowedActions;
  const m = (load_pct: number) => matchLiftLoad(backOff, { exercise_id: "Barbell_Squat", load_pct });
  assertEquals([m(-15).refused, m(-10).refused, m(-12.5).allowed_action?.id], [false, false, "Barbell_Squat.next"]);
  assertEquals([m(-15.01).refused, m(-9.99).refused, m(2.5).refused], [true, true, true], "the bench's +2.5% is not the squat's");
  assertEquals(m(2.5).verdicts[0].rule, "progression.back_off", "refused under the lift's default rule");
  assertStringIncludes(describeAction(backOff.actions[0]), "Barbell_Squat.next 85-90 kg (-15% to -10%), progression.back_off");
});

// ---------------------------------------------------------------------------
// TP-9: provenance, evidence ids and outcomes

Deno.test("TP-9 get_adaptation_evidence: every item has a stable id, unique, read again the same", async () => {
  const read = async () =>
    payload(await toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures()).run({}))
      .data.items as Record<string, unknown>[];
  const items = await read();
  const ids = items.map((i) => i.id);
  assertEquals(ids.includes("gap.strength") && ids.includes("gap.running") && ids.includes("gap.logged"), true);
  assertEquals(ids.includes("flag.barbell_squat.e1rm_down"), true);
  assertEquals(ids.includes(`load.${day(-14)}.strength`) && ids.includes("signal.energy_morning"), true);
  assertEquals(ids.includes("tag.slept_badly"), true);
  assertEquals(new Set(ids).size, ids.length, "unique");
  assertEquals((await read()).map((i) => i.id), ids, "stable");
});

Deno.test("TP-9 propose: an id the frozen evidence does not hold is refused, with the ids it could cite; nothing written", async () => {
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures());
  const res = await t.run({ modality: "strength", explanation: "x", evidence_ids: ["flag.made_up", "gap.strength"] });
  assertEquals(res.isError, true);
  const text = res.content[0].text;
  assertStringIncludes(text, "evidence_ids flag.made_up is not in the evidence this proposal freezes");
  assertStringIncludes(text, "flag.barbell_squat.e1rm_down");
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);

  // A running item is not in a strength proposal's snapshot.
  const side = proposeHarness(registerProposeDeload, "propose_deload", fixtures());
  const off = await side.run({ modality: "strength", explanation: "x", evidence_ids: ["gap.running"] });
  assertStringIncludes(off.content[0].text, "gap.running is not in the evidence");

  // A rule the catalogue does not know is no citation either.
  const unknownRule = proposeHarness(registerProposeDeload, "propose_deload", fixtures(), TEST_USER, undefined, {
    rpc: {
      coach_state: () => ({ data: { state_version: 1, as_of: today, tz: "UTC", evidence: [{ id: "not.a_rule" }] } }),
      guardrail_rules_evidence: () => ({ data: [] }),
    },
  });
  const r = await unknownRule.run({ modality: "strength", explanation: "x", evidence_ids: ["not.a_rule"] });
  assertStringIncludes(r.content[0].text, "not.a_rule: not a catalogue rule");
  assertEquals(unknownRule.calls.some((c) => c.insert !== undefined), false);
});

Deno.test("TP-9 propose: item ids and a state rule id are stored; the rule's evidence is frozen with it", async () => {
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures(), TEST_USER, undefined, {
    rpc: {
      coach_state: () => ({
        data: { state_version: 1, as_of: today, tz: "UTC", evidence: [{ id: "strength.fatigue_flags", tag: "CONVENTION" }] },
      }),
    },
  });
  payload(await t.run({
    modality: "strength",
    explanation: "Squat e1RM fell three sessions running.",
    evidence_ids: ["flag.barbell_squat.e1rm_down", "strength.fatigue_flags", "flag.barbell_squat.e1rm_down"],
  }));
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(ins.cited_evidence_ids, ["flag.barbell_squat.e1rm_down", "strength.fatigue_flags"], "each once");
  const ev = ins.evidence as { items: { id: string }[]; rule_evidence: { rule: string; tag: string }[] };
  assertEquals(ev.items.some((i) => i.id === "flag.barbell_squat.e1rm_down"), true);
  assertEquals(ev.rule_evidence.find((r) => r.rule === "strength.fatigue_flags")?.tag, "CONVENTION");
});

Deno.test("TP-9 propose: the coach's prompt version and model come from the turn's token; the state is fingerprinted", async () => {
  const ctx = { requestId: "r", ephemeral: true, promptVersion: "2026-12-09.1", modelId: "claude-sonnet-5" };
  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures(), TEST_USER, ctx);
  const body = payload(await t.run({ modality: "strength", explanation: "x" }));
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([ins.prompt_version, ins.model_id], ["2026-12-09.1", "claude-sonnet-5"]);
  assertStringIncludes(body.metadata.provenance_note, "Prompt 2026-12-09.1, model claude-sonnet-5");
  assertEquals(ins.state_doc_sha256, await stateDocSha256({ ...FAKE_TRAINING_STATE }));
  // Key order does not change the fingerprint.
  const reordered = Object.fromEntries(Object.entries(FAKE_TRAINING_STATE).reverse());
  assertEquals(canonicalJson(reordered), canonicalJson(FAKE_TRAINING_STATE));
});

Deno.test("TP-9 propose: a training state that cannot be read, or of an unknown version, writes nothing", async () => {
  for (const answer of [{ error: { message: "boom" } }, { data: { state_version: 2, as_of: today, tz: "UTC" } }]) {
    const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures(), TEST_USER, undefined, {
      rpc: { coach_state: () => answer },
    });
    const res = await t.run({ modality: "strength", explanation: "x" });
    assertEquals(res.isError, true);
    assertEquals(t.calls.some((c) => c.insert !== undefined), false);
  }
});

const FEVER = {
  rule: "illness.fever", tag: "CONVENTION", precedence: 1, outcome: "block",
  reason: "Fever or chest symptoms: no training.", evidence: EVIDENCE,
};
const holding = (kind: string) => ({ kind, on: today, actions: [], held: [FEVER], not_evaluable: [], evidence: [] });

Deno.test("TP-9 engine: a safety hold refuses an increase on its side and warns a reduction; both sides are read", async () => {
  const opts = { rpc: { guardrail_allowed_actions: (a: unknown) => ({ data: holding((a as { p_kind: string }).p_kind) }) } };
  const up = proposeHarness(registerProposeAdjustment, "propose_adjustment", fixtures(), TEST_USER, undefined, opts);
  const refused = await up.run({ kind: "volume_adjustment", modality: "running", change: { volume_pct: 10 }, explanation: "x" });
  assertStringIncludes(refused.content[0].text, "A guardrail refused this draft: illness.fever (CONVENTION)");
  assertEquals(up.calls.some((c) => c.insert !== undefined), false);

  const t = proposeHarness(registerProposeDeload, "propose_deload", fixtures(), TEST_USER, undefined, opts);
  const body = payload(await t.run({ modality: "both", explanation: "Fever: back off both sides." }));
  assertEquals(t.rpcCalls.filter((c) => c.name === "guardrail_allowed_actions").map((c) => (c.args as { p_kind: string }).p_kind),
    ["strength", "running"]);
  const ins = t.calls.find((c) => c.table === "adaptation_proposals" && c.insert)!.insert as Record<string, unknown>;
  const g = ins.guardrail as { status: string; rules: { rule_key: string; outcome: string }[] };
  assertEquals([g.status, g.rules.map((r) => [r.rule_key, r.outcome])],
    ["warned", [["illness.fever", "warned"], ["illness.fever", "warned"]]]);
  assertEquals(Object.keys((ins.allowed_actions as { sides: object }).sides), ["strength", "running"]);
  assertEquals(body.data.proposal.guardrail, "warned");
  assertStringIncludes(body.metadata.guardrail_note, "strength and running side: illness.fever, illness.fever");
});

Deno.test("TP-9 engine: a human's draft outside the lift's list is warned, never refused", async () => {
  const t = toolHarness(registerGetAdaptationEvidence, "get_adaptation_evidence", fixtures(), TEST_USER, undefined, {
    rpc: { guardrail_allowed_actions: () => ({ data: SQUAT_ALLOWED }) },
  });
  const v = await allowedActionsEngine.checkAdaptation(t.db, {
    kind: "load_adjustment", modality: "strength", starts_on: today, ends_on: day(6),
    change: { load_pct: 10 }, exercise_id: "Barbell_Squat", phase_id: null, disruption_id: null,
  }, "human");
  assertEquals(v.status, "warned");
  assertEquals(v.rules.map((r) => [r.rule_key, r.outcome]), [["progression.double", "warned"]]);
});

Deno.test("TP-9 get_adaptation_proposals: a confirmed proposal carries its frozen outcome; provenance in full; hidden lifts dropped", async () => {
  const outcome = {
    version: 1, kind: "deload", windows: {}, not_evaluable: [],
    measures: { e1rm: [{ exercise_id: "Barbell_Squat", vs_band: "inside" }, { exercise_id: "Their_Lift", vs_band: "below" }] },
  };
  const rows = {
    ...fixtures({
      adaptation_proposals: [
        { id: "a1", kind: "deload", confirmed_at: "2026-12-01T00:00:00Z", dismissed_at: null, check_back_on: day(-1),
          evidence: { frozen: true }, state_doc_sha256: "a".repeat(64), state_version: 1, prompt_version: null,
          model_id: null, cited_evidence_ids: ["gap.strength"] },
        { id: "d1", kind: "deload", confirmed_at: null, dismissed_at: "2026-12-02T00:00:00Z" },
      ],
      exercises: [
        { id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] },
        { id: "Their_Lift", name: "x", source: "custom", exercise_owners: [{ user_id: "someone-else" }] },
      ],
    }),
    adaptation_outcomes: [{ proposal_id: "a1", evaluated_on: day(-1), outcome }],
    v_adaptation_proposals: [],
  };
  const t = toolHarness(registerGetAdaptationProposals, "get_adaptation_proposals", rows);
  const body = payload(await t.run({}));
  const [confirmed, dismissed] = body.data.decided as Record<string, unknown>[];
  assertEquals((confirmed.outcome as { evaluated_on: string }).evaluated_on, day(-1));
  assertEquals(((confirmed.outcome as { outcome: typeof outcome }).outcome.measures.e1rm).map((e) => e.exercise_id),
    ["Barbell_Squat"], "another account's private lift is dropped from what the model reads");
  assertEquals("outcome" in dismissed, false, "a dismissed proposal is never measured");
  assertOwnerScoped(t.calls);
  const outcomeRead = t.calls.find((c) => c.table === "adaptation_outcomes")!;
  assertEquals(outcomeRead.filters.includes(`eq:user_id=${TEST_USER}`), true);

  const one = payload(await toolHarness(registerGetAdaptationProposals, "get_adaptation_proposals", rows)
    .run({ proposal_id: "44444444-4444-4444-8444-000000000001" }));
  const p = one.data.proposal as Record<string, unknown>;
  assertEquals([p.state_version, p.prompt_version, p.model_id, p.cited_evidence_ids], [1, null, null, ["gap.strength"]]);
  assertStringIncludes(one.metadata.note, "outcome is null until the check-back job");
});
