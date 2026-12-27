// What actually leaves for Sentry, read off the wire. The other Sentry tests
// pin the inputs to the SDK; this one pins its output, so an SDK upgrade that
// starts attaching requests, headers, breadcrumbs, users or spans on its own
// fails here. Its own file on purpose: the module initialises once per isolate.
import { assertEquals } from "jsr:@std/assert@^1";
import { captureError, withRequestScope } from "./sentry.ts";

const EVENT_KEYS = [
  "contexts",
  "environment",
  "event_id",
  "exception",
  "level",
  "platform",
  "sdk",
  "server_name",
  "tags",
  "timestamp",
];

Deno.test({
  name: "a captured error sends one event with the known fields and nothing else",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    Deno.env.set("SENTRY_DSN", "https://public@sentry.example.test/1");
    const sent: string[] = [];
    const originalFetch = globalThis.fetch;
    const originalLog = console.log;
    globalThis.fetch = async (input, init) => {
      const request = input instanceof Request ? input : new Request(input, init);
      if (new URL(request.url).hostname === "sentry.example.test") {
        sent.push(await request.text());
      }
      return Response.json({});
    };
    console.log = () => {};
    try {
      const err = Object.assign(new Error('refused "BAIT_VALUE"', { cause: new Error("BAIT_CAUSE") }), {
        details: "BAIT_DETAILS",
        hint: "BAIT_HINT",
      });
      await withRequestScope({ function: "mcp-server", request_id: "r-1" }, async () => {
        // The first capture loads the SDK. Everything an integration could pick
        // up happens after that, before the second.
        await captureError(new Error("first"), { tool: "t" });
        console.log("BAIT_CONSOLE");
        await fetch("https://example.test/BAIT_URL?q=BAIT_QUERY", {
          method: "POST",
          headers: { authorization: "Bearer BAIT_HEADER" },
          body: "BAIT_BODY",
        });
        await captureError(err, { tool: "t", user_id: "u-1" });
      });
    } finally {
      globalThis.fetch = originalFetch;
      console.log = originalLog;
      Deno.env.delete("SENTRY_DSN");
    }

    assertEquals(sent.length, 2, "one envelope per captured error");
    for (const body of sent) {
      assertEquals(body.includes("BAIT_"), false, "no message value, cause, log, URL, header or body");
      const [, item, event, ...rest] = body.trim().split("\n").map((l) => JSON.parse(l));
      assertEquals(rest, [], "one item per envelope");
      assertEquals(item.type, "event");
      assertEquals(Object.keys(event).filter((k) => !EVENT_KEYS.includes(k)), []);
      assertEquals(Object.keys(event.contexts).sort(), ["runtime", "trace"]);
      assertEquals(Object.keys(event.contexts.trace).sort(), ["span_id", "trace_id"]);
      assertEquals(event.exception.values.length, 1);
      for (const frame of event.exception.values[0].stacktrace?.frames ?? []) {
        assertEquals("vars" in frame, false, "no local variables");
      }
    }
    const last = JSON.parse(sent[1].trim().split("\n")[2]);
    assertEquals(last.exception.values[0].value, 'refused "…"');
    assertEquals(last.tags, { function: "mcp-server", request_id: "r-1", tool: "t", user_id: "u-1" });
  },
});
