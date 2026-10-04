import { assertEquals } from "jsr:@std/assert@1";
import { handleRequestWithCaller } from "./handler.ts";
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
        controller.enqueue(encoder.encode('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}'));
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
