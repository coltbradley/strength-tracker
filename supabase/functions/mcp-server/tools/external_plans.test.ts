// ST-53 P2: the tools read and draft a running coach's plan, and do nothing
// else to it. What the database refuses is proven in scripts/validate-db.mjs.
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetExternalPlan, registerProposeExternalPlan } from "./external_plans.ts";

const PLAN = "aaaaaaaa-0000-4000-8000-000000000001";
const ASK = {
  source_kind: "coach_screenshot",
  source_label: "Coach Kim",
  covers_from: "2026-12-07",
  covers_to: "2026-12-13",
  sessions: [{ planned_on: "2026-12-08", title: "Tempo", source_labels: ["key"] }],
  unreadable: [{ item: "Thursday was cut off", on: "2026-12-10" }],
};
const rpc = {
  write_external_plan: () => ({ data: { id: PLAN, revision: 2, sessions: 1 } }),
  external_plan_warnings: () => ({ data: [{ rule: "spike_cap", outcome: "warn" }] }),
};
const open = (o = {}) => ({ external_plan_id: PLAN, state: "waiting", proposed_by: "coach", ...o });
const writes = (t: { rpcCalls: { name: string }[] }) => t.rpcCalls.filter((c) => c.name === "write_external_plan");

Deno.test("ST-53 propose_external_plan: a draft under the caller, with what could not be read and the warnings", async () => {
  const t = toolHarness(registerProposeExternalPlan, "propose_external_plan", { v_external_plans: [] }, TEST_USER, undefined, { rpc });
  const out = payload(await t.run(ASK));
  assertEquals(out.data.proposal.status, "proposed_unconfirmed");
  assertEquals([out.data.unreadable, out.data.warnings.length], [ASK.unreadable, 1]);
  const args = t.rpcCalls.find((c) => c.name === "write_external_plan")!.args as Record<string, unknown>;
  assertEquals([args.p_user, args.p_by, args.p_sessions], [TEST_USER, "coach", ASK.sessions]);
  assertEquals((args.p_plan as Record<string, unknown>).supersedes, null);
  assertStringIncludes(out.metadata.note, "You cannot confirm it");
});

Deno.test("ST-53 propose_external_plan: replaces a waiting draft only when named, and never the athlete's own", async () => {
  const run = async (rows: unknown[], more = {}) => {
    const t = toolHarness(registerProposeExternalPlan, "propose_external_plan", { v_external_plans: rows }, TEST_USER, undefined, { rpc });
    return { out: await t.run({ ...ASK, ...more }), t };
  };
  const unnamed = await run([open()]);
  assertStringIncludes(unnamed.out.content[0].text, PLAN);
  const theirs = await run([open({ proposed_by: "athlete" })], { replaces_draft_id: PLAN });
  assertStringIncludes(theirs.out.content[0].text, "corrected the waiting draft themselves");
  const nothing = await run([open({ state: "live" })], { replaces_draft_id: PLAN });
  assertEquals(nothing.out.isError, true);
  assertEquals([unnamed, theirs, nothing].flatMap((x) => writes(x.t)), []);
  const named = await run([open()], { replaces_draft_id: PLAN.toUpperCase() });
  assertEquals(named.out.isError ?? false, false);
  assertEquals(writes(named.t).length, 1);
});

Deno.test("ST-53 propose_external_plan: the database's refusal goes back in its own words", async () => {
  const t = toolHarness(registerProposeExternalPlan, "propose_external_plan", { v_external_plans: [] }, TEST_USER, undefined, {
    rpc: { ...rpc, write_external_plan: () => ({ error: { code: "23514", message: "a session is written with its plan, on a day the plan covers" } }) },
  });
  const out = await t.run(ASK);
  assertEquals(out.isError, true);
  assertStringIncludes(out.content[0].text, "on a day the plan covers");
});

Deno.test("ST-53 get_external_plan: reads the caller's plan through the views, and says a draft is not yet theirs", async () => {
  const t = toolHarness(registerGetExternalPlan, "get_external_plan", {
    v_external_plans: [open()],
    v_external_plan_sessions: [],
    planned_efforts: [{ planned_on: "2026-12-08", title: "Tempo" }],
  }, TEST_USER, undefined, { rpc });
  const out = payload(await t.run({ from: "2026-12-07" }));
  assertEquals([out.data.plan, out.data.sessions, out.data.waiting_draft.sessions.length, out.data.to], [null, [], 1, "2027-01-11"]);
  assertStringIncludes(out.metadata.note, "NOT their plan until they confirm");
  for (const c of t.calls.filter((c) => /external|planned/.test(c.table))) {
    assertEquals(c.filters.some((f) => f.includes("user_id") && f.includes(TEST_USER)), true, c.table);
  }
  const wide = toolHarness(registerGetExternalPlan, "get_external_plan", {}, TEST_USER, undefined, { rpc });
  assertEquals((await wide.run({ from: "2026-01-01", to: "2026-12-01" })).isError, true);
});

Deno.test("ST-53 get_external_plan: each session carries the run that answered it, or null", async () => {
  const t = toolHarness(registerGetExternalPlan, "get_external_plan", {
    v_external_plans: [],
    v_external_plan_sessions: [{ planned_effort_id: "p1", title: "Easy" }, { planned_effort_id: "p2", title: "Long" }],
    v_planned_run_matches: [{ planned_effort_id: "p1", activity_id: "a1", matched_by: "day" }],
  }, TEST_USER, undefined, { rpc });
  const out = payload(await t.run({}));
  assertEquals(out.data.sessions.map((s: { run: unknown }) => s.run), [{ activity_id: "a1", matched_by: "day" }, null]);
});
