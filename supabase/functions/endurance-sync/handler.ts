// Routing for endurance-sync, with every dependency injected so the whole
// request path is tested without Supabase or Garmin (sync.test.ts,
// hardening.test.ts).
//
//   POST /sweep     the hourly cron (run_endurance_sweep). Authenticated by
//                   x-sweep-secret, not a user JWT: the cron has none. Pulls
//                   every enabled Garmin connection, at most four at once,
//                   one user's failure or hang never touching another's.
//   POST /poll      the signed-in user's own pull, from their newest row. No
//                   body, or an empty JSON object.
//   POST /backfill  the same from a given date ({"since": "2026-01-01"}), at
//                   most 400 days back; no `since` is those 400 days.
//   POST /upload    the signed-in user's own FIT, GPX, TCX or ZIP of them.
//   POST /plan-files  a running coach's FIT workouts, or a ZIP of them, read
//                   and answered, never stored (plan_file.ts, ST-53).
//   POST /connection  {"enabled": true|false}: the signed-in user pauses or
//                   resumes their own connection.
//   POST /disconnect  the signed-in user ends it: no pull, bearer or device
//                   survives. Their activities stay.
//   POST /phone     {"label", "token_sha256"}: the signed-in user makes this
//                   iPhone the one device that pulls their Garmin.
//   POST /mac, /mac/file
//                   the owner's Mac or iPhone pull (mac.ts): an ingest device
//                   token, not a JWT, and only for a connection whose pull_mode
//                   names that kind of device.
//
// Any other path is 404, whatever the method; a known one with another method
// is 405 (BE-078). GET /health is answered in index.ts.
//
// /connection and /disconnect are never budgeted: stopping must always work.
// /poll, /backfill, /upload, /plan-files and /phone are charged against the athlete's daily budget
// (budget.ts, ST-141) before a body is read, parsed or stored; over it is 429
// with a Retry-After. /sweep and /mac are not athletes' requests and never
// touch it. A /poll or /backfill body is then read to 4 KiB and validated
// before any Garmin work (BE-078, BE-079), and the run takes the athlete's
// slot first: one server run per athlete at a time, another at once is 429.
//
// "Nothing connected" is 200, a state of this deployment rather than an
// error: the strength app must not notice whether endurance is set up at all.
import { type BudgetGate, openBudget, type SyncBudget } from "./budget.ts";
import {
  FLOOR_DAYS,
  type GarminDeps,
  type GarminRunResult,
  ingestUpload,
  RUN_LEASE_MS,
  type RunLimits,
  type Store,
  syncGarmin,
  UPLOAD_MAX_BYTES,
  UPLOAD_MAX_FILES,
  uploadedFiles,
} from "./ingest.ts";
import { ZipError } from "./zip.ts";
import { json, readBounded } from "./http.ts";
import { isFit } from "./parse.ts";
import { readPlanFiles } from "./plan_file.ts";
import { handleMac } from "./mac.ts";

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
  /**
   * Tunables of the server's runs (/sweep, /poll, /backfill), the stage and
   * run deadlines above all (BE-076). Unset is ingest.ts's server defaults;
   * tests narrow them.
   */
  runLimits?: RunLimits;
}

/** Athletes the sweep runs at once: a hung one holds one lane, never the rest (BE-076). */
export const SWEEP_CONCURRENCY = 4;
/** What /poll and /backfill may send: a small JSON object, or nothing (BE-078). */
export const OPTIONS_MAX_BYTES = 4 * 1024;
const DAY_MS = 86_400_000;

/** Constant-time over the longer length, so a wrong secret's length leaks nothing. */
export function secretsEqual(a: string, b: string): boolean {
  const ea = new TextEncoder().encode(a);
  const eb = new TextEncoder().encode(b);
  let diff = ea.length ^ eb.length;
  for (let i = 0; i < Math.max(ea.length, eb.length); i++) diff |= (ea[i] ?? 0) ^ (eb[i] ?? 0);
  return diff === 0;
}

export type Route = "sweep" | "poll" | "backfill" | "upload" | "plan-files" | "connection" | "disconnect" | "phone" | "mac" | "mac/file";

/** The route a path names, or null: these are the only ones (BE-078). */
export function routeOf(path: string): Route | null {
  const m = /\/(sweep|poll|backfill|upload|plan-files|connection|disconnect|phone|mac\/file|mac)\/?$/.exec(path);
  return m ? (m[1] as Route) : null;
}

function pullStatus(r: GarminRunResult): number {
  // Partial: the data is saved, its status is not all written. Retryable,
  // and never a 200 a client could read as a full success (BE-077).
  if (r.status === "partial") return 503;
  if (r.status === "failed") return r.retryable ? 503 : 502;
  return 200;
}

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);

