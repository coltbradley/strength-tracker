import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import type { GuardrailEngine } from "../lib/adaptation.ts";
import { freezeEvidence, specNotes } from "../lib/adaptation.ts";
import {
  registerGetAdaptationEvidence,
  registerGetAdaptationProposals,
  registerProposeAdjustment,
  registerProposeDeload,
} from "./adaptation.ts";

const today = new Date().toISOString().slice(0, 10);
const day = (n: number) => {
  const d = new Date(`${today}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const ILLNESS = "33333333-3333-4333-8333-000000000001";
const STRESS = "33333333-3333-4333-8333-000000000002";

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
  v_weekly_endurance: [{ week_start: day(-14), activities: 2, runs: 2, moving_s: 5700, distance_m: 15000 }],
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
  assertStringIncludes(ne, "Resting-HR / HRV flag: not evaluated yet");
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
    v_weekly_endurance: [],
    v_strength_fatigue_flags: [],
    v_wellbeing_signals: [],
    v_checkin_tag_counts: [],
  }));
  const body = payload(await t.run({}));
  assertEquals(body.data.items, []);
  assertStringIncludes(body.data.not_evaluable.join(" "), "Nothing logged on either side yet");
});

// ---------------------------------------------------------------------------
// propose_deload

Deno.test("propose_deload writes an UNCONFIRMED coach row with server-built, frozen evidence", async () => {
  const t = toolHarness(registerProposeDeload, "propose_deload", fixtures());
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
  assertEquals((ins.guardrail as Record<string, unknown>).status, "not_evaluated");
  assertOwnerScoped(t.calls);
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(body.metadata.spec_notes, []);
  assertStringIncludes(body.metadata.guardrail_note, "ST-97");
});

Deno.test("propose_deload: outside the spec's band is said back, not silently stored as fine", async () => {
  const t = toolHarness(registerProposeDeload, "propose_deload", fixtures());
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
  const t = toolHarness(registerProposeDeload, "propose_deload", fixtures({
    v_training_gaps: [],
    v_weekly_session_load: [],
    v_weekly_endurance: [],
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
  const t = toolHarness(
    (s, db, ctx) => registerProposeDeload(s, db, ctx, refusing),
    "propose_deload",
    fixtures(),
  );
  const res = await t.run({ modality: "strength", explanation: "x" });
  assertStringIncludes(res.content[0].text, "deload.intensity_held");
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);
});

Deno.test("propose_deload: an unknown or private exercise is unknown; a proposal already pending is not doubled", async () => {
  const t = toolHarness(registerProposeDeload, "propose_deload", fixtures({
    exercises: [{ id: "Their_Lift", name: "x", source: "custom", exercise_owners: [{ user_id: "someone-else" }] }],
  }));
  const res = await t.run({ modality: "strength", exercise_id: "Their_Lift", explanation: "x" });
  assertStringIncludes(res.content[0].text, "Unknown exercise_id");

  const pending = toolHarness(registerProposeDeload, "propose_deload", fixtures({
    adaptation_proposals: [{
      id: "p1",
      kind: "deload",
      modality: "strength",
      exercise_id: null,
      starts_on: today,
      ends_on: day(6),
    }],
  }));
  const body = payload(await pending.run({ modality: "strength", explanation: "x" }));
  assertEquals([body.data.proposal.proposal_id, body.metadata.already_proposed], ["p1", true]);
  assertEquals(pending.calls.some((c) => c.insert !== undefined), false);
});

// ---------------------------------------------------------------------------
// propose_adjustment

Deno.test("propose_adjustment: a swap needs the disruption it answers", async () => {
  const none = toolHarness(registerProposeAdjustment, "propose_adjustment", fixtures());
  const res = await none.run({
    kind: "illness_swap",
    modality: "running",
    change: { swap: "easy_for_quality", easy_days: 2 },
    explanation: "Two fever days.",
  });
  assertStringIncludes(res.content[0].text, "needs the illness");

  // A coach-proposed disruption is not a fact until the athlete confirms it.
  const unconfirmed = toolHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: ILLNESS, kind: "illness", confirmed_at: null }],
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

  const t = toolHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: ILLNESS, kind: "illness", confirmed_at: "2026-12-01T00:00:00Z" }],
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
  assertEquals((ins.evidence as Record<string, Record<string, unknown>>).disruption.status, "confirmed");
  assertEquals(body.data.proposal.modality, "both");
  assertOwnerScoped(t.calls);

  const wrongKind = toolHarness(registerProposeAdjustment, "propose_adjustment", fixtures({
    disruptions: [{ id: STRESS, kind: "travel", confirmed_at: "2026-12-01T00:00:00Z" }],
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
  const t = toolHarness(registerProposeAdjustment, "propose_adjustment", fixtures());
  const noGap = await t.run({
    kind: "detraining_replan",
    modality: "strength",
    change: { first_session_pct: 90 },
    explanation: "x",
  });
  assertStringIncludes(noGap.content[0].text, "no gap over 7 days");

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
  const t = toolHarness(registerProposeAdjustment, "propose_adjustment", fixtures());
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
