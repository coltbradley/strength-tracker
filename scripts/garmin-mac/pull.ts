// The owner's Garmin pull, run on the Mac mini (decisions.md 2026-12-07).
//
//   scripts/garmin-mac/run.sh                      hourly pull (launchd)
//   scripts/garmin-mac/run.sh --force              the same, even if the last run was told to wait
//   scripts/garmin-mac/run.sh backfill             all the history Garmin has
//   scripts/garmin-mac/run.sh backfill --since 2019-01-01
//   scripts/garmin-mac/run.sh routes               route geometry for every held activity (ST-178)
//   scripts/garmin-mac/run.sh routes --after <id>  resume from a logged cursor
//   scripts/garmin-mac/run.sh fields               which fitness fields Garmin gives this key: names, never values
//
// It runs endurance-sync's own runGarmin (ingest.ts) against remoteTarget: the
// Garmin key and the cached 24-hour bearer come from this Mac's Keychain, and
// everything that touches the database goes through endurance-sync's /mac
// routes as this device, where it is parsed, validated and written. No
// service-role key, no database password, and no Supabase session on this Mac.
//
// Output is one JSON line per event (launchd appends it to
// ~/Library/Logs/strength-tracker/garmin-pull.log; a run started by hand prints
// to its terminal): counts, statuses and error text only. Never a key, token,
// bearer or request body.
//
// One run at a time (lock.ts, ST-142): a run that finds a live holder logs one
// `skipped` line naming it and exits 0; a dead holder's lock is taken over and
// logged as `lock_taken_over`.
import { GarminClient, keyFingerprint, mintToken, tokenUsable } from "../../supabase/functions/endurance-sync/garmin.ts";
import {
  type GarminDeps,
  type GarminRunResult,
  type GarminTarget,
  type RunLimits,
  runGarmin,
  scheduledSkip,
} from "../../supabase/functions/endurance-sync/ingest.ts";
import { EARLIEST_DAY, INGEST_TOKEN_RE } from "../../supabase/functions/endurance-sync/mac.ts";
import { type RouteBackfillTarget, remoteTarget } from "../../supabase/functions/endurance-sync/remote_target.ts";
import { fieldReport } from "./fields.ts";
import { INGEST_TOKEN_SERVICE, keychainSecrets, readItem } from "./keychain.ts";
import { withLock } from "./lock.ts";

export const DEFAULT_FUNCTION_URL = "https://idjjdmtgchcpwqmtkoza.supabase.co/functions/v1/endurance-sync";
const DAY_MS = 86_400_000;

/**
 * The backfill's reach per pass: far beyond the server's 400 days and 25
 * downloads, and deadlines to match (BE-076): a pass is bounded, but never by
 * an edge worker's 150 s.
 */
export const BACKFILL_LIMITS: Required<RunLimits> = {
  floorDays: 0, // set from --since
  maxDownloads: 300,
  maxListPages: 200,
  wellnessDaysPerRun: 400,
  wellnessBudgetMs: 45 * 60_000,
  weightChunkDays: 365,
  runBudgetMs: 150 * 60_000,
  activityBudgetMs: 60 * 60_000,
  weightBudgetMs: 15 * 60_000,
};

/**
 * The hourly pull: the server's per-run reach (25 downloads, 30 wellness days)
 * with deadlines a Mac can afford, so a hanging Garmin ends a run well inside
 * the hour instead of holding the lock (BE-076). Downloads here also cross to
 * /mac/file, which the server's 40 s activity deadline is not sized for.
 */
export const PULL_LIMITS: RunLimits = {
  runBudgetMs: 15 * 60_000,
  activityBudgetMs: 10 * 60_000,
  weightBudgetMs: 2 * 60_000,
};

function log(fields: Record<string, unknown>): void {
  console.log(JSON.stringify({ ts: new Date().toISOString(), fn: "garmin-mac-pull", ...fields }));
}

/** Under the one directory run.sh lets Deno read and write. */
function lockPath(): string {
  const home = Deno.env.get("HOME");
  if (!home) throw new Error("HOME is not set");
  return `${home}/Library/Application Support/strength-tracker/garmin-pull.lock`;
}

