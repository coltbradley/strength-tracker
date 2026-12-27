// Rest alerts while the app is closed.
//
// The rest timer survives the app closing; the ALERT did not. An installed
// iOS web app can receive Web Push through its service worker (16.4+), but
// nothing can schedule a LOCAL notification from a closed page, so something
// still running at the deadline has to SEND one. This function is that
// something: the app tells it "rest ends at T, for Barbell Row set 3" the
// moment a set is logged, it answers 202 at once, and then it waits until T in
// the background and pushes — unless the next set was logged first, in which
// case the app cancelled and nothing is sent.
//
// HOW IT WAITS, AND WHY THERE IS A CAP. `EdgeRuntime.waitUntil` keeps the
// worker alive after the response until the promise settles, and that is
// where the sleep happens. The platform caps how long a worker may live — the
// WALL CLOCK limit, 150 s on the Free plan and 400 s on paid plans (Supabase
// "Limits", and the "wall clock time limit reached" troubleshooting page: a
// worker over the limit is killed with a 546) — and the cap is per WORKER, not
// per request. Workers are reused, and a worker that has just slept through
// one rest is exactly the one the next LOG lands on. So `schedule` measures
// its own worker's age, and a `fire_at` that would not fit in what is left of
// the wall clock (minus a 10 s margin) is REFUSED with a 422 rather than
// accepted and silently never sent. The client treats a 422 as "no alert is
// coming" and says nothing, because the tone still plays if the app is open.
// PUSH_WALL_CLOCK_SECONDS is the plan's limit; unset, it assumes a paid plan,
// which this project is on (docs/decisions.md 2026-12-25). Free must set 150.
//
// SECURITY. The caller proves who they are with their Supabase session
// (resolveUser is the coach's). The gateway's verify_jwt is OFF for this
// function because the pg_cron /sweep caller has no session; every other route
// authenticates here through auth.getUser before it does anything. Everything
// else runs as the
// service role, scoped by that user id in every query. The VAPID private key
// is generated here on first use and lives only in push_config, a table with
// RLS on and NO policies, so no client can read it and no secret has to be
// pasted anywhere. Nothing in a log line is ever an endpoint or a key: an
// endpoint is a capability URL (whoever holds it can push to that phone), and
// the logs are readable by whoever runs the deployment.
//
// IPHONES (ST-162). The app registers its APNs device token (register-device)
// and is then one more address in the same fanout, claims, retries and
// revocations. The signing key is three function secrets, APNS_AUTH_KEY,
// APNS_KEY_ID and APNS_TEAM_ID; without all three an iPhone is skipped and
// browsers are served as before.
import { captureError, pgCodeOf, withRequestScope } from "./lib/sentry.ts";
import { createClient } from "@supabase/supabase-js";
import { isAllowedPushEndpoint } from "./lib/endpoint.ts";
import { processDue, sendStamp } from "./lib/sweep.ts";
import { postToPushEndpoint } from "./lib/push-to-endpoint.ts";
import {
  apnsConfig,
  apnsEndpoint,
  type ApnsResult,
  sendApns,
} from "./lib/apns.ts";
import {
  planRetry,
  remainingDeliveryTtl,
  runLimitedBatch,
} from "./lib/delivery.ts";
import {
  pendingRevocationSubscriptionIds,
  queueExpiredSubscriptionRevocation,
  retryPendingSubscriptionRevocations,
} from "./lib/revocation-repair.ts";
import { generateVapidKeys, type VapidKeys } from "./lib/webpush.ts";

// Provided by the Supabase edge runtime; absent under plain `deno run`.
declare const EdgeRuntime:
  | { waitUntil(promise: Promise<unknown>): void }
  | undefined;

/** When this WORKER started. Module evaluation is worker birth, and the wall
 *  clock counts from there — not from this request. */
const WORKER_BORN = Date.now();

/**
 * The platform's wall-clock limit for one worker, in seconds: 400 on paid
 * plans, the default here. A Free project must set PUSH_WALL_CLOCK_SECONDS=150,
 * or it accepts long rests its worker is killed before sending.
 */
const WALL_CLOCK_SECONDS = (() => {
  const raw = Number(Deno.env.get("PUSH_WALL_CLOCK_SECONDS") ?? "");
  return Number.isFinite(raw) && raw > 0 ? raw : 400;
})();
/** Left before the kill, once encryption and the push service round trip have
 *  had their turn. */
const SAFETY_MARGIN_SECONDS = 10;
/** A fire_at slightly in the past — clock skew, a slow request — still sends
 *  immediately; older than this is a rest that is already over. */
const LATE_GRACE_SECONDS = 5;
/** How long the push service may hold an undelivered alert. A rest alert a
 *  minute late is noise, not news. */
const TTL_SECONDS = 60;
const MAX_ACTIVE_SUBSCRIPTIONS = 10;
const MAX_FANOUT_PER_INVOCATION = 50;
const MAX_OUTBOUND_CONCURRENCY = 3;
const DELIVERY_LEASE_SECONDS = 45;
/** RFC 8292 wants a contact URI in the token. The app's own origin is the one
 *  URL this repo already publishes; override it for another deployment. */
const VAPID_SUBJECT = Deno.env.get("PUSH_VAPID_SUBJECT")?.trim() ||
  "https://coltbradley.github.io/strength-tracker/";
/** Mirrors the CHECK on rest_alerts.label, so a bad label is a 400 here and
 *  never a 500 from Postgres. */
const LABEL_MAX = 120;
/** C0 and C1 controls plus the two Unicode line separators. Spelled as code
 *  points rather than a regex with backslash-u escapes: the Supabase MCP deploy path
 *  carries source as a JSON string and decoded those escapes into the raw
 *  control characters, which is an unterminated regex literal. */
