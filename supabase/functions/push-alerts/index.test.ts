import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { generateVapidKeys } from "./lib/webpush.ts";
import { retryPendingSubscriptionRevocations } from "./lib/revocation-repair.ts";
import { arm, sendAlertNow, subscribe } from "./index.ts";

type Alert = {
  id: string;
  user_id: string;
  kind: string;
  fire_at: string;
  label: string;
  sent_at: string | null;
  cancelled_at: string | null;
};

class AlertDb {
  rows: Alert[] = [];
  failCancel = false;
  beforeInsertReturn?: () => Promise<void>;
  private n = 0;
  private lock: Promise<void> = Promise.resolve();

  async rpc(name: string, args: Record<string, unknown>) {
    if (name !== "replace_rest_alert") {
      throw new Error(`unexpected rpc ${name}`);
    }
    let release!: () => void;
    const priorLock = this.lock;
    this.lock = new Promise<void>((resolve) => {
      release = resolve;
    });
    await priorLock;
    try {
      const id = String(args.p_alert_id);
      const existing = this.rows.find((row) => row.id === id);
      const matches = (row: Alert) =>
        row.user_id === args.p_user_id &&
        row.kind === args.p_kind && row.fire_at === args.p_fire_at &&
        row.label === args.p_label;
      if (existing) {
        if (!matches(existing)) return { data: null, error: { code: "23505" } };
        return { data: id, error: null };
      }
      if (this.failCancel) return { data: null, error: { code: "XX000" } };
      for (const row of this.rows) {
        if (
          row.user_id === args.p_user_id && row.kind === args.p_kind &&
          row.sent_at === null && row.cancelled_at === null
        ) {
          row.cancelled_at = "cancelled";
        }
      }
      this.rows.push({
        id,
        user_id: String(args.p_user_id),
        kind: String(args.p_kind),
        fire_at: String(args.p_fire_at),
        label: String(args.p_label),
        sent_at: null,
        cancelled_at: null,
      });
      return { data: id, error: null };
    } finally {
      release();
    }
  }

  from(table: string) {
    const db = this;
    const filters: Record<string, unknown> = {};
    let op: "insert" | "update" | null = null;
    let value: Record<string, unknown> = {};
    let inserted: Alert | null = null;
    const query: Record<string, unknown> = {
      insert(row: Record<string, unknown>) {
        op = "insert";
        value = row;
        inserted = {
          id: String(row.id ?? `alert-${++db.n}`),
          user_id: String(row.user_id),
          kind: String(row.kind),
          fire_at: String(row.fire_at),
          label: String(row.label),
          sent_at: null,
          cancelled_at: null,
        };
        db.rows.push(inserted);
        return query;
      },
      update(patch: Record<string, unknown>) {
        op = "update";
        value = patch;
        return query;
      },
      select() {
        return query;
      },
      single: async () => {
        await db.beforeInsertReturn?.();
        return { data: inserted ? { id: inserted.id } : null, error: null };
      },
      eq(key: string, val: unknown) {
        filters[key] = val;
        return query;
      },
      neq(key: string, val: unknown) {
        filters[`neq:${key}`] = val;
        return query;
      },
      is(key: string, val: unknown) {
        filters[`is:${key}`] = val;
        return query;
      },
      then(
        resolve: (value: unknown) => unknown,
        reject?: (error: unknown) => unknown,
      ) {
        try {
          if (table !== "rest_alerts" || op !== "update") {
            throw new Error("unexpected fake query");
          }
          if (db.failCancel) {
            return Promise.resolve(
              resolve({
                data: null,
                error: { message: "injected cancel failure" },
              }),
            );
          }
          for (const row of db.rows) {
            if (
              Object.entries(filters).some(([key, val]) => {
                if (
                  key.startsWith("is:")
                ) return row[key.slice(3) as keyof Alert] !== val;
                if (
                  key.startsWith("neq:")
                ) return row[key.slice(4) as keyof Alert] === val;
                return row[key as keyof Alert] !== val;
              })
            ) continue;
            Object.assign(row, value);
          }
          return Promise.resolve(resolve({ data: null, error: null }));
        } catch (error) {
          return reject
            ? Promise.resolve(reject(error))
            : Promise.reject(error);
        }
      },
    };
    return query;
  }
}

