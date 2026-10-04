import { assertEquals } from "jsr:@std/assert@^1";
import { postToPushEndpoint } from "./push-to-endpoint.ts";
import { generateVapidKeys, type Bytes } from "./webpush.ts";

const UA_PUBLIC =
  "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4";
const AUTH_SECRET = "BTBZMqHH6r4Tts7J_aSIgg";

Deno.test(
  "send path refuses a stored localhost endpoint without fetching",
  async () => {
    const vapid = await generateVapidKeys();
    let fetchCalls = 0;
    const result = await postToPushEndpoint({
      endpoint: "https://127.0.0.1/evil",
      subscription: { p256dh: UA_PUBLIC, auth: AUTH_SECRET },
      payload: new TextEncoder().encode("{}") as Bytes,
      vapid,
      subject: "https://example.test",
      ttlSeconds: 90,
      fetchFn: () => {
        fetchCalls++;
        return Promise.resolve(new Response("", { status: 200 }));
      },
    });
    assertEquals(fetchCalls, 0);
    assertEquals(result.blocked, true);
    assertEquals(result.ok, false);
  },
);

Deno.test(
  "send path refuses a stored IPv4 literal endpoint without fetching",
  async () => {
    const vapid = await generateVapidKeys();
    let fetchCalls = 0;
    const result = await postToPushEndpoint({
      endpoint: "https://192.0.2.1/push",
      subscription: { p256dh: UA_PUBLIC, auth: AUTH_SECRET },
      payload: new TextEncoder().encode("{}") as Bytes,
      vapid,
      subject: "https://example.test",
      ttlSeconds: 90,
      fetchFn: () => {
        fetchCalls++;
        return Promise.resolve(new Response("", { status: 200 }));
      },
    });
    assertEquals(fetchCalls, 0);
    assertEquals(result.blocked, true);
  },
);

Deno.test("send result retains provider Retry-After for bounded rest retry", async () => {
  const vapid = await generateVapidKeys();
  const result = await postToPushEndpoint({
    endpoint: "https://fcm.googleapis.com/send/token",
    subscription: { p256dh: UA_PUBLIC, auth: AUTH_SECRET },
    payload: new TextEncoder().encode("{}") as Bytes,
    vapid,
    subject: "https://example.test",
    ttlSeconds: 60,
    fetchFn: () => Promise.resolve(new Response(null, {
      status: 429,
      headers: { "retry-after": "3" },
    })),
  });
  assertEquals(result.status, 429);
  assertEquals(result.retryAfterMs, 3_000);
});

Deno.test("send does not follow an allowlisted provider redirect", async () => {
  const vapid = await generateVapidKeys();
  let followedUnapprovedOrigin = false;
  const result = await postToPushEndpoint({
    endpoint: "https://fcm.googleapis.com/send/token",
    subscription: { p256dh: UA_PUBLIC, auth: AUTH_SECRET },
    payload: new TextEncoder().encode("{}") as Bytes,
    vapid,
    subject: "https://example.test",
    ttlSeconds: 60,
    fetchFn: (_input, init) => {
      assertEquals(init?.redirect, "error");
      if (init?.redirect === "follow") {
        followedUnapprovedOrigin = true;
        return Promise.resolve(new Response(null, { status: 201 }));
      }
      return Promise.resolve(new Response(null, {
        status: 302,
        headers: { location: "https://unapproved.example/redirect" },
      }));
    },
  });
  assertEquals(followedUnapprovedOrigin, false);
  assertEquals(result.ok, false);
  assertEquals(result.status, 302);
});
