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
//   POST /mac, /mac/file
//                   the owner's Mac pull (mac.ts): an ingest device token,
//                   not a JWT, and only for a connection whose pull_mode is mac.
//
// /poll, /backfill and /upload are charged against the athlete's daily budget
// (budget.ts, ST-141) before a body is read, parsed or stored; over it is 429
// with a Retry-After. /sweep and /mac are not athletes' requests and never
// touch it.
//
// "Nothing connected" is 200, a state of this deployment rather than an
// error: the strength app must not notice whether endurance is set up at all.
import { type BudgetGate, openBudget, type SyncBudget } from "./budget.ts";
import { type GarminDeps, type GarminRunResult, ingestUpload, type Store, syncGarmin, UPLOAD_MAX_BYTES } from "./ingest.ts";
import { ZipError } from "./zip.ts";
import { json, readBounded } from "./http.ts";
import { handleMac, isMacPath } from "./mac.ts";

export { json };

export interface HandlerDeps {
  store: Store;
  garmin: GarminDeps;
  resolveUser: (req: Request) => Promise<string | null>;
  /** null disables /sweep (503): an unset secret must never mean "open". */
  sweepSecret: string | null;
  /** The athlete's daily request and byte budget for the user routes. Required: no budget is not "unlimited". */
  budget: SyncBudget;
  log?: (fields: Record<string, unknown>) => void;
  /** Report an error that is OURS (the database), never Garmin saying no. */
  capture?: (e: unknown, tags: Record<string, string | undefined>) => Promise<void>;
  /** The upload pipeline; injected only by tests, to prove a refused upload never reaches a parser. */
  ingestUpload?: typeof ingestUpload;
}

const BACKFILL_MAX_DAYS = 400;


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


/** Multipart framing around a 25 MB file is small; this is its allowance. */
const MULTIPART_OVERHEAD = 64 * 1024;

async function readUpload(
  req: Request,
  gate: BudgetGate,
  budgetDown: (e: unknown) => Promise<Response>,
): Promise<{ name: string; bytes: Uint8Array } | Response> {
  const tooBig = () => json({ error: `Upload is over ${UPLOAD_MAX_BYTES} bytes.` }, 413);
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > UPLOAD_MAX_BYTES + MULTIPART_OVERHEAD) return tooBig();
  // A declared size over today's byte budget is refused before a byte is read.
  if (declared > 0) {
    const over = gate.precheckBytes(declared);
    if (over) return over;
  }
  const type = req.headers.get("content-type") ?? "";
  const multipart = type.startsWith("multipart/form-data");
  // Bounded BEFORE either parser runs.
  let body = await readBounded(req, multipart ? UPLOAD_MAX_BYTES + MULTIPART_OVERHEAD : UPLOAD_MAX_BYTES);
  if (body === null) return tooBig();
  // Charged on what arrived (a chunked or lying body included), still before
  // the multipart parser or any file parser runs.
  try {
    const over = await gate.chargeBytes(body.byteLength);
    if (over) return over;
  } catch (e) {
    return await budgetDown(e);
  }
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
  const path = new URL(req.url).pathname;
  // The owner's Mac pull: its own credential (an ingest device token), never a user JWT.
  if (isMacPath(path)) return await handleMac(req, path, deps.store, { log, capture: deps.capture });
  const mode = route(path);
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

  // The athlete's daily budget (ST-141): one request charged before any body
  // is read, parsed or stored. A store that cannot answer closes the route
  // (503, retryable), never opens it.
  const budgetDown = async (e: unknown): Promise<Response> => {
    await deps.capture?.(e, { stage: "budget", user_id: userId });
    return json({ error: "Could not check today's endurance sync budget. Try again shortly." }, 503);
  };
  const refusedByBudget = (res: Response): Response => {
    log({ mode, user_id: userId, ms: Date.now() - started, budget: "refused", status: res.status });
    return res;
  };
  let gate: BudgetGate;
  try {
    const opened = await openBudget(deps.budget, userId);
    if (opened instanceof Response) return refusedByBudget(opened);
    gate = opened;
  } catch (e) {
    return await budgetDown(e);
  }

  if (mode === "upload") {
    const got = await readUpload(req, gate, budgetDown);
    if (got instanceof Response) return got.status === 429 ? refusedByBudget(got) : got;
    if (got.bytes.length === 0) return json({ error: "Empty upload." }, 400);
    try {
      const results = await (deps.ingestUpload ?? ingestUpload)(deps.store, userId, got.name, got.bytes);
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
  if (result.status === "mac_pull") {
    return json({
      mode,
      result,
      note: "This Garmin connection is pulled by the owner's Mac (Garmin refuses the key from Supabase). Its last run is in integration_status.",
    });
  }
  if (result.status === "not_connected" || result.status === "disabled") {
    return json({
      mode,
      result,
      note: "Garmin is not connected for this account. Uploading a FIT file still works.",
    });
  }
  return json({ mode, result }, pullStatus(result));
}