const request = (requestId?: string) =>
  new Request("https://push.test/arm", {
    method: "POST",
    body: JSON.stringify({
      kind: "ostrc_weekly",
      fire_at: "2026-10-10T12:00:00.000Z",
      label: "weekly",
      ...(requestId ? { request_id: requestId } : {}),
    }),
  });

Deno.test("BE-066: concurrent replacements leave exactly one live alert", async () => {
  const db = new AlertDb();
  let arrivals = 0;
  let release!: () => void;
  const barrier = new Promise<void>((resolve) => {
    release = resolve;
  });
  db.beforeInsertReturn = async () => {
    arrivals++;
    if (arrivals === 2) release();
    await barrier;
  };
  await Promise.all([
    arm(request(), db as never, "owner-a"),
    arm(request(), db as never, "owner-a"),
  ]);
  assertEquals(db.rows.filter((row) => row.cancelled_at === null).length, 1);
});

Deno.test("BE-066: replacement failure preserves the prior alert", async () => {
  const db = new AlertDb();
  db.rows.push({
    id: "old",
    user_id: "owner-a",
    kind: "ostrc_weekly",
    fire_at: "2026-10-09T12:00:00.000Z",
    label: "old",
    sent_at: null,
    cancelled_at: null,
  });
  db.failCancel = true;
  await assertRejects(() => arm(request(), db as never, "owner-a"));
  assertEquals(db.rows.map((row) => [row.id, row.cancelled_at]), [[
    "old",
    null,
  ]]);
});

Deno.test("BE-066: replaying one request UUID returns its original alert", async () => {
  const db = new AlertDb();
  const requestId = "00000000-0000-4000-8000-000000000001";
  const first = await arm(request(requestId), db as never, "owner-a");
  const second = await arm(request(requestId), db as never, "owner-a");
  const firstBody = await first.json();
  const secondBody = await second.json();
  assertEquals(firstBody.alert_id, requestId);
  assertEquals(secondBody.alert_id, requestId);
  assertEquals(db.rows.length, 1);
});

Deno.test("BE-066: an older request replay cannot cancel a newer accepted alert", async () => {
  const db = new AlertDb();
  const oldId = "00000000-0000-4000-8000-000000000001";
  const newId = "00000000-0000-4000-8000-000000000002";
  await arm(request(oldId), db as never, "owner-a");
  await arm(request(newId), db as never, "owner-a");
  await arm(request(oldId), db as never, "owner-a");
  assertEquals(
    db.rows.filter((row) => row.cancelled_at === null).map((row) => row.id),
    [newId],
  );
});

Deno.test("BE-066: one request UUID cannot be reused for a different kind", async () => {
  const db = new AlertDb();
  const id = "00000000-0000-4000-8000-000000000004";
  await arm(request(id), db as never, "owner-a");
  await assertRejects(() =>
    arm(
      new Request("https://push.test/arm", {
        method: "POST",
        body: JSON.stringify({
          request_id: id,
          kind: "next_morning_pain",
          fire_at: "2026-10-10T12:00:00.000Z",
          label: "weekly",
        }),
      }),
      db as never,
      "owner-a",
    )
  );
  assertEquals(db.rows.length, 1);
});

