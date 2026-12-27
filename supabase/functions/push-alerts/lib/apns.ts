// Apple's push service, for the iPhone app (ST-162): the provider token
// (ES256), one request, and what Apple's answer means. No Deno.env, no
// database, no logging: a device token never reaches a log line from here.
//
// Unlike Web Push, the payload is not encrypted to the phone: Apple can read
// it. It carries the alert's own text and nothing else about the training.
import { parseRetryAfter } from "./delivery.ts";
import type { PushEndpointSendResult } from "./push-to-endpoint.ts";
import { type Bytes, toBase64Url } from "./webpush.ts";

export interface ApnsConfig {
  /** The .p8 file's PKCS#8 private key, PEM. */
  authKey: string;
  keyId: string;
  teamId: string;
  /** The app's bundle ID. */
  topic: string;
}

/** The app these alerts belong to (native/project.yml). */
const BUNDLE_ID = "productions.graphite.strength";

/** The function secrets, or null when any is missing: APNs is then skipped. */
export function apnsConfig(
  env: (name: string) => string | undefined,
): ApnsConfig | null {
  const authKey = env("APNS_AUTH_KEY")?.trim();
  const keyId = env("APNS_KEY_ID")?.trim();
  const teamId = env("APNS_TEAM_ID")?.trim();
  if (!authKey || !keyId || !teamId) return null;
  return { authKey, keyId, teamId, topic: BUNDLE_ID };
}

/** The address for a device token, or null when it is not one. */
export function apnsEndpoint(
  token: unknown,
  environment: unknown,
): string | null {
  if (typeof token !== "string" || !/^[0-9a-f]{64,200}$/.test(token)) {
    return null;
  }
  if (environment === "production") {
    return `https://api.push.apple.com/3/device/${token}`;
  }
  if (environment === "sandbox") {
    return `https://api.sandbox.push.apple.com/3/device/${token}`;
  }
  return null;
}

const enc = new TextEncoder();
const json64 = (value: unknown) =>
  toBase64Url(enc.encode(JSON.stringify(value)));

/** The PEM's bytes. A secret pasted on one line may carry "\n" as two characters. */
function pemBytes(pem: string): Bytes {
  const body = pem.replaceAll("\\n", "\n")
    .replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const bin = atob(body);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export async function providerToken(
  config: ApnsConfig,
  nowMs: number,
): Promise<string> {
  const head = json64({ alg: "ES256", kid: config.keyId });
  const claims = json64({ iss: config.teamId, iat: Math.floor(nowMs / 1000) });
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemBytes(config.authKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    enc.encode(`${head}.${claims}`),
  );
  return `${head}.${claims}.${toBase64Url(new Uint8Array(signature))}`;
}

/** Apple refuses a token over an hour old, and refuses a new one more often
 *  than every 20 minutes, so one is kept for 40. It is the deployment's, not a
 *  caller's, so it may live at module scope. */
const TOKEN_LIFE_MS = 40 * 60_000;
let cached: { token: string; keyId: string; madeAt: number } | null = null;

async function currentToken(config: ApnsConfig, nowMs: number) {
  if (
    !cached || cached.keyId !== config.keyId ||
    nowMs - cached.madeAt >= TOKEN_LIFE_MS
  ) {
    cached = {
      token: await providerToken(config, nowMs),
      keyId: config.keyId,
      madeAt: nowMs,
    };
  }
  return cached.token;
}

export type ApnsResult = PushEndpointSendResult & {
  /** Apple's own word for a refusal ("BadDeviceToken"). */
  reason?: string;
  /** This address will never work again. */
  gone?: boolean;
};

export async function sendApns(a: {
  config: ApnsConfig;
  endpoint: string;
  kind: string;
  title: string;
  body: string;
  alertId: string;
  /** Apple stops trying after this. */
  expiresAtMs: number;
  fetchFn?: typeof fetch;
  nowMs?: number;
}): Promise<ApnsResult> {
  const nowMs = a.nowMs ?? Date.now();
  const rest = a.kind === "rest";
  let started = false;
  try {
    const authorization = `bearer ${await currentToken(a.config, nowMs)}`;
    started = true;
    const res = await (a.fetchFn ?? fetch)(a.endpoint, {
      method: "POST",
      headers: {
        authorization,
        "content-type": "application/json",
        "apns-topic": a.config.topic,
        "apns-push-type": "alert",
        "apns-priority": rest ? "10" : "5",
        "apns-expiration": String(Math.floor(a.expiresAtMs / 1000)),
        // Per kind: a newer rest alert replaces an older one, and a prompt
        // never replaces a rest alert.
        "apns-collapse-id": a.kind.slice(0, 64),
      },
      body: JSON.stringify({
        aps: {
          alert: { title: a.title, body: a.body },
          sound: "default",
          "thread-id": a.kind,
          "interruption-level": rest ? "time-sensitive" : "active",
        },
        kind: a.kind,
        alert_id: a.alertId,
      }),
      signal: AbortSignal.timeout(8000),
      redirect: "error",
    });
    const answer = await res.json().catch(() => null) as
      | { reason?: unknown }
      | null;
    const reason = typeof answer?.reason === "string"
      ? answer.reason
      : undefined;
    if (reason === "ExpiredProviderToken") cached = null;
    return {
      ok: res.ok,
      status: res.status,
      reason,
      gone: res.status === 410 || reason === "BadDeviceToken",
      retryAfterMs: parseRetryAfter(res.headers.get("retry-after"), nowMs),
    };
  } catch {
    // Before the request: the key cannot be read. After it: Apple may have
    // accepted, so a resend could alert twice.
    return {
      ok: false,
      status: 0,
      ambiguous: started,
      reason: started ? undefined : "BadAuthKey",
    };
  }
}
