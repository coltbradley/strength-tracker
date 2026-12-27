import { assert, assertEquals, assertNotEquals } from "jsr:@std/assert@1";
import {
  type ApnsConfig,
  apnsConfig,
  apnsEndpoint,
  providerToken,
  sendApns,
} from "./apns.ts";
import { fakeApple, testAuthKey } from "./apns-fake.ts";

const TOKEN = "ab".repeat(32);
const ENDPOINT = `https://api.push.apple.com/3/device/${TOKEN}`;
const FIRE = Date.parse("2026-12-27T12:00:00Z");

/** A key id per test, so the kept provider token is never another test's. */
let keys = 0;
async function setup() {
  const { pem, publicKey } = await testAuthKey();
  const config: ApnsConfig = {
    authKey: pem,
    keyId: `KEY${++keys}`,
    teamId: "TEAM",
    topic: "productions.graphite.strength",
  };
  const apple = fakeApple(publicKey);
  const send = (over: Partial<Parameters<typeof sendApns>[0]> = {}) =>
    sendApns({
      config,
      endpoint: ENDPOINT,
      kind: "rest",
      title: "Rest over",
      body: "Row set 3",
      alertId: "alert-1",
      expiresAtMs: FIRE + 60_000,
      nowMs: FIRE,
      fetchFn: apple.fetch,
      ...over,
    });
  return { config, apple, send, publicKey };
}

Deno.test("all three secrets are needed, by name", () => {
  const full: Record<string, string> = {
    APNS_AUTH_KEY: "k",
    APNS_KEY_ID: "id",
    APNS_TEAM_ID: "team",
  };
  assertEquals(apnsConfig((n) => full[n])?.keyId, "id");
  for (const missing of Object.keys(full)) {
    assertEquals(apnsConfig((n) => n === missing ? undefined : full[n]), null);
    assertEquals(apnsConfig((n) => n === missing ? " " : full[n]), null);
  }
});

Deno.test("only a device token makes an address, at Apple and nowhere else", () => {
  assertEquals(apnsEndpoint(TOKEN, "production"), ENDPOINT);
  assertEquals(
    apnsEndpoint(TOKEN, "sandbox"),
    `https://api.sandbox.push.apple.com/3/device/${TOKEN}`,
  );
  for (
    const bad of ["", "abc", `${TOKEN}/../x`, `${TOKEN}?a=1`, TOKEN.toUpperCase(), 5, null]
  ) {
    assertEquals(apnsEndpoint(bad, "production"), null);
  }
  assertEquals(apnsEndpoint(TOKEN, "https://evil.test"), null);
  assertEquals(apnsEndpoint(TOKEN, undefined), null);
});

Deno.test("the request Apple accepts: signed, addressed to the app, per kind", async () => {
  const { send, apple } = await setup();
  assertEquals((await send()).ok, true);
  await send({ kind: "ostrc_weekly", title: "Weekly check" });
  const [rest, prompt] = apple.requests;
  assertEquals(rest.url, ENDPOINT);
  assertEquals(rest.headers["apns-topic"], "productions.graphite.strength");
  assertEquals(rest.headers["apns-push-type"], "alert");
  assertEquals(rest.headers["apns-priority"], "10");
  assertEquals(rest.headers["apns-expiration"], String(FIRE / 1000 + 60));
  assertEquals(rest.body, {
    aps: {
      alert: { title: "Rest over", body: "Row set 3" },
      sound: "default",
      "thread-id": "rest",
      "interruption-level": "time-sensitive",
    },
    kind: "rest",
    alert_id: "alert-1",
  });
  // A prompt never replaces a rest alert.
  assertEquals(rest.headers["apns-collapse-id"], "rest");
  assertEquals(prompt.headers["apns-collapse-id"], "ostrc_weekly");
  assertEquals(prompt.headers["apns-priority"], "5");
});

Deno.test("one provider token serves 40 minutes, then a new one is made", async () => {
  const { send, apple } = await setup();
  await send();
  await send({ nowMs: FIRE + 39 * 60_000 });
  await send({ nowMs: FIRE + 41 * 60_000 });
  const [a, b, c] = apple.requests.map((r) => r.headers.authorization);
  assertEquals(a, b);
  assertNotEquals(b, c);
});

Deno.test("a key pasted on one line signs the same", async () => {
  const { config, publicKey } = await setup();
  const oneLine = { ...config, authKey: config.authKey.replaceAll("\n", "\\n") };
  const apple = fakeApple(publicKey);
  const res = await apple.fetch(ENDPOINT, {
    method: "POST",
    headers: { authorization: `bearer ${await providerToken(oneLine, FIRE)}` },
    body: "{}",
  });
  assertEquals(res.status, 200);
  await res.body?.cancel();
});

Deno.test("a signature by another key is refused, and the phone is kept", async () => {
  const { send } = await setup();
  const other = await testAuthKey();
  const result = await send({ fetchFn: fakeApple(other.publicKey).fetch });
  assertEquals([result.ok, result.status, result.reason, result.gone], [
    false,
    403,
    "InvalidProviderToken",
    false,
  ]);
});

Deno.test("which refusals mean the phone is gone", async () => {
  const { send, apple } = await setup();
  const cases: [number, string, boolean][] = [
    [410, "Unregistered", true],
    [410, "ExpiredToken", true],
    [400, "BadDeviceToken", true],
    [400, "DeviceTokenNotForTopic", false],
    [404, "BadPath", false],
    [429, "TooManyRequests", false],
    [503, "ServiceUnavailable", false],
  ];
  for (const [status, reason, gone] of cases) {
    apple.answers.push({ status, reason });
    const result = await send();
    assertEquals([result.ok, result.reason, result.gone], [false, reason, gone]);
  }
});

Deno.test("no answer may still have been delivered; an unreadable key never left", async () => {
  const { send, config } = await setup();
  const lost = await send({
    fetchFn: () => Promise.reject(new Error("timed out")),
  });
  assertEquals([lost.ok, lost.ambiguous], [false, true]);
  let asked = false;
  const bad = await send({
    config: { ...config, keyId: "unread", authKey: "not a key" },
    fetchFn: () => {
      asked = true;
      return Promise.resolve(new Response());
    },
  });
  assertEquals([bad.ok, bad.ambiguous, bad.reason], [false, false, "BadAuthKey"]);
  assert(!asked);
});