Deno.test("BE-061: subscription capacity is visible and does not revoke another device", async () => {
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  const db = {
    rpc: async (name: string, args: Record<string, unknown>) => {
      calls.push({ name, args });
      return { data: "capacity", error: null };
    },
  };
  const response = await subscribe(
    new Request("https://push.test/subscribe", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        endpoint: "https://fcm.googleapis.com/send/token",
        keys: {
          p256dh:
            "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4",
          auth: "BTBZMqHH6r4Tts7J_aSIgg",
        },
      }),
    }),
    db as never,
    "owner-a",
  );
  assertEquals(response.status, 409);
  assertEquals(await response.json(), {
    error:
      "This account already has 10 active push devices. Remove one before adding another.",
  });
  assertEquals(calls.length, 1);
  assertEquals(calls[0].name, "register_push_subscription");
  assertEquals(calls[0].args.p_user_id, "owner-a");
});

class PushDb {
  rpcNames: string[] = [];
  deviceStatuses = new Map<string, string>();
  jobs: {
    id: string;
    subscription_id: string;
    user_id: string;
    provider_status: number;
  }[] = [];
  subscriptions = [{
    id: "sub-a",
    user_id: "owner-a",
    endpoint: "https://fcm.googleapis.com/send/token",
    p256dh:
      "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4",
    auth: "BTBZMqHH6r4Tts7J_aSIgg",
    revoked_at: null,
  }];
  revokeUpdateError = true;
  vapid: Awaited<ReturnType<typeof generateVapidKeys>> | null = null;
  from(table: string) {
    const db = this;
    const filters: Record<string, unknown> = {};
    let op: "select" | "update" | "insert" | null = null;
    let patch: Record<string, unknown> = {};
    const query: Record<string, unknown> = {
      select() {
        op = "select";
        return query;
      },
      update(value: Record<string, unknown>) {
        op = "update";
        patch = value;
        return query;
      },
      insert(value: Record<string, unknown>) {
        op = "insert";
        if (table === "push_config") {
          db.vapid = value as unknown as typeof db.vapid;
        }
        return query;
      },
      eq(key: string, value: unknown) {
        filters[key] = value;
        return query;
      },
      is() {
        return query;
      },
      limit() {
        return query;
      },
      order() {
        return query;
      },
      maybeSingle: async () => ({ data: db.vapid, error: null }),
      single: async () => ({ data: null, error: null }),
      then(
        resolve: (value: unknown) => unknown,
        reject?: (error: unknown) => unknown,
      ) {
        try {
          if (op === "select" && table === "push_subscriptions") {
            return Promise.resolve(
              resolve({ data: db.subscriptions, error: null }),
            );
          }
          if (op === "select" && table === "push_subscription_revocations") {
            const data = filters.user_id
              ? db.jobs.filter((job) => job.user_id === filters.user_id)
              : db.jobs;
            return Promise.resolve(resolve({ data, error: null }));
          }
          if (
            op === "update" && table === "push_subscriptions" &&
            db.revokeUpdateError
          ) {
            return Promise.resolve(
              resolve({
                data: null,
                error: { code: "XX000", message: "injected revoke failure" },
              }),
            );
          }
          return Promise.resolve(resolve({ data: null, error: null }));
        } catch (error) {
          return reject
            ? Promise.resolve(reject(error))
            : Promise.reject(error);
        }
      },
    };
    return query;
  }
  async rpc(name: string, args: Record<string, unknown> = {}) {
    this.rpcNames.push(name);
    if (name === "claim_rest_alert_delivery") {
      return {
        data: {
          status: "claimed",
          claim_id: args.p_claim_id,
          alert_id: args.p_alert_id,
          user_id: "owner-a",
          kind: "ostrc_weekly",
          label: "weekly",
          fire_at: new Date(Date.now() - 1000).toISOString(),
          cursor: null,
          scan_complete: false,
        },
        error: null,
      };
    }
    if (name === "prepare_rest_alert_delivery_page") {
      const pending = this.jobs.some((job) =>
        job.subscription_id === "sub-a" && job.user_id === "owner-a"
      );
      return {
        data: pending ? [] : [{
          subscription_id: "sub-a",
          status: "pending",
          attempt_count: 0,
          has_more: false,
          remaining_count: 0,
        }],
        error: null,
      };
    }
    if (name === "start_rest_alert_device_attempt") {
      const pending = this.jobs.some((job) =>
        job.subscription_id === args.p_subscription_id &&
        job.user_id === "owner-a"
      );
      return {
        data: pending ? { status: "subscription_changed" } : {
          status: "started",
          endpoint: this.subscriptions[0].endpoint,
          p256dh: this.subscriptions[0].p256dh,
          auth: this.subscriptions[0].auth,
          attempt: 1,
        },
        error: null,
      };
    }
    if (name === "finish_rest_alert_device_attempt") {
      this.deviceStatuses.set(
        `${args.p_alert_id}:${args.p_subscription_id}`,
        String(args.p_status),
      );
      return { data: true, error: null };
    }
    if (name === "finish_rest_alert_delivery_claim") {
      return {
        data: { status: "failed", next_attempt_at: null },
        error: null,
      };
    }
    if (name === "queue_push_subscription_revocation") {
      const jobId = `job-${this.jobs.length + 1}`;
      this.jobs.push({
        id: jobId,
        subscription_id: String(args.p_subscription_id),
        user_id: String(args.p_user_id),
        provider_status: Number(args.p_provider_status),
      });
      return { data: jobId, error: null };
    }
    if (name === "retry_push_subscription_revocation") {
      if (this.revokeUpdateError) return { data: "pending", error: null };
      this.jobs = this.jobs.filter((job) => job.id !== args.p_job_id);
      return { data: "resolved", error: null };
    }
    return { data: null, error: null };
  }
}