/**
 * A /poll or /backfill body, read to OPTIONS_MAX_BYTES (BE-078). Empty is no
 * options (a bodyless poll, curl's `-d '{}'`, whatever the content type);
 * anything else must be a UTF-8 JSON object. A 413 or 400 when it is not.
 */
async function readOptions(req: Request): Promise<Record<string, unknown> | Response> {
  const tooBig = () => json({ error: `The request body is over ${OPTIONS_MAX_BYTES} bytes.` }, 413);
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > OPTIONS_MAX_BYTES) return tooBig();
  const raw = await readBounded(req, OPTIONS_MAX_BYTES);
  if (raw === null) return tooBig();
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(raw);
  } catch {
    return json({ error: "The request body is not UTF-8 text." }, 400);
  }
  if (text.trim() === "") return {};
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    return json({ error: "The request body is not JSON." }, 400);
  }
  if (!isObj(parsed)) return json({ error: "The request body must be a JSON object." }, 400);
  return parsed;
}

const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const INSTANT_RE = /^(\d{4}-\d{2}-\d{2})T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,9})?)?(?:Z|[+-]\d{2}:\d{2})$/;
const isoDay = (ms: number) => new Date(ms).toISOString().slice(0, 10);
/** Date.parse rolls 2026-02-30 over into March; a real day survives the round trip. */
const realDay = (d: string) => {
  const ms = Date.parse(`${d}T00:00:00Z`);
  return !Number.isNaN(ms) && isoDay(ms) === d;
};

/**
 * The UTC days a /backfill `since` may fall on (BE-079): the server's reach
 * (FLOOR_DAYS) back, through tomorrow, since an athlete's local day can run
 * ahead of UTC (the bound the /mac validators use).
 */
export function backfillWindow(now: Date): { earliest: string; latest: string } {
  return { earliest: isoDay(now.getTime() - FLOOR_DAYS * DAY_MS), latest: isoDay(now.getTime() + DAY_MS) };
}

/**
 * A /backfill `since`: a YYYY-MM-DD day or an ISO 8601 instant with a zone, on
 * a real calendar day, its UTC day inside backfillWindow. Out of range is
 * refused, not clamped; inside the earliest day the start is clamped to the
 * instant FLOOR_DAYS ago, as runGarmin's floor is. A string is the refusal.
 */
export function parseSince(v: unknown, now: Date): Date | string {
  const form = 'since must be a day ("2026-01-01") or an ISO 8601 time with a zone ("2026-01-01T06:00:00Z").';
  if (typeof v !== "string" || v.length > 40) return form;
  const instant = INSTANT_RE.exec(v);
  if (!DAY_RE.test(v) && !instant) return form;
  const dayPart = instant ? instant[1] : v;
  if (!realDay(dayPart)) return `since ${dayPart} is not a calendar day.`;
  const ms = Date.parse(instant ? v : `${dayPart}T00:00:00Z`);
  if (Number.isNaN(ms)) return form;
  const { earliest, latest } = backfillWindow(now);
  const day = isoDay(ms);
  if (day < earliest || day > latest) {
    return `since must fall between ${earliest} and ${latest} (UTC days): the server reaches back ${FLOOR_DAYS} days. ` +
      "Older history can be uploaded as files.";
  }
  return new Date(Math.max(ms, now.getTime() - FLOOR_DAYS * DAY_MS));
}

const fieldList = (keys: string[]) => keys.slice(0, 5).map((k) => JSON.stringify(k.slice(0, 40))).join(", ");

/** /poll and /backfill options, checked before any Garmin work (BE-078, BE-079). */
function runOptions(mode: "poll" | "backfill", body: Record<string, unknown>, now: Date): { since?: Date } | Response {
  const keys = Object.keys(body);
  if (mode === "poll") {
    if (keys.length === 0) return {};
    return json({
      error: `/poll takes no fields (got ${fieldList(keys)}); to fetch from a date, POST /backfill {"since": "YYYY-MM-DD"}.`,
    }, 400);
  }
  const unknown = keys.filter((k) => k !== "since");
  if (unknown.length > 0) return json({ error: `/backfill takes only "since" (got ${fieldList(unknown)}).` }, 400);
  // No since: the server's whole reach, as docs/setup.md documents.
  if (!("since" in body)) return { since: new Date(now.getTime() - FLOOR_DAYS * DAY_MS) };
  const since = parseSince(body.since, now);
  if (typeof since === "string") return json({ error: since, window: backfillWindow(now) }, 400);
  return { since };
}

/** Sentry is best effort: a failing report never costs a result. */
async function report(deps: HandlerDeps, e: unknown, tags: Record<string, string | undefined>): Promise<void> {
  try {
    await deps.capture?.(e, tags);
  } catch {
    // best effort; the result and the log still say it
  }
}

