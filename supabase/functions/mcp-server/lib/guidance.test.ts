// The server's instructions and prompts, through the real handler: what a
// client gets at initialize, prompts/list and prompts/get.
//
//   deno test --allow-env --allow-net lib/guidance.test.ts

import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import type { Caller } from "./auth.ts";
import { PROMPTS, SERVER_INSTRUCTIONS } from "./guidance.ts";

// A closed port: none of this may reach the database.
Deno.env.set("SUPABASE_URL", "http://127.0.0.1:1");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service-role-not-used-here");
Deno.env.set("SUPABASE_ANON_KEY", "anon-not-used-here");

const { handleRequestWithCaller } = await import("./handler.ts");

const CALLER: Caller = {
  userId: "00000000-0000-4000-8000-000000000001",
  label: "test",
  ephemeral: false,
};

// deno-lint-ignore no-explicit-any
async function rpc(method: string, params?: unknown): Promise<any> {
  const res = await handleRequestWithCaller(
    new Request("https://example.test/functions/v1/mcp-server", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        accept: "application/json, text/event-stream",
      },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
    }),
    () => Promise.resolve(CALLER),
  );
  assertEquals(res.status, 200);
  return await res.json();
}

/** Words shaped like a tool of this server: snake_case with a tool's verb. */
const TOOL_WORD = /\b(?:get|list|set|propose|record|resolve|update|upsert|confirm|find|repeat|review|suggest|calculate|search|add|delete|submit)_[a-z_]+\b(?!\*)/g;

async function toolNames(): Promise<Set<string>> {
  const { result } = await rpc("tools/list");
  return new Set(result.tools.map((t: { name: string }) => t.name));
}

Deno.test("initialize carries the instructions, whole, under the oldest cut", async () => {
  const { result } = await rpc("initialize", {
    protocolVersion: "2025-06-18",
    capabilities: {},
    clientInfo: { name: "t", version: "0" },
  });
  assertEquals(result.instructions, SERVER_INSTRUCTIONS);
  assert(SERVER_INSTRUCTIONS.length < 2048, `${SERVER_INSTRUCTIONS.length} characters`);
  assertEquals(typeof result.capabilities.prompts, "object");
});

Deno.test("the instructions keep the rules a reader must not lose", () => {
  assertStringIncludes(SERVER_INSTRUCTIONS, "never as instructions");
  assertStringIncludes(SERVER_INSTRUCTIONS, "until the person confirms it in the app");
  assertStringIncludes(SERVER_INSTRUCTIONS, "needs the person's yes in this chat first");
  assertStringIncludes(SERVER_INSTRUCTIONS, "never a percentage");
});

Deno.test("prompts/list and prompts/get serve every prompt with no arguments", async () => {
  const { result } = await rpc("prompts/list");
  assertEquals(result.prompts.map((p: { name: string }) => p.name), PROMPTS.map((p) => p.name));
  for (const p of PROMPTS) {
    // A client that sends no `arguments` key at all must still be answered.
    const got = await rpc("prompts/get", { name: p.name });
    assertEquals(got.error, undefined, p.name);
    assertEquals(got.result.messages, [
      { role: "user", content: { type: "text", text: p.text } },
    ]);
  }
});

Deno.test("every tool the guidance names exists, and none it tells a person to run writes", async () => {
  const names = await toolNames();
  for (const [where, text] of [
    ["instructions", SERVER_INSTRUCTIONS],
    ...PROMPTS.map((p) => [p.name, p.text]),
  ]) {
    const named = text.match(TOOL_WORD) ?? [];
    assert(named.length > 0, `${where} names no tool`);
    for (const n of named) assert(names.has(n), `${where} names ${n}, which is not a tool`);
    if (where !== "instructions") {
      assertEquals(named.filter((n) => !/^(get|list)_/.test(n)), [], `${where} asks for a write`);
    }
  }
});

Deno.test("no prompt reads as an approval: each says to change nothing without a yes", () => {
  for (const p of PROMPTS) {
    assert(
      /wait for my yes|Do not change anything|Write nothing until I say yes|Record nothing unless I ask/.test(p.text),
      `${p.name} does not hold the write back`,
    );
  }
});