function hasForbiddenChar(s: string): boolean {
  for (const ch of s) {
    const c = ch.codePointAt(0) ?? 0;
    if (
      (c >= 0x01 && c <= 0x1f) ||
      (c >= 0x7f && c <= 0x9f) ||
      c === 0x2028 ||
      c === 0x2029
    ) {
      return true;
    }
  }
  return false;
}
const B64URL_87 = /^[A-Za-z0-9_-]{87}$/;
const B64URL_22 = /^[A-Za-z0-9_-]{22}$/;
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, content-type",
  "access-control-allow-methods": "GET, POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...cors },
  });
}

function log(event: string, fields: Record<string, unknown>): void {
  console.log(
    JSON.stringify({ at: new Date().toISOString(), event, ...fields }),
  );
}

function logError(event: string, fields: Record<string, unknown>): void {
  console.error(
    JSON.stringify({ at: new Date().toISOString(), event, ...fields }),
  );
}

function message(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

type Db = ReturnType<typeof serviceClient>;

function serviceClient() {
  return createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    { auth: { persistSession: false } },
  );
}

/** Who is calling, from their Supabase session. Identical to the coach's. */
async function resolveUser(req: Request): Promise<string | null> {
  const auth = req.headers.get("authorization") ?? "";
  const jwt = /^Bearer\s+(.+)$/i.exec(auth)?.[1]?.trim();
  if (!jwt) return null;
  const client = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_ANON_KEY") ?? "",
    {
      auth: { persistSession: false },
      global: { headers: { Authorization: `Bearer ${jwt}` } },
    },
  );
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return null;
  return data.user.id;
}

// ---- VAPID keys ---------------------------------------------------------------

/**
 * The deployment's key pair, generated on first use.
 *
 * Cached at module scope on purpose: this is a fact about the DEPLOYMENT, not
 * about a caller, so the rule against caching anything user-derived does not
 * apply — there is nothing here that could reach the wrong person. What is
 * cached is always what the TABLE holds: two workers generating at once both
 * try to insert row 1, one loses on the primary key, and both then re-read the
 * winner. A subscription is bound to the public key the browser was shown, so
 * two live pairs would mean pushes that some phones cannot verify.
 */
let vapidCache: VapidKeys | null = null;

async function readVapid(db: Db): Promise<VapidKeys | null> {
  const { data, error } = await db
    .from("push_config")
    .select("vapid_public_key, vapid_private_jwk")
    .eq("id", 1)
    .maybeSingle();
  if (error) throw new Error(`push_config read: ${error.message}`);
  if (!data) return null;
  return {
    publicKey: data.vapid_public_key as string,
    privateJwk: data.vapid_private_jwk as JsonWebKey,
  };
}

async function loadVapid(db: Db): Promise<VapidKeys> {
  if (vapidCache) return vapidCache;
  let keys = await readVapid(db);
  if (!keys) {
    const fresh = await generateVapidKeys();
    const { error } = await db.from("push_config").insert({
      id: 1,
      vapid_public_key: fresh.publicKey,
      vapid_private_jwk: fresh.privateJwk,
    });
    // 23505: another worker generated first. Theirs is the pair every
    // subscription from now on is bound to, so read it back rather than
    // keeping ours.
    if (error && error.code !== "23505") {
      throw new Error(`push_config write: ${error.message}`);
    }
    if (!error) log("push_vapid_generated", {});
    keys = await readVapid(db);
    if (!keys) throw new Error("push_config: written but not readable");
  }
  vapidCache = keys;
  return keys;
}

// ---- routes -----------------------------------------------------------------

async function readBody(req: Request): Promise<Record<string, unknown> | null> {
  try {
    const body = await req.json();
    return isObject(body) ? body : null;
  } catch {
    return null;
  }
}

