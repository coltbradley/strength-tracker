// ST-183 (audit D-10) and #116: open coach proposals are capped per athlete in
// the database (cap_open_proposals, 20261208080000 and 20261208230000), so
// every writer is bound. The count, what it ignores (confirmed, dismissed,
// stale season drafts, a superseded plan's phase changes, a discarded race's
// debriefs) and the refusal itself are proven against Postgres in
// scripts/validate-db.mjs. Here: each tool turns that refusal into a clear
// tool error carrying the database's words, still answers an exact repeat at
// the cap without writing, and does not pass any other insert failure through
// as if it were the cap.
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import type { FakeError } from "../lib/testing.ts";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerProposeAdjustment, registerProposeDeload } from "./adaptation.ts";
import { registerProposeActivityAnnotation } from "./annotations.ts";
import { registerProposeInjuryEpisode } from "./propose_injury_episode.ts";
import { registerProposeRaceDebrief } from "./race_debriefs.ts";
import { registerProposePhaseChange, registerProposeSeason, registerRecordDisruption } from "./seasons.ts";

const EPHEMERAL = { requestId: "t", ephemeral: true };
const HINT = "Nothing was written. Ask them to confirm or dismiss the waiting ones in the app, then propose again.";
const capError = (n: number, what: string): FakeError => ({
  code: "54000",
  message: `the athlete already has ${n} ${what} waiting, the most allowed at once`,
  hint: HINT,
});

/** Make the INSERT on `table` fail with `error`; every read keeps its fixture. */
function failInsert(t: { db: unknown }, table: string, error: FakeError) {
  const client = (t.db as { client: { from: (name: string) => Record<string, unknown> } }).client;
  const from = client.from.bind(client);
  client.from = (name: string) => {
    const q = from(name);
    if (name !== table) return q;
    const insert = (q.insert as (row: unknown) => unknown).bind(q);
    q.insert = (row: unknown) => {
      insert(row); // still recorded
      return { select: () => Promise.resolve({ data: null, error }) };
    };
    return q;
  };
}

const quietly = async <T>(fn: () => Promise<T>): Promise<T> => {
  const log = console.log, error = console.error;
  console.log = console.error = () => {};
  try {
    return await fn();
  } finally {
    console.log = log;
    console.error = error;
  }
};

const SEASON = {
  objective: "Spring half marathon",
  lead: "endurance",
  phases: [{ name: "Base", kind: "base", modality: "running", starts_on: "2027-01-04", ends_on: "2027-02-28" }],
};

Deno.test("ST-183: propose_season at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [], training_plans: [], season_proposals: [] },
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "season_proposals", capError(5, "season drafts"));
  const res = await t.run(SEASON);
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This season draft was refused");
  assertStringIncludes(res.content[0].text, "already has 5 season drafts waiting");
  assertStringIncludes(res.content[0].text, HINT);
  assertEquals(t.calls.filter((c) => c.table === "season_proposals" && c.insert).length, 1, "one attempt");
});

Deno.test("ST-183: propose_season answers an exact repeat at the cap without writing", async () => {
  const first = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [],
    training_plans: [],
    season_proposals: [],
  });
  await first.run(SEASON);
  const written = first.calls.find((c) => c.table === "season_proposals" && c.insert)!.insert as Record<string, unknown>;
  const again = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [],
    training_plans: [],
    season_proposals: [JSON.parse(JSON.stringify({ ...written, id: "existing" }))],
  });
  failInsert(again, "season_proposals", capError(5, "season drafts"));
  const body = payload(await again.run(SEASON));
  assertEquals([body.metadata.already_proposed, body.data.proposal.proposal_id], [true, "existing"]);
  assertEquals(again.calls.some((c) => c.insert), false);
});

Deno.test("ST-183: propose_injury_episode at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerProposeInjuryEpisode,
    "propose_injury_episode",
    { symptom_episodes: [] },
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "symptom_episodes", capError(10, "injury proposals"));
  const res = await t.run({ region: "Knee", side: "left", onset: "2026-11-20", status: "active" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This injury proposal was refused");
  assertStringIncludes(res.content[0].text, "already has 10 injury proposals waiting");
  assertStringIncludes(res.content[0].text, HINT);
});

Deno.test("ST-183: record_disruption at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerRecordDisruption,
    "record_disruption",
    { disruptions: [] },
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "disruptions", capError(10, "disruption proposals"));
  const res = await t.run({ kind: "illness", starts_on: "2026-11-20", ends_on: "2026-11-27" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This disruption was refused");
  assertStringIncludes(res.content[0].text, "already has 10 disruption proposals waiting");
});

Deno.test("ST-183: any other insert failure stays an unexpected error, not a refusal", async () => {
  const t = toolHarness(registerRecordDisruption, "record_disruption", { disruptions: [] });
  failInsert(t, "disruptions", { code: "23514", message: "new row violates check constraint \"x\"" });
  const res = await quietly(() => t.run({ kind: "illness", starts_on: "2026-11-20" }));
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "Unexpected server error");
});

