// Reads for check-ins and injuries, online first with a device cache.
//
// Uses data.ts's cache helper so a real server error served from cache is still
// reported via reportError, telling the banner when to say "couldn't refresh"
// rather than "offline". Same conventions as sessionHistory.ts: literal cache
// keys in no invalidation family, stale entries read only when the network is
// unreachable at that moment, and writes that would stale them are in the outbox
// (checkins.ts `mergeCheckins`, `withPending`).
import { supabase } from "./supabase";
import { cacheEpochFor, cacheGet, cacheSet } from "./db";
import { getCurrentUserId, onUserChange } from "./currentUser";
import { readPersistedUserId } from "./persistedSession";
import { parseLocalDate, todayLocalIso } from "./format";
import type { CheckinRow, InjuryState } from "./types";
import {
  hasLiveSessionForReads,
  makeFetchWithCache,
  QueryError,
  staleReason,
  throwIf,
  type CacheRead,
} from "./data";
import { reportError } from "./errors";

const KEY_INJURIES = "injuries";
const keyOwnerInjuries = (ownerId: string) => `injuries:${ownerId}`;
const keyWeekCheckins = (weekStart: string) => `checkinWeek:${weekStart}`;
const keyOwnerWeekCheckins = (weekStart: string, ownerId: string) =>
  `checkinWeek:${ownerId}:${weekStart}`;
const keyWeekBuckets = (weekStart: string) => `checkinBuckets:${weekStart}`;
let ownerRevision = 0;
onUserChange(() => { ownerRevision += 1; });

const fetchWithCache = makeFetchWithCache({
  cacheGet,
  cacheSet,
  report: reportError,
});

export function addDaysIso(iso: string, n: number): string {
  const d = parseLocalDate(iso);
  return todayLocalIso(
    new Date(d.getFullYear(), d.getMonth(), d.getDate() + n),
  );
}

/** The device-local calendar date of an instant. */
export function localDateOf(iso: string): string {
  return todayLocalIso(new Date(iso));
}

/** Every injury episode with its check-in history summary, all states. */
export async function getInjuries(ownerId?: string): Promise<CacheRead<InjuryState[]>> {
  const key = ownerId ? keyOwnerInjuries(ownerId) : KEY_INJURIES;
  const revision = ownerRevision;
  const currentOwner = () => getCurrentUserId() ?? readPersistedUserId();
  const current = () => !ownerId || (revision === ownerRevision && currentOwner() === ownerId);
  if (ownerId && !current()) {
    throw new Error("The signed-in account changed before injury history loaded");
  }
  if (ownerId) {
    const epoch = cacheEpochFor(key);
    try {
      const { data, error } = await supabase
        .from("v_injury_state")
        .select("episode_id, body_region, side, opened_on, closed_on, last_reported_at, last_reported_on, reports, state")
        .eq("user_id", ownerId)
        .order("opened_on", { ascending: false });
      throwIf(error);
      const rows = ((data ?? []) as InjuryState[]).map((r) => ({ ...r, reports: Number(r.reports) }));
      if (!current()) throw new Error("The signed-in account changed while injury history loaded");
      if (rows.length === 0 && !hasLiveSessionForReads()) {
        const cached = await cacheGet<InjuryState[]>(key);
        if (!current()) throw new Error("The signed-in account changed while reading cached injury history");
        if (cached !== undefined) return { data: cached, fromCache: true, stale: "offline" };
        throw new Error("Injury history is unavailable until this account can be verified");
      }
      try {
        await cacheSet(key, rows, () => current() && cacheEpochFor(key) === epoch);
      } catch (e) {
        reportError(e, "cache fresh injury history");
      }
      if (!current()) throw new Error("The signed-in account changed while caching injury history");
      return { data: rows, fromCache: false, stale: null };
    } catch (e) {
      if (!current()) throw e;
      const cached = await cacheGet<InjuryState[]>(key);
      if (!current()) throw e;
      if (cached === undefined) throw e;
      const stale = e instanceof QueryError ? staleReason(e) : "error";
      if (stale === "error") reportError(e, "couldn’t refresh, showing cached injury history");
      return { data: cached, fromCache: true, stale };
    }
  }
  const result = await fetchWithCache(key, async () => {
    let query = supabase
      .from("v_injury_state")
      .select(
        "episode_id, body_region, side, opened_on, closed_on, last_reported_at, last_reported_on, reports, state",
      );
    if (ownerId) query = query.eq("user_id", ownerId);
    const { data, error } = await query.order("opened_on", { ascending: false });
    throwIf(error);
    if (ownerId && !current()) {
      throw new Error("The signed-in account changed while injury history loaded");
    }
    return ((data ?? []) as InjuryState[]).map((r) => ({
      ...r,
      reports: Number(r.reports),
    }));
  });
  if (ownerId && !current()) {
    throw new Error("The signed-in account changed while reading injury history");
  }
  return result;
}

