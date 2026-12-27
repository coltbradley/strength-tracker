// An iPhone beside a browser in one alert's fanout (ST-162): the browser is
// served the same whatever happens to the phone.
import { assertEquals } from "jsr:@std/assert@1";
import { fakeApple, testAuthKey } from "./lib/apns-fake.ts";
import { generateVapidKeys } from "./lib/webpush.ts";
import { registerDevice, revokeDevice, sendAlertNow } from "./index.ts";

const TOKEN = "cd".repeat(32);
const PHONE = `https://api.push.apple.com/3/device/${TOKEN}`;
const BROWSER = "https://fcm.googleapis.com/send/token";
const SECRETS = ["APNS_AUTH_KEY", "APNS_KEY_ID", "APNS_TEAM_ID"];

type Finish = { status: string; code: string | null };

/** The delivery functions, for one alert going to one browser and one phone. */
class FanoutDb {
  finished = new Map<string, Finish>();
  revoked: { id: string; status: number }[] = [];
  constructor(readonly kind: string, readonly alertsAllowed: boolean) {}

  from(table: string) {
    const query: Record<string, unknown> = {};
    for (const step of ["select", "eq", "insert"]) query[step] = () => query;
    query.maybeSingle = async () => {
      const keys = await generateVapidKeys();
      return {
        data: table === "push_config"
          ? {
            vapid_public_key: keys.publicKey,
            vapid_private_jwk: keys.privateJwk,
          }
          : null,
        error: null,
      };
    };
    return query;
  }

  rpc(name: string, args: Record<string, unknown>) {
    const id = String(args.p_subscription_id);
    const answers: Record<string, () => unknown> = {
      claim_rest_alert_delivery: () => ({
        status: "claimed",
        claim_id: args.p_claim_id,
        alert_id: args.p_alert_id,
        user_id: "owner-a",
        kind: this.kind,
        label: "Row set 3",
        fire_at: new Date(Date.now() - 1000).toISOString(),
        cursor: null,
        scan_complete: false,
      }),
      prepare_rest_alert_delivery_page: () =>
        ["phone", "browser"].map((subscription_id) => ({
          subscription_id,
          status: "pending",
          attempt_count: 0,
          has_more: false,
          remaining_count: 0,
        })),
      start_rest_alert_device_attempt: () =>
        id === "phone"
          ? {
            status: "started",
            endpoint: PHONE,
            p256dh: null,
            auth: null,
            attempt: 1,
            platform: "apns",
            alerts_allowed: this.alertsAllowed,
          }
          // As a database without the iPhone migration answers.
          : {
            status: "started",
            endpoint: BROWSER,
            p256dh:
              "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4",
            auth: "BTBZMqHH6r4Tts7J_aSIgg",
            attempt: 1,
          },
      finish_rest_alert_device_attempt: () => {
        this.finished.set(id, {
          status: String(args.p_status),
          code: args.p_error_code as string | null,
        });
        return true;
      },
      queue_push_subscription_revocation: () => {
        this.revoked.push({ id, status: Number(args.p_provider_status) });
        return "job";
      },
      retry_push_subscription_revocation: () => "resolved",
      finish_rest_alert_delivery_claim: () => ({
        status: [...this.finished.values()].some((f) => f.status === "sent")
          ? "sent"
          : "failed",
      }),
    };
    return Promise.resolve({ data: answers[name](), error: null });
  }
}

let keyIds = 0;
async function deliver(
  over: {
    configured?: boolean;
    allowed?: boolean;
    apple?: { status: number; reason?: string };
    kind?: string;
  } = {},
) {
  const { pem, publicKey } = await testAuthKey();
  const apple = fakeApple(publicKey);
  if (over.apple) apple.answers.push(over.apple);
  const saved = SECRETS.map((name) => [name, Deno.env.get(name)] as const);
  const oldFetch = globalThis.fetch;
  let browserSends = 0;
  SECRETS.forEach((name) => Deno.env.delete(name));
  if (over.configured !== false) {
    Deno.env.set("APNS_AUTH_KEY", pem);
    Deno.env.set("APNS_KEY_ID", `FANOUT${++keyIds}`);
    Deno.env.set("APNS_TEAM_ID", "TEAM");
  }
  globalThis.fetch = ((url: string, init: RequestInit) => {
    if (url === BROWSER) {
      browserSends++;
      return Promise.resolve(new Response(null, { status: 201 }));
    }
    return apple.fetch(url, init);
  }) as typeof fetch;
  try {
    const kind = over.kind ?? "rest";
    const db = new FanoutDb(kind, over.allowed ?? true);
    const outcome = await sendAlertNow(db as never, {
      id: "alert-a",
      user_id: "owner-a",
      kind,
      label: "Row set 3",
      fire_at: new Date(Date.now() - 1000).toISOString(),
    });
    // Whatever the phone did, the browser got its alert.
    assertEquals([outcome, browserSends], ["sent", 1]);
    assertEquals(db.finished.get("browser"), { status: "sent", code: null });
    return { db, apple, phone: db.finished.get("phone") };
  } finally {
    globalThis.fetch = oldFetch;
    for (const [name, value] of saved) {
      if (value === undefined) Deno.env.delete(name);
      else Deno.env.set(name, value);
    }
  }
}

