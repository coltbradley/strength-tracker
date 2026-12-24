import {
  assertEquals,
  assertStringIncludes,
  assertThrows,
} from "jsr:@std/assert@^1";
import type { FakeError } from "../lib/testing.ts";
import { FAKE_RULE_EVIDENCE, FAKE_TRAINING_STATE, payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { type RequestContext, ToolError } from "../lib/errors.ts";
import { GATE_CATALOGUE } from "../lib/seasons.ts";
import { stateDocSha256 } from "../lib/trainingState.ts";
import {
  type PhaseLite,
  registerGetSeason,
  registerProposePhaseChange,
  registerProposeSeason,
  registerRecordDisruption,
  resolveTransition,
  type StateLite,
  validateSeason,
} from "./seasons.ts";

const EPHEMERAL = { requestId: "t", ephemeral: true };

/** An unexpected error is logged by guard(); keep the test output to the asserts. */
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
const PLAN ="11111111-1111-4111-8111-111111111111";
const P_ACC = "22222222-2222-4222-8222-000000000001";
const P_INT = "22222222-2222-4222-8222-000000000002";
const P_BASE = "22222222-2222-4222-8222-000000000003";
const P_BUILD = "22222222-2222-4222-8222-000000000004";
const OTHER = "00000000-0000-4000-8000-000000000999";

const SQUAT = { id: "Barbell_Squat", source: "curated", exercise_owners: [] };
const THEIRS = {
  id: "Their_Custom",
  source: "custom",
  exercise_owners: [{ user_id: OTHER }],
};

const season = (over: Record<string, unknown> = {}) => ({
  objective: "100 km trail in June with strength throughout",
  lead: "endurance",
  phases: [
    {
      name: "Accumulation",
      kind: "accumulation",
      modality: "strength",
      starts_on: "2027-01-04",
      ends_on: "2027-02-14",
      exit_gates: {
        all: [{ gate: "working_sets_done" }, { gate: "time_in_phase", min_weeks: 4, max_weeks: 7 }],
        any: [{ gate: "e1rm_gain", exercise_id: "Barbell_Squat" }],
      },
      periodization_model: "undulating",
    },
    {
      name: "Base",
      kind: "base",
      modality: "running",
      starts_on: "2027-01-04",
      ends_on: "2027-02-28",
      exit_gates: { all: [{ gate: "long_run_reached", duration_min: 150 }, { gate: "no_reported_pain" }] },
    },
  ],
  events: [
    {
      kind: "race",
      name: "Mountain 100k",
      event_on: "2027-06-12",
      priority: "A",
      distance_km: 100,
      ascent_m: 5200,
      descent_m: 5200,
      terrain: "trail",
    },
  ],
  goals: [{ kind: "race", priority: "A", label: "Finish the 100k", event_index: 0 }],
  ...over,
});

// ---------------------------------------------------------------------------
// propose_season

Deno.test("propose_season writes an UNCONFIRMED draft and never touches the live plan", async () => {
  const live = { id: PLAN, objective: "Old plan", confirmed_at: "2026-11-01T00:00:00Z" };
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [live], season_proposals: [] },
    TEST_USER,
    EPHEMERAL, // the in-app coach may draft
  );
  const body = payload(await t.run(season()));
  const insert = t.calls.find((c) => c.table === "season_proposals" && c.insert)!;
  const row = insert.insert as Record<string, unknown>;
  assertEquals(row.user_id, TEST_USER);
  assertEquals(row.live_plan_id, PLAN);
  assertEquals("confirmed_at" in row, false);
  assertEquals(row.starts_on, "2027-01-04");
  assertEquals(row.ends_on, "2027-02-28");
  assertEquals((row.phases as unknown[]).length, 2);
  // Nothing writes training_plans, plan_phases or transitions, and no RPC runs.
  for (const c of t.calls) {
    if (["training_plans", "plan_phases", "phase_transitions", "events"].includes(c.table)) {
      assertEquals(c.insert, undefined, `${c.table} insert`);
      assertEquals(c.update, undefined, `${c.table} update`);
    }
  }
  // Only reads: the timezone, the guardrails engine's verdict on the draft and
  // the owner's training state, fingerprinted (#189).
  assertEquals(
    t.rpcCalls.filter((r) => !["app_tz", "guardrail_check_season", "coach_state"].includes(r.name)),
    [],
  );
  assertEquals(t.rpcCalls.filter((r) => r.name === "coach_state").map((r) => r.args), [{ p_user: TEST_USER }]);
  // The live-plan read is owner-scoped.
  const planRead = t.calls.find((c) => c.table === "training_plans")!;
  assertEquals(planRead.filters, [`eq:user_id=${TEST_USER}`, "is:superseded_at=null"]);
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(body.data.replaces_on_confirm.plan_id, PLAN);
  assertStringIncludes(body.metadata.note, "NOT confirmed");
});

