// Rest alerts while the app is closed: the client half.
//
// The rest strip's tone needs a running page. When the app is closed or iOS
// has suspended it, the only thing that can announce the end of a rest is a
// Web Push delivered to the service worker, and the only thing that can SEND
// one at the right moment is a server: the push-alerts edge function. This
// module talks to it.
//
// EVERYTHING HERE IS BEST-EFFORT. A rest alert is a convenience layered on a
// log that must never wait for it: scheduling happens on the LOG tap and is
// never awaited there, a failure is reported to Sentry without a toast (the
// person is mid-set and can do nothing about it), and offline the module does
// nothing at all — a set logged in a basement gym is a set logged, alert or
// no alert. The one exception is the 422 the server sends when a rest is
// longer than it can hold: that is not an error but an answer, and the person
// is told once.
//
// The subscription is a fact about THIS DEVICE'S BROWSER, read from the push
// manager each time rather than mirrored into settings: a mirror can say ON
// after the browser has dropped the subscription, and a settings row that
// reports success for something that cannot happen is the one thing it must
// never do.

import { supabase } from "./supabase";
import { createTimeoutFetch } from "./timeoutFetch";
import { reportError, toast } from "./errors";

export type PushState = "unsupported" | "unknown" | "off" | "on";
export type NotificationPermissionState = NotificationPermission | "unsupported";
export type PushRevocationState = "none" | "pending" | "held" | "unavailable";

export interface PushSettingsState {
  device: PushState;
  serverRevocation: PushRevocationState;
}

export interface PushUnsubscribeResult {
  device: PushState;
  serverRevocation: "confirmed" | "pending" | "held" | "unknown";
  problem: "identity" | "storage" | "server" | "browser" | null;
}

const PENDING_REVOCATIONS_KEY = "strengthLog.push-revocations.v1";
const MAX_PENDING_REVOCATIONS = 32;

interface PendingRevocation {
  ownerId: string;
  endpoint: string;
}

interface AuthSnapshot {
  ownerId: string;
  accessToken: string;
}

function endpoint(route: string): string {
  const base = import.meta.env.VITE_SUPABASE_URL ?? "";
  return `${base}/functions/v1/push-alerts/${route}`;
}

/**
 * Whether this browser can receive pushes at all. False in a Safari TAB on
 * iOS — `PushManager` exists there only once the app is installed to the Home
 * Screen — which is the honest reason the Settings row says "needs the app
 * installed".
 */
export function pushSupported(): boolean {
  try {
    return (
      typeof navigator !== "undefined" &&
      "serviceWorker" in navigator &&
      "PushManager" in globalThis &&
      typeof Notification !== "undefined"
    );
  } catch {
    return false;
  }
}

/** Read the browser's current permission without prompting. */
export function notificationPermission(): NotificationPermissionState {
  try {
    return typeof Notification === "undefined"
      ? "unsupported"
      : Notification.permission;
  } catch {
    return "unsupported";
  }
}

async function registration(): Promise<ServiceWorkerRegistration | null> {
  if (!pushSupported()) return null;
  try {
    return (await navigator.serviceWorker.getRegistration()) ?? null;
  } catch {
    return null;
  }
}

async function currentSubscription(): Promise<PushSubscription | null> {
  const reg = await registration();
  if (!reg) return null;
  try {
    return await reg.pushManager.getSubscription();
  } catch {
    return null;
  }
}

/** The actual browser subscription state; notification permission is separate. */
export async function pushState(): Promise<PushState> {
  if (!pushSupported()) return "unsupported";
  try {
    const reg = await navigator.serviceWorker.getRegistration();
    if (!reg) return "unsupported";
    return (await reg.pushManager.getSubscription()) ? "on" : "off";
  } catch {
    // A rejected browser read is not evidence that the subscription is gone.
    return "unknown";
  }
}

