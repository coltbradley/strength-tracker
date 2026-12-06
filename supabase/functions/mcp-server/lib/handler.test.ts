import { assertEquals } from "jsr:@std/assert@^1";
import { handleRequestWithCaller } from "./handler.ts";

Deno.env.set("SUPABASE_URL", "https://example.test");
Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "private-service-key");

async function publicRequest(
  method: string,
  path: string,
  ping?: () => Promise<void>,
) {
  const lines: string[] = [];
  const oldLog = console.log;
  const oldError = console.error;
  console.log = console.error = (line: unknown) => lines.push(String(line));
  try {
    const response = await handleRequestWithCaller(
      new Request(`https://example.test${path}?token=private-query`, {
        method,
        headers: { authorization: "Bearer private-bearer" },
      }),
      async () => {
        throw new Error("public requests must not authenticate");
      },
      { healthPing: ping },
    );
    const events = lines.map((line) => JSON.parse(line));
    const requests = events.filter((event) => event.event === "request");
    assertEquals(requests.length, 1);
    const event = requests[0];
    assertEquals(typeof event.request_id, "string");
    assertEquals(typeof event.duration_ms, "number");
    assertEquals(event.http_status, response.status);
    assertEquals(event.http_method, method);
    assertEquals(event.caller, undefined);
    assertEquals(lines.join("").includes("private-"), false);
    assertEquals(response.headers.get("access-control-allow-origin"), "*");
    return { response, event };
  } finally {
    console.log = oldLog;
    console.error = oldError;
  }
}

Deno.test("preflight has one correlated public request event", async () => {
  const { response, event } = await publicRequest("OPTIONS", "/mcp-server");
  assertEquals(response.status, 204);
  assertEquals(event.route, "preflight");
  assertEquals(event.outcome, "ok");
});

Deno.test("healthy probe has one correlated request event", async () => {
  const { response, event } = await publicRequest(
    "GET",
    "/mcp-server/health",
    async () => {},
  );
  assertEquals(response.status, 200);
  assertEquals(event.route, "health");
  assertEquals(event.outcome, "ok");
});

Deno.test("failed probe is correlated without leaking its error", async () => {
  const { response, event } = await publicRequest(
    "GET",
    "/mcp-server/health",
    async () => {
      throw new Error("private-database-password");
    },
  );
  assertEquals(response.status, 503);
  assertEquals(event.route, "health");
  assertEquals(event.outcome, "error");
  assertEquals(event.error, "health unavailable");
});

Deno.test("OAuth discovery has one correlated public request event", async () => {
  const { response, event } = await publicRequest(
    "GET",
    "/mcp-server/.well-known/oauth-protected-resource",
  );
  assertEquals(response.status, 200);
  assertEquals(event.route, "oauth_discovery");
  assertEquals(event.outcome, "ok");
});

Deno.test("missing health configuration has a correlated unavailable result", async () => {
  const previous = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");
  try {
    const { response, event } = await publicRequest(
      "GET",
      "/mcp-server/health",
      async () => {},
    );
    assertEquals(response.status, 503);
    assertEquals(event.error, "health unavailable");
  } finally {
    if (previous !== undefined) {
      Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", previous);
    }
  }
});

import type { Caller } from "./auth.ts";

const caller: Caller = {
  userId: "00000000-0000-4000-8000-000000000001",
  label: "test caller",
  ephemeral: false,
};

Deno.test("BE-011: Public MCP request body has no streamed limit", async () => {
  // The witnessed case is a chunked body with no declared size. Whitespace is
  // valid JSON padding, so this reaches the existing JSON-RPC parser today.
  const encoder = new TextEncoder();
  const request = new Request("https://example.test/mcp", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: new ReadableStream({
      start(controller) {
        controller.enqueue(
          encoder.encode(
            '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
          ),
        );
        const padding = new Uint8Array(24 * 1024 * 1024 + 1).fill(0x20);
        controller.enqueue(padding);
        controller.close();
      },
    }),
    duplex: "half",
  } as RequestInit);
  const response = await handleRequestWithCaller(request, async () => caller);
  // A bounded admission response must happen before the transport sees it.
  // The 24 MiB contract is shared with coach/index.ts.
  assertEquals(response.status, 413);
});