Deno.test("propose_season refuses another user's custom exercise as unknown", async () => {
  const t = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [SQUAT, THEIRS],
    training_plans: [],
    season_proposals: [],
  });
  const s = season();
  (s.phases[0] as Record<string, unknown>).primary_exercise_ids = ["Their_Custom"];
  const res = await t.run(s);
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "Unknown exercise id(s): Their_Custom");
  assertEquals(t.calls.some((c) => c.insert), false);
});

Deno.test("propose_season refuses a gate outside the closed vocabulary", async () => {
  const t = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [SQUAT],
    training_plans: [],
    season_proposals: [],
  });
  const s = season();
  (s.phases[1] as Record<string, unknown>).exit_gates = {
    all: [{ gate: "adherence_pct", min: 0.8 }],
  };
  const res = await t.run(s);
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "unknown gate 'adherence_pct'");
});

Deno.test("propose_season: the same draft twice is one draft", async () => {
  const first = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [SQUAT],
    training_plans: [],
    season_proposals: [],
  });
  await first.run(season());
  const written = first.calls.find((c) => c.table === "season_proposals" && c.insert)!
    .insert as Record<string, unknown>;
  // Postgres hands jsonb back with its own key order; equality must not care.
  const stored = JSON.parse(JSON.stringify({ ...written, id: "existing" }));
  const again = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [SQUAT],
    training_plans: [],
    season_proposals: [stored],
  });
  const body = payload(await again.run(season()));
  assertEquals(body.metadata.already_proposed, true);
  assertEquals(body.data.proposal.proposal_id, "existing");
  assertEquals(again.calls.some((c) => c.insert), false);
  assertStringIncludes(body.metadata.provenance_note, "keeps the provenance it was stored with");
});

// #189: the provenance TP-9 gave adaptation proposals, on a season draft.
const COACH_TURN = { requestId: "r", ephemeral: true, promptVersion: "2026-12-09.1", modelId: "claude-sonnet-5" };

Deno.test("#189 propose_season stores the state's fingerprint and the coach turn's prompt and model", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    COACH_TURN,
  );
  const body = payload(await t.run(season()));
  const row = t.calls.find((c) => c.table === "season_proposals" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(
    [row.state_doc_sha256, row.state_version, row.prompt_version, row.model_id],
    [await stateDocSha256({ ...FAKE_TRAINING_STATE }), 1, "2026-12-09.1", "claude-sonnet-5"],
  );
  assertEquals("cited_evidence_ids" in row, false, "a season draft freezes no evidence, so it cites none");
  assertStringIncludes(body.metadata.provenance_note, "Prompt 2026-12-09.1, model claude-sonnet-5");
  assertStringIncludes(body.metadata.provenance_note, "state_version 1");
});

Deno.test("#189 propose_season from another client stores no prompt or model, and an unreadable state writes nothing", async () => {
  const desktop = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [SQUAT],
    training_plans: [],
    season_proposals: [],
  });
  const body = payload(await desktop.run(season()));
  const row = desktop.calls.find((c) => c.table === "season_proposals" && c.insert)!.insert as Record<string, unknown>;
  // Every key on every row (the bulk-insert rule), null rather than a guess.
  assertEquals([row.prompt_version, row.model_id], [null, null]);
  assertEquals(typeof row.state_doc_sha256, "string");
  assertStringIncludes(body.metadata.provenance_note, "not the in-app coach");

  for (const answer of [{ error: { message: "boom" } }, { data: { state_version: 2, as_of: "2026-12-09", tz: "UTC" } }]) {
    const t = toolHarness(
      registerProposeSeason,
      "propose_season",
      { exercises: [SQUAT], training_plans: [], season_proposals: [] },
      TEST_USER,
      COACH_TURN,
      { rpc: { coach_state: () => answer } },
    );
    const res = await quietly(() => t.run(season()));
    assertEquals(res.isError, true);
    assertEquals(t.calls.some((c) => c.insert), false, "never written without its fingerprint");
  }
});