interface Args {
  mode: "pull" | "backfill" | "routes" | "fields";
  since: string | null;
  maxPasses: number;
  /** routes: resume after this activity id (a page's logged `next`). */
  after: string | null;
  /** pull: ask Garmin even with a key it rejected or before its Retry-After. */
  force: boolean;
}

const ACTIVITY_ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/**
 * `--since` is a real day the /mac routes accept: from EARLIEST_DAY through
 * tomorrow in UTC (a local day can run ahead of UTC). Anything else is
 * refused here rather than as a status write the server turns down (BE-079).
 */
export function parseArgs(argv: string[], now = new Date()): Args {
  const a: Args = { mode: "pull", since: null, maxPasses: 40, after: null, force: false };
  for (let i = 0; i < argv.length; i++) {
    const x = argv[i];
    if (x === "pull" || x === "backfill" || x === "routes" || x === "fields") a.mode = x;
    else if (x === "--force") a.force = true;
    else if (x === "--after") {
      const v = argv[++i];
      if (!ACTIVITY_ID_RE.test(v ?? "")) throw new Error("--after takes an activity id (a lowercase uuid, as a routes_page line logs it)");
      a.after = v;
    } else if (x === "--since") {
      const v = argv[++i];
      if (!/^\d{4}-\d{2}-\d{2}$/.test(v ?? "")) throw new Error("--since takes YYYY-MM-DD");
      const ms = Date.parse(`${v}T00:00:00Z`);
      if (Number.isNaN(ms) || new Date(ms).toISOString().slice(0, 10) !== v) throw new Error(`--since ${v} is not a calendar day`);
      const latest = new Date(now.getTime() + DAY_MS).toISOString().slice(0, 10);
      if (v < EARLIEST_DAY || v > latest) throw new Error(`--since must be between ${EARLIEST_DAY} and ${latest}`);
      a.since = v;
    } else if (x === "--max-passes") a.maxPasses = Math.max(1, Number(argv[++i]) || 1);
    else throw new Error(`unknown argument ${x}`);
  }
  return a;
}

/**
 * The oldest activity Garmin lists, read-only: where "all the history" begins.
 * Wellness and weight start there too (no watch, no wellness).
 */
async function oldestActivityDay(key: string): Promise<string | null> {
  const t = await mintToken(key, fetch);
  await keychainSecrets.saveBearer(t);
  const c = new GarminClient(t.token, fetch);
  let oldest: string | null = null;
  const end = new Date(Date.now() + DAY_MS).toISOString().slice(0, 10);
  for (let page = 0; page < 500; page++) {
    const rows = await c.listActivities(page * 100, 100, "2000-01-01", end);
    for (const r of rows) {
      const d = typeof r.startTimeGMT === "string" ? r.startTimeGMT.slice(0, 10) : null;
      if (d && (oldest === null || d < oldest)) oldest = d;
    }
    if (rows.length < 100) break;
  }
  return oldest;
}

/**
 * Work a backfill still has queued after a pass, read from the run's own
 * result. An activity with no original file (activities.no_file, #162) or an
 * original that is not a FIT (activities.non_fit_file: a GPX or TCX import) is
 * not queued work: its summary is held and nothing retries it but a later
 * listing. A partial pass (its data saved, a status write not, BE-077) is
 * queued work like a failed one: the next pass repeats the bookkeeping.
 */
function stillPending(r: GarminRunResult): boolean {
  return (r.activities?.deferred ?? 0) > 0 || (r.activities?.list_capped ?? false) || r.status === "failed" ||
    r.status === "partial";
}

export interface BackfillOptions {
  /** First day of the history asked for (YYYY-MM-DD). */
  since: string;
  maxPasses: number;
  /** True once another run has taken this run's lock over (lock.ts). */
  lost: () => boolean;
  /** Default BACKFILL_LIMITS; floorDays is always set from `since`. */
  limits?: Required<RunLimits>;
  /** The pause after a failed pass (default a real timer). */
  wait?: (ms: number) => Promise<void>;
}

/**
 * Pass after pass of runGarmin until no stage has work queued. Returns the
 * exit code: 0 once every stage is through, 1 when it stopped with work left.
 */