function subscriptionShape(body: Record<string, unknown>): {
  endpoint: string;
  p256dh: string;
  auth: string;
} | null {
  const endpoint = body.endpoint;
  const keys = body.keys;
  if (typeof endpoint !== "string" || !isObject(keys)) return null;
  if (!/^https:\/\//.test(endpoint) || endpoint.length > 2048) return null;
  const { p256dh, auth } = keys;
  if (typeof p256dh !== "string" || !B64URL_87.test(p256dh)) return null;
  if (typeof auth !== "string" || !B64URL_22.test(auth)) return null;
  if (!isAllowedPushEndpoint(endpoint)) return null;
  return { endpoint, p256dh, auth };
}

/** Seconds of wall clock this worker has left, after the margin. */
function secondsLeft(): number {
  const age = (Date.now() - WORKER_BORN) / 1000;
  return WALL_CLOCK_SECONDS - age - SAFETY_MARGIN_SECONDS;
}

export async function subscribe(
  req: Request,
  db: Db,
  userId: string,
): Promise<Response> {
  const body = await readBody(req);
  const sub = body ? subscriptionShape(body) : null;
  if (!sub) {
    const endpoint = body && typeof body.endpoint === "string"
      ? body.endpoint
      : "";
    if (endpoint && !isAllowedPushEndpoint(endpoint)) {
      return json({ error: "That push endpoint is not allowed." }, 400);
    }
    return json({ error: "That is not a push subscription." }, 400);
  }
  // One row per endpoint. A device that subscribes again — after a reinstall,
  // or with a different person signed in — replaces its own row, and the row
  // follows the CURRENT user: an endpoint is one phone, and the phone's alerts
  // belong to whoever is logging on it.
  const { data, error } = await db.rpc("register_push_subscription", {
    p_user_id: userId,
    p_endpoint: sub.endpoint,
    p_p256dh: sub.p256dh,
    p_auth: sub.auth,
    p_user_agent: req.headers.get("user-agent")?.slice(0, 512) ?? null,
  });
  if (error) throw new Error(`subscribe: ${error.message}`);
  if (data === "capacity") {
    return json({
      error:
        `This account already has ${MAX_ACTIVE_SUBSCRIPTIONS} active push devices. Remove one before adding another.`,
    }, 409);
  }
  if (data !== "registered") {
    throw new Error("subscribe: unexpected registration result");
  }
  log("push_subscribed", { user_id: userId });
  return json({ ok: true });
}

function deviceAddress(body: Record<string, unknown> | null): string | null {
  return body ? apnsEndpoint(body.token, body.environment) : null;
}

/** This iPhone, for whoever is signed in on it now. Repeated at every launch,
 *  so it also revives an address revoked by mistake. */
export async function registerDevice(
  req: Request,
  db: Db,
  userId: string,
): Promise<Response> {
  const body = await readBody(req);
  const endpoint = deviceAddress(body);
  if (!endpoint || typeof body?.alerts_allowed !== "boolean") {
    return json({ error: "That is not a device registration." }, 400);
  }
  const { data, error } = await db.rpc("register_push_subscription", {
    p_user_id: userId,
    p_endpoint: endpoint,
    p_p256dh: null,
    p_auth: null,
    p_user_agent: req.headers.get("user-agent")?.slice(0, 512) ?? null,
    p_platform: "apns",
    p_alerts_allowed: body.alerts_allowed,
  });
  if (error) throw new Error(`register-device: ${error.message}`);
  if (data === "capacity") {
    return json({
      error:
        `This account already has ${MAX_ACTIVE_SUBSCRIPTIONS} active push devices. Remove one before adding another.`,
    }, 409);
  }
  if (data !== "registered") {
    throw new Error("register-device: unexpected registration result");
  }
  log("push_device_registered", {
    user_id: userId,
    alerts_allowed: body.alerts_allowed,
  });
  return json({ ok: true });
}

/** Signing out on an iPhone. Only this phone stops: alerts already armed still
 *  go to the person's other devices. */
export async function revokeDevice(
  req: Request,
  db: Db,
  userId: string,
): Promise<Response> {
  const endpoint = deviceAddress(await readBody(req));
  if (!endpoint) {
    return json({ error: "That is not a device registration." }, 400);
  }
  const { error } = await db
    .from("push_subscriptions")
    .update({ revoked_at: new Date().toISOString() })
    .eq("user_id", userId)
    .eq("endpoint", endpoint)
    .is("revoked_at", null);
  if (error) throw new Error(`revoke-device: ${error.message}`);
  log("push_device_revoked", { user_id: userId });
  return json({ ok: true });
}

async function unsubscribe(
  req: Request,
  db: Db,
  userId: string,
): Promise<Response> {
  const body = await readBody(req);
  const endpoint = body?.endpoint;
  if (typeof endpoint !== "string") {
    return json({ error: "Missing endpoint." }, 400);
  }
  const { error } = await db
    .from("push_subscriptions")
    .update({ revoked_at: new Date().toISOString() })
    .eq("user_id", userId)
    .eq("endpoint", endpoint)
    .is("revoked_at", null);
  if (error) throw new Error(`unsubscribe: ${error.message}`);
  // Off means off, for every kind: an alert already scheduled must not arrive
  // after the person turned the feature off.
  await cancelOpenAlerts(db, userId);
  log("push_unsubscribed", { user_id: userId });
  return json({ ok: true });
}

/**
 * Cancel this user's open alerts.
 *
 * `kind` omitted means EVERY kind, and the two callers want different things:
 * turning push off must silence everything, while arming one alert must
 * supersede only others of its own kind. One person can only be resting once,
 * which is where the supersede rule came from -- but a morning check-in prompt
 * armed for 07:00 must not cancel a rest timer armed for 06:58, and before
 * `kind` existed it silently would have.
 */
async function cancelOpenAlerts(
  db: Db,
  userId: string,
  kind?: string,
  except?: string,
): Promise<void> {
  let q = db
    .from("rest_alerts")
    .update({ cancelled_at: new Date().toISOString() })
    .eq("user_id", userId)
    .is("sent_at", null)
    .is("cancelled_at", null);
  if (kind) q = q.eq("kind", kind);
  if (except) q = q.neq("id", except);
  const { error } = await q;
  if (error) throw new Error(`cancel open alerts: ${error.message}`);
}

// ---- long-dated alerts: arm now, deliver from a sweep ----------------------
//
// `schedule` below holds THIS worker open until the alert fires, which is right
// for a rest (two to five minutes) and structurally impossible for a prompt due
// at 07:30 tomorrow: the wall-clock cap refuses it, honestly, rather than
// promising something the platform will kill.
//
// So arming and delivering are split. `arm` writes the row and returns; `sweep`
// sends whatever is due. Nothing here knows or cares what calls the sweep --
// pg_cron through pg_net, a Supabase scheduled function, a GitHub Action, or a
// person with curl. That is the seam: the scheduler is a deployment decision
// and this file should not have an opinion about it.

const PROMPT_COPY: Record<string, { title: string; body: string }> = {
  ostrc_weekly: { title: "Weekly check", body: "Anything bothering you?" },
  next_morning_pain: {
    title: "How does it feel this morning?",
    body: "The morning after is the one that counts.",
  },
};

/** Kinds that may be armed. 'rest' is deliberately absent: it goes through
 *  `schedule`, which can hold a short wait and get the latency a rest needs. */
const ARMABLE = new Set(Object.keys(PROMPT_COPY));

function requestId(body: Record<string, unknown>): string | Response {
  if (body.request_id === undefined) return crypto.randomUUID();
  if (typeof body.request_id !== "string" || !UUID_RE.test(body.request_id)) {
    return json({ error: "request_id must be a uuid." }, 400);
  }
  return body.request_id.toLowerCase();
}

async function replaceAlert(
  db: Db,
  input: {
    id: string;
    userId: string;
    kind: string;
    fireAt: string;
    label: string;
  },
): Promise<string> {
  const { data, error } = await db.rpc("replace_rest_alert", {
    p_alert_id: input.id,
    p_user_id: input.userId,
    p_kind: input.kind,
    p_fire_at: input.fireAt,
    p_label: input.label,
  });
  if (error) {
    throw new Error(`alert replacement failed (${error.code ?? "unknown"})`);
  }
  if (typeof data !== "string") {
    throw new Error("alert replacement returned no id");
  }
  return data;
}

async function recordExpiredSubscription(
  db: Db,
  input: { subscriptionId: string; userId: string; status: 404 | 410 },
  alertId?: string,
): Promise<void> {
  try {
    const jobId = await queueExpiredSubscriptionRevocation(db, input);
    const { data, error } = await db.rpc("retry_push_subscription_revocation", {
      p_job_id: jobId,
    });
    if (error || data === "pending") {
      logError("push_revoke_retry_pending", {
        user_id: input.userId,
        ...(alertId ? { alert_id: alertId } : {}),
        subscription_id: input.subscriptionId,
        provider_status: input.status,
        code: error?.code ?? "pending",
      });
    }
  } catch (error) {
    logError("push_revoke_queue_failed", {
      user_id: input.userId,
      ...(alertId ? { alert_id: alertId } : {}),
      subscription_id: input.subscriptionId,
      provider_status: input.status,
      code: (error as { code?: string })?.code ?? "unknown",
    });
  }
}

async function activeSubscriptions(db: Db, userId: string) {
  await retryPendingSubscriptionRevocations(db, log, userId);
  const { data, error } = await db.from("push_subscriptions")
    .select("id, endpoint, p256dh, auth")
    .eq("user_id", userId)
    .is("revoked_at", null);
  if (error) throw new Error(`subscriptions: ${error.message}`);
  const pending = await pendingRevocationSubscriptionIds(db, userId);
  return (data ?? []).filter((sub) => !pending.has(sub.id));
}

type DeliveryBudget = { remaining: number };
type DeliveryAlert = {
  id: string;
  user_id: string;
  kind: string;
  label: string;
  fire_at: string;
};
type DeliveryClaim = Omit<DeliveryAlert, "id"> & {
  alert_id: string;
  claim_id: string;
  cursor: string | null;
  scan_complete: boolean;
};
type DeliveryRecipient = {
  subscription_id: string;
  has_more: boolean;
  remaining_count: number;
  attempt_count: number;
  status: string;
};

async function rpcData<T>(
  db: Db,
  name: string,
  args: Record<string, unknown>,
): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw new Error(`${name}: ${error.message}`);
  return data as T;
}