Deno.test("ST-162: a rest alert reaches the browser and the iPhone", async () => {
  const { apple, phone } = await deliver();
  assertEquals(phone, { status: "sent", code: null });
  assertEquals(apple.requests.map((r) => r.url), [PHONE]);
  const alert = (apple.requests[0].body as { aps: { alert: unknown } }).aps;
  assertEquals(alert.alert, { title: "Rest over", body: "Row set 3" });
});

Deno.test("ST-162: a prompt goes out under its own kind, for as long as it is worth asking", async () => {
  const { apple } = await deliver({ kind: "next_morning_pain" });
  const { headers, body } = apple.requests[0];
  assertEquals(headers["apns-collapse-id"], "next_morning_pain");
  const hours = (Number(headers["apns-expiration"]) - Date.now() / 1000) / 3600;
  assertEquals(Math.round(hours), 6);
  assertEquals(
    (body as { aps: { alert: { title: string } } }).aps.alert.title,
    "How does it feel this morning?",
  );
});

Deno.test("ST-162: without the secrets the iPhone is skipped and Apple is never asked", async () => {
  const { apple, phone } = await deliver({ configured: false });
  assertEquals(phone, { status: "permanent", code: "apns_not_configured" });
  assertEquals(apple.requests.length, 0);
});

Deno.test("ST-162: a phone that would not show it is not sent it", async () => {
  const { apple, phone } = await deliver({ allowed: false });
  assertEquals(phone, { status: "permanent", code: "alerts_not_allowed" });
  assertEquals(apple.requests.length, 0);
});

Deno.test("ST-162: a dead token is revoked, a busy Apple is retried, a bad key keeps the phone", async () => {
  const dead = await deliver({ apple: { status: 410, reason: "Unregistered" } });
  assertEquals(dead.phone, { status: "permanent", code: "http_410" });
  assertEquals(dead.db.revoked, [{ id: "phone", status: 410 }]);
  const wrong = await deliver({ apple: { status: 400, reason: "BadDeviceToken" } });
  assertEquals(wrong.db.revoked, [{ id: "phone", status: 410 }]);
  const busy = await deliver({ apple: { status: 503, reason: "Shutdown" } });
  assertEquals(busy.phone, { status: "retryable", code: "apns_Shutdown" });
  const refused = await deliver({
    apple: { status: 403, reason: "InvalidProviderToken" },
  });
  assertEquals(refused.phone, {
    status: "permanent",
    code: "apns_InvalidProviderToken",
  });
  assertEquals([...busy.db.revoked, ...refused.db.revoked], []);
});

const post = (body: unknown) =>
  new Request("https://push.test/x", {
    method: "POST",
    body: JSON.stringify(body),
  });

Deno.test("ST-162: registering stores the phone's address for the caller", async () => {
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  let answer = "registered";
  const db = {
    rpc: (name: string, args: Record<string, unknown>) => {
      calls.push({ name, args });
      return Promise.resolve({ data: answer, error: null });
    },
  };
  const good = { token: TOKEN, environment: "sandbox", alerts_allowed: false };
  const send = (body: unknown) =>
    registerDevice(post(body), db as never, "owner-a");
  assertEquals((await send(good)).status, 200);
  assertEquals(calls[0].name, "register_push_subscription");
  assertEquals(calls[0].args.p_user_id, "owner-a");
  assertEquals(
    calls[0].args.p_endpoint,
    `https://api.sandbox.push.apple.com/3/device/${TOKEN}`,
  );
  assertEquals(calls[0].args.p_platform, "apns");
  assertEquals(calls[0].args.p_alerts_allowed, false);
  for (
    const bad of [
      { ...good, token: "x" },
      { ...good, environment: "https://evil.test" },
      { ...good, alerts_allowed: undefined },
      "nothing",
    ]
  ) {
    assertEquals((await send(bad)).status, 400);
  }
  assertEquals(calls.length, 1);
  answer = "capacity";
  assertEquals((await send(good)).status, 409);
});

Deno.test("ST-162: signing out revokes that phone, for that person, and cancels nothing", async () => {
  const steps: unknown[][] = [];
  const query: Record<string, unknown> = {
    then: (done: (v: unknown) => unknown) => done({ error: null }),
  };
  for (const step of ["update", "eq", "is"]) {
    query[step] = (...args: unknown[]) => {
      steps.push([step, ...args]);
      return query;
    };
  }
  const tables: string[] = [];
  const db = {
    from: (table: string) => {
      tables.push(table);
      return query;
    },
  };
  const res = await revokeDevice(
    post({ token: TOKEN, environment: "production" }),
    db as never,
    "owner-a",
  );
  assertEquals(res.status, 200);
  assertEquals(tables, ["push_subscriptions"]);
  assertEquals(steps.slice(1), [
    ["eq", "user_id", "owner-a"],
    ["eq", "endpoint", PHONE],
    ["is", "revoked_at", null],
  ]);
  assertEquals(
    (await revokeDevice(post({ token: 1 }), db as never, "owner-a")).status,
    400,
  );
});