Deno.test("validateSeason: same-side overlap, kind/modality and goal references", () => {
  const s = season();
  assertThrows(
    () =>
      validateSeason({
        ...s,
        phases: [s.phases[1], { ...s.phases[1], name: "Build", kind: "build", starts_on: "2027-02-20", ends_on: "2027-03-31" }],
      } as never),
    ToolError,
    "overlap",
  );
  assertThrows(
    () => validateSeason({ ...s, phases: [{ ...s.phases[0], modality: "running" }] } as never),
    ToolError,
    "cannot be modality",
  );
  assertThrows(
    () => validateSeason({ ...s, goals: [{ kind: "race", priority: "A", label: "x", event_index: 3 }] } as never),
    ToolError,
    "past this proposal",
  );
  assertThrows(
    () => validateSeason({ ...s, goals: [{ kind: "race", priority: "A", label: "x" }] } as never),
    ToolError,
    "points at its event",
  );
  assertThrows(
    () =>
      validateSeason({
        ...s,
        events: [{ kind: "strength_test", name: "Squat 1RM", event_on: "2027-03-01", priority: "B", distance_km: 5 }],
        goals: [],
      } as never),
    ToolError,
    "strength_test",
  );
  const ok = validateSeason(s as never);
  assertEquals([ok.starts_on, ok.ends_on], ["2027-01-04", "2027-02-28"]);
});

Deno.test("validateSeason: a side's phases are listed in date order (position is time)", () => {
  const s = season();
  const later = { ...s.phases[1], name: "Build", kind: "build", starts_on: "2027-03-01", ends_on: "2027-03-31" };
  assertThrows(
    () => validateSeason({ ...s, phases: [s.phases[0], later, s.phases[1]] } as never),
    ToolError,
    "date order",
  );
  validateSeason({ ...s, phases: [s.phases[0], s.phases[1], later] } as never);
});

// ---------------------------------------------------------------------------
// #199: one lead per block. Phases that share days are one block; two
// different non-null block_lead values in it are refused, here first and by
// the database (block_lead_conflict, 20261209130000) on the same draft.

/** Accumulation (strength, 01-04..02-14) and Base (running, 01-04..02-28)
 *  share days: one block. Leads as given; undefined leaves block_lead unset. */
const ledSeason = (accLead?: string, baseLead?: string) => {
  const s = season();
  const [acc, base] = s.phases as Record<string, unknown>[];
  return {
    ...s,
    phases: [
      accLead === undefined ? acc : { ...acc, block_lead: accLead },
      baseLead === undefined ? base : { ...base, block_lead: baseLead },
    ],
  };
};

Deno.test("#199 validateSeason: one lead per block; unset inherits the season's lead", () => {
  assertThrows(
    () => validateSeason(ledSeason("strength", "endurance") as never),
    ToolError,
    'Phases "Accumulation" (strength, 2027-01-04 to 2027-02-14) and "Base" (running, 2027-01-04 to 2027-02-28) share days',
  );
  assertThrows(
    () => validateSeason(ledSeason("balanced", "strength") as never),
    ToolError,
    "a block has one lead: they name two (balanced and strength)",
  );
  validateSeason(ledSeason("endurance", "endurance") as never);
  // The season (season()) is endurance-led: unset beside its own lead is one lead.
  validateSeason(ledSeason(undefined, "endurance") as never);
  validateSeason(ledSeason("endurance") as never);
  validateSeason(ledSeason() as never);
  // Two blocks with one lead each: different leads in different blocks.
  const two = ledSeason("endurance", "endurance");
  two.phases.push(
    { name: "Intensification", kind: "intensification", modality: "strength", starts_on: "2027-03-01", ends_on: "2027-03-28", block_lead: "strength" },
    { name: "Build", kind: "build", modality: "running", starts_on: "2027-03-01", ends_on: "2027-03-28", block_lead: "strength" },
  );
  validateSeason(two as never);
  // ...but a phase of the second block reaching back into the first is one block.
  two.phases[3] = { ...two.phases[3], starts_on: "2027-02-14" } as never;
  two.phases[1] = { ...two.phases[1], ends_on: "2027-02-13" } as never;
  assertThrows(() => validateSeason(two as never), ToolError, '"Accumulation"');
});