export async function backfill(target: GarminTarget, deps: GarminDeps, o: BackfillOptions): Promise<number> {
  const log = deps.log ?? (() => {});
  const wait = o.wait ?? ((ms: number) => new Promise<void>((res) => setTimeout(res, ms)));
  const floorDays = Math.ceil((deps.now().getTime() - Date.parse(`${o.since}T00:00:00Z`)) / DAY_MS) + 1;
  log({ event: "backfill_start", since: o.since, floor_days: floorDays });
  let code = 1;
  let pendingBefore: string | null | undefined; // unknown until a pass has run
  for (let pass = 1; pass <= o.maxPasses; pass++) {
    // This run's heartbeat stopped long enough for another run to take the
    // lock (lock.ts). That run carries on from the saved progress; stop here
    // rather than pull alongside it.
    if (o.lost()) {
      log({ event: "backfill_stopped", pass, note: "another run took the lock over; it resumes from saved progress" });
      return 1;
    }
    // `since` on the first pass only: it saves each stage's pending start
    // (activities_pending_from, wellness_backfill_next, weight_pending_from)
    // and later passes resume from those instead of re-listing everything.
    const r = await runGarmin(target, deps, {
      ...(pass === 1 ? { since: new Date(`${o.since}T00:00:00Z`) } : {}),
      limits: { ...(o.limits ?? BACKFILL_LIMITS), floorDays },
    });
    log({ event: "backfill_pass", pass, result: r });
    if (r.status !== "ok" && r.status !== "failed" && r.status !== "partial") return 1; // not connected, disabled
    const progress = await target.readProgress();
    if (!stillPending(r) && progress.activities_pending_from === null && progress.wellness_backfill_next === null &&
      progress.weight_pending_from === null) {
      code = 0;
      break;
    }
    // A capped activity list resumes from activities_pending_from: queued
    // work while that start moves. If it did not, the pass's first window
    // alone holds more than its pages can list, and another pass stops there too.
    const listingMoved = (r.activities?.list_capped ?? false) && progress.activities_pending_from !== pendingBefore;
    pendingBefore = progress.activities_pending_from;
    // Garmin's outage or rate limit: back off before the next pass. A refusal
    // that waiting will not fix ends the backfill instead of hammering.
    if (r.status === "failed" && r.retryable === false && (r.activities?.deferred ?? 0) === 0 && !listingMoved) return 1;
    // A partial pass is our side failing to write status: back off like an outage.
    if (r.status === "failed" || r.status === "partial") await wait(60_000);
  }
  log({ event: "backfill_done", since: o.since, complete: code === 0 });
  return code;
}

/** Activities per /mac routes page: each is a Storage read and a decode on the server. */
export const ROUTE_PAGE = 10;

export interface RouteBackfillOptions {
  /** Resume after this activity id; null starts from the first. */
  after: string | null;
  limit?: number;
  /** Stop after this many pages (default: until the last). */
  maxPages?: number;
}

/**
 * The route backfill (ST-178): /mac `routes` pages until the last, logging
 * each page's counts and its cursor, so a run stopped part-way resumes with
 * `--after <next>` (or from the start: a current route is skipped without a
 * download). Returns the exit code: 0 when every activity has its route or
 * honestly has none, 1 when any failed or the run stopped early.
 */
export async function routeBackfill(
  target: RouteBackfillTarget,
  log: (fields: Record<string, unknown>) => void,
  o: RouteBackfillOptions,
): Promise<number> {
  const totals = { checked: 0, stored: 0, none: 0, unchanged: 0, failed: 0 };
  let after = o.after;
  log({ event: "routes_start", after });
  for (let page = 1; o.maxPages === undefined || page <= o.maxPages; page++) {
    let r;
    try {
      r = await target.backfillRoutes(after, o.limit ?? ROUTE_PAGE);
    } catch (e) {
      log({ event: "routes_stopped", after, error: e instanceof Error ? e.message.slice(0, 300) : "unknown", resume: after });
      return 1;
    }
    totals.checked += r.checked;
    totals.stored += r.stored;
    totals.none += r.none;
    totals.unchanged += r.unchanged;
    totals.failed += r.failed.length;
    log({ event: "routes_page", page, after, ...r });
    if (r.next === null) {
      log({ event: "routes_done", ...totals });
      return totals.failed === 0 ? 0 : 1;
    }
    if (r.next === after) {
      log({ event: "routes_stopped", after, error: "the page did not move", resume: after });
      return 1;
    }
    after = r.next;
  }
  log({ event: "routes_paused", ...totals, resume: after });
  return 1;
}