/** Check-ins from device-local Monday 00:00 to the next Monday, oldest first. */
export async function getWeekCheckins(
  weekStart: string,
): Promise<CacheRead<CheckinRow[]>> {
  return fetchWithCache(keyWeekCheckins(weekStart), async () => {
    const from = parseLocalDate(weekStart).toISOString();
    const to = parseLocalDate(addDaysIso(weekStart, 7)).toISOString();
    const { data, error } = await supabase
      .from("checkins")
      .select(
        "id, recorded_at, note, energy, tags, training_impact, episode_id",
      )
      .gte("recorded_at", from)
      .lt("recorded_at", to)
      .order("recorded_at", { ascending: true });
    throwIf(error);
    return (data ?? []) as CheckinRow[];
  });
}

/** Owner-fenced raw rows for a screen that also merges this owner's outbox.
 * The owner is in the cache key so one account can never read another's
 * offline copy. The write predicate is rechecked after IndexedDB opens. */
export async function getOwnerWeekCheckins(
  weekStart: string,
  ownerId: string,
): Promise<CacheRead<CheckinRow[]>> {
  const key = keyOwnerWeekCheckins(weekStart, ownerId);
  const epoch = cacheEpochFor(key);
  const revision = ownerRevision;
  const current = () => revision === ownerRevision && (getCurrentUserId() ?? readPersistedUserId()) === ownerId;
  if (!current()) throw new Error("The signed-in account changed before check-ins loaded");

  try {
    const from = parseLocalDate(weekStart).toISOString();
    const to = parseLocalDate(addDaysIso(weekStart, 7)).toISOString();
    const rows: CheckinRow[] = [];
    const pageSize = 1000;
    for (let offset = 0; ; offset += pageSize) {
      const { data, error } = await supabase
        .from("checkins")
        .select("id, recorded_at, note, energy, tags, training_impact, episode_id")
        .eq("user_id", ownerId)
        .gte("recorded_at", from)
        .lt("recorded_at", to)
        .order("recorded_at", { ascending: true })
        .order("id", { ascending: true })
        .range(offset, offset + pageSize - 1);
      throwIf(error);
      rows.push(...((data ?? []) as CheckinRow[]));
      if (!current()) throw new Error("The signed-in account changed while check-ins loaded");
      if ((data ?? []).length < pageSize) break;
    }
    if (!current()) throw new Error("The signed-in account changed while check-ins loaded");
    if (rows.length === 0 && !hasLiveSessionForReads()) {
      const cached = await cacheGet<CheckinRow[]>(key);
      if (!current()) throw new Error("The signed-in account changed while reading cached check-ins");
      if (cached !== undefined) return { data: cached, fromCache: true, stale: "offline" };
      throw new Error("Check-ins are unavailable until this account can be verified");
    }
    const byId = new Map<string, CheckinRow>();
    for (const row of rows) if (!byId.has(row.id)) byId.set(row.id, row);
    const deduplicatedRows = [...byId.values()];
    try {
      await cacheSet(key, deduplicatedRows, () => current() && cacheEpochFor(key) === epoch);
    } catch (e) {
      reportError(e, "cache fresh check-ins");
    }
    if (!current()) throw new Error("The signed-in account changed while caching check-ins");
    return { data: deduplicatedRows, fromCache: false, stale: null };
  } catch (e) {
    if (!current()) throw e;
    const cached = await cacheGet<CheckinRow[]>(key);
    if (!current()) throw e;
    if (cached === undefined) throw e;
    const stale = e instanceof QueryError ? staleReason(e) : "error";
    if (stale === "error") reportError(e, "couldn’t refresh, showing cached check-ins");
    return { data: cached, fromCache: true, stale };
  }
}

export interface BucketRow {
  local_date: string;
  bucket: "morning" | "midday" | "evening";
  checkins: number;
  energy_n: number;
  energy_mean: number | null;
}

/** v_checkin_buckets for the seven days from weekStart. */
export async function getWeekBuckets(
  weekStart: string,
): Promise<CacheRead<BucketRow[]>> {
  return fetchWithCache(keyWeekBuckets(weekStart), async () => {
    const { data, error } = await supabase
      .from("v_checkin_buckets")
      .select("local_date, bucket, checkins, energy_n, energy_mean")
      .gte("local_date", weekStart)
      .lte("local_date", addDaysIso(weekStart, 6));
    throwIf(error);
    // numerics arrive as strings over PostgREST often enough to coerce them
    return ((data ?? []) as BucketRow[]).map((r) => ({
      ...r,
      checkins: Number(r.checkins),
      energy_n: Number(r.energy_n),
      energy_mean: r.energy_mean === null ? null : Number(r.energy_mean),
    }));
  });
}
