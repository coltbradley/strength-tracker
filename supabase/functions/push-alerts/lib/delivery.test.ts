import { assertEquals } from "jsr:@std/assert@1";
import { parseRetryAfter, planRetry, runLimitedBatch } from "./delivery.ts";

Deno.test("BE-061: fanout processes at most 50 devices at concurrency 3 and exposes remainder", async () => {
  const devices = Array.from({ length: 55 }, (_, id) => id);
  let active = 0;
  let peak = 0;
  const attempted: number[] = [];
  const result = await runLimitedBatch(devices, 50, 3, async (id) => {
    active++;
    peak = Math.max(peak, active);
    await Promise.resolve();
    attempted.push(id);
    active--;
    return `sent-${id}`;
  });

  assertEquals(peak, 3);
  assertEquals(attempted.length, 50);
  assertEquals(result.remaining, 5);
  assertEquals(result.lastCursor, 49);
  assertEquals(result.results.length, 50);
});

Deno.test("BE-062: only known retryable responses retry within the usefulness deadline", () => {
  assertEquals(
    planRetry({ status: 429, attempt: 1, nowMs: 0, deadlineMs: 60_000 }),
    {
      retryAtMs: 2_000,
      terminal: false,
    },
  );
  assertEquals(
    planRetry({ status: 503, attempt: 2, nowMs: 2_000, deadlineMs: 60_000 }),
    {
      retryAtMs: 7_000,
      terminal: false,
    },
  );
  assertEquals(
    planRetry({ status: 503, attempt: 3, nowMs: 7_000, deadlineMs: 60_000 }),
    {
      retryAtMs: null,
      terminal: true,
    },
  );
  assertEquals(
    planRetry({ status: 410, attempt: 1, nowMs: 0, deadlineMs: 60_000 }),
    {
      retryAtMs: null,
      terminal: true,
    },
  );
  assertEquals(
    planRetry({ status: 0, attempt: 1, nowMs: 0, deadlineMs: 60_000 }),
    {
      retryAtMs: null,
      terminal: true,
    },
  );
  assertEquals(
    planRetry({
      status: 429,
      attempt: 2,
      nowMs: 58_000,
      deadlineMs: 60_000,
      retryAfterMs: 10_000,
    }),
    { retryAtMs: null, terminal: true },
  );
});

Deno.test("BE-062: Retry-After supports seconds and HTTP dates", () => {
  assertEquals(parseRetryAfter("3", 10_000), 3_000);
  assertEquals(parseRetryAfter("Thu, 01 Jan 1970 00:00:15 GMT", 10_000), 5_000);
  assertEquals(parseRetryAfter("-1", 10_000), null);
  assertEquals(parseRetryAfter("1e100", 10_000), null);
  assertEquals(parseRetryAfter("bad", 10_000), null);
});

Deno.test("rest retry TTL never extends the original rest deadline", async () => {
  const { remainingDeliveryTtl } = await import("./delivery.ts");
  assertEquals(remainingDeliveryTtl("rest", 0, 59000), 1);
  assertEquals(remainingDeliveryTtl("rest", 0, 60000), 0);
  assertEquals(remainingDeliveryTtl("rest", 0, 61000), 0);
  assertEquals(remainingDeliveryTtl("rest", 0, 2000), 58);
  assertEquals(remainingDeliveryTtl("ostrc_weekly", 0, 59000), 60);
});