/**
 * The hourly pull. Unless forced, it stops on the sweep's own rule first
 * (scheduledSkip): the key Garmin last rejected is not sent again every hour,
 * and a Retry-After is waited out. The server keeps the marks; the key is here.
 */
export async function hourlyPull(target: GarminTarget, deps: GarminDeps, force: boolean): Promise<GarminRunResult> {
  if (!force) {
    const conn = await target.connection();
    // A server that predates `hold` sends none: pull as before.
    if (conn?.enabled && conn.hold && conn.vaultSecret !== null) {
      const name = conn.vaultSecret;
      const skipped = await scheduledSkip(conn.hold, () => target.readSecret(name), deps.now(), deps.base);
      if (skipped) return { status: "skipped", skipped, key_expires_at: conn.keyExpiresAt };
    }
  }
  return await runGarmin(target, deps, { limits: PULL_LIMITS });
}

/** Asks Garmin only, so it needs no ingest token and no lock. A bearer still good is used again. */
async function fields(): Promise<number> {
  const key = await keychainSecrets.garminKey();
  if (!key) {
    log({ event: "fields", error: "No Garmin key in the Keychain." });
    return 2;
  }
  let bearer = await keychainSecrets.readBearer();
  if (!tokenUsable(bearer, await keyFingerprint(key), Date.now() / 1000)) {
    bearer = await mintToken(key, fetch);
    await keychainSecrets.saveBearer(bearer);
  }
  const reports = await fieldReport(new GarminClient(bearer!.token, (i, init) => fetch(i, init)));
  for (const r of reports) log({ event: "fields", ...r });
  return reports.every((r) => r.answer === "ok") ? 0 : 1;
}

export async function main(argv: string[]): Promise<number> {
  const args = parseArgs(argv);
  if (args.mode === "fields") return await fields();
  const functionUrl = Deno.env.get("STRENGTH_FUNCTION_URL") ?? DEFAULT_FUNCTION_URL;
  const ingestToken = await readItem(INGEST_TOKEN_SERVICE);
  if (!ingestToken || !INGEST_TOKEN_RE.test(ingestToken)) {
    log({ event: "not_registered", error: `No ingest token in Keychain item ${INGEST_TOKEN_SERVICE}; run scripts/garmin-mac/register.sh.` });
    return 2;
  }
  const target = remoteTarget({ functionUrl, ingestToken, fetchFn: (i, init) => fetch(i, init), secrets: keychainSecrets });
  const deps = { fetchFn: (i: string, init?: RequestInit) => fetch(i, init), now: () => new Date(), log };

  // Routes call no Garmin and every write is an idempotent upsert on the
  // server, so they need no lock: they may run beside the hourly pull.
  if (args.mode === "routes") return await routeBackfill(target, log, { after: args.after });

  const outcome = await withLock({ path: lockPath(), mode: args.mode, log }, async (lock) => {
    if (args.mode === "pull") {
      const r = await hourlyPull(target, deps, args.force);
      log({ event: "pull", result: r });
      return r.status === "ok" || r.status === "not_connected" || r.status === "disabled" || r.status === "skipped" ? 0 : 1;
    }

    let since = args.since;
    if (!since) {
      const key = await keychainSecrets.garminKey();
      if (!key) {
        log({ event: "backfill", error: "No Garmin key in the Keychain." });
        return 2;
      }
      since = await oldestActivityDay(key);
      if (!since) {
        log({ event: "backfill", note: "Garmin lists no activities; nothing to backfill." });
        return 0;
      }
    }
    return await backfill(target, deps, { since, maxPasses: args.maxPasses, lost: () => lock.lost });
  });
  // A skip is logged by withLock, with the holder's PID, start and heartbeat age.
  return outcome.ran ? outcome.value : 0;
}

if (import.meta.main) {
  try {
    Deno.exit(await main(Deno.args));
  } catch (e) {
    // Messages only: no stack (it can quote arguments), never a body.
    log({ event: "crashed", error: e instanceof Error ? `${e.name}: ${e.message}`.slice(0, 500) : "unknown" });
    Deno.exit(1);
  }
}