// #199 follow-up (decisions.md 2026-12-09): the check compares EFFECTIVE leads,
// block_lead ?? the season's lead, as block_lead_conflict(phases, season_lead)
// does in the database (20261209230000).
Deno.test("#199 validateSeason: an unset lead is the season's, so it conflicts beside a phase naming another", () => {
  // Endurance season; Accumulation names strength, Base inherits endurance.
  assertThrows(
    () => validateSeason(ledSeason("strength") as never),
    ToolError,
    "a block has one lead: they name two (strength and the season's endurance)",
  );
  assertThrows(
    () => validateSeason(ledSeason(undefined, "balanced") as never),
    ToolError,
    "they name two (the season's endurance and balanced)",
  );
  // The hint names the season's lead.
  assertThrows(() => validateSeason(ledSeason("strength") as never), ToolError, "unset means the season's lead (endurance)");
  // A strength-led season makes the same draft one lead.
  validateSeason({ ...ledSeason("strength"), lead: "strength" } as never);
  // No season lead: an unset phase has no lead and never conflicts.
  const { lead: _lead, ...noLead } = ledSeason("strength");
  validateSeason(noLead as never);
  validateSeason({ ...ledSeason(undefined, "balanced"), lead: null } as never);
  // Different blocks may still differ: block 2 inherits endurance beside block 1's strength.
  const two = { ...ledSeason("strength", "strength") };
  two.phases.push(
    { name: "Intensification", kind: "intensification", modality: "strength", starts_on: "2027-03-01", ends_on: "2027-03-28" },
    { name: "Build", kind: "build", modality: "running", starts_on: "2027-03-01", ends_on: "2027-03-28" },
  );
  validateSeason(two as never);
  // ...until one of block 2's phases names a lead the other (inheriting) does not have.
  two.phases[3] = { ...two.phases[3], block_lead: "strength" } as never;
  assertThrows(() => validateSeason(two as never), ToolError, '"Intensification" (strength, 2027-03-01 to 2027-03-28) and "Build"');
});

Deno.test("#199 propose_season refuses an inherited lead beside a named one before writing", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    EPHEMERAL,
  );
  const res = await t.run(ledSeason("strength"));
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "they name two (strength and the season's endurance)");
  assertEquals(t.calls.some((c) => c.insert), false, "nothing written");
});

Deno.test("#199 propose_season refuses two leads in one block before writing, naming both phases", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    EPHEMERAL,
  );
  const res = await t.run(ledSeason("strength", "endurance"));
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, '"Accumulation"');
  assertStringIncludes(res.content[0].text, '"Base"');
  assertStringIncludes(res.content[0].text, "a block has one lead");
  assertEquals(t.calls.some((c) => c.insert), false, "nothing written");
});

Deno.test("#199 propose_season returns the database's one-lead-per-block refusal, not 'Unexpected server error'", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [SQUAT], training_plans: [], season_proposals: [] },
    TEST_USER,
    EPHEMERAL,
  );
  // The database's words (guard_season_proposal -> block_lead_conflict), for a
  // draft the tool's own check passed: the two must never disagree, and if
  // they do the model still gets the reason.
  const refusal: FakeError = {
    code: "23P01",
    message: 'phases "Accumulation" (strength, 2027-01-04 to 2027-02-14) and "Base" (running, ' +
      "2027-01-04 to 2027-02-28) share days, so they are one block, and a block has one lead: " +
      "they name two (strength and endurance)",
    hint: "Give the phases that share days the same block_lead (strength, endurance or balanced), " +
      "or leave block_lead unset on both to use the season's lead.",
  };
  const client = (t.db as unknown as { client: { from: (name: string) => Record<string, unknown> } }).client;
  const from = client.from.bind(client);
  client.from = (name: string) => {
    const q = from(name);
    if (name === "season_proposals") {
      const insert = (q.insert as (row: unknown) => unknown).bind(q);
      q.insert = (row: unknown) => {
        insert(row); // still recorded
        return { select: () => Promise.resolve({ data: null, error: refusal }) };
      };
    }
    return q;
  };
  const res = await t.run(season());
  assertEquals(res.isError, true);
  const text = res.content[0].text;
  assertStringIncludes(text, `This season draft was refused: ${refusal.message}.`);
  assertStringIncludes(text, refusal.hint!);
  assertEquals(text.includes("Unexpected server error"), false);
  assertEquals(t.calls.filter((c) => c.table === "season_proposals" && c.insert).length, 1, "one attempt");
});

// ---------------------------------------------------------------------------
// propose_phase_change