function rpcRow<T>(data: unknown): T | null {
  if (Array.isArray(data)) return (data[0] as T | undefined) ?? null;
  return data && typeof data === "object" ? data as T : null;
}

async function attemptClaimedAlert(
  db: Db,
  alert: DeliveryAlert,
  budget: DeliveryBudget,
): Promise<
  {
    status: string;
    nextAttemptAt: number | null;
    hasMore: boolean;
    sent: number;
  }
> {
  if (budget.remaining <= 0) {
    return {
      status: "budget_exhausted",
      nextAttemptAt: null,
      hasMore: true,
      sent: 0,
    };
  }
  const now = Date.now();
  const claimId = crypto.randomUUID();
  const claimData = await rpcData<unknown>(db, "claim_rest_alert_delivery", {
    p_alert_id: alert.id,
    p_claim_id: claimId,
    p_now: new Date(now).toISOString(),
    p_lease_seconds: DELIVERY_LEASE_SECONDS,
  });
  const claim = rpcRow<DeliveryClaim & { status: string }>(claimData);
  if (!claim || claim.status !== "claimed") {
    return {
      status: claim?.status ?? "unknown",
      nextAttemptAt: null,
      hasMore: false,
      sent: 0,
    };
  }

  const limit = Math.min(MAX_FANOUT_PER_INVOCATION, budget.remaining);
  const pageData = await rpcData<unknown>(
    db,
    "prepare_rest_alert_delivery_page",
    {
      p_alert_id: alert.id,
      p_claim_id: claimId,
      p_now: new Date(Date.now()).toISOString(),
      p_limit: limit,
    },
  );
  const recipients = Array.isArray(pageData)
    ? pageData as DeliveryRecipient[]
    : [];
  const first = recipients[0];
  const hasMore = first?.has_more ?? false;
  const remainingCount = first?.remaining_count ?? 0;
  const lastCursor = recipients.length
    ? recipients[recipients.length - 1].subscription_id
    : claim.cursor;
  const copy = PROMPT_COPY[claim.kind] ??
    { title: "Reminder", body: claim.label };
  const payload = new TextEncoder().encode(JSON.stringify({
    kind: claim.kind,
    title: copy.title,
    body: claim.label || copy.body,
    alert_id: claim.alert_id,
    fire_at: claim.fire_at,
    badge: 1,
  }));
  const vapid = await loadVapid(db);
  const apns = apnsConfig((name) => Deno.env.get(name));
  const deadline = Date.parse(claim.fire_at) +
    (claim.kind === "rest" ? TTL_SECONDS * 1000 : 6 * 60 * 60 * 1000);
  let sent = 0;
  let nextAttemptAt: number | null = null;
  const batch = await runLimitedBatch(
    recipients,
    limit,
    MAX_OUTBOUND_CONCURRENCY,
    async (recipient) => {
      if (budget.remaining <= 0) return "skipped";
      if (
        remainingDeliveryTtl(
          claim.kind,
          Date.parse(claim.fire_at),
          Date.now(),
          TTL_SECONDS,
        ) === 0
      ) return "skipped";
      const attemptId = crypto.randomUUID();
      const startedData = await rpcData<unknown>(
        db,
        "start_rest_alert_device_attempt",
        {
          p_alert_id: claim.alert_id,
          p_claim_id: claimId,
          p_subscription_id: recipient.subscription_id,
          p_attempt_id: attemptId,
          p_now: new Date(Date.now()).toISOString(),
          p_lease_seconds: DELIVERY_LEASE_SECONDS,
        },
      );
      const started = rpcRow<
        {
          status: string;
          endpoint?: string;
          p256dh?: string;
          auth?: string;
          attempt?: number;
          platform?: string;
          alerts_allowed?: boolean;
        }
      >(startedData);
      if (!started || started.status !== "started" || !started.endpoint) {
        return "skipped";
      }
      const iphone = started.platform === "apns";
      if (!iphone && (!started.p256dh || !started.auth)) return "skipped";
      // An address nothing can be sent to is finished, not left waiting.
      const unsendable = !iphone
        ? null
        : !apns
        ? "apns_not_configured"
        : started.alerts_allowed === false
        ? "alerts_not_allowed"
        : null;
      budget.remaining--;

      const remainingTtl = remainingDeliveryTtl(
        claim.kind,
        Date.parse(claim.fire_at),
        Date.now(),
        TTL_SECONDS,
      );
      const result: ApnsResult = remainingTtl === 0 || unsendable
        ? {
          ok: false,
          status: 0,
          ambiguous: false,
          retryAfterMs: null,
        }
        : iphone
        ? await sendApns({
          config: apns!,
          endpoint: started.endpoint,
          kind: claim.kind,
          title: claim.kind === "rest" ? "Rest over" : copy.title,
          body: claim.label || copy.body,
          alertId: claim.alert_id,
          expiresAtMs: deadline,
        })
        : await postToPushEndpoint({
          endpoint: started.endpoint,
          subscription: { p256dh: started.p256dh!, auth: started.auth! },
          payload,
          vapid,
          subject: VAPID_SUBJECT,
          ttlSeconds: remainingTtl,
          topic: claim.kind.slice(0, 32),
          urgency: claim.kind === "rest" ? "high" : "normal",
        });
      let status: "sent" | "retryable" | "permanent" | "ambiguous";
      let retryAt: number | null = null;
      let errorCode: string | null = null;
      // Apple's 404 is a bad path, never a dead phone; it says which it is.
      const gone = iphone
        ? result.gone && 410
        : (result.status === 404 || result.status === 410) && result.status;
      if (iphone && !result.ok && result.reason) {
        logError("apns_refused", {
          user_id: claim.user_id,
          alert_id: claim.alert_id,
          subscription_id: recipient.subscription_id,
          status: result.status,
          reason: result.reason,
        });
      }
      if (result.ok) {
        status = "sent";
        sent++;
      } else if (unsendable) {
        status = "permanent";
        errorCode = unsendable;
      } else if (gone) {
        await recordExpiredSubscription(db, {
          subscriptionId: recipient.subscription_id,
          userId: claim.user_id,
          status: gone,
        }, claim.alert_id);
        status = "permanent";
        errorCode = `http_${result.status}`;
      } else if (result.ambiguous) {
        status = "ambiguous";
        errorCode = "provider_timeout";
      } else {
        const retry = planRetry({
          status: result.status,
          attempt: started.attempt ?? recipient.attempt_count + 1,
          nowMs: Date.now(),
          deadlineMs: deadline,
          retryAfterMs: result.retryAfterMs ?? undefined,
        });
        status = retry.terminal ? "permanent" : "retryable";
        retryAt = retry.retryAtMs;
        if (retryAt !== null) {
          nextAttemptAt = nextAttemptAt === null
            ? retryAt
            : Math.min(nextAttemptAt, retryAt);
        }
        errorCode = result.reason
          ? `apns_${result.reason}`.slice(0, 32)
          : result.status > 0
          ? `http_${result.status}`
          : "provider_rejected";
      }
      await rpcData<boolean>(db, "finish_rest_alert_device_attempt", {
        p_alert_id: claim.alert_id,
        p_claim_id: claimId,
        p_subscription_id: recipient.subscription_id,
        p_attempt_id: attemptId,
        p_status: status,
        p_provider_status: result.status || null,
        p_error_code: errorCode,
        p_next_attempt_at: retryAt === null
          ? null
          : new Date(retryAt).toISOString(),
        p_now: new Date(Date.now()).toISOString(),
      });
      return status;
    },
  );
  const hasMoreAfterBatch = hasMore || batch.remaining > 0;
  const finishData = await rpcData<unknown>(
    db,
    "finish_rest_alert_delivery_claim",
    {
      p_alert_id: claim.alert_id,
      p_claim_id: claimId,
      p_now: new Date(Date.now()).toISOString(),
      p_error: recipients.length === 0
        ? "no active subscription at send time"
        : null,
      p_cursor: hasMoreAfterBatch ? lastCursor : null,
      p_scan_complete: !hasMoreAfterBatch,
      p_unattempted: remainingCount,
    },
  );
  const finished = rpcRow<{ status: string; next_attempt_at?: string }>(
    finishData,
  );
  return {
    status: finished?.status ?? "unknown",
    nextAttemptAt: finished?.next_attempt_at
      ? Date.parse(finished.next_attempt_at)
      : nextAttemptAt,
    hasMore: hasMoreAfterBatch,
    sent,
  };
}

