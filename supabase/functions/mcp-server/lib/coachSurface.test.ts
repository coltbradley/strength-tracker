// The in-app coach's tool surface, checked against the tools this server
// actually registers (ST-140, audit D-2; ST-39, register BE-055).
//
// The coach names its tools in its connector config
// (supabase/functions/coach/lib/disabledTools.ts): OFF by default, the
// reviewed allowlist on, the reviewed-off tools off by name too. The connector
// ignores a name it does not know, so a typo would silently drop a tool; a tool
// the server registers later is off for the coach until someone lists it; and
// a destructive tool is never on without a review, which is how `forget` was
// found on under the old deny-list. These tests make each of those loud. Then
// they drive an ephemeral caller through the real handler to show the code
// refusal holds even if the connector config drifts.
//
//   deno test --allow-env --allow-net lib/coachSurface.test.ts

import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import type { Caller } from "./auth.ts";
import {
  COACH_ALLOWED_TOOLS,
  COACH_DISABLED_TOOLS,
  COACH_REVIEWED_DESTRUCTIVE_TOOLS,
  coachToolset,
  connectorEnables,
} from "../../coach/lib/disabledTools.ts";

const ALLOWED = new Set<string>(Object.keys(COACH_ALLOWED_TOOLS));
const DISABLED = new Set<string>(Object.keys(COACH_DISABLED_TOOLS));

const USER = "00000000-0000-4000-8000-000000000001";
const MEMORY_ID = "aaaaaaaa-0000-4000-8000-000000000001";
const PROGRAM_ID = "bbbbbbbb-0000-4000-8000-000000000001";

Deno.env.delete("MCP_SECRET");
Deno.env.delete("OWNER_USER_ID");
// A closed port: a refused call must never reach the database at all.
Deno.env.set("SUPABASE_URL", "http://127.0.0.1:1");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service-role-not-used-here");
Deno.env.set("SUPABASE_ANON_KEY", "anon-not-used-here");

const { handleRequestWithCaller } = await import("./handler.ts");

function caller(ephemeral: boolean): Caller {
  return { userId: USER, label: "test", ephemeral };
}

function rpc(body: unknown): Request {
  return new Request("https://example.test/functions/v1/mcp-server", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      accept: "application/json, text/event-stream",
      authorization: "Bearer test-secret-do-not-use",
    },
    body: JSON.stringify(body),
  });
}

interface ListedTool {
  name: string;
  annotations?: { destructiveHint?: boolean };
}

async function listTools(): Promise<ListedTool[]> {
  const res = await handleRequestWithCaller(
    rpc({ jsonrpc: "2.0", id: 1, method: "tools/list" }),
    () => Promise.resolve(caller(false)),
  );
  const { result } = await res.json();
  return result.tools;
}

Deno.test("every tool the coach names is a tool this server registers", async () => {
  const names = new Set((await listTools()).map((t) => t.name));
  for (const name of DISABLED) {
    assertEquals(
      names.has(name),
      true,
      `coach disables "${name}", which is not a registered tool: a stale or misspelled name reviews nothing`,
    );
  }
  for (const name of ALLOWED) {
    assertEquals(
      names.has(name),
      true,
      `coach allows "${name}", which is not a registered tool: a misspelled connector key leaves the real one off`,
    );
  }
  for (const name of COACH_REVIEWED_DESTRUCTIVE_TOOLS) {
    assertEquals(names.has(name), true, `"${name}" is not a registered tool`);
  }
});

Deno.test("ST-39: every registered tool is reviewed for the coach, allowed or disabled, never both", async () => {
  // Also the proof that the allowlist kept the coach's surface: under the
  // deny-list the coach got exactly `registered - disabled`, and the allowlist
  // is pinned to that set here. A new tool fails this test until someone lists
  // it, with a reason, so a tool built for the coach is not silently missing;
  // until then the connector default keeps it off.
  const registered = (await listTools()).map((t) => t.name);
  assertEquals(
    [...ALLOWED].filter((n) => DISABLED.has(n)),
    [],
    "a tool is both allowed and disabled for the coach",
  );
  assertEquals(
    registered.filter((n) => !ALLOWED.has(n) && !DISABLED.has(n)),
    [],
    "a registered tool is not reviewed for the in-app coach: add it to " +
      "COACH_ALLOWED_TOOLS or COACH_DISABLED_TOOLS, with its reason " +
      "(docs/rules/coach-and-mcp.md § Coach: disabled tools)",
  );
  assertEquals(
    [...ALLOWED].sort(),
    registered.filter((n) => !DISABLED.has(n)).sort(),
    "the allowlist is the registered surface minus the disabled tools",
  );
});