/**
 * One athlete's sweep run. Never throws: an error of ours is captured and
 * kept on that athlete alone, and the status write recording it is checked,
 * never swallowed (BE-077).
 */
async function sweepOne(deps: HandlerDeps, u: string): Promise<GarminRunResult> {
  try {
    // `scheduled`: a key Garmin rejected is not asked about again until it changes.
    return await syncGarmin(deps.store, u, deps.garmin, { limits: deps.runLimits, claimLeaseMs: RUN_LEASE_MS, scheduled: true });
  } catch (e) {
    // Ours (the database), not Garmin's. Recorded where the owner can see
    // it, if the database lets us; never touches another user.
    const msg = e instanceof Error ? e.message : String(e);
    await report(deps, e, { stage: "sweep_user", user_id: u });
    const r: GarminRunResult = { status: "failed", errors: [msg], retryable: true };
    try {
      await deps.store.writeStatus(u, "garmin", {
        last_error: msg.slice(0, 500), last_error_at: new Date().toISOString(), last_error_retryable: true,
      });
    } catch (statusErr) {
      await report(deps, statusErr, { stage: "sweep_status", user_id: u });
      r.bookkeeping_errors = [`status (run outcome): ${statusErr instanceof Error ? statusErr.message : String(statusErr)}`.slice(0, 300)];
      r.status_saved = false;
    }
    return r;
  }
}