export async function arm(
  req: Request,
  db: Db,
  userId: string,
): Promise<Response> {
  const body = await readBody(req);
  if (!body) return json({ error: "Bad request body." }, 400);

  const kind = typeof body.kind === "string" ? body.kind : "";
  if (!ARMABLE.has(kind)) {
    return json(
      { error: `kind must be one of: ${[...ARMABLE].join(", ")}.` },
      400,
    );
  }
  const fireAt = typeof body.fire_at === "string"
    ? Date.parse(body.fire_at)
    : NaN;
  if (!Number.isFinite(fireAt)) {
    return json({ error: "fire_at must be an ISO timestamp." }, 400);
  }
  // A prompt more than a week out is a scheduling bug somewhere, not a plan.
  if (fireAt > Date.now() + 8 * 86_400_000) {
    return json({ error: "fire_at is too far ahead." }, 422);
  }
  const label = typeof body.label === "string" && body.label.trim().length > 0
    ? body.label.trim()
    : PROMPT_COPY[kind].body;
  if (label.length > LABEL_MAX || hasForbiddenChar(label)) {
    return json(
      {
        error:
          `label must be one printable line of at most ${LABEL_MAX} characters.`,
      },
      400,
    );
  }
  const requestedId = requestId(body);
  if (requestedId instanceof Response) return requestedId;
  const alertId = await replaceAlert(db, {
    id: requestedId,
    userId,
    kind,
    fireAt: new Date(fireAt).toISOString(),
    label,
  });

  log("alert_armed", {
    user_id: userId,
    alert_id: alertId,
    kind,
    fire_at: new Date(fireAt).toISOString(),
  });
  // 202: accepted and stored. Whether it is DELIVERED depends on a sweep
  // running, which this endpoint cannot promise and does not pretend to.
  return json({ ok: true, alert_id: alertId, kind }, 202);
}

