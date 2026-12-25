// A per-athlete daily budget for endurance-sync's user routes (ST-141, audit
// D-5): /upload, /plan-files, /poll and /backfill.
//
// Any signed-in account can call them, and each costs storage, database rows
// and parse CPU on the deployment's bill. So each athlete gets a daily
// allowance: a count of requests across the three routes together, and the
// bytes their uploads may send. The day is the athlete's own (app_tz, the
// same zone every SQL view buckets their calendar by), so it resets at their
// midnight, not UTC's.
//
// Charged BEFORE anything is parsed or stored:
//   1. one request, before the body is read. A refused request adds nothing,
//      so calling past the limit grows no counter;
//   2. for an upload, the bytes received, after the bounded read and before
//      the multipart parser or any FIT, GPX, TCX or ZIP parser runs.
// Each charge is one atomic statement (charge_endurance_sync_budget,
// 20261209110000), so two requests at once cannot both pass a
// count-then-write check.
//
// Not charged, and never consulted: /sweep (the server's hourly cron, its own
// secret) and /mac (the owner's Mac pull, its own ingest token). Neither is an
// athlete's request, and the Mac's backfill makes thousands of calls a day.
import { json } from "./http.ts";

export interface BudgetLimits {
  /** Requests a day across /upload, /plan-files, /poll and /backfill. */
  requests: number;
  /** Bytes a day that /upload and /plan-files may receive (the request body as sent). */
  bytes: number;
}

/** What the athlete has used today, after this charge when it was accepted. */
export interface BudgetUsage {
  ok: boolean;
  requests: number;
  bytes: number;
}

export interface BudgetStore {
  /** The athlete's zone: app_tz(user_id), which always answers (UTC at worst). */
  userTz(userId: string): Promise<string>;
  /**
   * Add `add` to (user, day) only if the totals stay within `limits`; one
   * atomic statement. Refused: nothing is added and `ok` is false.
   */
  charge(userId: string, day: string, add: { requests: number; bytes: number }, limits: BudgetLimits): Promise<BudgetUsage>;
}

export interface SyncBudget {
  store: BudgetStore;
  limits: BudgetLimits;
  now: () => Date;
}

/** Two hundred calls a day: a native app polling on open and a backlog of single-file uploads. */
export const DEFAULT_DAILY_REQUESTS = 200;
/** 256 MiB a day: ten full-size (25 MiB) uploads with their multipart framing. */
export const DEFAULT_DAILY_BYTES = 256 * 1024 * 1024;

const INT4_MAX = 2_147_483_647;

/** A non-negative whole number from the environment, or the default when unset or malformed. */
function envCount(raw: string | undefined, fallback: number, max: number): number {
  if (raw === undefined || !/^\s*\d+\s*$/.test(raw)) return fallback;
  const n = Number(raw.trim());
  return Number.isSafeInteger(n) ? Math.min(n, max) : fallback;
}

/**
 * ENDURANCE_SYNC_DAILY_REQUESTS and ENDURANCE_SYNC_DAILY_BYTES, each defaulting
 * when unset or not a whole number. Zero is honoured: it closes that route set
 * for everyone until it is raised.
 */
export function budgetLimitsFromEnv(get: (name: string) => string | undefined): BudgetLimits {
  return {
    requests: envCount(get("ENDURANCE_SYNC_DAILY_REQUESTS"), DEFAULT_DAILY_REQUESTS, INT4_MAX),
    bytes: envCount(get("ENDURANCE_SYNC_DAILY_BYTES"), DEFAULT_DAILY_BYTES, Number.MAX_SAFE_INTEGER),
  };
}