const phases: PhaseLite[] = [
  { id: P_ACC, name: "Accumulation", position: 0, modality: "strength", starts_on: "2027-01-04", ends_on: "2027-02-14" },
  { id: P_BASE, name: "Base", position: 1, modality: "running", starts_on: "2027-01-04", ends_on: "2027-02-28" },
  { id: P_INT, name: "Intensification", position: 2, modality: "strength", starts_on: "2027-02-15", ends_on: "2027-03-28" },
  { id: P_BUILD, name: "Build", position: 3, modality: "running", starts_on: "2027-03-01", ends_on: "2027-04-25" },
];
const state: StateLite[] = [
  { track: "strength", phase_id: P_ACC, phase_name: "Accumulation", days_in_phase: 30, current_ends_on: "2027-02-14" },
  { track: "running", phase_id: P_BASE, phase_name: "Base", days_in_phase: 30, current_ends_on: "2027-02-28" },
];

Deno.test("resolveTransition picks the side from the target phase", () => {
  const r = resolveTransition("advance", P_INT, undefined, phases, state);
  assertEquals([r.from?.id, r.to.id, r.track], [P_ACC, P_INT, "strength"]);
  const e = resolveTransition("extend", undefined, "running", phases, state);
  assertEquals([e.from?.id, e.to.id], [P_BASE, P_BASE]);
});

Deno.test("resolveTransition refuses moves that are not what their kind says", () => {
  assertThrows(() => resolveTransition("advance", P_ACC, undefined, phases, state), ToolError, "moves forward");
  assertThrows(() => resolveTransition("drop_back", P_INT, undefined, phases, state), ToolError, "earlier phase");
  assertThrows(() => resolveTransition("start", P_INT, undefined, phases, state), ToolError, "already in");
  assertThrows(() => resolveTransition("extend", undefined, undefined, phases, state), ToolError, "which side");
  assertThrows(() => resolveTransition("skip", P_INT, undefined, phases, state), ToolError, "not a skip");
  assertThrows(
    () => resolveTransition("advance", "99999999-9999-4999-8999-999999999999", undefined, phases, state),
    ToolError,
    "not a phase of the live season",
  );
  assertThrows(() => resolveTransition("advance", P_INT, undefined, phases, []), ToolError, "Propose 'start'");
});