Deno.test("BE-068: expired endpoint with revoke failure is queued and never resent", async () => {
  const oldFetch = globalThis.fetch;
  let fetches = 0;
  globalThis.fetch = async () => {
    fetches++;
    return new Response(null, { status: 410 });
  };
  try {
    const db = new PushDb();
    const vapid = await generateVapidKeys();
    db.vapid = {
      id: 1,
      vapid_public_key: vapid.publicKey,
      vapid_private_jwk: vapid.privateJwk,
    } as never;
    const outcome = await sendAlertNow(db as never, {
      id: "alert-a",
      user_id: "owner-a",
      kind: "ostrc_weekly",
      label: "weekly",
      fire_at: new Date(Date.now() - 1000).toISOString(),
    });
    assertEquals(outcome, "no_subscription");
    assertEquals(
      db.rpcNames.filter((name) =>
        name === "queue_push_subscription_revocation"
      ).length,
      1,
    );
    assertEquals(db.jobs.length, 1);
    assertEquals(db.deviceStatuses.get("alert-a:sub-a"), "permanent");
    await sendAlertNow(db as never, {
      id: "alert-b",
      user_id: "owner-a",
      kind: "ostrc_weekly",
      label: "weekly",
      fire_at: new Date(Date.now() - 1000).toISOString(),
    });
    assertEquals(db.jobs.length, 1);
    assertEquals(db.deviceStatuses.has("alert-b:sub-a"), false);
    assertEquals(fetches, 1);
    assertEquals(
      db.rpcNames.filter((name) =>
        name === "queue_push_subscription_revocation"
      ).length,
      1,
    );
  } finally {
    globalThis.fetch = oldFetch;
  }
});

Deno.test("BE-068: a recovered revocation retry clears the durable job", async () => {
  const db = new PushDb();
  db.jobs.push({
    id: "job-1",
    subscription_id: "sub-a",
    user_id: "owner-a",
    provider_status: 410,
  });
  db.revokeUpdateError = false;
  const result = await retryPendingSubscriptionRevocations(
    db as never,
    () => {},
    "owner-a",
  );
  assertEquals(result, { resolved: 1, pending: 0 });
  assertEquals(db.jobs, []);
});