Deno.test("ST-39: every reviewed tool carries its reason", () => {
  for (
    const [name, reason] of [
      ...Object.entries(COACH_ALLOWED_TOOLS),
      ...Object.entries(COACH_DISABLED_TOOLS),
    ]
  ) {
    assert(reason.trim().length >= 10, `"${name}" has no reason`);
  }
});

Deno.test("ST-39: a tool the server registers but the allowlist does not name is not offered to the coach", async () => {
  // A tool registered after the review, as the connector would see it: the
  // real tools/list plus one more name, read with the connector's resolution
  // (the tool's own configs entry, then default_config, then ON).
  const UNREVIEWED = "zz_unreviewed_new_tool";
  const registered = [...(await listTools()).map((t) => t.name), UNREVIEWED];
  const toolset = coachToolset("strength-log");
  const offered = registered.filter((n) => connectorEnables(toolset, n));
  assertEquals(offered.includes(UNREVIEWED), false, "an unlisted tool reached the coach");
  assertEquals(offered.sort(), [...ALLOWED].sort(), "the coach is offered exactly the allowlist");
  for (const name of DISABLED) {
    assertEquals(connectorEnables(toolset, name), false, `${name} reached the coach`);
  }
  // The regression this closes: the deny-list shape (no default_config, the
  // disabled tools named off) offered the same unlisted tool.
  const denyList = {
    configs: Object.fromEntries([...DISABLED].map((n) => [n, { enabled: false }])),
  };
  assertEquals(connectorEnables(denyList, UNREVIEWED), true, "the old shape is what this guards against");
  // Belt and braces: with default_config dropped, the eight still stay off.
  const { default_config: _dropped, ...noDefault } = toolset;
  for (const name of DISABLED) {
    assertEquals(connectorEnables(noDefault, name), false, `${name} without default_config`);
  }
});

Deno.test("ST-140: forget and update_memory are off for the coach", () => {
  assertEquals(DISABLED.has("forget"), true);
  assertEquals(DISABLED.has("update_memory"), true);
  // Additive only: an added line cannot remove the fact beside it.
  assertEquals(ALLOWED.has("remember"), true);
});

Deno.test("TP-6: no MCP tool confirms a zone set; the coach may only propose one", async () => {
  // Spec 4.3 turns confirm_zone_set OFF for the in-app coach. There is no such
  // tool at all: zone_sets' trigger accepts a confirmation only from the
  // athlete's own session, which no service-role caller has. If one is ever
  // added, it must be disabled here and refuse ephemeral tokens in code.
  const tools = await listTools();
  const names = tools.map((t) => t.name);
  assertEquals(names.filter((n) => /confirm/.test(n) && /zone/.test(n)), [], "a zone-set confirm tool exists");
  assertEquals(names.includes("propose_zone_set") && names.includes("get_zone_sets"), true, "the TP-6 tools are registered");
  const propose = tools.find((t) => t.name === "propose_zone_set")!;
  assertEquals(propose.annotations?.destructiveHint, false, "a proposal destroys nothing");
  assertEquals(ALLOWED.has("propose_zone_set"), true, "proposing stays on for the coach");
});

Deno.test("ST-52: no MCP tool confirms, reads for, or dismisses a block review on the athlete's behalf", async () => {
  // block_reviews' trigger accepts a stamp only from the athlete's own
  // session, and a review is read, never confirmed: confirm_block_review must
  // not exist.
  const names = (await listTools()).map((t) => t.name).filter((n) => /block/.test(n)).sort();
  assertEquals(names, ["get_block_review", "review_block"]);
  const cost = (await listTools()).map((t) => t.name).filter((n) => /cost/.test(n));
  assertEquals(cost, ["propose_cost_label"], "a cost label is confirmed only in the app");
  const external = (await listTools()).map((t) => t.name).filter((n) => /external/.test(n)).sort();
  assertEquals(external, ["get_external_plan", "propose_external_plan"], "no tool confirms, changes or withdraws a running coach's plan");
  assertEquals(names.every((n) => ALLOWED.has(n)), true, "both are reviewed on for the coach");
});