// ---------------------------------------------------------------------------
// #116: adaptation_proposals (8), phase_transitions (6), activity_annotations
// (10), race_debriefs (5).

const today = new Date().toISOString().slice(0, 10);
const day = (n: number) => {
  const d = new Date(`${today}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

/** Enough of a lifter's and runner's log for an adaptation to cite something. */
const adaptationFixtures = (pending: unknown[] = []) => ({
  v_training_gaps: [{
    today,
    last_lift_on: day(-2),
    days_since_lift: 2,
    strength_band: "up_to_7",
    last_run_on: day(-3),
    days_since_run: 3,
    running_band: "up_to_7",
    logged_gap: null,
  }],
  v_strength_fatigue_flags: [{
    exercise_id: "Barbell_Squat",
    flag: "e1rm_down",
    latest_session_id: "s3",
    latest_performed_at: `${day(-2)}T18:00:00Z`,
    load_kg: null,
    reps: null,
    evidence: [{ best_e1rm_kg: 142 }, { best_e1rm_kg: 139 }, { best_e1rm_kg: 136 }],
  }],
  v_weekly_session_load: [
    {
      week_start: day(-7),
      modality: "running",
      sessions: 3,
      rated_sessions: 3,
      load_au: 600,
      duration_min: 150,
      over_4h_sessions: 0,
    },
  ],
  adaptation_proposals: pending,
});

Deno.test("#116: propose_deload at the cap says how many adaptations are waiting and what to do", async () => {
  const t = toolHarness(registerProposeDeload, "propose_deload", adaptationFixtures(), TEST_USER, EPHEMERAL);
  failInsert(t, "adaptation_proposals", capError(8, "adaptation proposals"));
  const res = await t.run({
    modality: "strength",
    explanation: "Squat e1RM 142 -> 139 -> 136.",
    evidence_ids: ["flag.barbell_squat.e1rm_down"],
  });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This adaptation proposal was refused");
  assertStringIncludes(res.content[0].text, "already has 8 adaptation proposals waiting");
  assertStringIncludes(res.content[0].text, HINT);
  assertEquals(t.calls.filter((c) => c.table === "adaptation_proposals" && c.insert).length, 1, "one attempt");
});

Deno.test("#116: propose_adjustment shares the path and the refusal", async () => {
  const t = toolHarness(registerProposeAdjustment, "propose_adjustment", adaptationFixtures(), TEST_USER, EPHEMERAL);
  failInsert(t, "adaptation_proposals", capError(8, "adaptation proposals"));
  const res = await t.run({
    kind: "volume_adjustment",
    modality: "running",
    change: { volume_pct: -20 },
    explanation: "Three hard weeks in a row.",
    evidence_ids: [`load.${day(-7)}.running`],
  });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This adaptation proposal was refused");
  assertStringIncludes(res.content[0].text, "already has 8 adaptation proposals waiting");
});

Deno.test("#116: propose_deload answers an exact repeat at the cap without writing", async () => {
  const t = toolHarness(
    registerProposeDeload,
    "propose_deload",
    adaptationFixtures([{
      id: "p1",
      kind: "deload",
      modality: "strength",
      exercise_id: null,
      phase_id: null,
      disruption_id: null,
      starts_on: today,
      ends_on: day(6),
      change: { intensity: "held", volume_pct: -40 },
    }]),
  );
  failInsert(t, "adaptation_proposals", capError(8, "adaptation proposals"));
  const body = payload(await t.run({
    modality: "strength",
    explanation: "Squat e1RM 142 -> 139 -> 136.",
    evidence_ids: ["flag.barbell_squat.e1rm_down"],
  }));
  assertEquals([body.metadata.already_proposed, body.data.proposal.proposal_id], [true, "p1"]);
  assertEquals(t.calls.some((c) => c.insert), false);
});

const PLAN = "11111111-1111-4111-8111-111111111111";
const P_BASE = "22222222-2222-4222-8222-000000000003";
const P_BUILD = "22222222-2222-4222-8222-000000000004";
const phaseFixtures = (pending: unknown[] = []) => ({
  training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
  plan_phases: [
    { id: P_BASE, name: "Base", position: 0, modality: "running", starts_on: "2027-01-04", ends_on: "2027-02-28" },
    { id: P_BUILD, name: "Build", position: 1, modality: "running", starts_on: "2027-03-01", ends_on: "2027-04-25" },
  ],
  v_phase_state: [
    { track: "running", phase_id: P_BASE, phase_name: "Base", days_in_phase: 30, current_ends_on: "2027-02-28" },
  ],
  phase_transitions: pending,
});
const EXTEND = {
  kind: "extend",
  track: "running",
  effective_on: "2026-12-01",
  revised_ends_on: "2027-03-14",
  reason: "Long run stalled at 2h; two more weeks of base.",
  // #189: the gate the harness's evaluation of Base holds.
  evidence_ids: ["time_in_phase"],
};

Deno.test("#116: propose_phase_change at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(registerProposePhaseChange, "propose_phase_change", phaseFixtures(), TEST_USER, EPHEMERAL);
  failInsert(t, "phase_transitions", capError(6, "phase change proposals"));
  const res = await t.run(EXTEND);
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This phase change was refused");
  assertStringIncludes(res.content[0].text, "already has 6 phase change proposals waiting");
  assertStringIncludes(res.content[0].text, HINT);
  assertEquals(t.calls.filter((c) => c.table === "phase_transitions" && c.insert).length, 1, "one attempt");
});

Deno.test("#116: propose_phase_change answers an exact repeat at the cap without writing", async () => {
  const t = toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    phaseFixtures([{
      id: "pt1",
      kind: "extend",
      from_phase_id: P_BASE,
      to_phase_id: P_BASE,
      effective_on: EXTEND.effective_on,
      revised_ends_on: EXTEND.revised_ends_on,
    }]),
  );
  failInsert(t, "phase_transitions", capError(6, "phase change proposals"));
  const body = payload(await t.run(EXTEND));
  assertEquals([body.metadata.already_proposed, body.data.proposal.transition_id], [true, "pt1"]);
  assertEquals(t.calls.some((c) => c.insert), false);
});

const ACT = "11111111-1111-4111-8111-222222222222";
const annotationFixtures = (pending: unknown[] = []) => ({
  activities: [{ id: ACT, duplicate_of: null }],
  v_live_activities: [{ id: ACT }],
  v_activity_annotation_proposals: pending,
});

Deno.test("#116: propose_activity_annotation at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerProposeActivityAnnotation,
    "propose_activity_annotation",
    annotationFixtures(),
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "activity_annotations", capError(10, "annotation proposals"));
  const res = await t.run({ activity_id: ACT, carbs_g: 60, hr_source: "chest_strap" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This annotation was refused");
  assertStringIncludes(res.content[0].text, "already has 10 annotation proposals waiting");
  assertStringIncludes(res.content[0].text, HINT);
  assertEquals(t.calls.filter((c) => c.table === "activity_annotations" && c.insert).length, 1, "one attempt");
});

Deno.test("#116: propose_activity_annotation answers an exact repeat at the cap without writing", async () => {
  const t = toolHarness(
    registerProposeActivityAnnotation,
    "propose_activity_annotation",
    annotationFixtures([{
      annotation_id: "a1",
      carbs_g: 60,
      sodium_mg: null,
      fluid_ml: null,
      gear_id: null,
      hr_source: null,
      note: null,
    }]),
  );
  failInsert(t, "activity_annotations", capError(10, "annotation proposals"));
  const body = payload(await t.run({ activity_id: ACT, carbs_g: 60 }));
  assertEquals([body.metadata.already_proposed, body.data.proposal.annotation_id], [true, "a1"]);
  assertEquals(t.calls.some((c) => c.insert), false);
});

const RACE = "44444444-4444-4444-8444-444444444444";
const raceFixtures = () => ({
  events: [{ id: RACE, kind: "race", name: "Hill 50k", event_on: "2026-11-01", discarded_at: null }],
  race_debriefs: [],
});

Deno.test("#116: propose_race_debrief at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(registerProposeRaceDebrief, "propose_race_debrief", raceFixtures(), TEST_USER, EPHEMERAL);
  failInsert(t, "race_debriefs", capError(5, "race debrief proposals"));
  const res = await t.run({ event_id: RACE, finish_s: 21600, lessons: "start slower" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This race debrief was refused");
  assertStringIncludes(res.content[0].text, "already has 5 race debrief proposals waiting");
  assertStringIncludes(res.content[0].text, HINT);
  assertEquals(t.calls.filter((c) => c.table === "race_debriefs" && c.insert).length, 1, "one attempt");
});

Deno.test("#116: any other insert failure on the new writers stays an unexpected error, not a refusal", async () => {
  const other: FakeError = { code: "23514", message: "new row violates check constraint \"x\"" };
  const debrief = toolHarness(registerProposeRaceDebrief, "propose_race_debrief", raceFixtures());
  failInsert(debrief, "race_debriefs", other);
  const notes = toolHarness(registerProposeActivityAnnotation, "propose_activity_annotation", annotationFixtures());
  failInsert(notes, "activity_annotations", other);
  const phase = toolHarness(registerProposePhaseChange, "propose_phase_change", phaseFixtures());
  failInsert(phase, "phase_transitions", other);
  const deload = toolHarness(registerProposeDeload, "propose_deload", adaptationFixtures());
  failInsert(deload, "adaptation_proposals", other);
  const results = await quietly(() =>
    Promise.all([
      debrief.run({ event_id: RACE, finish_s: 21600 }),
      notes.run({ activity_id: ACT, carbs_g: 60 }),
      phase.run(EXTEND),
      deload.run({ modality: "strength", explanation: "x", evidence_ids: ["flag.barbell_squat.e1rm_down"] }),
    ])
  );
  for (const res of results) {
    assertEquals(res.isError, true);
    assertStringIncludes(res.content[0].text, "Unexpected server error");
  }
});