/**
 * Send one already-due alert. Shared by the sweep; `deliver` keeps its own
 * copy of this shape because it also owns the sleep and the cancel-race
 * re-read that only a held-open worker needs.
 */
export async function sendAlertNow(
  db: Db,
  a: DeliveryAlert,
  budget: DeliveryBudget = { remaining: MAX_FANOUT_PER_INVOCATION },
): Promise<"sent" | "no_subscription" | "failed"> {
  let result: Awaited<ReturnType<typeof attemptClaimedAlert>> | null = null;
  while (budget.remaining > 0) {
    result = await attemptClaimedAlert(db, a, budget);
    if (result.status !== "pending" || result.hasMore || a.kind !== "rest") {
      break;
    }
    const deadline = Date.parse(a.fire_at) + TTL_SECONDS * 1000;
    if (result.nextAttemptAt === null || result.nextAttemptAt >= deadline) {
      break;
    }
    await sleep(result.nextAttemptAt - Date.now());
  }
  const status = result?.status ?? "budget_exhausted";
  const outcome = status === "sent"
    ? "sent"
    : status === "failed" && result?.sent === 0
    ? "no_subscription"
    : "failed";
  log("alert_delivery_finished", {
    user_id: a.user_id,
    alert_id: a.id,
    kind: a.kind,
    status,
    remaining_budget: budget.remaining,
    unattempted: result?.hasMore ?? false,
  });
  return outcome;
}

/**
 * Send everything due. Idempotent: a successful send stamps sent_at (sendStamp),
 * and the query only takes rows where it is null, so running the sweep twice
 * sends nothing twice.
 *
 * Authenticated by a shared secret rather than a user session, because the
 * caller is a machine. Compared by digest so the check does not leak length
 * through timing, the same shape the MCP server's bearer check uses.
 */
async function sweep(req: Request, db: Db): Promise<Response> {
  const secret = Deno.env.get("SWEEP_SECRET") ?? "";
  if (secret.length === 0) {
    // Refusing is the honest answer: an unset secret must not mean an open
    // endpoint that anyone can use to drain somebody's alerts.
    return json({ error: "Sweep is not configured." }, 503);
  }
  const offered = req.headers.get("x-sweep-secret") ?? "";
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", new TextEncoder().encode(secret)),
    crypto.subtle.digest("SHA-256", new TextEncoder().encode(offered)),
  ]);
  const av = new Uint8Array(a);
  const bv = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < av.length; i++) diff |= av[i] ^ bv[i];
  if (diff !== 0) return json({ error: "no" }, 401);

  // Resolve cancelled/terminal alerts whose provider worker died while a
  // device receipt was still sending. The RPC only marks expired receipts
  // ambiguous and never starts another provider request.
  try {
    const recovered = await rpcData<number>(
      db,
      "recover_closed_delivery_attempts",
      {
        p_now: new Date().toISOString(),
        p_limit: 100,
      },
    );
    if (recovered > 0) {
      log("closed_alert_attempts_recovered", { count: recovered });
    }
  } catch {
    logError("closed_alert_attempt_recovery_failed", {});
  }

  // Drain durable revoke repairs even when no alert is currently due. This is
  // the retry path for a subscription that never receives another alert.
  try {
    const retries = await retryPendingSubscriptionRevocations(db, log);
    if (retries.resolved || retries.pending) {
      log("push_revoke_sweep_retry", retries);
    }
  } catch {
    logError("push_revoke_sweep_retry_failed", {});
  }

  // A grace window, not "everything ever": an alert whose moment passed hours
  // ago is stale, and asking about this morning at 3pm is worse than not
  // asking. Stale rows are stamped so they stop being considered.
  const now = Date.now();
  // The claim RPC owns expiration under the same row lock as cancellation and
  // competing senders. A client-side stale stamp here could race a replacement.
  const graceMs = Number.POSITIVE_INFINITY;
  const { data: due, error } = await db
    .from("rest_alerts")
    .select("id, user_id, kind, label, fire_at")
    .is("sent_at", null)
    .is("cancelled_at", null)
    .lte("fire_at", new Date(now).toISOString())
    .or(
      `delivery_next_attempt_at.is.null,delivery_next_attempt_at.lte.${
        new Date(now).toISOString()
      }`,
    )
    .order("fire_at", { ascending: true })
    .limit(50);
  if (error) throw new Error(`sweep: ${error.message}`);

  const budget: DeliveryBudget = { remaining: MAX_FANOUT_PER_INVOCATION };
  const { sent, stale, failed } = await processDue(
    (due ?? []) as {
      id: string;
      user_id: string;
      kind: string;
      label: string;
      fire_at: string;
    }[],
    now,
    graceMs,
    {
      stamp: (id, patch) => stamp(db, id, patch),
      send: (row) => sendAlertNow(db, row, budget),
      onError: (row, e) =>
        logError("sweep_row_failed", {
          user_id: row.user_id,
          alert_id: row.id,
          kind: row.kind,
          error: message(e),
        }),
    },
  );
  log("sweep_done", { considered: due?.length ?? 0, sent, stale, failed });
  return json({ ok: true, considered: due?.length ?? 0, sent, stale, failed });
}