Deno.test("TP-12: no MCP tool reads or writes REDs screening answers; the coach reads them only in its context block", async () => {
  // Spec 6.4 (D4): the in-app coach reads the full answers in its per-turn
  // safety field (coach_safety, coach/context.ts), and the opt-in sheet names
  // that coach. A tool would reach Claude Desktop too, and a write tool would
  // let a model author a health answer or silence a referral. The table's
  // trigger already refuses a service-role answer or acknowledgement; a tool
  // that reads them must be decided here and in disabledTools.ts first
  // (scripts/check-invariants.mjs check 6 fails on any Edge Function read).
  const names = (await listTools()).map((t) => t.name);
  assertEquals(names.filter((n) => /screen|reds|safety/i.test(n)), [], "a screening tool exists");
  assertEquals(
    [...ALLOWED, ...DISABLED].filter((n) => /screen|reds|safety/i.test(n)),
    [],
    "nothing to review yet",
  );
});

Deno.test("every destructive tool the coach is allowed is reviewed to stay on", async () => {
  const kept = new Set<string>(COACH_REVIEWED_DESTRUCTIVE_TOOLS);
  for (const name of kept) {
    assertEquals(ALLOWED.has(name), true, `"${name}" is reviewed to stay on but not allowed`);
    assertEquals(DISABLED.has(name), false, `"${name}" is reviewed to stay on and disabled`);
  }
  const tools = await listTools();
  const destructive = tools.filter((t) => t.annotations?.destructiveHint === true).map((t) => t.name);
  assertEquals(
    destructive.filter((name) => ALLOWED.has(name) && !kept.has(name)),
    [],
    "a destructive tool is on for the in-app coach without a decision: list " +
      "it in COACH_REVIEWED_DESTRUCTIVE_TOOLS or move it to COACH_DISABLED_TOOLS " +
      "(docs/rules/coach-and-mcp.md § Coach: disabled tools)",
  );
  // And the review list holds only destructive tools, so it cannot rot into a
  // second allowlist.
  assertEquals([...kept].filter((n) => !destructive.includes(n)), [], "a reviewed tool is not destructive");
});

// The code half of the disabled tools: each one that refuses an ephemeral token
// before touching the database, driven as the coach through the real handler.
// The database is a closed port, so a refusal that came after a query would
// surface as a connection error instead of this text. delete_program refuses
// only after its lookup (a confirmed program) and is covered by
// tools/delete_program.test.ts; set_training_plan refuses replacing a
// confirmed plan (confirm_change), which is what is driven here.
const EPHEMERAL_REFUSALS = [
  ["forget", { id: MEMORY_ID }, "delete a standing fact"],
  ["update_memory", { id: MEMORY_ID, fact: "No injuries" }, "reword a standing fact"],
  ["confirm_program", { program_id: PROGRAM_ID }, "confirm a program"],
  ["confirm_training_plan", { plan_id: PROGRAM_ID }, "confirm a training plan"],
  ["update_exercise", { id: "Barbell_Squat", name: "Renamed Squat" }, "edit the exercise library"],
  ["delete_exercise", { id: "Barbell_Squat" }, "delete an exercise"],
  [
    "set_training_plan",
    {
      objective: "Squat 200 kg",
      phases: [{ name: "Accumulation", starts_on: "2026-12-14", ends_on: "2027-01-10" }],
      confirm_change: true,
    },
    "confirm a live plan change",
  ],
] as const;

Deno.test("ST-39: the ephemeral-refusal table covers every disabled tool but delete_program", () => {
  const driven = new Set<string>(EPHEMERAL_REFUSALS.map(([tool]) => tool));
  assertEquals(
    [...DISABLED].filter((n) => n !== "delete_program" && !driven.has(n)),
    [],
    "a disabled tool has no code-refusal test here",
  );
});

for (const [tool, args, action] of EPHEMERAL_REFUSALS) {
  Deno.test(`an ephemeral caller's ${tool} is refused through the real handler`, async () => {
    const res = await handleRequestWithCaller(
      rpc({
        jsonrpc: "2.0",
        id: 2,
        method: "tools/call",
        params: { name: tool, arguments: args },
      }),
      () => Promise.resolve(caller(true)),
    );
    assertEquals(res.status, 200);
    const { result } = await res.json();
    assertEquals(result.isError, true);
    assertStringIncludes(
      result.content[0].text,
      `The in-app coach cannot ${action}.`,
    );
  });
}
