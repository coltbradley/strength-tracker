import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { readBoundedJson, RequestBodyError } from "./requestBody.ts";

Deno.test("bounded JSON reader accepts a valid streamed body", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    body: new ReadableStream({
      start(controller) {
        controller.enqueue(new TextEncoder().encode('{"ok":true}'));
        controller.close();
      },
    }),
    duplex: "half",
  } as RequestInit);
  assertEquals(await readBoundedJson(request, 64), { ok: true });
});

Deno.test("bounded JSON reader reports malformed JSON as 400", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    body: "{broken",
  });
  const error = await assertRejects(
    () => readBoundedJson(request, 64),
    RequestBodyError,
  ) as RequestBodyError;
  assertEquals(error.status, 400);
});

Deno.test("bounded JSON reader counts streamed bytes without trusting length", async () => {
  let cancelled = false;
  const request = new Request("https://example.test", {
    method: "POST",
    headers: { "content-length": "1" },
    body: new ReadableStream({
      start(controller) {
        controller.enqueue(new TextEncoder().encode('{"ok":true}')); // 11 bytes
      },
      cancel() {
        cancelled = true;
      },
    }),
    duplex: "half",
  } as RequestInit);
  const error = await assertRejects(
    () => readBoundedJson(request, 10),
    RequestBodyError,
  ) as RequestBodyError;
  assertEquals(error.status, 413);
  assertEquals(cancelled, true);
});

Deno.test("declared overage stays 413 when request cancellation rejects", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    headers: { "content-length": "11" },
    body: new ReadableStream({
      start(controller) {
        controller.enqueue(new Uint8Array(11));
      },
      cancel() {
        return Promise.reject(new Error("cancel failed"));
      },
    }),
    duplex: "half",
  } as RequestInit);
  const error = await assertRejects(
    () => readBoundedJson(request, 10),
    RequestBodyError,
  ) as RequestBodyError;
  assertEquals(error.status, 413);
});

Deno.test("streamed overage stays 413 when reader cancellation rejects", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    body: new ReadableStream({
      start(controller) {
        controller.enqueue(new Uint8Array(11));
      },
      cancel() {
        return Promise.reject(new Error("cancel failed"));
      },
    }),
    duplex: "half",
  } as RequestInit);
  const error = await assertRejects(
    () => readBoundedJson(request, 10),
    RequestBodyError,
  ) as RequestBodyError;
  assertEquals(error.status, 413);
});

Deno.test("an overreported length does not reject a small actual body", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    headers: { "content-length": "999999" },
    body: '{"ok":true}',
  });
  assertEquals(await readBoundedJson(request, 64), { ok: true });
});