/** `work` over `items`, at most `limit` at once (a pool: a slow item holds one lane); results in `items` order. */
async function pooled<T, R>(items: T[], limit: number, work: (item: T) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length);
  let next = 0;
  const lane = async () => {
    while (next < items.length) {
      const i = next++;
      out[i] = await work(items[i]);
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, lane));
  return out;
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
  const path = new URL(req.url).pathname;
  // Known routes only (BE-078): a POST to anything else used to run a poll.
  const mode = routeOf(path);
  if (mode === null) return json({ error: "Not found" }, 404);
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const log = deps.log ?? ((f) => console.log(JSON.stringify({ fn: "endurance-sync", ...f })));
  // The owner's device pull: its own credential (an ingest device token), never a user JWT.
  if (mode === "mac" || mode === "mac/file") return await handleMac(req, path, deps.store, { log, capture: deps.capture });
  const started = Date.now();

  if (mode === "sweep") {
    if (!deps.sweepSecret) return json({ error: "Sweep is not configured." }, 503);
    if (!secretsEqual(req.headers.get("x-sweep-secret") ?? "", deps.sweepSecret)) {
      return json({ error: "Forbidden" }, 403);
    }
    const users = await deps.store.garminUsers();
    // Concurrently, a few at a time, each under its own run deadline: one
    // athlete's hanging Garmin delays no one else's result (BE-076).
    const runs = await pooled(users, SWEEP_CONCURRENCY, (u) => sweepOne(deps, u));
    const results: Record<string, GarminRunResult> = Object.fromEntries(users.map((u, i) => [u, runs[i]]));
    log({ mode, users: users.length, ms: Date.now() - started, results });
    return json({ mode, users: users.length, results });
  }

  const userId = await deps.resolveUser(req);
  if (!userId) return json({ error: "Sign in first" }, 401);

  if (mode === "connection" || mode === "disconnect") {
    const body = await readOptions(req);
    if (body instanceof Response) return body;
    const none = () => json({ error: "Garmin is not connected for this account." }, 409);
    if (mode === "disconnect") {
      if (Object.keys(body).length > 0) return json({ error: `/disconnect takes no fields (got ${fieldList(Object.keys(body))}).` }, 400);
      const done = await deps.store.disconnectGarmin(userId);
      log({ mode, user_id: userId, ms: Date.now() - started, done });
      return done ? json({ mode, disconnected: true, note: "Activities stay. The API key stays in Vault until the operator removes it." }) : none();
    }
    if (typeof body.enabled !== "boolean" || Object.keys(body).length !== 1) {
      return json({ error: '/connection takes exactly {"enabled": true} or {"enabled": false}.' }, 400);
    }
    const set = await deps.store.setGarminEnabled(userId, body.enabled);
    log({ mode, user_id: userId, ms: Date.now() - started, enabled: body.enabled, set });
    if (set === "not_connected") return none();
    if (set === "disconnected") return json({ error: "Garmin was disconnected. Connect it again to pull." }, 409);
    return json({ mode, enabled: body.enabled });
  }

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

  if (mode === "phone") {
    // The phone made the token and keeps it: only its hash comes here.
    const body = await readOptions(req);
    if (body instanceof Response) return body;
    const { label, token_sha256: hash } = body;
    if (
      Object.keys(body).length !== 2 || typeof hash !== "string" || !/^[0-9a-f]{64}$/.test(hash) ||
      typeof label !== "string" || !/^[A-Za-z0-9 ._-]{1,60}$/.test(label)
    ) {
      return json({ error: '/phone takes exactly {"label": "iPhone", "token_sha256": "<64 hex>"}.' }, 400);
    }
    const set = await deps.store.registerPhone(userId, label, hash);
    log({ mode, user_id: userId, ms: Date.now() - started, set });
    return set === "ok" ? json({ mode, registered: true }) : json({ error: "Garmin is not connected for this account." }, 409);
  }

  if (mode === "plan-files") {
    const got = await readUpload(req, gate, budgetDown);
    if (got instanceof Response) return got.status === 429 ? refusedByBudget(got) : got;
    if (got.bytes.length === 0) return json({ error: "Empty upload." }, 400);
    try {
      const all = await uploadedFiles(got.name, got.bytes);
      const fit = all.filter((f) => isFit(f.bytes));
      if (fit.length === 0) return json({ error: "No FIT workout file found." }, 422);
      if (fit.length > UPLOAD_MAX_FILES) return json({ error: `More than ${UPLOAD_MAX_FILES} workout files; split the archive.` }, 422);
      const results = readPlanFiles(fit);
      // Counts only: titles and notes are the coach's words.
      const read = results.filter((r) => r.status === "read").length;
      log({ mode, user_id: userId, ms: Date.now() - started, files: results.length, read });
      const sha = new Uint8Array(await crypto.subtle.digest("SHA-256", new Uint8Array(got.bytes)));
      const source_ref = [...sha].map((b) => b.toString(16).padStart(2, "0")).join("");
      return json({ mode, source_ref, results, skipped: all.length - fit.length }, read > 0 ? 200 : 422);
    } catch (e) {
      if (e instanceof ZipError) return json({ error: `Could not read the ZIP: ${e.message}` }, 422);
      throw e;
    }
  }

  if (mode === "upload") {
    const got = await readUpload(req, gate, budgetDown);
    if (got instanceof Response) return got.status === 429 ? refusedByBudget(got) : got;
    if (got.bytes.length === 0) return json({ error: "Empty upload." }, 400);
    try {
      const results = await (deps.ingestUpload ?? ingestUpload)(deps.store, userId, got.name, got.bytes, deps.capture);
      // A failed route (ST-178) never fails the upload: counted here, and the
      // route backfill derives it later.
      const routesFailed = results.filter((r) => r.route === "failed").length;
      log({ mode, user_id: userId, ms: Date.now() - started, files: results.length,
        statuses: results.map((r) => r.status), ...(routesFailed > 0 ? { routes_failed: routesFailed } : {}) });
      const anyOk = results.some((r) => r.status !== "rejected");
      return json({ mode, results }, anyOk ? 200 : 422);
    } catch (e) {
      if (e instanceof ZipError) return json({ error: `Could not read the ZIP: ${e.message}` }, 422);
      throw e;
    }
  }

  // /poll and /backfill: the body is bounded and validated, and an
  // out-of-range `since` refused, before the run claims its slot or calls
  // Garmin (BE-078, BE-079).
  const body = await readOptions(req);
  const opts = body instanceof Response ? body : runOptions(mode, body, deps.garmin.now());
  if (opts instanceof Response) {
    log({ mode, user_id: userId, ms: Date.now() - started, refused: opts.status });
    return opts;
  }
  const result = await syncGarmin(deps.store, userId, deps.garmin, {
    since: opts.since, limits: deps.runLimits, claimLeaseMs: RUN_LEASE_MS,
  });
  log({ mode, user_id: userId, ms: Date.now() - started, result });
  if (result.status === "busy") {
    // Another server run holds this athlete's slot; this one called no one.
    const retry = result.busy?.retry_after_s ?? Math.ceil(RUN_LEASE_MS / 1000);
    const res = json({
      mode,
      result,
      error: `A Garmin sync for this account started at ${result.busy?.since ?? "a moment ago"}, and one runs at a time. Try again in ${retry} s.`,
      retry_after_seconds: retry,
    }, 429);
    res.headers.set("retry-after", String(retry));
    return res;
  }
  if (result.status === "mac_pull") {
    return json({
      mode,
      result,
      note: "This Garmin connection is pulled by the owner's Mac (Garmin refuses the key from Supabase). Its last run is in integration_status.",
    });
  }
  if (result.status === "phone_pull") {
    return json({
      mode,
      result,
      note: "This Garmin connection is pulled by the owner's iPhone (Garmin refuses the key from Supabase). Its last run is in integration_status.",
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
