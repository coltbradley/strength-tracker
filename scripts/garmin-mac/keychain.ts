// The macOS Keychain through /usr/bin/security, with no secret ever in an
// argument list (where `ps` could see it), on disk or in a log:
//   - reads: `security find-generic-password -w` writes the value to a pipe
//     this process reads;
//   - writes: `security -i` takes its command on stdin.
// Values that cross here are never printed. Errors name the item, not the value.
import type { CachedToken } from "../../supabase/functions/endurance-sync/garmin.ts";
import type { MacSecrets } from "../../supabase/functions/endurance-sync/remote_target.ts";

export const SECURITY = "/usr/bin/security";
export const GARMIN_KEY_SERVICE = "strength-tracker-garmin-key";
export const INGEST_TOKEN_SERVICE = "strength-tracker-garmin-ingest-token";
export const BEARER_SERVICE = "strength-tracker-garmin-bearer";

function account(): string {
  const user = Deno.env.get("USER");
  if (!user) throw new Error("USER is not set; the Keychain items are per account.");
  return user;
}

/** The item's value, or null when there is no such item. */
export async function readItem(service: string): Promise<string | null> {
  const out = await new Deno.Command(SECURITY, {
    args: ["find-generic-password", "-a", account(), "-s", service, "-w"],
    stdout: "piped",
    stderr: "null",
  }).output();
  if (!out.success) return null; // 44: not found; anything else is "not readable", same for the caller
  const v = new TextDecoder().decode(out.stdout).replace(/\r?\n$/, "");
  return v.length ? v : null;
}

/** Values written here are base64url, hex and colons only (no quotes, spaces or backslashes), checked before writing. */
const SAFE = /^[A-Za-z0-9._\-:]+$/;

export async function writeItem(service: string, value: string): Promise<void> {
  if (!SAFE.test(value)) throw new Error(`refusing to write ${service}: unexpected characters`);
  const cmd = new Deno.Command(SECURITY, { args: ["-i"], stdin: "piped", stdout: "null", stderr: "null" });
  const p = cmd.spawn();
  const w = p.stdin.getWriter();
  await w.write(new TextEncoder().encode(`add-generic-password -U -a "${account()}" -s "${service}" -w "${value}"\n`));
  await w.close();
  const st = await p.status;
  if (!st.success) throw new Error(`could not write Keychain item ${service}`);
}

export async function deleteItem(service: string): Promise<void> {
  await new Deno.Command(SECURITY, {
    args: ["delete-generic-password", "-a", account(), "-s", service],
    stdout: "null",
    stderr: "null",
  }).output();
}

/**
 * The cached bearer is stored as `<exp>:<key fingerprint>:<jwt>`, so a rotated
 * key never reuses it (every part is in the SAFE alphabet, no quoting needed).
 */
export const keychainSecrets: MacSecrets = {
  garminKey: () => readItem(GARMIN_KEY_SERVICE),
  async readBearer() {
    const m = /^(\d{1,12}):([0-9a-f]{64}):(.+)$/.exec((await readItem(BEARER_SERVICE)) ?? "");
    // An unreadable cache is a miss: the run mints a new token.
    return m ? ({ expiresAt: Number(m[1]), keyFingerprint: m[2], token: m[3] } satisfies CachedToken) : null;
  },
  async saveBearer(t) {
    await writeItem(BEARER_SERVICE, `${t.expiresAt}:${t.keyFingerprint}:${t.token}`);
  },
  dropBearer: () => deleteItem(BEARER_SERVICE),
};