async function schedule(
  req: Request,
  db: Db,
  userId: string,
): Promise<Response> {
  const body = await readBody(req);
  if (!body) return json({ error: "Bad request body." }, 400);

  const fireAt = typeof body.fire_at === "string"
    ? Date.parse(body.fire_at)
    : NaN;
  if (!Number.isFinite(fireAt)) {
    return json({ error: "fire_at must be an ISO timestamp." }, 400);
  }
  const label = typeof body.label === "string" ? body.label.trim() : "";
  if (
    label.length === 0 ||
    label.length > LABEL_MAX ||
    hasForbiddenChar(label)
  ) {
    return json(
      {
        error:
          `label must be one printable line of at most ${LABEL_MAX} characters.`,
      },
      400,
    );
  }

  const now = Date.now();
  const leadSeconds = (fireAt - now) / 1000;
  if (leadSeconds < -LATE_GRACE_SECONDS) {
    return json(
      {
        error: "That rest is already over.",
        max_lead_seconds: Math.floor(secondsLeft()),
      },
      422,
    );
  }
  // The cap, and the reason for it, is at the top of this file. Refusing is
  // the honest answer: a 202 for an alert the platform will kill before it
  // fires is a promise nobody can keep.
  const left = secondsLeft();
  if (leadSeconds > left) {
    log("rest_alert_refused", {
      user_id: userId,
      lead_s: Math.round(leadSeconds),
      left_s: Math.round(left),
      wall_clock_s: WALL_CLOCK_SECONDS,
      worker_age_s: Math.round((now - WORKER_BORN) / 1000),
    });
    return json(
      {
        error: `This server can only hold an alert for about ${
          Math.max(0, Math.floor(left))
        } s right now; a ${Math.round(leadSeconds)} s rest is beyond that.`,
        max_lead_seconds: Math.max(0, Math.floor(left)),
      },
      422,
    );
  }

  // No device to send to is a 409, not a silent 202: the app only asks when it
  // believes this device is subscribed, so a mismatch is worth knowing about.
  const { data: subs, error: subErr } = await db
    .from("push_subscriptions")
    .select("id, platform, alerts_allowed")
    .eq("user_id", userId)
    .is("revoked_at", null);
  if (subErr) throw new Error(`subscription check: ${subErr.message}`);
  const apns = apnsConfig((name) => Deno.env.get(name)) !== null;
  if (
    !subs?.some((s) => s.platform !== "apns" || (apns && s.alerts_allowed))
  ) {
    return json({ error: "No push subscription for this account." }, 409);
  }

  const requestedId = requestId(body);
  if (requestedId instanceof Response) return requestedId;
  const alertId = await replaceAlert(db, {
    id: requestedId,
    userId,
    kind: "rest",
    fireAt: new Date(fireAt).toISOString(),
    label,
  });

  const work = deliver(db, {
    alertId,
    userId,
    fireAt,
    label,
    requestedAt: now,
  });
  if (typeof EdgeRuntime !== "undefined") {
    EdgeRuntime.waitUntil(work);
  } else {
    // Plain Deno (local serve without the edge runtime): nothing keeps the
    // process alive on our behalf, but nothing kills it either.
    void work;
  }
  log("rest_alert_scheduled", {
    user_id: userId,
    alert_id: alertId,
    lead_s: Math.round(leadSeconds),
    worker_age_s: Math.round((now - WORKER_BORN) / 1000),
  });
  return json(
    { alert_id: alertId, fire_at: new Date(fireAt).toISOString() },
    202,
  );
}

async function cancel(req: Request, db: Db, userId: string): Promise<Response> {
  const body = await readBody(req);
  const alertId = body?.alert_id;
  if (typeof alertId !== "string" || !UUID_RE.test(alertId)) {
    return json({ error: "alert_id must be a uuid." }, 400);
  }
  const { data, error } = await db
    .from("rest_alerts")
    .update({ cancelled_at: new Date().toISOString() })
    .eq("id", alertId)
    .eq("user_id", userId)
    .is("sent_at", null)
    .is("cancelled_at", null)
    .select("id");
  if (error) throw new Error(`cancel: ${error.message}`);
  const cancelled = (data?.length ?? 0) > 0;
  log("rest_alert_cancelled", {
    user_id: userId,
    alert_id: alertId,
    cancelled,
  });
  return json({ ok: true, cancelled });
}

/**
 * Send a user-requested proof that the current browser can receive pushes.
 *
 * A test is sent only to the endpoint supplied by that browser, never every
 * device registered to the account, and it never writes or supersedes a real
 * rest alert. A 202 means the push gateway accepted the encrypted payload;
 * whether a person sees it still depends on their OS notification settings.
 */
async function test(req: Request, db: Db, userId: string): Promise<Response> {
  const body = await readBody(req);
  const endpoint = typeof body?.endpoint === "string" ? body.endpoint : "";
  if (!/^https:\/\//.test(endpoint) || endpoint.length > 2048) {
    return json({ error: "Missing browser push subscription." }, 400);
  }
  if (!isAllowedPushEndpoint(endpoint)) {
    return json({ error: "That push endpoint is not allowed." }, 400);
  }

  const sub = (await activeSubscriptions(db, userId)).find((row) =>
    row.endpoint === endpoint && row.p256dh && row.auth
  );
  if (!sub) {
    return json(
      { error: "This browser is not subscribed to rest alerts." },
      409,
    );
  }

  const vapid = await loadVapid(db);
  const payload = new TextEncoder().encode(
    JSON.stringify({
      kind: "rest",
      title: "Rest alert test",
      body: "Strength Log can alert this phone when the app is closed.",
      badge: 1,
    }),
  );
  const result = await postToPushEndpoint({
    endpoint: sub.endpoint as string,
    subscription: { p256dh: sub.p256dh as string, auth: sub.auth as string },
    payload,
    vapid,
    subject: VAPID_SUBJECT,
    ttlSeconds: TTL_SECONDS,
    topic: "rest-test",
    urgency: "high",
  });
  if (result.status === 404 || result.status === 410) {
    await recordExpiredSubscription(db, {
      subscriptionId: sub.id as string,
      userId,
      status: result.status,
    });
  }
  if (!result.ok) {
    logError("rest_alert_test_failed", {
      user_id: userId,
      status: result.status || undefined,
    });
    return json({ error: "The push service rejected the test." }, 502);
  }
  log("rest_alert_test_sent", { user_id: userId, status: result.status });
  return json({ ok: true }, 202);
}

