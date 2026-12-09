// TP-11 (ST-130): get_fuelling, and record_observation's under-fuelling
// refusal. The rules themselves (the gut-training steps, the under-fuelling
// count and its 6-week throttle, protein at the latest bodyweight, what a model
// may read) are proven against Postgres in scripts/validate-db.mjs ("TP-11")
// and vectors/server/guardrails.json. Here: the tool asks for the owner only,
// as a model read, and returns the three answers whole; a refusal from the
// database reaches the model as its own words.
//
//   deno test --allow-env --allow-net tools/fuelling.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetFuelling } from "./fuelling.ts";
import { registerCoachObservations } from "./coach_observations.ts";

const FUEL = {
  long_runs: [{ on: "2026-12-08", g_per_h: "withheld", carbs_g: 120, gut_0_3: 0 }],
  gut_training: {
    race_on: "2026-12-30", race_km: 50, median_n: 3, from_g_per_h: "withheld",
    actions: [{ id: "gut_training.next", move: "up", target_g_per_h: "withheld", default: true,
                bounded_by: ["fuel.gut_training", "ultra.fuelling"] }],
  },
};
const UNDER = { rule: "fuel.under_fuelling", status: "throttled", runs_counted: 5, runs_under: 3 };
const PROTEIN = { rule: "protein.target", display_only: true, g_per_day: [128, 144] };

function harness(fail?: string) {
  const answer = (name: string, data: unknown) => () =>
    fail === name ? { error: { message: "boom" } } : { data };
  return toolHarness(
    registerGetFuelling,
    "get_fuelling",
    {},
    TEST_USER,
    { requestId: "t", ephemeral: true },
    {
      rpc: {
        coach_fuel: answer("coach_fuel", FUEL),
        fuel_under_fuelling: answer("fuel_under_fuelling", UNDER),
        protein_target: answer("protein_target", PROTEIN),
      },
    },
  );
}

Deno.test("TP-11 get_fuelling: a read of the three rules for the owner only, as a model read, the in-app coach included", async () => {
  const t = harness();
  assertEquals([t.meta.readOnly, t.meta.destructive], [true, false]);
  const body = payload(await t.run({}));
  assertEquals(t.rpcCalls, [
    { name: "coach_fuel", args: { p_user: TEST_USER } },
    { name: "fuel_under_fuelling", args: { p_user: TEST_USER } },
    { name: "protein_target", args: { p_user: TEST_USER, p_model_read: true } },
  ]);
  assertEquals(t.calls, [], "no table read: every number is the database's");
  assertEquals(body.data, { fuel: FUEL, under_fuelling: UNDER, protein: PROTEIN }, "the answers pass through whole");
  assertStringIncludes(body.metadata.note, "never write another g/h");
  assertStringIncludes(body.metadata.note, "never name protein as the cause of a stall");
  assertStringIncludes(body.metadata.note, "nutrition.no_tracking");
});

Deno.test("TP-11 get_fuelling: a failed read is an error, never a partial answer", async () => {
  for (const name of ["coach_fuel", "fuel_under_fuelling", "protein_target"]) {
    const res = await harness(name).run({});
    assertEquals(res.isError, true, name);
  }
});

Deno.test("TP-11 record_observation: the under-fuelling throttle's refusal reaches the model in the database's words", async () => {
  const t = toolHarness(registerCoachObservations, "record_observation", {}, TEST_USER, undefined, {
    errors: {
      coach_observations: {
        code: "23514",
        message: "fuel.under_fuelling is recorded at most once every 6 weeks; the last was on 2026-12-01, so the next may be on 2027-01-12",
        hint: "The earlier observation stands: read it with get_observations rather than recording it again.",
      },
    },
  });
  const res = await t.run({ topic: "fueling", observation: "Under-fuelled again.", rules: ["fuel.under_fuelling"] });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "record observation was refused: fuel.under_fuelling is recorded at most once every 6 weeks");
  assertStringIncludes(res.content[0].text, "read it with get_observations");
  assertEquals(t.calls.filter((c) => c.insert !== undefined).length, 1, "the database decided, not a copy of the rule here");
});

Deno.test("TP-11 record_observation: any other database failure stays a server error", async () => {
  const t = toolHarness(registerCoachObservations, "record_observation", {}, TEST_USER, undefined, {
    errors: { coach_observations: { code: "08006", message: "connection failure" } },
  });
  const res = await t.run({ topic: "fueling", observation: "x" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "Unexpected server error");
});