Deno.test("propose_phase_change writes an unconfirmed coach row with a snapshot", async () => {
  const t = toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    {
      training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
      plan_phases: phases,
      v_phase_state: state,
      phase_transitions: [],
    },
    TEST_USER,
    EPHEMERAL,
  );
  const body = payload(
    await t.run({
      kind: "extend",
      track: "running",
      effective_on: "2026-12-01",
      revised_ends_on: "2027-03-14",
      reason: "Long run stalled at 2h; two more weeks of base.",
      evidence: { long_run_min: [120, 118, 121] },
      evidence_ids: ["time_in_phase"],
    }),
  );
  const ins = t.calls.find((c) => c.table === "phase_transitions" && c.insert)!
    .insert as Record<string, unknown>;
  assertEquals(ins.user_id, TEST_USER);
  assertEquals(ins.plan_id, PLAN);
  assertEquals(ins.proposed_by, "coach");
  assertEquals(ins.confirmed_at, null);
  assertEquals([ins.from_phase_id, ins.to_phase_id, ins.kind], [P_BASE, P_BASE, "extend"]);
  const snap = ins.snapshot as Record<string, unknown>;
  assertEquals(snap.source, "coach_proposal");
  assertEquals((snap.evidence as Record<string, unknown>).long_run_min, [120, 118, 121]);
  for (const c of t.calls.filter((c) => c.table !== "phase_transitions" || !c.insert)) {
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} owner-scoped`);
  }
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
});

Deno.test("propose_phase_change: extend needs revised_ends_on; no season refuses", async () => {
  const t = toolHarness(registerProposePhaseChange, "propose_phase_change", { training_plans: [] });
  const noEnd = await t.run({ kind: "extend", track: "running", reason: "x", evidence_ids: ["time_in_phase"] });
  assertStringIncludes(noEnd.content[0].text, "needs revised_ends_on");
  const none = await t.run({ kind: "advance", to_phase_id: P_INT, reason: "x", evidence_ids: ["working_sets_done"] });
  assertStringIncludes(none.content[0].text, "no live season");
});

Deno.test("ST-97 phase_gates: an advance the gates refuse writes nothing and names the count", async () => {
  const t = toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    {
      training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
      plan_phases: phases,
      v_phase_state: state,
      phase_transitions: [],
    },
    TEST_USER,
    EPHEMERAL,
    {
      rpc: {
        guardrail_check_phase_change: () => ({
          data: {
            refused: true,
            verdicts: [{
              rule: "phase_gates", tag: "CONVENTION", precedence: 6, outcome: "block",
              reason: "Exit gates not met: working_sets_done 9 of 24 working sets.",
            }],
          },
        }),
      },
    },
  );
  const res = await t.run({ kind: "advance", to_phase_id: P_INT, reason: "Feels ready", evidence_ids: ["working_sets_done"] });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "9 of 24 working sets");
  assertEquals(t.calls.filter((c) => c.insert !== undefined), []);
  const args = t.rpcCalls.find((c) => c.name === "guardrail_check_phase_change")!.args as Record<string, unknown>;
  assertEquals([args.p_user, args.p_kind, args.p_from_phase, args.p_to_phase], [TEST_USER, "advance", P_ACC, P_INT]);
});

Deno.test("ST-97 phase_gates: the gate evaluation is stored in the snapshot as what the engine saw", async () => {
  // #109: the gates' evidence rides in the evaluation and is frozen with it.
  const evaluation = {
    ready: true,
    proposal: "advance",
    all: [{ gate: "working_sets_done", status: "pass", shown: "24 of 24 working sets" }],
    gate_evidence: { working_sets_done: GATE_CATALOGUE.working_sets_done.evidence },
  };
  const t = toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    {
      training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
      plan_phases: phases,
      v_phase_state: state,
      phase_transitions: [],
    },
    TEST_USER,
    EPHEMERAL,
    { rpc: { guardrail_check_phase_change: () => ({ data: { refused: false, verdicts: [], evaluation } }) } },
  );
  const body = payload(
    await t.run({ kind: "advance", to_phase_id: P_INT, reason: "Gates met", evidence_ids: ["working_sets_done"] }),
  );
  const ins = t.calls.find((c) => c.table === "phase_transitions" && c.insert)!.insert as Record<string, unknown>;
  assertEquals((ins.snapshot as Record<string, unknown>).gates, evaluation);
  assertEquals(body.data.gates, evaluation);
  // The engine evaluated the advance itself: nothing is evaluated twice.
  assertEquals(t.rpcCalls.some((c) => c.name === "evaluate_phase_gates"), false);
  // #189: the advance cites the gate it rests on, from the frozen gate_evidence.
  assertEquals(ins.cited_evidence_ids, ["working_sets_done"]);
});

// ---------------------------------------------------------------------------
// #189: provenance and citations on a phase change

type Rpc = (args: unknown) => { data?: unknown; error?: FakeError | null };
const phaseHarness = (ctx: RequestContext = COACH_TURN, rpc: Record<string, Rpc> = {}) =>
  toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    {
      training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
      plan_phases: phases,
      v_phase_state: state,
      phase_transitions: [],
    },
    TEST_USER,
    ctx,
    { rpc },
  );
const EXTEND = {
  kind: "extend",
  track: "running",
  effective_on: "2026-12-01",
  revised_ends_on: "2027-03-14",
  reason: "Six weeks in and the long run has not reached its target.",
};

Deno.test("#189 propose_phase_change: an extend freezes its phase's gate evaluation, cites a gate, and stores how it was made", async () => {
  const t = phaseHarness();
  const body = payload(await t.run({ ...EXTEND, evidence_ids: ["time_in_phase", "time_in_phase"] }));
  // The phase it moves from, evaluated for its owner: the same evaluation get_guardrails shows.
  assertEquals(t.rpcCalls.filter((c) => c.name === "evaluate_phase_gates").map((c) => c.args),
    [{ p_user: TEST_USER, p_phase_id: P_BASE }]);
  const ins = t.calls.find((c) => c.table === "phase_transitions" && c.insert)!.insert as Record<string, unknown>;
  const snap = ins.snapshot as { gates: { gate_evidence: Record<string, unknown>; proposal: string } };
  assertEquals([snap.gates.proposal, Object.keys(snap.gates.gate_evidence)], ["extend_repeat_or_drop_back", ["time_in_phase"]]);
  assertEquals(ins.cited_evidence_ids, ["time_in_phase"], "each once");
  assertEquals(
    [ins.state_doc_sha256, ins.state_version, ins.prompt_version, ins.model_id],
    [await stateDocSha256({ ...FAKE_TRAINING_STATE }), 1, "2026-12-09.1", "claude-sonnet-5"],
  );
  assertEquals(body.data.gates, snap.gates, "the coach is shown what was frozen");
  assertEquals(body.data.proposal.cited_evidence_ids, ["time_in_phase"]);
  assertStringIncludes(body.metadata.provenance_note, "Prompt 2026-12-09.1, model claude-sonnet-5");
  for (const c of t.calls.filter((c) => !c.insert)) {
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} owner-scoped`);
  }
});