function dayFormatter(tz: string): Intl.DateTimeFormat {
  try {
    return new Intl.DateTimeFormat("en-US", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" });
  } catch {
    // A zone Postgres knows and ICU does not. The budget day is only a
    // counter's key, so UTC is a safe bucket; a refused request would not be.
    return new Intl.DateTimeFormat("en-US", { timeZone: "UTC", year: "numeric", month: "2-digit", day: "2-digit" });
  }
}

function formatDay(f: Intl.DateTimeFormat, at: Date): string {
  const parts = f.formatToParts(at);
  const get = (type: string) => parts.find((p) => p.type === type)?.value ?? "";
  return `${get("year").padStart(4, "0")}-${get("month")}-${get("day")}`;
}

/** The calendar day `at` falls on in `tz`, as YYYY-MM-DD: Postgres `(at at time zone tz)::date`. */
export function localDay(at: Date, tz: string): string {
  return formatDay(dayFormatter(tz), at);
}

/**
 * Whole seconds from `at` until the athlete's next local day begins: the
 * Retry-After for a refused request. Found by bisection on the day itself, so
 * a DST change, a midnight that does not exist or a skipped day are all right
 * without any offset arithmetic. A local day is never longer than 26 hours.
 */
export function secondsUntilNextDay(at: Date, tz: string): number {
  const f = dayFormatter(tz);
  const today = formatDay(f, at);
  // To the millisecond (27 steps), so hi is the new day's first instant.
  let lo = at.getTime();
  let hi = lo + 26 * 3_600_000;
  while (hi - lo > 1) {
    const mid = lo + Math.floor((hi - lo) / 2);
    if (formatDay(f, new Date(mid)) === today) lo = mid;
    else hi = mid;
  }
  return Math.max(1, Math.ceil((hi - at.getTime()) / 1_000));
}

const MIB = 1024 * 1024;
const mib = (n: number) => `${(n / MIB).toFixed(1)} MB`;

function refused(reason: string, tz: string, at: Date, usage: BudgetUsage, limits: BudgetLimits): Response {
  const retryAfter = secondsUntilNextDay(at, tz);
  const res = json({
    error: reason,
    budget: { day: localDay(at, tz), time_zone: tz, used: { requests: usage.requests, bytes: usage.bytes }, limits },
    retry_after_seconds: retryAfter,
  }, 429);
  res.headers.set("retry-after", String(retryAfter));
  return res;
}

/** A request already counted against today's budget; an upload charges its bytes through it. */
export interface BudgetGate {
  /**
   * Before reading a body: the 413 or 429 a body of `declared` bytes would
   * get, judged on what was used as of the request charge, or null. Saves
   * reading 25 MB only to refuse it; `chargeBytes` still decides.
   */
  precheckBytes(declared: number): Response | null;
  /** Charge the bytes an upload sent. null when accepted, else the 413 or 429 to return. */
  chargeBytes(n: number): Promise<Response | null>;
}

/**
 * Charge one request for `userId` today. A Response (429) when the day's
 * requests are used up; otherwise the gate an upload charges its bytes on.
 * Errors from the store propagate: the caller answers 503, never "open".
 */
export async function openBudget(budget: SyncBudget, userId: string): Promise<BudgetGate | Response> {
  const at = budget.now();
  const tz = await budget.store.userTz(userId);
  const day = localDay(at, tz);
  const { limits } = budget;
  const first = await budget.store.charge(userId, day, { requests: 1, bytes: 0 }, limits);
  if (!first.ok) {
    return refused(
      `Daily limit reached: ${limits.requests} endurance sync requests a day (uploads, polls and backfills together). ` +
        "It resets at midnight in your time zone.",
      tz, at, first, limits,
    );
  }
  const overBytes = (n: number, usage: BudgetUsage): Response => {
    if (n > limits.bytes) {
      // Never fits in any day: no Retry-After, which would promise it would.
      return json({
        error: `This upload is ${mib(n)}, more than the ${mib(limits.bytes)} a day allows. Split it into smaller files.`,
        budget: { limits },
      }, 413);
    }
    return refused(
      `Daily upload limit reached: ${mib(limits.bytes)} a day, ${mib(usage.bytes)} used, and this upload is ${mib(n)}. ` +
        "It resets at midnight in your time zone.",
      tz, at, usage, limits,
    );
  };
  return {
    precheckBytes(declared: number): Response | null {
      return first.bytes + declared > limits.bytes ? overBytes(declared, first) : null;
    },
    async chargeBytes(n: number): Promise<Response | null> {
      if (n === 0) return null;
      if (n > limits.bytes) return overBytes(n, first);
      const got = await budget.store.charge(userId, day, { requests: 0, bytes: n }, limits);
      return got.ok ? null : overBytes(n, got);
    },
  };
}
