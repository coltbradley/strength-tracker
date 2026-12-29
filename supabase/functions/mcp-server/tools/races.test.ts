// set_race and get_race_readiness (feat/run-status). Which race is meant, what
// needs a yes and what is withheld are proven against Postgres in
// scripts/validate-db.mjs ("run status and race readiness"). Here: the tools
// ask for the owner only, never write on their own, and say each refusal.
//
//   deno test --allow-env --allow-net tools/races.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetRaceReadiness, registerSetRace } from "./races.ts";

const EVENT = "aaaaaaaa-0000-4000-8000-00000000005b";
const READY = { race: { event_id: EVENT, km: 50 }, lens: "ultra", measures: [{ measure: "descent_m", now: 560, asks: "unknown" }], missing: ["descent"] };

function harness(register: typeof registerSetRace, name: string, written: unknown, ready: unknown = READY) {
  return toolHarness(register, name, {}, TEST_USER, { requestId: "t", ephemeral: true }, {
    rpc: { record_race: () => ({ data: written }), coach_race_readiness: () => ({ data: ready }) },
  });
}

Deno.test("set_race: one sentence is enough, and the answer is where they stand", async () => {
  const t = harness(registerSetRace, "set_race", { outcome: "created", event_id: EVENT, priority_why: "the only main race ahead" });
  const body = payload(await t.run({ name: "Spring 50", on: "2027-04-12", distance_km: 50, ascent_m: 2000 }));
  assertEquals(t.rpcCalls.map((c) => c.name), ["record_race", "coach_race_readiness"]);
  assertEquals(t.rpcCalls[0].args, {
    p_user: TEST_USER, p_name: "Spring 50", p_on: "2027-04-12", p_distance_km: 50, p_ascent_m: 2000,
    // What they did not say is passed as not said: descent is never copied from climb.
    p_descent_m: null, p_terrain: null, p_priority: null, p_goal_time_s: null, p_activity: null, p_event: null, p_confirm: false, p_just_finish: false,
  });
  assertEquals(t.rpcCalls[1].args, { p_user: TEST_USER, p_event: EVENT });
  assertEquals(t.calls, [], "no table is written or read here: the database function is the only writer");
  assertEquals([body.data.outcome, body.data.readiness], ["created", READY]);
  assertStringIncludes(body.metadata.note, "Never a readiness score");
});

Deno.test("set_race: replacing what they said comes back as a question, with nothing read or claimed", async () => {
  const changes = { distance_km: { was: 50, now: 42 } };
  const t = harness(registerSetRace, "set_race", { outcome: "needs_confirm", event_id: EVENT, changes });
  const body = payload(await t.run({ on: "2027-04-12", distance_km: 42 }));
  assertEquals([body.data.outcome, body.data.changes], ["needs_confirm", changes]);
  assertStringIncludes(body.metadata.note, "Nothing was written");
  assertEquals(t.rpcCalls.length, 1);
});

Deno.test("set_race: each refusal says what to do", async () => {
  for (const [written, says] of [
    [{ outcome: "refused", reason: "no_date" }, "date"],
    [{ outcome: "refused", reason: "no_such_run" }, "get_activities"],
    [{ outcome: "refused", reason: "run_on_another_day", run_on: "2026-05-02" }, "2026-05-02"],
    [{ outcome: "refused", reason: "already_run", on: "2026-05-02" }, "2026-05-02"],
    [{ outcome: "refused", reason: "notes_full" }, "shorten"],
    [{ outcome: "refused", reason: "several_races", races: [{ event_id: EVENT }] }, EVENT],
  ] as const) {
    const res = await harness(registerSetRace, "set_race", written).run({ name: "X" });
    assertEquals(res.isError, true);
    assertStringIncludes(res.content[0].text, says);
  }
  const both = harness(registerSetRace, "set_race", {});
  assertEquals((await both.run({ on: "2027-04-12", goal_time_s: 20000, just_finish: true })).isError, true);
  assertEquals(both.rpcCalls, [], "two goals: nothing is written");
  const bad = await harness(registerSetRace, "set_race", {}).run({ name: "X", on: "2027-02-30" });
  assertEquals(bad.isError, true, "a day that does not exist");
});

Deno.test("get_race_readiness: the owner's next A race, whole; none says so and how to add one", async () => {
  const t = harness(registerGetRaceReadiness, "get_race_readiness", null);
  assertEquals([t.meta.readOnly, t.meta.destructive], [true, false]);
  assertEquals(payload(await t.run({})).data, READY);
  assertEquals(t.rpcCalls, [{ name: "coach_race_readiness", args: { p_user: TEST_USER, p_event: null } }]);
  const none = payload(await harness(registerGetRaceReadiness, "get_race_readiness", null, null).run({}));
  assertEquals(none.data, "none");
  assertStringIncludes(none.metadata.note, "set_race");
  assertEquals((await harness(registerGetRaceReadiness, "get_race_readiness", null, null).run({ event_id: EVENT })).isError, true);
});