Deno.test("#189 propose_phase_change: an id it does not freeze is refused with the ids it could cite; nothing written", async () => {
  const warned = {
    refused: false,
    verdicts: [{
      rule: "detraining.running", tag: "CONVENTION", precedence: 5, outcome: "warn",
      reason: "Ten days without a run.", evidence: FAKE_RULE_EVIDENCE,
    }],
  };
  const t = phaseHarness(COACH_TURN, { guardrail_check_phase_change: () => ({ data: warned }) });
  const res = await t.run({ ...EXTEND, evidence_ids: ["e1rm_gain"] });
  assertEquals(res.isError, true);
  const text = res.content[0].text;
  assertStringIncludes(text, "evidence_ids e1rm_gain is not in the evidence this proposal freezes");
  // Its gate, the warned rule, and the training state's rule id.
  assertStringIncludes(text, "Cite the ids it rests on: time_in_phase, detraining.running, detraining");
  assertStringIncludes(text, "Gate ids are the exit gates of the phase it moves from");
  assertEquals(t.calls.some((c) => c.insert !== undefined), false);

  // No id at all: the same list, never a bare schema error.
  const empty = phaseHarness();
  const none = await empty.run({ ...EXTEND, evidence_ids: [] });
  assertStringIncludes(none.content[0].text, "A proposal cites at least one evidence id. Cite the ids it rests on: time_in_phase");
  assertEquals(empty.calls.some((c) => c.insert !== undefined), false);
});

Deno.test("#189 propose_phase_change: a warned rule and a state rule id are citable; the state rule's evidence is frozen", async () => {
  const warned = {
    refused: false,
    verdicts: [{
      rule: "detraining.running", tag: "CONVENTION", precedence: 5, outcome: "warn",
      reason: "Ten days without a run.", evidence: FAKE_RULE_EVIDENCE,
    }],
  };
  // A start moves from nothing: no gate evaluation, but the warning and the
  // state's rules. From a client that is not the in-app coach.
  const startHarness = toolHarness(
    registerProposePhaseChange,
    "propose_phase_change",
    {
      training_plans: [{ id: PLAN, objective: "Season", confirmed_at: "2026-12-01T00:00:00Z" }],
      plan_phases: phases,
      v_phase_state: [],
      phase_transitions: [],
    },
    TEST_USER,
    { requestId: "desktop" },
    { rpc: { guardrail_check_phase_change: () => ({ data: warned }) } },
  );
  payload(await startHarness.run({
    kind: "start", to_phase_id: P_BASE, effective_on: "2026-12-01", reason: "The season starts.",
    evidence_ids: ["detraining.running", "detraining"],
  }));
  assertEquals(startHarness.rpcCalls.some((c) => c.name === "evaluate_phase_gates"), false, "a start has no phase to evaluate");
  const ins = startHarness.calls.find((c) => c.table === "phase_transitions" && c.insert)!.insert as Record<string, unknown>;
  const snap = ins.snapshot as { gates: unknown; rule_evidence: { rule: string; tag: string }[]; guardrail_evidence: object };
  assertEquals(snap.gates, null);
  assertEquals(Object.keys(snap.guardrail_evidence), ["detraining.running"]);
  assertEquals(snap.rule_evidence.map((r) => [r.rule, r.tag]), [["detraining", FAKE_RULE_EVIDENCE.tag]],
    "the state's rule is read from the catalogue and frozen with it");
  assertEquals(ins.cited_evidence_ids, ["detraining.running", "detraining"]);
  // Not the in-app coach: no prompt or model, never a guess.
  assertEquals([ins.prompt_version, ins.model_id], [null, null]);
  assertEquals(typeof ins.state_doc_sha256, "string");
});

Deno.test("#189 propose_phase_change: a training state that cannot be read, or of an unknown version, writes nothing", async () => {
  for (const answer of [{ error: { message: "boom" } }, { data: { state_version: 2, as_of: "2026-12-09", tz: "UTC" } }]) {
    const t = phaseHarness(COACH_TURN, { coach_state: () => answer });
    const res = await quietly(() => t.run({ ...EXTEND, evidence_ids: ["time_in_phase"] }));
    assertEquals(res.isError, true);
    assertEquals(t.calls.some((c) => c.insert !== undefined), false);
  }
});

// ---------------------------------------------------------------------------
// record_disruption

