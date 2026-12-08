// A LOCAL `supabase start` stack, for the restore drill, its source seeding and
// the export isolation check (ST-189). Everything here refuses a non-loopback
// address: these helpers write test data and mint tokens with the stack's
// local JWT secret, which only a local stack has.
import { createHmac } from "node:crypto";
import { BackupError, isLoopback, run } from "./lib.mjs";

/** The two lifters of scripts/export/two-lifters.fixture.sql that
 *  seed-drill-source.mjs seeds, with a row in every exported table. */
export const FIXTURE_LIFTERS = {
  a: "00000000-0000-4000-8000-0000000000a1",
  b: "00000000-0000-4000-8000-0000000000b1",
};

/** `supabase status -o json` for the project in `workdir`. */
export async function stackStatus(workdir) {
  const r = await run("supabase", ["status", "-o", "json", "--workdir", workdir], { allowFail: true });
  if (r.code !== 0) throw new BackupError(`no local stack running in ${workdir} (supabase start there first): ${r.stderr.trim().slice(-300)}`);
  const s = JSON.parse(r.stdout.slice(r.stdout.indexOf("{")));
  for (const u of [s.DB_URL, s.API_URL]) {
    const host = new URL(u).hostname;
    if (!isLoopback(host)) throw new BackupError(`refusing a non-local stack at ${host}`);
  }
  return s;
}

const b64url = (v) => Buffer.from(typeof v === "string" ? v : JSON.stringify(v)).toString("base64url");

/** An access token for one user, signed with the LOCAL stack's JWT secret,
 *  shaped like the one GoTrue issues after sign-in. */
export function mintUserToken(jwtSecret, sub, { ttlSeconds = 3600 } = {}) {
  const now = Math.floor(Date.now() / 1000);
  const head = b64url({ alg: "HS256", typ: "JWT" });
  const body = b64url({ sub, role: "authenticated", aud: "authenticated", iat: now, exp: now + ttlSeconds, aal: "aal1" });
  const sig = createHmac("sha256", jwtSecret).update(`${head}.${body}`).digest("base64url");
  return `${head}.${body}.${sig}`;
}

export function storageHeaders(key) {
  return key.startsWith("sb_") ? { apikey: key } : { apikey: key, Authorization: `Bearer ${key}` };
}

export async function uploadObject(apiUrl, key, bucket, name, bytes, contentType = "application/octet-stream") {
  const path = name.split("/").map(encodeURIComponent).join("/");
  const res = await fetch(`${apiUrl}/storage/v1/object/${encodeURIComponent(bucket)}/${path}`, {
    method: "POST",
    headers: { ...storageHeaders(key), "x-upsert": "true", "Content-Type": contentType },
    body: bytes,
  });
  if (!res.ok) throw new BackupError(`upload ${bucket}/${name}: HTTP ${res.status} ${(await res.text()).slice(0, 200)}`);
}

export async function downloadObject(apiUrl, key, bucket, name) {
  const path = name.split("/").map(encodeURIComponent).join("/");
  const res = await fetch(`${apiUrl}/storage/v1/object/${encodeURIComponent(bucket)}/${path}`, { headers: storageHeaders(key) });
  if (!res.ok) throw new BackupError(`download ${bucket}/${name}: HTTP ${res.status}`);
  return Buffer.from(await res.arrayBuffer());
}
