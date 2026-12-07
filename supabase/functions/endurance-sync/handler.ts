// Routing for endurance-sync, with every dependency injected so the whole
// request path is tested without Supabase or Garmin (handler.test.ts).
//
//   POST /sweep     the hourly cron (run_endurance_sweep). Authenticated by
//                   x-sweep-secret, not a user JWT: the cron has none. Pulls
//                   every enabled Garmin connection, one user's failure never
//                   stopping the next.
//   POST /poll      the signed-in user's own pull, from their newest row.
//   POST /backfill  the same from a given date ({"since": "2026-01-01"}).
//   POST /upload    the signed-in user's own FIT, GPX, TCX or ZIP of them.
//
// "Nothing connected" is 200, a state of this deployment rather than an
// error: the strength app must not notice whether endurance is set up at all.
import { type GarminDeps, type GarminRunResult, ingestUpload, type Store, syncGarmin, UPLOAD_MAX_BYTES } from "./ingest.ts";
import { ZipError } from "./zip.ts";

export interface HandlerDeps {
  store: Store;
  garmin: GarminDeps;
  resolveUser: (req: Request) => Promise<string | null>;
  /** null disables /sweep (503): an unset secret must never mean "open". */
  sweepSecret: string | null;
  log?: (fields: Record<string, unknown>) => void;
  /** Report an error that is OURS (the database), never Garmin saying no. */
  capture?: (e: unknown, tags: Record<string, string | undefined>) => Promise<void>;
}

const BACKFILL_MAX_DAYS = 400;

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}

/** Constant-time over the longer length, so a wrong secret's length leaks nothing. */
export function secretsEqual(a: string, b: string): boolean {
  const ea = new TextEncoder().encode(a);
  const eb = new TextEncoder().encode(b);
  let diff = ea.length ^ eb.length;
  for (let i = 0; i < Math.max(ea.length, eb.length); i++) diff |= (ea[i] ?? 0) ^ (eb[i] ?? 0);
  return diff === 0;
}

function route(path: string): string {
  const m = /\/(sweep|poll|backfill|upload)\/?$/.exec(path);
  return m ? m[1] : "poll";
}

function pullStatus(r: GarminRunResult): number {
  if (r.status === "failed") return r.retryable ? 503 : 502;
  return 200;
}

/**
 * The body, counted as it arrives: no Content-Length (chunked) or a lying one
 * cannot get more than `limit` bytes buffered. null when over.
 */
async function readBounded(req: Request, limit: number): Promise<Uint8Array<ArrayBuffer> | null> {
  if (!req.body) return new Uint8Array();
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.byteLength;
  }
  return out;
}

/** Multipart framing around a 25 MB file is small; this is its allowance. */
const MULTIPART_OVERHEAD = 64 * 1024;

async function readUpload(req: Request): Promise<{ name: string; bytes: Uint8Array } | Response> {
  const tooBig = () => json({ error: `Upload is over ${UPLOAD_MAX_BYTES} bytes.` }, 413);
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > UPLOAD_MAX_BYTES + MULTIPART_OVERHEAD) return tooBig();
  const type = req.headers.get("content-type") ?? "";
  const multipart = type.startsWith("multipart/form-data");
  // Bounded BEFORE either parser runs.
  let body = await readBounded(req, multipart ? UPLOAD_MAX_BYTES + MULTIPART_OVERHEAD : UPLOAD_MAX_BYTES);
  if (body === null) return tooBig();
  if (multipart) {
    let form: FormData;
    try {
      // The buffer itself, not a copy; and let go of it once parsed, so the
      // raw body, the form and the file's bytes are not all held at once.
      form = await new Response(body, { headers: { "content-type": type } }).formData();
    } catch {
      return json({ error: "Could not read the multipart body." }, 400);
    } finally {
      body = null;
    }
    const file = form.get("file");
    if (!(file instanceof File)) return json({ error: 'Send the file in a form field named "file".' }, 400);
    if (file.size > UPLOAD_MAX_BYTES) return tooBig();
    return { name: (file.name || "upload").slice(0, 200), bytes: new Uint8Array(await file.arrayBuffer()) };
  }
  // A raw body: the name rides in a query parameter or a header.
  const url = new URL(req.url);
  const name = url.searchParams.get("name") ?? req.headers.get("x-file-name") ?? "upload";
  return { name: name.slice(0, 200), bytes: body };
}

export async function handle(req: Request, deps: HandlerDeps): Promise<Response> {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const log = deps.log ?? ((f) => console.log(JSON.stringify({ fn: "endurance-sync", ...f })));
  const mode = route(new URL(req.url).pathname);
  const started = Date.now();

  if (mode === "sweep") {
    if (!deps.sweepSecret) return json({ error: "Sweep is not configured." }, 503);
    if (!secretsEqual(req.headers.get("x-sweep-secret") ?? "", deps.sweepSecret)) {
      return json({ error: "Forbidden" }, 403);
    }
    const users = await deps.store.garminUsers();
    const results: Record<string, GarminRunResult> = {};
    for (const u of users) {
      try {
        results[u] = await syncGarmin(deps.store, u, deps.garmin);
      } catch (e) {
        // Ours (the database), not Garmin's. Recorded where the owner can see
        // it, if the database lets us; never stops the next user.
        const msg = e instanceof Error ? e.message : String(e);
        await deps.capture?.(e, { stage: "sweep_user", user_id: u });
        results[u] = { status: "failed", errors: [msg], retryable: true };
        await deps.store.writeStatus(u, "garmin", {
          last_error: msg.slice(0, 500), last_error_at: new Date().toISOString(), last_error_retryable: true,
        }).catch(() => {});
      }
    }
    log({ mode, users: users.length, ms: Date.now() - started, results });
    return json({ mode, users: users.length, results });
  }

  const userId = await deps.resolveUser(req);
  if (!userId) return json({ error: "Sign in first" }, 401);

  if (mode === "upload") {
    const got = await readUpload(req);
    if (got instanceof Response) return got;
    if (got.bytes.length === 0) return json({ error: "Empty upload." }, 400);
    try {
      const results = await ingestUpload(deps.store, userId, got.name, got.bytes);
      log({ mode, user_id: userId, ms: Date.now() - started, files: results.length,
        statuses: results.map((r) => r.status) });
      const anyOk = results.some((r) => r.status !== "rejected");
      return json({ mode, results }, anyOk ? 200 : 422);
    } catch (e) {
      if (e instanceof ZipError) return json({ error: `Could not read the ZIP: ${e.message}` }, 422);
      throw e;
    }
  }

  let since: Date | undefined;
  if (mode === "backfill") {
    let body: { since?: unknown } = {};
    try {
      body = (await req.json()) as { since?: unknown };
    } catch {
      // no body: the default window
    }
    const floor = deps.garmin.now().getTime() - BACKFILL_MAX_DAYS * 86_400_000;
    const asked = typeof body.since === "string" ? Date.parse(body.since) : NaN;
    since = new Date(Number.isNaN(asked) ? floor : Math.max(asked, floor));
  }
  const result = await syncGarmin(deps.store, userId, deps.garmin, { since });
  log({ mode, user_id: userId, ms: Date.now() - started, result });
  if (result.status === "not_connected" || result.status === "disabled") {
    return json({
      mode,
      result,
      note: "Garmin is not connected for this account. Uploading a FIT file still works.",
    });
  }
  return json({ mode, result }, pullStatus(result));
}