function readPendingRevocations(): PendingRevocation[] | null {
  try {
    const raw = globalThis.localStorage.getItem(PENDING_REVOCATIONS_KEY);
    if (raw === null) return [];
    const parsed: unknown = JSON.parse(raw);
    if (!Array.isArray(parsed)) return null;
    const records: PendingRevocation[] = [];
    for (const value of parsed) {
      if (
        typeof value !== "object" || value === null ||
        typeof (value as PendingRevocation).ownerId !== "string" ||
        (value as PendingRevocation).ownerId.length === 0 ||
        typeof (value as PendingRevocation).endpoint !== "string" ||
        (value as PendingRevocation).endpoint.length === 0
      ) return null;
      records.push(value as PendingRevocation);
    }
    return records;
  } catch {
    return null;
  }
}

function storePendingRevocation(record: PendingRevocation): boolean {
  const records = readPendingRevocations();
  if (!records) return false;
  const next = records.filter((item) =>
    item.ownerId !== record.ownerId || item.endpoint !== record.endpoint
  );
  if (next.length >= MAX_PENDING_REVOCATIONS) return false;
  next.push(record);
  try {
    globalThis.localStorage.setItem(PENDING_REVOCATIONS_KEY, JSON.stringify(next));
    return true;
  } catch {
    return false;
  }
}

function removePendingRevocation(record: PendingRevocation): boolean {
  const records = readPendingRevocations();
  if (!records) return false;
  const next = records.filter((item) =>
    item.ownerId !== record.ownerId || item.endpoint !== record.endpoint
  );
  try {
    if (next.length === 0) globalThis.localStorage.removeItem(PENDING_REVOCATIONS_KEY);
    else globalThis.localStorage.setItem(PENDING_REVOCATIONS_KEY, JSON.stringify(next));
    return true;
  } catch {
    return false;
  }
}

async function authSnapshot(): Promise<AuthSnapshot | null> {
  try {
    const { data } = await supabase.auth.getSession();
    const session = data.session;
    const ownerId = session?.user?.id;
    const accessToken = session?.access_token;
    return typeof ownerId === "string" && ownerId.length > 0 &&
        typeof accessToken === "string" && accessToken.length > 0
      ? { ownerId, accessToken }
      : null;
  } catch {
    return null;
  }
}

function revocationState(
  records: PendingRevocation[] | null,
  ownerId: string | null,
): PushRevocationState {
  if (!records) return "unavailable";
  if (records.length === 0) return "none";
  if (!ownerId) return "held";
  return records.some((record) => record.ownerId === ownerId) ? "pending" : "held";
}

/** Current device subscription plus any durable server cleanup intent. */
export async function readPushSettingsState(): Promise<PushSettingsState> {
  const device = await pushState();
  const records = readPendingRevocations();
  if (!records || records.length === 0) {
    return { device, serverRevocation: revocationState(records, null) };
  }
  const auth = await authSnapshot();
  return {
    device,
    serverRevocation: revocationState(records, auth?.ownerId ?? null),
  };
}

// ---- transport --------------------------------------------------------------

/**
 * Report to Sentry WITHOUT the toast reportError raises. The LOG path must
 * not grow a toast for a convenience that failed; the tone still plays.
 */
function reportSilently(err: unknown, context: string): void {
  try {
    reportError(err, context);
  } catch {
    // reporting must never be the thing that breaks logging a set
  }
}

async function bearer(): Promise<string | null> {
  const { data } = await supabase.auth.getSession();
  return data.session?.access_token ?? null;
}

/** One call to the function. Null means "could not ask" (offline, signed
 *  out, no response); a Response means the server answered, whatever it said. */
async function call(
  route: string,
  init: { method: "GET" | "POST"; body?: unknown; signal?: AbortSignal },
  accessToken?: string | null,
): Promise<Response | null> {
  const token = accessToken === undefined ? await bearer() : accessToken;
  if (!token) return null;
  const headers: Record<string, string> = { authorization: `Bearer ${token}` };
  if (init.body !== undefined) headers["content-type"] = "application/json";
  // Built per call so it wraps whatever `fetch` is NOW — the tests stub it
  // after this module has loaded, and so would any future instrumentation.
  return await createTimeoutFetch()(endpoint(route), {
    method: init.method,
    headers,
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
    signal: init.signal,
  });
}

