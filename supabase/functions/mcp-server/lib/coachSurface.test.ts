// The in-app coach's tool surface, checked against the tools this server
// actually registers (ST-140, audit D-2).
//
// The coach turns tools off by NAME in its connector config
// (supabase/functions/coach/lib/disabledTools.ts). The connector ignores a
// name it does not know, so a typo would leave the real tool on without a
// sound; and a new destructive tool is on for the coach unless someone decides
// otherwise, which is how `forget` was found on. These tests make both
// failures loud. Then they drive an ephemeral caller through the real handler
// to show the code refusal holds even if the connector config drifts.
//
//   deno test --allow-env --allow-net lib/coachSurface.test.ts

import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import type { Caller } from "./auth.ts";
import {
  COACH_DISABLED_TOOLS,
  COACH_REVIEWED_DESTRUCTIVE_TOOLS,
} from "../../coach/lib/disabledTools.ts";

const USER = "00000000-0000-4000-8000-000000000001";
const MEMORY_ID = "aaaaaaaa-0000-4000-8000-000000000001";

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

Deno.test("every tool the coach disables is a tool this server registers", async () => {
  const names = new Set((await listTools()).map((t) => t.name));
  for (const name of COACH_DISABLED_TOOLS) {
    assertEquals(
      names.has(name),
      true,
      `coach disables "${name}", which is not a registered tool: a misspelled connector key leaves the real one on`,
    );
  }
  for (const name of COACH_REVIEWED_DESTRUCTIVE_TOOLS) {
    assertEquals(names.has(name), true, `"${name}" is not a registered tool`);
  }
});

Deno.test("ST-140: forget and update_memory are off for the coach", () => {
  const off = new Set<string>(COACH_DISABLED_TOOLS);
  assertEquals(off.has("forget"), true);
  assertEquals(off.has("update_memory"), true);
  // Additive only: an added line cannot remove the fact beside it.
  assertEquals(off.has("remember"), false);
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
  assertEquals(new Set<string>(COACH_DISABLED_TOOLS).has("propose_zone_set"), false, "proposing stays on for the coach");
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
  const off = new Set<string>(COACH_DISABLED_TOOLS);
  assertEquals([...off].filter((n) => /screen|reds|safety/i.test(n)), [], "nothing to disable yet");
});

Deno.test("every destructive tool is either off for the coach or reviewed to stay on", async () => {
  const off = new Set<string>(COACH_DISABLED_TOOLS);
  const kept = new Set<string>(COACH_REVIEWED_DESTRUCTIVE_TOOLS);
  for (const name of off) {
    assertEquals(kept.has(name), false, `"${name}" is in both lists`);
  }
  const unreviewed = (await listTools())
    .filter((t) => t.annotations?.destructiveHint === true)
    .map((t) => t.name)
    .filter((name) => !off.has(name) && !kept.has(name));
  assertEquals(
    unreviewed,
    [],
    "a destructive tool is on for the in-app coach without a decision: add it " +
      "to COACH_DISABLED_TOOLS or COACH_REVIEWED_DESTRUCTIVE_TOOLS " +
      "(docs/rules/coach-and-mcp.md § Coach: disabled tools)",
  );
});

for (
  const [tool, args, action] of [
    ["forget", { id: MEMORY_ID }, "delete a standing fact"],
    [
      "update_memory",
      { id: MEMORY_ID, fact: "No injuries" },
      "reword a standing fact",
    ],
  ] as const
) {
  Deno.test(`ST-140: an ephemeral caller's ${tool} is refused through the real handler`, async () => {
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