// ---- the send -------------------------------------------------------------

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, Math.max(0, ms)));
}

/**
 * Wait for the deadline, re-check, send, stamp. Runs after the response.
 *
 * Every failure here is recorded on the row (`error`) and logged; none can
 * reach the caller, who was answered minutes ago. The one thing it must never
 * do is throw out of the background task and leave the row open: an open row
 * that never fires is indistinguishable, later, from one that was never
 * scheduled.
 */
async function deliver(
  db: Db,
  a: {
    alertId: string;
    userId: string;
    fireAt: number;
    label: string;
    requestedAt: number;
  },
): Promise<void> {
  const base = { user_id: a.userId, alert_id: a.alertId };
  try {
    await sleep(a.fireAt - Date.now());
    const outcome = await sendAlertNow(db, {
      id: a.alertId,
      user_id: a.userId,
      kind: "rest",
      label: a.label,
      fire_at: new Date(a.fireAt).toISOString(),
    });
    log(outcome === "sent" ? "rest_alert_sent" : "rest_alert_failed", {
      ...base,
      outcome,
      late_ms: Date.now() - a.fireAt,
      held_ms: Date.now() - a.requestedAt,
    });
  } catch (e) {
    logError("rest_alert_error", { ...base, pg_code: pgCodeOf(e), error: message(e) });
    await captureError(e, { stage: "rest_alert", user_id: a.userId });
  }
}

async function stamp(
  db: Db,
  alertId: string,
  patch: { sent_at?: string; error?: string },
): Promise<void> {
  const { error } = await db
    .from("rest_alerts")
    .update(patch)
    .eq("id", alertId);
  if (error) throw new Error(`stamp: ${error.message}`);
}

// ---- entry ----------------------------------------------------------------------

/**
 * Liveness without a database round trip: is this function configured to run.
 * Says nothing about who is subscribed. JWT verification is off for this
 * function (the sweep has no JWT), so a monitor needs no credential (ST-71).
 */
export function pushAlertsHealth(): Response {
  const configured = Boolean(
    Deno.env.get("SUPABASE_URL") && Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  );
  return json(
    { status: configured ? "ok" : "unavailable", function: "push-alerts" },
    configured ? 200 : 503,
  );
}

/** One request id per request, carried by every Sentry capture below it. */
export function handleRequest(req: Request): Promise<Response> {
  const requestId = crypto.randomUUID();
  return withRequestScope(
    { function: "push-alerts", request_id: requestId },
    async () => {
      try {
        return await handleScoped(req, requestId);
      } catch (e) {
        logError("push_alerts_unhandled", {
          request_id: requestId,
          pg_code: pgCodeOf(e),
          error: message(e),
        });
        await captureError(e, { route: "unhandled" });
        return json({ error: "Rest alerts are unavailable right now." }, 500);
      }
    },
  );
}

async function handleScoped(req: Request, requestId: string): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });

  // Routed by the LAST path segment, so the same code answers whether the
  // gateway hands us /push-alerts/schedule or /functions/v1/push-alerts/schedule.
  const path = new URL(req.url).pathname.replace(/\/+$/, "");
  const route = path.slice(path.lastIndexOf("/") + 1);

  // The sweep is answered BEFORE the session check, because its caller is a
  // machine with a shared secret and no Supabase session to offer. It is the
  // only route on this function that is not acting for a signed-in person, and
  // it authenticates itself (see sweep()).
  if (req.method === "GET" && route === "health") return pushAlertsHealth();

  if (req.method === "POST" && route === "sweep") {
    try {
      return await sweep(req, serviceClient());
    } catch (e) {
      logError("sweep_failed", {
        request_id: requestId,
        pg_code: pgCodeOf(e),
        error: message(e),
      });
      await captureError(e, { route: "sweep" });
      return json({ error: "Sweep failed." }, 500);
    }
  }

  const userId = await resolveUser(req);
  if (!userId) return json({ error: "Sign in to use rest alerts." }, 401);

  const db = serviceClient();
  try {
    switch (`${req.method} ${route}`) {
      case "GET vapid-public-key": {
        const keys = await loadVapid(db);
        return json({
          public_key: keys.publicKey,
          // What the client may ask for right now. Informational: the cap is
          // enforced on schedule, and a different worker may answer that call.
          max_lead_seconds: Math.max(0, Math.floor(secondsLeft())),
          wall_clock_seconds: WALL_CLOCK_SECONDS,
        });
      }
      case "POST subscribe":
        return await subscribe(req, db, userId);
      case "POST unsubscribe":
        return await unsubscribe(req, db, userId);
      case "POST register-device":
        return await registerDevice(req, db, userId);
      case "POST revoke-device":
        return await revokeDevice(req, db, userId);
      case "POST arm":
        return await arm(req, db, userId);
      case "POST schedule":
        return await schedule(req, db, userId);
      case "POST cancel":
        return await cancel(req, db, userId);
      case "POST test":
        return await test(req, db, userId);
      default:
        return json({ error: "No such route." }, 404);
    }
  } catch (e) {
    logError("push_alerts_failed", {
      request_id: requestId,
      route,
      method: req.method,
      user_id: userId,
      pg_code: pgCodeOf(e),
      error: message(e),
    });
    await captureError(e, { route, user_id: userId });
    return json({ error: "Rest alerts are unavailable right now." }, 500);
  }
}

if (import.meta.main) Deno.serve(handleRequest);