async function errorOf(res: Response): Promise<string> {
  try {
    const body = (await res.json()) as { error?: unknown };
    if (typeof body.error === "string") return body.error;
  } catch {
    // not JSON
  }
  return `push-alerts ${res.status}`;
}

function online(): boolean {
  return typeof navigator === "undefined" || navigator.onLine !== false;
}

/** base64url → bytes, for `applicationServerKey`. */
export function urlBase64ToUint8Array(text: string): Uint8Array {
  const b64 = text.replace(/-/g, "+").replace(/_/g, "/");
  const padded = b64 + "=".repeat((4 - (b64.length % 4)) % 4);
  const bin = atob(padded);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/** What the server stores: the browser's own JSON for the subscription. */
function subscriptionBody(sub: PushSubscription): unknown {
  const json = sub.toJSON();
  return { endpoint: json.endpoint, keys: json.keys };
}

// ---- subscribe / unsubscribe (from a tap in Settings) -------------------------

/**
 * Turn closed-app alerts on for this device. Call from a user gesture: the
 * permission prompt is refused otherwise. Returns the state afterwards, which
 * the Settings row shows as-is; failures are reported with a toast because the
 * person is looking at the row that asked.
 */
export async function subscribeToRestAlerts(): Promise<PushState> {
  if (!pushSupported()) return "unsupported";
  let permission: NotificationPermission;
  try {
    permission = await Notification.requestPermission();
  } catch (e) {
    reportError(e, "rest alert permission");
    return await pushState();
  }
  if (permission !== "granted") return await pushState();

  const reg = await registration();
  if (!reg) return "unsupported";

  let sub: PushSubscription | null = null;
  try {
    const res = await call("vapid-public-key", { method: "GET" });
    if (!res) {
      toast("Can't reach the server to set up alerts — try again with signal.", "error");
      return "off";
    }
    if (!res.ok) throw new Error(await errorOf(res));
    const { public_key } = (await res.json()) as { public_key: string };
    sub =
      (await reg.pushManager.getSubscription()) ??
      (await reg.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: urlBase64ToUint8Array(public_key) as BufferSource,
      }));
    const saved = await call("subscribe", {
      method: "POST",
      body: subscriptionBody(sub),
    });
    if (!saved) throw new Error("no response from the server");
    if (!saved.ok) throw new Error(await errorOf(saved));
    return "on";
  } catch (e) {
    reportError(e, "rest alert subscribe");
    // A browser subscription the server never heard of would show ON for an
    // alert that can never arrive. Undo it.
    if (sub) await sub.unsubscribe().catch(() => false);
    return await pushState();
  }
}

