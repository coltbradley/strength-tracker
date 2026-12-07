// The owner's Garmin pull, run on the Mac mini (decisions.md 2026-12-07).
//
//   scripts/garmin-mac/run.sh                      hourly pull (launchd)
//   scripts/garmin-mac/run.sh backfill             all the history Garmin has
//   scripts/garmin-mac/run.sh backfill --since 2019-01-01
//
// It runs endurance-sync's own runGarmin (ingest.ts) against remoteTarget: the
// Garmin key and the cached 24-hour bearer come from this Mac's Keychain, and
// everything that touches the database goes through endurance-sync's /mac
// routes as this device, where it is parsed, validated and written. No
// service-role key, no database password, and no Supabase session on this Mac.
//
// Output is one JSON line per event (launchd appends it to
// ~/Library/Logs/strength-tracker/garmin-pull.log): counts, statuses and error
// text only. Never a key, token, bearer or request body.
import { GarminClient, mintToken } from "../../supabase/functions/endurance-sync/garmin.ts";
import { type GarminRunResult, type RunLimits, runGarmin } from "../../supabase/functions/endurance-sync/ingest.ts";
import { INGEST_TOKEN_RE } from "../../supabase/functions/endurance-sync/mac.ts";
import { remoteTarget } from "../../supabase/functions/endurance-sync/remote_target.ts";
import { INGEST_TOKEN_SERVICE, keychainSecrets, readItem } from "./keychain.ts";

export const DEFAULT_FUNCTION_URL = "https://idjjdmtgchcpwqmtkoza.supabase.co/functions/v1/endurance-sync";
const LOCK_STALE_MS = 12 * 3_600_000;
const DAY_MS = 86_400_000;

/** The backfill's reach per pass: far beyond the server's 400 days and 25 downloads. */
export const BACKFILL_LIMITS: Required<RunLimits> = {
  floorDays: 0, // set from --since
  maxDownloads: 300,
  maxListPages: 200,
  wellnessDaysPerRun: 400,
  wellnessBudgetMs: 45 * 60_000,
  weightChunkDays: 365,
};

function log(fields: Record<string, unknown>): void {
  console.log(JSON.stringify({ ts: new Date().toISOString(), fn: "garmin-mac-pull", ...fields }));
}

function lockPath(): string {
  const home = Deno.env.get("HOME");
  if (!home) throw new Error("HOME is not set");
  return `${home}/Library/Application Support/strength-tracker/garmin-pull.lock`;
}

/** One run at a time: the hourly job and a wake can fire together, and a backfill runs for hours. */
async function withLock<T>(fn: () => Promise<T>): Promise<T | "locked"> {
  const path = lockPath();
  await Deno.mkdir(path.slice(0, path.lastIndexOf("/")), { recursive: true });
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const f = await Deno.open(path, { createNew: true, write: true });
      await f.write(new TextEncoder().encode(`${Deno.pid} ${new Date().toISOString()}\n`));
      f.close();
      try {
        return await fn();
      } finally {
        await Deno.remove(path).catch(() => {});
      }
    } catch (e) {
      if (!(e instanceof Deno.errors.AlreadyExists)) throw e;
      const st = await Deno.stat(path).catch(() => null);
      if (st?.mtime && Date.now() - st.mtime.getTime() > LOCK_STALE_MS) {
        await Deno.remove(path).catch(() => {});
        continue;
      }
      return "locked";
    }
  }
  return "locked";
}

interface Args {
  mode: "pull" | "backfill";
  since: string | null;
  maxPasses: number;
}

export function parseArgs(argv: string[]): Args {
  const a: Args = { mode: "pull", since: null, maxPasses: 40 };
  for (let i = 0; i < argv.length; i++) {
    const x = argv[i];
    if (x === "pull" || x === "backfill") a.mode = x;
    else if (x === "--since") {
      const v = argv[++i];
      if (!/^\d{4}-\d{2}-\d{2}$/.test(v ?? "")) throw new Error("--since takes YYYY-MM-DD");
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

/** Work a backfill still has queued after a pass, read from the run's own result. */
function stillPending(r: GarminRunResult): boolean {
  return (r.activities?.deferred ?? 0) > 0 || r.status === "failed";
}

export async function main(argv: string[]): Promise<number> {
  const args = parseArgs(argv);
  const functionUrl = Deno.env.get("STRENGTH_FUNCTION_URL") ?? DEFAULT_FUNCTION_URL;
  const ingestToken = await readItem(INGEST_TOKEN_SERVICE);
  if (!ingestToken || !INGEST_TOKEN_RE.test(ingestToken)) {
    log({ event: "not_registered", error: `No ingest token in Keychain item ${INGEST_TOKEN_SERVICE}; run scripts/garmin-mac/register.sh.` });
    return 2;
  }
  const target = remoteTarget({ functionUrl, ingestToken, fetchFn: (i, init) => fetch(i, init), secrets: keychainSecrets });
  const deps = { fetchFn: (i: string, init?: RequestInit) => fetch(i, init), now: () => new Date() };

  const outcome = await withLock(async () => {
    if (args.mode === "pull") {
      const r = await runGarmin(target, deps);
      log({ event: "pull", result: r });
      return r.status === "ok" || r.status === "not_connected" || r.status === "disabled" ? 0 : 1;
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
    const floorDays = Math.ceil((Date.now() - Date.parse(`${since}T00:00:00Z`)) / DAY_MS) + 1;
    log({ event: "backfill_start", since, floor_days: floorDays });
    let code = 1;
    for (let pass = 1; pass <= args.maxPasses; pass++) {
      // `since` on the first pass only: it saves each stage's pending start
      // (activities_pending_from, wellness_backfill_next, weight_pending_from)
      // and later passes resume from those instead of re-listing everything.
      const r = await runGarmin(target, deps, {
        ...(pass === 1 ? { since: new Date(`${since}T00:00:00Z`) } : {}),
        limits: { ...BACKFILL_LIMITS, floorDays },
      });
      log({ event: "backfill_pass", pass, result: r });
      if (r.status !== "ok" && r.status !== "failed") return 1; // not connected, disabled
      const progress = await target.readProgress();
      if (!stillPending(r) && progress.activities_pending_from === null && progress.wellness_backfill_next === null &&
        progress.weight_pending_from === null) {
        code = 0;
        break;
      }
      // Garmin's outage or rate limit: back off before the next pass. A refusal
      // that waiting will not fix ends the backfill instead of hammering.
      if (r.status === "failed" && r.retryable === false && (r.activities?.deferred ?? 0) === 0) return 1;
      if (r.status === "failed") await new Promise((res) => setTimeout(res, 60_000));
    }
    log({ event: "backfill_done", since, complete: code === 0 });
    return code;
  });
  if (outcome === "locked") {
    log({ event: "skipped", note: "another pull holds the lock" });
    return 0;
  }
  return outcome;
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
