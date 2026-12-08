import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { debriefProblems, registerGetRaceDebriefs, registerProposeRaceDebrief } from "./race_debriefs.ts";

const RACE = "44444444-4444-4444-8444-444444444444";
const RUN = "55555555-5555-4555-8555-555555555555";

Deno.test("debriefProblems holds the table's outcome rules", () => {
  assertEquals(debriefProblems({ outcome: "finished", finish_s: 7200 }), []);
  assertStringIncludes(debriefProblems({ outcome: "dnf", finish_s: 7200 })[0], "no finish time");
  assertStringIncludes(debriefProblems({ outcome: "finished", stopped_at_km: 30 })[0], "only for a DNF");
  assertStringIncludes(debriefProblems({ outcome: "dns", carbs_g: 10 })[0], "not started");
  assertStringIncludes(
    debriefProblems({ outcome: "finished", splits: [{ label: "B", elapsed_s: 50 }, { label: "A", elapsed_s: 10 }] })[0],
    "cumulative",
  );
});

Deno.test("propose_race_debrief lands unconfirmed against a past race of the owner's", async () => {
  const t = toolHarness(registerProposeRaceDebrief, "propose_race_debrief", {
    events: [{ id: RACE, kind: "race", name: "Hill 50k", event_on: "2026-11-01", discarded_at: null }],
    race_debriefs: [],
  });
  const body = payload(await t.run({
    event_id: RACE,
    finish_s: 21600,
    splits: [{ label: "Aid 1", at_km: 12, elapsed_s: 4800 }],
    lessons: "start slower",
  }));
  const ins = t.calls.find((c) => c.table === "race_debriefs" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(
    [ins.user_id, ins.event_id, ins.proposed_by, ins.confirmed_at, ins.outcome, ins.finish_s, ins.lessons],
    [TEST_USER, RACE, "coach", null, "finished", 21600, "start slower"],
  );
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(t.calls.find((c) => c.table === "events")!.filters.includes(`eq:user_id=${TEST_USER}`), true);
});

Deno.test("propose_race_debrief refuses a future race, a strength test and someone else's event", async () => {
  const future = toolHarness(registerProposeRaceDebrief, "propose_race_debrief", {
    events: [{ id: RACE, kind: "race", name: "Later", event_on: "2099-01-01", discarded_at: null }],
  });
  assertStringIncludes((await future.run({ event_id: RACE })).content[0].text, "not happened yet");
  const test = toolHarness(registerProposeRaceDebrief, "propose_race_debrief", {
    events: [{ id: RACE, kind: "strength_test", name: "Squat day", event_on: "2026-11-01", discarded_at: null }],
  });
  assertStringIncludes((await test.run({ event_id: RACE })).content[0].text, "strength test");
  const none = toolHarness(registerProposeRaceDebrief, "propose_race_debrief", { events: [] });
  assertStringIncludes((await none.run({ event_id: RACE })).content[0].text, "not one of the athlete's events");
});

Deno.test("get_race_debriefs pairs each debrief with its plan and lap splits, withholding uncleared laps", async () => {
  const debrief = {
    debrief_id: "d1", event_id: RACE, event_name: "Hill 50k", event_on: "2026-11-01", activity_id: RUN,
    lessons: "more sodium", finish_s: 21600,
  };
  const laps = [{ event_id: RACE, activity_id: RUN, lap_index: 0, cumulative_elapsed_s: 4800 }];
  const plan = [{ event_id: RACE, pacing: [], fuelling: { carbs_g_per_h: 70 }, notes: null }];
  const eligible = toolHarness(registerGetRaceDebriefs, "get_race_debriefs", {
    v_race_debriefs: [debrief],
    race_plans: plan,
    v_race_lap_splits: laps,
    v_activity_model_eligibility: [{ activity_id: RUN, model_eligible: true }],
    events: [{ id: RACE, name: "Hill 50k", event_on: "2026-11-01", priority: "A" }],
    v_race_debrief_proposals: [],
  });
  const body = payload(await eligible.run({}));
  assertEquals(body.data.races[0].lessons, "more sodium");
  assertEquals(body.data.races[0].planned.fuelling, { carbs_g_per_h: 70 });
  assertEquals(body.data.races[0].lap_splits, [{ lap_index: 0, cumulative_elapsed_s: 4800 }]);
  assertEquals(body.data.races_without_debrief, []);
  for (const c of eligible.calls) {
    if (c.table === "events") continue;
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} scoped to the owner`);
  }

  const withheld = toolHarness(registerGetRaceDebriefs, "get_race_debriefs", {
    v_race_debriefs: [debrief],
    v_race_lap_splits: laps,
    v_activity_model_eligibility: [{ activity_id: RUN, model_eligible: false }],
  });
  const w = payload(await withheld.run({}));
  assertEquals(w.data.races[0].lap_splits, []);
  assertEquals(w.data.races[0].lessons, "more sodium");
  assertStringIncludes(w.metadata.note, "withheld");
});

Deno.test("get_race_debriefs applies its race filters to pending proposals too, and pages the laps", async () => {
  const t = toolHarness(registerGetRaceDebriefs, "get_race_debriefs", {
    v_race_debriefs: [{ debrief_id: "d1", event_id: RACE, event_name: "Hill 50k", event_on: "2026-11-01", activity_id: RUN }],
    v_race_lap_splits: [],
    v_activity_model_eligibility: [],
    events: [],
    v_race_debrief_proposals: [],
  });
  await t.run({ event_id: RACE, from: "2026-10-01", to: "2026-11-30" });
  const q = t.calls.find((c) => c.table === "v_race_debrief_proposals")!;
  assertEquals(q.filters, [
    `eq:user_id=${TEST_USER}`, `eq:event_id=${RACE}`, "gte:event_on=2026-10-01", "lte:event_on=2026-11-30",
  ]);
  const laps = t.calls.find((c) => c.table === "v_race_lap_splits")!;
  assertEquals(laps.range !== undefined, true, "lap splits are read a page at a time");
});
