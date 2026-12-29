// TP-6 (ST-125): the running-anchor tools. The arithmetic (zone_set_resolve),
// the trigger that keeps a proposal unconfirmed and refuses any confirmation
// but the athlete's own, the cap and the views are proven against Postgres in
// scripts/validate-db.mjs ("TP-6") and vectors/server/guardrails.json. Here:
// each tool asks for the owner only, writes a PROPOSAL whose number came from
// the server, never from the model, and turns every refusal into a clear tool
// error without writing.
//
//   deno test --allow-env --allow-net tools/zone_sets.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import type { RequestContext } from "../lib/errors.ts";
import type { FakeError } from "../lib/testing.ts";
import { FAKE_TRAINING_STATE, payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { stateDocSha256 } from "../lib/trainingState.ts";
import { registerGetZoneSets, registerProposeZoneSet, resolveInput } from "./zone_sets.ts";

const EPHEMERAL = { requestId: "t", ephemeral: true };

const ok = (extra: Record<string, unknown>) => ({
  rule: "zones.aet_bands", outcome: "ok", reason: "aet_hr from lab.", ...extra,
});

function harness(
  fixtures: Record<string, unknown[]> = {},
  resolve: (args: unknown) => { data?: unknown; error?: FakeError | null } = () => ({
    data: ok({ anchor: "aet_hr", method: "lab", value: 148, d_prime_m: null, w_prime_j: null, confidence: "high" }),
  }),
  ctx: RequestContext = EPHEMERAL,
) {
  return toolHarness(
    registerProposeZoneSet,
    "propose_zone_set",
    { v_zone_set_proposals: [], v_zone_sets: [], athlete_training_prefs: [], ...fixtures },
    TEST_USER,
    ctx,
    { rpc: { zone_set_resolve: resolve } },
  );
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

Deno.test("TP-6 propose_zone_set: lands unconfirmed with the server's number, scoped to the owner, from the in-app coach too", async () => {
  const t = harness();
  // A `value` the model tries to slip in is not part of the schema: it never reaches the row.
  const body = payload(await t.run({ anchor: "aet_hr", method: "lab", bpm: 147.6, value: 999, source_detail: "Lab, March" }));
  const resolve = t.rpcCalls.find((c) => c.name === "zone_set_resolve")!;
  assertEquals(resolve.args, { p_anchor: "aet_hr", p_method: "lab", p_input: { bpm: 147.6, source_detail: "Lab, March" } });
  const ins = t.calls.find((c) => c.table === "zone_sets" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(
    [ins.user_id, ins.anchor, ins.method, ins.value, ins.proposed_by, ins.confirmed_at, ins.power_source, ins.note],
    [TEST_USER, "aet_hr", "lab", 148, "coach", null, null, null],
  );
  assertEquals(ins.inputs, { bpm: 147.6, source_detail: "Lab, March" }, "the protocol is stored with it");
  assertEquals(Object.keys(ins).includes("confidence"), false, "confidence is the database's, from the method");
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(body.data.proposal.value, 148);
  assertStringIncludes(body.metadata.note, "You cannot confirm it");
  for (const c of t.calls.filter((c) => !c.insert)) {
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} scoped to the owner`);
  }
});

Deno.test("#189 propose_zone_set: stores the state's fingerprint and the coach turn's prompt and model; no citation", async () => {
  const t = harness({}, undefined, {
    requestId: "r",
    ephemeral: true,
    promptVersion: "2026-12-09.1",
    modelId: "claude-sonnet-5",
  });
  const body = payload(await t.run({ anchor: "aet_hr", method: "lab", bpm: 148 }));
  assertEquals(t.rpcCalls.filter((c) => c.name === "coach_state").map((c) => c.args), [{ p_user: TEST_USER }]);
  const ins = t.calls.find((c) => c.table === "zone_sets" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(
    [ins.state_doc_sha256, ins.state_version, ins.prompt_version, ins.model_id],
    [await stateDocSha256({ ...FAKE_TRAINING_STATE }), 1, "2026-12-09.1", "claude-sonnet-5"],
  );
  assertEquals("cited_evidence_ids" in ins, false, "the value rests on the athlete's own numbers, frozen in inputs");
  assertStringIncludes(body.metadata.provenance_note, "Prompt 2026-12-09.1, model claude-sonnet-5");

  // Another client (Claude Desktop): no prompt or model, never a guess.
  const desktop = harness({}, undefined, { requestId: "d" });
  const b2 = payload(await desktop.run({ anchor: "aet_hr", method: "lab", bpm: 148 }));
  const row = desktop.calls.find((c) => c.table === "zone_sets" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([row.prompt_version, row.model_id, typeof row.state_doc_sha256], [null, null, "string"]);
  assertStringIncludes(b2.metadata.provenance_note, "not the in-app coach");

  // A state that cannot be read, or of an unknown version: nothing written.
  for (const answer of [{ error: { message: "boom" } }, { data: { state_version: 2, as_of: "2026-12-09", tz: "UTC" } }]) {
    const broken = toolHarness(
      registerProposeZoneSet,
      "propose_zone_set",
      { v_zone_set_proposals: [], v_zone_sets: [], athlete_training_prefs: [] },
      TEST_USER,
      EPHEMERAL,
      {
        rpc: {
          zone_set_resolve: () => ({ data: ok({ anchor: "aet_hr", method: "lab", value: 148, confidence: "high" }) }),
          coach_state: () => answer,
        },
      },
    );
    const res = await quietly(() => broken.run({ anchor: "aet_hr", method: "lab", bpm: 148 }));
    assertEquals(res.isError, true);
    assertEquals(broken.calls.some((c) => c.insert), false, "never written without its fingerprint");
  }
});

Deno.test("TP-6 propose_zone_set: a method that is not the anchor's, or missing numbers, is refused before any work", async () => {
  const wrong = harness();
  const r1 = await wrong.run({ anchor: "lthr", method: "lab", bpm: 170 });
  assertEquals(r1.isError, true);
  assertStringIncludes(r1.content[0].text, "lab is not a method for lthr");
  assertEquals([wrong.rpcCalls.length, wrong.calls.length], [0, 0], "nothing read, nothing written");

  const missing = harness();
  const r2 = await missing.run({ anchor: "critical_speed", method: "time_trials" });
  assertEquals(r2.isError, true);
  assertStringIncludes(r2.content[0].text, "time_trials needs trials");
  assertEquals(missing.calls.some((c) => c.insert), false);
});

Deno.test("TP-6 propose_zone_set: the server's block is the answer, and nothing is written", async () => {
  const t = harness({}, () => ({
    data: { rule: "zones.critical_speed", outcome: "block", reason: "Time trials need one of 120-300 s and one of 540-720 s." },
  }));
  const res = await t.run({
    anchor: "critical_speed", method: "time_trials",
    trials: [{ distance_m: 1000, seconds: 200 }, { distance_m: 2000, seconds: 420 }],
  });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "Not proposed: Time trials need one of 120-300 s");
  assertEquals(t.calls.some((c) => c.insert), false);
});

Deno.test("TP-6 propose_zone_set: CP is one power source, the athlete's designated one unless they say otherwise", async () => {
  const cpOk = () => ({
    data: { rule: "zones.power", outcome: "ok", reason: "x", value: 285, w_prime_j: 14000, d_prime_m: null, confidence: "high" },
  });
  const efforts = [{ watts: 320, seconds: 240 }, { watts: 300, seconds: 600 }];

  const none = harness({}, cpOk);
  const asked = await none.run({ anchor: "critical_power", method: "cp_efforts", power_efforts: efforts });
  assertEquals(asked.isError, true);
  assertStringIncludes(asked.content[0].text, "Which power source");
  assertEquals(none.calls.some((c) => c.insert), false);

  const pref = harness({ athlete_training_prefs: [{ power_source: "developer" }] }, cpOk);
  await pref.run({ anchor: "critical_power", method: "cp_efforts", power_efforts: efforts });
  const ins = pref.calls.find((c) => c.table === "zone_sets" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([ins.power_source, ins.value, ins.w_prime_j, ins.d_prime_m], ["developer", 285, 14000, null]);
  const pending = pref.calls.find((c) => c.table === "v_zone_set_proposals")!;
  assertEquals(pending.filters, [`eq:user_id=${TEST_USER}`, "eq:anchor=critical_power", "eq:power_source=developer"]);
});

Deno.test("TP-6 propose_zone_set: an identical waiting proposal is answered, not repeated", async () => {
  const t = harness({ v_zone_set_proposals: [{ zone_set_id: "p1", method: "lab", value: "148.000", power_source: null }] });
  const body = payload(await t.run({ anchor: "aet_hr", method: "lab", bpm: 148 }));
  assertEquals([body.metadata.already_proposed, body.data.proposal.zone_set_id], [true, "p1"]);
  assertEquals(t.calls.some((c) => c.insert), false);
});

Deno.test("TP-6 propose_zone_set: the database's refusals (the cap, MAF after an LTHR) reach the model in its words", async () => {
  for (
    const err of [
      { code: "54000", message: "the athlete already has 8 zone set proposals waiting, the most allowed at once",
        hint: "Nothing was written. Ask them to confirm or dismiss the waiting ones in the app, then propose again." },
      { code: "23514", message: "MAF (180 - age) is a day-one AeT, for when there is no LTHR; this athlete has one",
        hint: "Use the LTHR-based default (0.90 x LTHR, shown as estimated) or a measured AeT." },
    ] as FakeError[]
  ) {
    const t = harness({}, () => ({
      data: ok({ anchor: "aet_hr", method: "maf", value: 140, confidence: "low" }),
    }));
    const client = (t.db as unknown as { client: { from: (n: string) => Record<string, unknown> } }).client;
    const from = client.from.bind(client);
    client.from = (name: string) => {
      const q = from(name);
      if (name !== "zone_sets") return q;
      const insert = (q.insert as (row: unknown) => unknown).bind(q);
      q.insert = (row: unknown) => {
        insert(row);
        return { select: () => Promise.resolve({ data: null, error: err }) };
      };
      return q;
    };
    const res = await quietly(() => t.run({ anchor: "aet_hr", method: "maf", age: 40 }));
    assertEquals(res.isError, true);
    assertStringIncludes(res.content[0].text, "This zone set proposal was refused");
    assertStringIncludes(res.content[0].text, err.message);
  }
});

Deno.test("TP-6 propose_zone_set: a test dated in the future is refused", async () => {
  const t = harness();
  const res = await t.run({ anchor: "aet_hr", method: "lab", bpm: 150, measured_on: "2999-01-01" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "in the future");
  assertEquals(t.calls.some((c) => c.insert), false);
});

Deno.test("TP-6 resolveInput: each method's numbers go to the server in the shape zone_set_resolve reads", () => {
  assertEquals(resolveInput("race_effort", { race_minutes: 42, avg_hr: 171 }), { races: [{ minutes: 42, avg_hr: 171 }] });
  assertEquals(resolveInput("hr_drift", { start_hr: 148, drift: 3.1, test_minutes: 50 }),
    { runs: [{ start_hr: 148, drift: 3.1, minutes: 50 }] });
  assertEquals(resolveInput("tt_30min", { tt_minutes: 30, avg_hr_last_20: 171 }), { tt_minutes: 30, avg_hr_last_20: 171 });
  assertEquals(resolveInput("cp_efforts", { power_efforts: [{ watts: 300, seconds: 600 }] }),
    { efforts: [{ watts: 300, seconds: 600 }] });
  assertEquals(resolveInput("maf", {}), null);
  assertEquals(resolveInput("by_hand", { anchor: "aet_hr", bpm: 146, zone_floor: 128 }), { bpm: 147, zone_floor: 128 }, "146 is the last beat in zone 2");
  assertEquals(resolveInput("by_hand", { anchor: "lthr", bpm: 168 }), { bpm: 168 });
  assertEquals(resolveInput("by_hand", { anchor: "critical_speed", pace_s_per_km: 250 }), { speed_mps: 4 });
  assertEquals(resolveInput("by_hand", { anchor: "critical_speed", bpm: 146 }), null, "a pace, not a heart rate");
  assertEquals(resolveInput("max_hr", { max_bpm: 190 }), { max_bpm: 190 });
  assertEquals(resolveInput("training_bests", { efforts: [] }), null, "the engine's methods are not proposable here");
});

Deno.test("TP-6 get_zone_sets: anchors, waiting proposals and zones, for the owner only, never a proposal's inputs", async () => {
  const zones = { hr: { outcome: "ok", basis: "measured_aet" }, speed: null, power: null, noise: { hr_bpm: 3, cs_pct: 2.5 }, anchors: [] };
  const old = { zone_set_id: "z0", anchor: "lthr", method: "race_effort", value: 164, proposed_by: "athlete", note: "not sent" };
  const timeline = [{
    from: "2026-11-01", is_first: false, hr: { zones: [{ zone: 1, low: 0, high: 126 }, { zone: 2, low: 126, high: null }] }, speed: null, power: null,
    changed: ["z1"], anchors: [old, { ...old, zone_set_id: "z1", anchor: "aet_hr", method: "by_hand", value: 148 }],
  }];
  const t = toolHarness(registerGetZoneSets, "get_zone_sets", {
    v_zone_sets: [{ zone_set_id: "z1", anchor: "aet_hr", value: 148, stale: false }],
    v_zone_set_proposals: [{ zone_set_id: "p1", anchor: "lthr", value: 171, current_value: null }],
    athlete_training_prefs: [{ power_source: "native" }],
  }, TEST_USER, EPHEMERAL, { rpc: { zone_set_zones: () => ({ data: zones }), zone_set_timeline: () => ({ data: timeline }) } });
  const body = payload(await t.run({}));
  assertEquals(body.data.power_source, "native");
  assertEquals(body.data.zones.hr.basis, "measured_aet");
  assertEquals(body.data.anchors.length, 1);
  assertEquals(body.data.proposals_waiting.length, 1);
  assertEquals(body.data.history, [{
    from: "2026-11-01", hr_zone_ends_bpm: [125], speed_zone_ends_mps: null, power_zone_ends_w: null,
    changed: [{ anchor: "aet_hr", method: "by_hand", value: 148, proposed_by: "athlete" }],
  }], "each change once, with what was new");
  assertEquals(t.rpcCalls.find((c) => c.name === "zone_set_timeline")!.args, { p_user: TEST_USER });
  assertEquals(t.calls.find((c) => c.table === "v_zone_set_proposals")!.filters.includes("neq:method=watch_estimate"), true, "the watch's own figure waits for the athlete, not the model");
  assertEquals(t.rpcCalls.find((c) => c.name === "zone_set_zones")!.args, { p_user: TEST_USER });
  for (const c of t.calls) {
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} scoped to the owner`);
    assertEquals(c.columns.includes("inputs"), false, `${c.table}: frozen evidence is not read`);
  }
});

Deno.test("zones over time propose_zone_set: a zone the athlete names is a proposal by hand, with where it starts", async () => {
  const t = harness({}, () => ({ data: ok({ anchor: "aet_hr", method: "by_hand", value: 147, zone_floor: 128, confidence: "low" }) }));
  await t.run({ anchor: "aet_hr", method: "by_hand", bpm: 146, zone_floor: 128 });
  const ins = t.calls.find((c) => c.table === "zone_sets" && c.insert)!.insert as Record<string, unknown>;
  assertEquals([ins.method, ins.value, ins.zone_floor, ins.proposed_by, ins.confirmed_at], ["by_hand", 147, 128, "coach", null]);
});
