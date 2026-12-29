// Shared date logic. Two jobs:
//
// 1. Validation. Zod regexes catch shape, not reality: 2026-13-40 passes
//    YYYY-MM-DD and then surfaces as an opaque Postgres error. Validate the
//    calendar here and fail with a clean ToolError naming the parameter.
//
// 2. "Today". This MUST agree with the database, which buckets every calendar
//    date through app_tz() -- the lifter's home timezone, read from the
//    app_config table (migration 20260825130000_app_config.sql). A UTC "today"
//    runs ahead of the lifter's for the last 7-8 hours of every local day west
//    of UTC, which stamped tomorrow's date onto an evening training max, hid
//    it from v_current_tm, and then made %TM programs unresolvable. There is
//    one definition of the calendar day per writer and they must all resolve
//    to the same date: SQL views call app_tz(user_id), this server calls the
//    same function over RPC for the same user, and the PWA uses the device
//    clock (correct there -- the phone travels with the lifter; see
//    docs/decisions.md). Since multi-user, the zone is per person: app_config
//    is only the deployment-wide default.

import type { Db } from "./db.ts";
import { dbError } from "./errors.ts";
import { ToolError } from "./errors.ts";

/**
 * Assert a string is a real calendar date in YYYY-MM-DD form and return it.
 * Round-trips through Date (strict ISO parsing) so impossible dates like
 * 2026-02-30 are rejected, not just malformed strings.
 */
export function assertIsoDate(value: string, param: string): string {
  if (/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    const parsed = new Date(`${value}T00:00:00Z`);
    if (
      !Number.isNaN(parsed.getTime()) &&
      parsed.toISOString().slice(0, 10) === value
    ) {
      return value;
    }
  }
  throw new ToolError(
    `Invalid ${param} '${value}': must be a real calendar date in YYYY-MM-DD format.`,
  );
}

/**
 * The calendar date an instant falls on in `tz`, as YYYY-MM-DD. The TypeScript
 * equivalent of Postgres `(instant at time zone tz)::date`.
 *
 * Assembled from formatToParts rather than trusting a locale to emit
 * YYYY-MM-DD. Throws on an unusable IANA zone: a bad stored zone would make
 * Postgres error too, so it must not degrade silently to UTC here.
 */
export function isoDateInTz(instant: Date, tz: string): string {
  let parts: Intl.DateTimeFormatPart[];
  try {
    parts = new Intl.DateTimeFormat("en-US", {
      timeZone: tz,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    }).formatToParts(instant);
  } catch {
    throw new Error(
      `Time zone '${tz}' is not a usable IANA zone. Fix the user's own row: ` +
        "update user_config set tz = '<Area/City>' where user_id = '<uuid>'; " +
        "or the deployment default: " +
        "update app_config set value = '<Area/City>' where key = 'tz';",
    );
  }
  const get = (type: string) => parts.find((p) => p.type === type)?.value ?? "";
  return `${get("year").padStart(4, "0")}-${get("month")}-${get("day")}`;
}

// Cached for ONE REQUEST (BE-037, ST-37). The bound: a committed change to a
// user's user_config.tz, or to the app_config default, is used by every MCP
// request that starts after the commit. Only a request already running keeps
// the zone it read first, so one tool call never mixes two zones.
//
// The key is the request's Db handle, which lib/handler.ts builds per POST
// (dbFor) and never caches. A WeakMap is side storage on that handle: it holds
// nothing once the request's handle is unreachable, so there is nothing to
// evict and nothing derived from a user id outlives the request
// (docs/rules/coach-and-mcp.md, MCP identity). Each entry also records the
// owner it was read for, and a lookup for any other owner is a miss: even a
// handle reused against the rules cannot answer with someone else's calendar.
//
// This was a module-scope Map<ownerId, tz> for the life of the isolate, so a
// moved lifter's "today" disagreed with the views' app_tz(user_id) until a
// cold start. Per request costs one app_tz RPC per request that needs a date,
// shared by every caller inside it. Spec:
// docs/superpowers/archive/plans/2026-12-09-mcp-tz-cache-and-feedback-idempotency.md.
const tzByRequest = new WeakMap<Db, { ownerId: string; tz: Promise<string> }>();

async function readAppTz(db: Db): Promise<string> {
  const { data, error } = await db.client.rpc("app_tz", {
    p_user_id: db.ownerId,
  });
  if (error) throw dbError("resolve app_tz for user", error);
  const tz = (data as string | null) ?? "UTC";
  isoDateInTz(new Date(), tz); // throws on a zone the runtime cannot use
  return tz;
}

/**
 * One user's home timezone, resolving exactly as the SQL `app_tz(user_id)`
 * does: their own `user_config` row, else the deployment-wide `app_config`
 * default, else UTC. The two must agree, because this server and the views
 * both decide what "today" means.
 *
 * A read *error* is not a missing row: it throws, because silently guessing a
 * timezone is how the dates drifted in the first place. A failed read or an
 * unusable zone is never cached, so a later call in the same request reads
 * again.
 */
export function appTz(db: Db): Promise<string> {
  const cached = tzByRequest.get(db);
  if (cached !== undefined && cached.ownerId === db.ownerId) return cached.tz;

  const entry = { ownerId: db.ownerId, tz: readAppTz(db) };
  tzByRequest.set(db, entry);
  entry.tz.catch(() => {
    // Drop only this attempt: a newer entry for the handle stays.
    if (tzByRequest.get(db) === entry) tzByRequest.delete(db);
  });
  return entry.tz;
}

/** Today's date in this user's home timezone, as YYYY-MM-DD. */
export async function todayIso(db: Db): Promise<string> {
  return isoDateInTz(new Date(), await appTz(db));
}

/** How far `tz` runs ahead of UTC at `instantMs`, in ms (negative in the west). */
function tzOffsetMs(instantMs: number, tz: string): number {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: tz,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).formatToParts(new Date(instantMs));
  const n = (type: string) =>
    Number(parts.find((p) => p.type === type)?.value ?? "0");
  const asUtc = Date.UTC(
    n("year"),
    n("month") - 1,
    n("day"),
    n("hour"),
    n("minute"),
    n("second"),
  );
  return asUtc - Math.floor(instantMs / 1000) * 1000;
}

/**
 * The instant a local calendar day STARTS in `tz`. "Bound by local date" on a
 * timestamptz column means comparing against these, not against the bare date,
 * which Postgres reads as UTC midnight. Two passes so a DST change on the day
 * itself still lands on the real midnight.
 */
export function localDayStart(date: string, tz: string): Date {
  const utcMidnight = Date.parse(`${date}T00:00:00Z`);
  let guess = utcMidnight;
  for (let i = 0; i < 2; i++) {
    guess = utcMidnight - tzOffsetMs(guess, tz);
  }
  return new Date(guess);
}

/** The calendar date after `date` (both YYYY-MM-DD, no zone involved). */
export function nextIsoDate(date: string): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + 86_400_000)
    .toISOString()
    .slice(0, 10);
}