Deno.test("record_disruption proposes, backdated, unconfirmed", async () => {
  const t = toolHarness(
    registerRecordDisruption,
    "record_disruption",
    { disruptions: [] },
    TEST_USER,
    EPHEMERAL,
  );
  const body = payload(
    await t.run({ kind: "illness", starts_on: "2026-11-20", ends_on: "2026-11-27", fever_days: 2, note: "flu" }),
  );
  const ins = t.calls.find((c) => c.table === "disruptions" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([ins.user_id, ins.proposed_by, ins.confirmed_at], [TEST_USER, "coach", null]);
  assertEquals([ins.kind, ins.starts_on, ins.fever_days], ["illness", "2026-11-20", 2]);
  assertEquals(body.data.proposal.ongoing, false);
});

Deno.test("record_disruption keeps the kinds honest", async () => {
  const t = toolHarness(registerRecordDisruption, "record_disruption", { disruptions: [] });
  const fever = await t.run({ kind: "running_gap", starts_on: "2026-11-01", fever_days: 1 });
  assertStringIncludes(fever.content[0].text, "only for an illness");
  const future = await t.run({ kind: "illness", starts_on: "2099-01-01" });
  assertStringIncludes(future.content[0].text, "in the future");
  // Travel may be planned ahead, but not years ahead.
  const travel = await t.run({ kind: "travel", starts_on: "2099-01-01", ends_on: "2099-01-10" });
  assertStringIncludes(travel.content[0].text, "more than a year ahead");
});

// ---------------------------------------------------------------------------
// get_season

Deno.test("get_season returns gate definitions with their meaning, and pending apart from state", async () => {
  const t = toolHarness(registerGetSeason, "get_season", {
    training_plans: [{
      id: PLAN,
      objective: "Season",
      starts_on: "2027-01-04",
      ends_on: "2027-06-30",
      confirmed_at: "2026-12-01T00:00:00Z",
      goals: [{ kind: "general", priority: "B", label: "Stay healthy" }],
      lead: "endurance",
      proposal_id: null,
    }],
    plan_phases: [{
      id: P_ACC,
      position: 0,
      name: "Accumulation",
      kind: "accumulation",
      modality: "strength",
      starts_on: "2027-01-04",
      ends_on: "2027-02-14",
      exit_gates: { all: [{ gate: "working_sets_done" }], any: [{ gate: "e1rm_gain", exercise_id: "Barbell_Squat" }] },
      rules: {},
      block_lead: null,
    }],
    v_phase_state: [{ track: "strength", phase_id: P_ACC, phase_name: "Accumulation", days_in_phase: 3 }],
    phase_transitions: [
      { id: "t1", kind: "start", from_phase_id: null, to_phase_id: P_ACC, confirmed_at: "x", dismissed_at: null },
      { id: "t2", kind: "advance", from_phase_id: P_ACC, to_phase_id: P_INT, confirmed_at: null, dismissed_at: null },
    ],
    events: [],
    season_proposals: [],
    v_disruption_proposals: [],
    v_disruptions: [],
  });
  const body = payload(await t.run({}));
  const gate = body.data.phases[0].exit_gates.any[0];
  assertEquals(gate.gate, "e1rm_gain");
  assertEquals(gate.params, { exercise_id: "Barbell_Squat" });
  assertEquals(gate.missing_answer_means, "The gate waits.");
  // #109: each definition carries the catalogue's evidence, never a prose tag.
  assertEquals(gate.evidence, GATE_CATALOGUE.e1rm_gain.evidence);
  assertEquals(Object.keys(gate.evidence).sort(), ["population", "risk", "source", "tag"]);
  assertEquals("evidence_tag" in gate, false);
  assertEquals(body.data.phases[0].exit_gates.all[0].evidence, GATE_CATALOGUE.working_sets_done.evidence);
  assertEquals(body.data.phases[0].block_lead, "endurance");
  assertEquals(body.data.transitions.map((x: { transition_id: string }) => x.transition_id), ["t1"]);
  assertEquals(body.data.pending.phase_changes.map((x: { transition_id: string }) => x.transition_id), ["t2"]);
  assertEquals(body.metadata.gates_evaluated, false);
  for (const c of t.calls) {
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} owner-scoped`);
  }
});

Deno.test("get_season with no live season says so", async () => {
  const t = toolHarness(registerGetSeason, "get_season", {
    training_plans: [],
    events: [],
    season_proposals: [],
    v_disruption_proposals: [],
    v_disruptions: [],
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.season, null);
  assertStringIncludes(body.metadata.note, "propose_season");
});