/** Turn this device's alerts off without losing an unconfirmed server revoke. */
export async function unsubscribeFromRestAlerts(): Promise<PushUnsubscribeResult> {
  if (!pushSupported()) {
    const status = await readPushSettingsState();
    return {
      device: status.device,
      serverRevocation: status.serverRevocation === "pending"
        ? "pending"
        : status.serverRevocation === "held"
          ? "held"
          : "unknown",
      problem: null,
    };
  }
  let reg: ServiceWorkerRegistration | undefined;
  let sub: PushSubscription | null;
  try {
    reg = await navigator.serviceWorker.getRegistration();
    if (!reg) {
      const status = await readPushSettingsState();
      return {
        device: status.device,
        serverRevocation: status.serverRevocation === "pending"
          ? "pending"
          : status.serverRevocation === "held"
            ? "held"
            : "unknown",
        problem: null,
      };
    }
    sub = await reg.pushManager.getSubscription();
  } catch (e) {
    reportSilently(e, "read rest alert subscription before unsubscribe");
    return {
      device: "unknown",
      serverRevocation: "unknown",
      problem: "browser",
    };
  }
  if (!sub) {
    const status = await readPushSettingsState();
    return {
      device: status.device,
      serverRevocation: status.serverRevocation === "pending"
        ? "pending"
        : status.serverRevocation === "held"
          ? "held"
          : "unknown",
      problem: null,
    };
  }

  // Capture identity and token together. The server remains the authority,
  // while this pair prevents a later account from retrying someone else's
  // endpoint with its own credential.
  const auth = await authSnapshot();
  if (!auth) {
    return {
      device: await pushState(),
      serverRevocation: "unknown",
      problem: "identity",
    };
  }

  const record = { ownerId: auth.ownerId, endpoint: sub.endpoint };
  let serverRevocation: PushUnsubscribeResult["serverRevocation"] = "confirmed";
  let problem: PushUnsubscribeResult["problem"] = null;
  try {
    const res = await call("unsubscribe", {
      method: "POST",
      body: { endpoint: sub.endpoint },
    }, auth.accessToken);
    if (!res || !res.ok) throw new Error("push server unsubscribe failed");
    if (!removePendingRevocation(record)) {
      serverRevocation = "unknown";
      problem = "storage";
    }
  } catch (e) {
    // Save before dropping the only endpoint we can use to revoke server state.
    if (!storePendingRevocation(record)) {
      reportSilently(new Error("push revocation could not be saved"), "rest alert unsubscribe");
      return {
        device: await pushState(),
        serverRevocation: "unknown",
        problem: "storage",
      };
    }
    serverRevocation = "pending";
    problem = "server";
    reportSilently(e, "rest alert unsubscribe");
  }

  let browserUnsubscribed = false;
  try {
    browserUnsubscribed = await sub.unsubscribe();
  } catch (e) {
    reportSilently(e, "rest alert unsubscribe");
  }
  const device = await pushState();
  if (!browserUnsubscribed && device === "on") problem = "browser";
  const records = readPendingRevocations();
  const liveAuth = records?.length ? await authSnapshot() : null;
  const currentRevocation = revocationState(records, liveAuth?.ownerId ?? null);
  if (currentRevocation === "pending") serverRevocation = "pending";
  else if (currentRevocation === "held") serverRevocation = "held";
  else if (currentRevocation === "unavailable") serverRevocation = "unknown";
  return { device, serverRevocation, problem };
}

/** Retry only durable revocations owned by the currently authenticated user. */
export async function retryPendingPushRevocations(): Promise<PushSettingsState> {
  const records = readPendingRevocations();
  const device = await pushState();
  if (!records) return { device, serverRevocation: "unavailable" };
  if (records.length === 0) return { device, serverRevocation: "none" };

  const auth = await authSnapshot();
  if (!auth) return { device, serverRevocation: "held" };

  for (const record of records) {
    if (record.ownerId !== auth.ownerId) continue;
    try {
      const res = await call("unsubscribe", {
        method: "POST",
        body: { endpoint: record.endpoint },
      }, auth.accessToken);
      if (!res?.ok) {
        reportSilently(new Error("push server unsubscribe retry failed"), "rest alert unsubscribe retry");
        continue;
      }
      if (!removePendingRevocation(record)) {
        reportSilently(new Error("push revocation could not be cleared"), "rest alert unsubscribe retry");
      }
    } catch (e) {
      reportSilently(e, "rest alert unsubscribe retry");
    }
  }

  const remaining = readPendingRevocations();
  const after = remaining?.length ? await authSnapshot() : null;
  return {
    device: await pushState(),
    serverRevocation: revocationState(remaining, after?.ownerId ?? null),
  };
}

// ---- schedule / cancel (from the session screen, never awaited on LOG) -----------

/** Said once per page load per distinct message: the server's "too long to
 *  hold" is the same answer every set, and one toast is information where ten
 *  are noise. */
const told = new Set<string>();

/**
 * Ask the server to push "Rest over — <label>" at `fireAt` (epoch ms).
 *
 * Resolves to the alert id, or null when nothing was scheduled: not
 * subscribed on this device, offline, refused, or aborted. Never throws. The
 * caller keeps the id to cancel it; a reload loses the id and the server fires
 * regardless, which is accepted (see Session.tsx).
 */
export async function scheduleRestAlert(
  fireAt: number,
  label: string,
  signal?: AbortSignal,
): Promise<string | null> {
  if (!online()) return null;
  if (signal?.aborted) return null;
  const sub = await currentSubscription();
  if (!sub || signal?.aborted) return null;

  const body = { fire_at: new Date(fireAt).toISOString(), label };
  try {
    let res = await call("schedule", { method: "POST", body, signal });
    if (res?.status === 409) {
      // The browser is subscribed but the server has no row for THIS user —
      // someone else signed in on this phone since it subscribed. The endpoint
      // is the phone's, so re-file it under the current person and try again.
      const filed = await call("subscribe", {
        method: "POST",
        body: subscriptionBody(sub),
        signal,
      });
      if (filed?.ok) res = await call("schedule", { method: "POST", body, signal });
    }
    if (!res) return null;
    if (res.status === 202) {
      const { alert_id } = (await res.json()) as { alert_id?: unknown };
      return typeof alert_id === "string" ? alert_id : null;
    }
    if (res.status === 422) {
      // An answer, not a failure: the server cannot hold an alert this long.
      const why = await errorOf(res);
      if (!told.has(why)) {
        told.add(why);
        toast(`No closed-app alert for this rest: ${why}`);
      }
      return null;
    }
    reportSilently(new Error(await errorOf(res)), "rest alert schedule");
    return null;
  } catch (e) {
    if (signal?.aborted) return null;
    reportSilently(e, "rest alert schedule");
    return null;
  }
}

/** The result of an explicit, user-initiated push test from Settings. */
export type RestAlertTestResult = "sent" | "unavailable" | "failed";

/**
 * Ask the server to send a visible test push to THIS browser subscription.
 *
 * This deliberately does not reuse `scheduleRestAlert`: a test must not
 * cancel a real rest that happens to be running while the Settings sheet is
 * open. The endpoint goes from the browser subscription, and the server
 * verifies it belongs to the signed-in user before sending anything.
 */
export async function sendRestAlertTest(): Promise<RestAlertTestResult> {
  if (!online()) return "unavailable";
  const sub = await currentSubscription();
  if (!sub) return "unavailable";

  try {
    const res = await call("test", {
      method: "POST",
      body: { endpoint: sub.endpoint },
    });
    if (!res) return "unavailable";
    if (res.ok) return "sent";
    reportSilently(new Error(await errorOf(res)), "rest alert test");
    return "failed";
  } catch (e) {
    reportSilently(e, "rest alert test");
    return "failed";
  }
}

/** Stop an alert that was scheduled. Best-effort; never throws. */
export async function cancelRestAlert(alertId: string): Promise<void> {
  if (!online()) return;
  try {
    const res = await call("cancel", { method: "POST", body: { alert_id: alertId } });
    if (res && !res.ok) throw new Error(await errorOf(res));
  } catch (e) {
    reportSilently(e, "rest alert cancel");
  }
}


/**
 * Arm a long-dated prompt (the morning panel, the weekly OSTRC, the pain check
 * the morning after).
 *
 * Separate from `scheduleRestAlert` because the two have opposite needs. A rest
 * is minutes away and wants latency, so the function holds a worker open for
 * it. A prompt is hours or days away, which no worker survives -- so this only
 * WRITES the row, and delivery is a sweep somebody else runs.
 *
 * Which means this returns "armed", not "will arrive". If no sweep is wired,
 * these rows sit unsent and the app should fall back to asking in-app on
 * foreground, which is why `duePrompts` in ./prompts.ts is deliberately free of
 * any of this.
 */
export async function armPrompt(
  kind: "ostrc_weekly" | "next_morning_pain",
  fireAt: Date,
  label?: string,
): Promise<{ armed: boolean; alertId?: string }> {
  if (!online()) return { armed: false };
  const sub = await currentSubscription();
  if (!sub) return { armed: false };
  try {
    const res = await call("arm", {
      method: "POST",
      body: {
        kind,
        fire_at: fireAt.toISOString(),
        ...(label ? { label } : {}),
      },
    });
    if (!res || res.status !== 202) return { armed: false };
    const { alert_id } = (await res.json()) as { alert_id?: unknown };
    return {
      armed: true,
      alertId: typeof alert_id === "string" ? alert_id : undefined,
    };
  } catch {
    // Offline, or push not configured. A prompt that could not be armed is not
    // an error worth showing anyone: the in-app path still asks.
    return { armed: false };
  }
}
