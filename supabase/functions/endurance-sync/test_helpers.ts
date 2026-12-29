// Shared test doubles: assertions, a ZIP writer, an in-memory Store and a
// mocked Garmin Personal API. No assertion library, as in normalize.test.ts.
// No real credential appears anywhere here; FAKE_KEY is 133 characters of
// nothing, the length of a real key so the truncation hint is exercised.
import { Encoder, Profile } from "@garmin/fitsdk";
import type { BudgetLimits, BudgetStore, BudgetUsage, SyncBudget } from "./budget.ts";
import type { CachedToken, Vo2MaxDay, WeightSample } from "./garmin.ts";
import { credentialRejectionOf, type DeviceKind, type ScheduleHold, type GarminConnection, type RouteRow, type SkiLegRow, type StatusPatch, type Store, type WellnessRow } from "./ingest.ts";
import { heldFlags } from "./store.ts";
import type { LapRow, NormalizedActivity, Source, StreamRow } from "./normalize.ts";
import { canonicalSport, haversine } from "./parse.ts";
import type { TrackPoint } from "./route.ts";

export function assertEquals(actual: unknown, expected: unknown, what?: string): void {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) throw new Error(`${what ? what + ": " : ""}got ${a}, expected ${e}`);
}

export function assert(cond: unknown, what: string): asserts cond {
  if (!cond) throw new Error(`assertion failed: ${what}`);
}

export async function assertRejects(fn: () => Promise<unknown>, match: RegExp, what: string): Promise<Error> {
  try {
    await fn();
  } catch (e) {
    const err = e instanceof Error ? e : new Error(String(e));
    if (!match.test(err.message)) throw new Error(`${what}: error "${err.message}" did not match ${match}`);
    return err;
  }
  throw new Error(`${what}: expected a rejection`);
}

export const FAKE_KEY = "k".repeat(133);

export const FIXTURE = Deno.readFileSync(new URL("./fixtures/synthetic-trail-run.fit", import.meta.url));

// ------------------------------------------------------------------- zip

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(b: Uint8Array): number {
  let c = 0xffffffff;
  for (const x of b) c = CRC_TABLE[(c ^ x) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

async function deflateRaw(b: Uint8Array): Promise<Uint8Array> {
  const out = new Uint8Array(await new Response(new Blob([new Uint8Array(b)]).stream().pipeThrough(new CompressionStream("deflate-raw"))).arrayBuffer());
  return out;
}

export interface ZipInput {
  name: string;
  bytes: Uint8Array;
  deflate?: boolean;
  /** Set the encryption flag (the data is not actually encrypted). */
  encrypted?: boolean;
}

export async function makeZip(entries: ZipInput[]): Promise<Uint8Array> {
  const enc = new TextEncoder();
  const locals: Uint8Array[] = [];
  const centrals: Uint8Array[] = [];
  let offset = 0;
  for (const e of entries) {
    const name = enc.encode(e.name);
    const data = e.deflate ? await deflateRaw(e.bytes) : e.bytes;
    const crc = crc32(e.bytes);
    const flags = e.encrypted ? 1 : 0;
    const method = e.deflate ? 8 : 0;
    const local = new Uint8Array(30 + name.length + data.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(6, flags, true);
    lv.setUint16(8, method, true);
    lv.setUint32(14, crc, true);
    lv.setUint32(18, data.length, true);
    lv.setUint32(22, e.bytes.length, true);
    lv.setUint16(26, name.length, true);
    local.set(name, 30);
    local.set(data, 30 + name.length);
    const central = new Uint8Array(46 + name.length);
    const cv = new DataView(central.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(8, flags, true);
    cv.setUint16(10, method, true);
    cv.setUint32(16, crc, true);
    cv.setUint32(20, data.length, true);
    cv.setUint32(24, e.bytes.length, true);
    cv.setUint16(28, name.length, true);
    cv.setUint32(42, offset, true);
    central.set(name, 46);
    locals.push(local);
    centrals.push(central);
    offset += local.length;
  }
  const cdSize = centrals.reduce((n, c) => n + c.length, 0);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, entries.length, true);
  ev.setUint16(10, entries.length, true);
  ev.setUint32(12, cdSize, true);
  ev.setUint32(16, offset, true);
  const all = [...locals, ...centrals, eocd];
  const out = new Uint8Array(all.reduce((n, p) => n + p.length, 0));
  let p = 0;
  for (const part of all) {
    out.set(part, p);
    p += part.length;
  }
  return out;
}

// ------------------------------------------------------------------- jwt

export function fakeJwt(exp: number): string {
  const b64 = (o: unknown) => btoa(JSON.stringify(o)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
  return `${b64({ alg: "none" })}.${b64({ exp, sub: "test" })}.sig`;
}

// ----------------------------------------------------------------- store

export interface FakeActivity extends NormalizedActivity {
  id: string;
  user_id: string;
  duplicate_of: string | null;
  details_written_at?: string | null;
}

/**
 * In memory. Deduplication is emulated only as far as the fit_file_id rule
 * (an equal-or-better copy already held makes the newcomer a duplicate); the
 * full rule, promotion included, is SQL's and is tested in validate-db EB-*.
 */
export class FakeStore implements Store {
  activities: FakeActivity[] = [];
  laps = new Map<string, LapRow[]>();
  streams = new Map<string, StreamRow[]>();
  files = new Map<string, Uint8Array>();
  wellness = new Map<string, WellnessRow>();
  bodyweight: (WeightSample & { user_id: string })[] = [];
  connections = new Map<string, GarminConnection>();
  /** token sha256 -> device */
  devices = new Map<string, { deviceId: string; userId: string; kind?: DeviceKind; revoked?: boolean; expiresAt?: string }>();
  vault = new Map<string, string>();
  tokens = new Map<string, CachedToken>();
  status = new Map<string, StatusPatch>();
  statusWrites: StatusPatch[] = [];
  /** A status write this returns true for is refused, as a database blip would (BE-077). */
  failStatus: ((patch: StatusPatch) => boolean) | null = null;
  /** Refuse every token-cache save. */
  failTokenSave = false;
  /** Every run claim asked for, and whether it got the slot (BE-079). */
  claims: { userId: string; at: string; claimed: boolean }[] = [];
  /** Make the next insertStreams call throw (an import interrupted mid-way). */
  failNextStreams = false;
  private n = 0;

  findActivity(userId: string, source: Source, externalId: string) {
    const a = this.activities.find((x) => x.user_id === userId && x.source === source && x.external_id === externalId);
    return Promise.resolve(
      a
        ? {
          id: a.id,
          duplicate_of: a.duplicate_of,
          raw_sha256: a.raw_sha256,
          raw_file_path: a.raw_file_path,
          ...heldFlags({ ...a, details_written_at: a.details_written_at ?? null }),
        }
        : null,
    );
  }
  attachFile(userId: string, id: string, row: NormalizedActivity) {
    const a = this.activities.find((x) => x.user_id === userId && x.id === id && x.raw_file_path === null);
    if (!a) return Promise.resolve(false);
    const { name: _n, source: _s, external_id: _e, ...measurements } = row;
    Object.assign(a, measurements);
    // attach_activity_file matches again (ST-56), here by FIT file id only.
    const match = row.fit_file_id
      ? this.activities.find((x) => x !== a && x.user_id === userId && x.duplicate_of === null && x.fit_file_id === row.fit_file_id)
      : undefined;
    if (match && match.fidelity >= row.fidelity) a.duplicate_of = match.id;
    else if (match) match.duplicate_of = a.id;
    return Promise.resolve(true);
  }
  /** Make the next insertLaps call fail the way Postgres refuses a bad row. */
  failNextLaps: string | null = null;
  insertActivity(userId: string, row: NormalizedActivity) {
    if (this.activities.some((x) => x.user_id === userId && x.source === row.source && x.external_id === row.external_id)) {
      return Promise.resolve(null);
    }
    const match = row.fit_file_id
      ? this.activities.find((x) => x.user_id === userId && x.duplicate_of === null && x.fit_file_id === row.fit_file_id)
      : undefined;
    // uuid-shaped, in insertion order: the route backfill pages by id (ST-178).
    const id = `00000000-0000-4000-8000-${String(++this.n).padStart(12, "0")}`;
    const duplicate_of = match && match.fidelity >= row.fidelity ? match.id : null;
    if (match && duplicate_of === null) match.duplicate_of = id;
    this.activities.push({ ...row, id, user_id: userId, duplicate_of });
    return Promise.resolve({ id, duplicate_of });
  }
  insertLaps(_u: string, id: string, laps: LapRow[]) {
    if (this.failNextLaps) {
      const msg = this.failNextLaps;
      this.failNextLaps = null;
      return Promise.reject(new Error(`insert laps: ${msg}`));
    }
    this.laps.set(id, laps);
    return Promise.resolve();
  }
  insertStreams(_u: string, id: string, streams: StreamRow[]) {
    if (this.failNextStreams) {
      this.failNextStreams = false;
      return Promise.reject(new Error("insert stream: connection reset"));
    }
    this.streams.set(id, streams);
    return Promise.resolve();
  }
  markDetailsWritten(_u: string, id: string) {
    const a = this.activities.find((x) => x.id === id);
    if (a) a.details_written_at = new Date().toISOString();
    return Promise.resolve();
  }
  readProgress(userId: string) {
    const s = this.status.get(userId) ?? {};
    return Promise.resolve({
      wellness_through: s.wellness_through ?? null,
      weight_through: s.weight_through ?? null,
      wellness_backfill_next: s.wellness_backfill_next ?? null,
      wellness_backfill_from: s.wellness_backfill_from ?? null,
      activities_pending_from: s.activities_pending_from ?? null,
      weight_pending_from: s.weight_pending_from ?? null,
      activity_gaps: s.activity_gaps ?? {},
      ...(this.knowsFitness
        ? { vo2max_through: s.vo2max_through ?? null, vo2max_ask_after: s.vo2max_ask_after ?? null, threshold_ask_after: s.threshold_ask_after ?? null }
        : {}),
    });
  }
  putRawFile(path: string, bytes: Uint8Array) {
    this.files.set(path, bytes);
    return Promise.resolve();
  }
  pendingDetails(userId: string, source: Source, limit: number) {
    return Promise.resolve(
      this.activities
        .filter((a) => a.user_id === userId && a.source === source && a.duplicate_of === null && a.raw_file_path && !a.details_written_at)
        .sort((a, b) => a.started_at.localeCompare(b.started_at))
        .slice(0, limit)
        .map((a) => ({ id: a.id, raw_file_path: a.raw_file_path! })),
    );
  }
  /** Every stored file read, by path (the route backfill skips current routes without one). */
  rawFileReads: string[] = [];
  getRawFile(path: string) {
    this.rawFileReads.push(path);
    return Promise.resolve(this.files.get(path) ?? null);
  }
  upsertWellness(rows: WellnessRow[]) {
    for (const r of rows) this.wellness.set(`${r.user_id}|${r.day}`, r);
    return Promise.resolve();
  }
  /** False: a server from before VO2 max, whose progress does not name it. */
  knowsFitness = false;
  vo2max = new Map<string, number>();
  thresholds: number[] = [];
  upsertVo2Max(userId: string, rows: Vo2MaxDay[]) {
    for (const r of rows) this.vo2max.set(`${userId}|${r.day}`, r.vo2max_running);
    return Promise.resolve();
  }
  proposeThreshold(_userId: string, bpm: number) {
    this.thresholds.push(bpm);
    return Promise.resolve(true);
  }
  insertBodyweight(userId: string, rows: WeightSample[]) {
    let n = 0;
    for (const r of rows) {
      if (this.bodyweight.some((b) => b.user_id === userId && b.external_id === r.external_id)) continue;
      this.bodyweight.push({ ...r, user_id: userId });
      n++;
    }
    return Promise.resolve(n);
  }
  garminConnection(userId: string) {
    return Promise.resolve(this.connections.get(userId) ?? null);
  }
  readVaultSecret(name: string) {
    return Promise.resolve(this.vault.get(name) ?? null);
  }
  readToken(userId: string) {
    return Promise.resolve(this.tokens.get(userId) ?? null);
  }
  saveToken(userId: string, t: CachedToken) {
    if (this.failTokenSave) return Promise.reject(new Error("token save: connection reset"));
    this.tokens.set(userId, t);
    return Promise.resolve();
  }
  dropToken(userId: string) {
    this.tokens.delete(userId);
    return Promise.resolve();
  }
  writeStatus(userId: string, _p: "garmin", patch: StatusPatch) {
    if (this.failStatus?.(patch)) return Promise.reject(new Error("status: connection reset"));
    this.statusWrites.push(patch);
    this.status.set(userId, { ...(this.status.get(userId) ?? {}), ...patch });
    return Promise.resolve();
  }
  scheduleHold(userId: string): Promise<ScheduleHold> {
    const s = this.status.get(userId);
    return Promise.resolve({ rejected: credentialRejectionOf(s?.last_result ?? null), retry_after: s?.retry_after ?? null });
  }
  /** Users who disconnected (integration_credentials.disconnected_at; the SQL is validate-db's ST-48). */
  disconnected = new Set<string>();
  setGarminEnabled(userId: string, enabled: boolean) {
    const c = this.connections.get(userId);
    if (!c) return Promise.resolve("not_connected" as const);
    if (this.disconnected.has(userId)) return Promise.resolve("disconnected" as const);
    c.enabled = enabled;
    return Promise.resolve("ok" as const);
  }
  disconnectGarmin(userId: string) {
    const c = this.connections.get(userId);
    if (!c) return Promise.resolve(false);
    c.enabled = false;
    this.disconnected.add(userId);
    this.tokens.delete(userId);
    for (const d of this.devices.values()) if (d.userId === userId) d.revoked = true;
    return Promise.resolve(true);
  }
  /** store.ts's conditional update: the slot is free when the last attempt is null or older than `staleBefore`. */
  claimRun(userId: string, _p: "garmin", at: string, staleBefore: string) {
    const s = this.status.get(userId) ?? {};
    const last = s.last_attempt_at ?? null;
    const claimed = last === null || Date.parse(last) < Date.parse(staleBefore);
    this.claims.push({ userId, at, claimed });
    if (!claimed) return Promise.resolve({ claimed: false as const, lastAttemptAt: last });
    this.status.set(userId, { ...s, last_attempt_at: at });
    return Promise.resolve({ claimed: true as const });
  }
  newestStartedAt(userId: string, source: Source) {
    const rows = this.activities.filter((a) => a.user_id === userId && a.source === source)
      .map((a) => a.started_at).sort();
    return Promise.resolve(rows.length ? rows[rows.length - 1] : null);
  }
  garminUsers() {
    return Promise.resolve(
      [...this.connections.entries()].filter(([, c]) => c.enabled && (c.pullMode ?? "server") === "server").map(([u]) => u),
    );
  }
  resolveIngestToken(sha: string) {
    const d = this.devices.get(sha);
    const live = d && !d.revoked && (!d.expiresAt || Date.parse(d.expiresAt) > Date.now());
    return Promise.resolve(live ? { deviceId: d!.deviceId, userId: d!.userId, kind: d!.kind ?? "mac" } : null);
  }
  /** register_phone_ingest's rule; the SQL itself is validate-db's. */
  registerPhone(userId: string, _label: string, sha: string) {
    const c = this.connections.get(userId);
    if (!c) return Promise.resolve("not_connected" as const);
    for (const d of this.devices.values()) if (d.userId === userId) d.revoked = true;
    this.devices.set(sha, { deviceId: `phone-${this.devices.size}`, userId, kind: "phone" });
    this.disconnected.delete(userId);
    Object.assign(c, { pullMode: "phone", enabled: true });
    return Promise.resolve("ok" as const);
  }
  revokeIngestDevice(userId: string, deviceId: string) {
    for (const d of this.devices.values()) if (d.userId === userId && d.deviceId === deviceId) d.revoked = true;
    return Promise.resolve();
  }

  // ST-178 routes: activity id -> row (with its owner); user -> privacy radius.
  routes = new Map<string, RouteRow & { user_id: string }>();
  radius = new Map<string, number>();
  /** Make every upsertRoute throw, as a database refusing the row would. */
  failRoutes: string | null = null;
  routePrivacyRadius(userId: string) {
    return Promise.resolve(this.radius.get(userId) ?? null);
  }
  upsertRoute(userId: string, row: RouteRow) {
    if (this.failRoutes) return Promise.reject(new Error(`store route: ${this.failRoutes}`));
    const a = this.activities.find((x) => x.id === row.activity_id);
    // The composite FK (activity_id, user_id) -> activities (id, user_id).
    if (!a || a.user_id !== userId) return Promise.reject(new Error("store route: activity_routes_activity_user_fkey"));
    this.routes.set(row.activity_id, { ...row, user_id: userId });
    return Promise.resolve();
  }
  deleteRoute(userId: string, activityId: string) {
    if (this.routes.get(activityId)?.user_id === userId) this.routes.delete(activityId);
    return Promise.resolve();
  }
  skiLegs = new Map<string, SkiLegRow[]>();
  replaceSkiLegs(_userId: string, activityId: string, legs: SkiLegRow[]) {
    this.skiLegs.set(activityId, legs);
    return Promise.resolve();
  }
  /** Sports the owner corrected; every other row has the one its source gave it. */
  corrected = new Map<string, string>();
  routeCandidates(userId: string, after: string | null, limit: number) {
    return Promise.resolve(
      this.activities
        .filter((a) => a.user_id === userId && a.duplicate_of === null && a.raw_file_path && (after === null || a.id > after))
        .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
        .slice(0, limit)
        .map((a) => {
          const r = this.routes.get(a.id);
          return {
            id: a.id,
            sport: this.corrected.get(a.id) ?? canonicalSport(a.sport_raw),
            raw_file_path: a.raw_file_path!,
            raw_sha256: a.raw_sha256,
            route: r ? { source_sha256: r.source_sha256, derivation_version: r.derivation_version, trim_radius_m: r.trim_radius_m } : null,
          };
        }),
    );
  }
}

// ---------------------------------------------------------------- budget

/**
 * The daily budget's counter in memory, with charge_endurance_sync_budget's
 * rule (20261209110000; validate-db "ST-141" proves the SQL): add only if
 * both totals stay within the limits, else add nothing and say what is used.
 */
export class FakeBudgetStore implements BudgetStore {
  /** user -> app_tz; unset is UTC, as app_tz's last fallback. */
  tz = new Map<string, string>();
  /** `${user}|${day}` -> totals */
  usage = new Map<string, { requests: number; bytes: number }>();
  charges: { userId: string; day: string; requests: number; bytes: number; ok: boolean }[] = [];
  /** Make every call reject (the database is down). */
  fail = false;

  userTz(userId: string): Promise<string> {
    if (this.fail) return Promise.reject(new Error("app_tz: connection refused"));
    return Promise.resolve(this.tz.get(userId) ?? "UTC");
  }
  charge(userId: string, day: string, add: { requests: number; bytes: number }, limits: BudgetLimits): Promise<BudgetUsage> {
    if (this.fail) return Promise.reject(new Error("charge budget: connection refused"));
    const key = `${userId}|${day}`;
    const cur = this.usage.get(key) ?? { requests: 0, bytes: 0 };
    const next = { requests: cur.requests + add.requests, bytes: cur.bytes + add.bytes };
    const ok = next.requests <= limits.requests && next.bytes <= limits.bytes;
    if (ok) this.usage.set(key, next);
    this.charges.push({ userId, day, ...add, ok });
    return Promise.resolve({ ok, ...(ok ? next : cur) });
  }
}

/** A budget over a FakeBudgetStore; roomy unless the test narrows it. */
export function testBudget(
  o: { limits?: Partial<BudgetLimits>; now?: () => Date; store?: FakeBudgetStore } = {},
): SyncBudget & { store: FakeBudgetStore } {
  return {
    store: o.store ?? new FakeBudgetStore(),
    limits: { requests: 1_000, bytes: 1024 * 1024 * 1024, ...o.limits },
    now: o.now ?? (() => new Date()),
  };
}

/**
 * A budget nothing may consult: every touch is recorded and refused. For the
 * routes that are not an athlete's request (/sweep, /mac).
 */
export function untouchableBudget(): SyncBudget & { touched: string[] } {
  const touched: string[] = [];
  const refuse = (what: string) => {
    touched.push(what);
    return Promise.reject(new Error(`the budget was consulted (${what})`));
  };
  return {
    touched,
    store: { userTz: () => refuse("userTz"), charge: () => refuse("charge") },
    limits: { requests: 0, bytes: 0 },
    now: () => {
      touched.push("now");
      return new Date();
    },
  };
}

// ---------------------------------------------------------------- garmin

export interface MockGarmin {
  fetchFn: (input: string, init?: RequestInit) => Promise<Response>;
  calls: { url: string; auth: string | null; method: string }[];
  tokensMinted: number;
}

export interface MockGarminOptions {
  /** Bodies of the two fitness answers; left out, Garmin has no such thing (404). */
  vo2max?: unknown;
  zones?: unknown;
  activities?: Record<string, unknown>[];
  /** activityId -> bytes to serve, or an HTTP status to fail with. */
  downloads?: Record<string, Uint8Array | number>;
  tokenStatus?: number;
  tokenExp?: number;
  /** Fail these path prefixes with this status. */
  failPaths?: Record<string, number>;
  /** Sent as Retry-After with every failPaths answer. */
  retryAfter?: string;
  /** The first N data calls answer 401 (an expired bearer). */
  unauthorizedFirst?: number;
  hrv?: unknown;
  restingHr?: number | null;
  sleepS?: number | null;
  weights?: unknown;
}

export function mockGarmin(o: MockGarminOptions = {}): MockGarmin {
  const m: MockGarmin = { calls: [], tokensMinted: 0, fetchFn: null as never };
  let unauthorized = o.unauthorizedFirst ?? 0;
  m.fetchFn = (input, init) => {
    const url = new URL(input);
    const headers = new Headers(init?.headers);
    m.calls.push({ url: url.pathname + url.search, auth: headers.get("authorization"), method: init?.method ?? "GET" });
    const reply = (body: BodyInit | null, status = 200) => Promise.resolve(new Response(body, { status }));
    if (url.pathname.endsWith("/personal-api-key/token")) {
      if (o.tokenStatus && o.tokenStatus !== 200) return reply("no", o.tokenStatus);
      if (headers.get("authorization") !== `ApiKey ${FAKE_KEY}`) return reply("bad key", 401);
      m.tokensMinted++;
      return reply(fakeJwt(o.tokenExp ?? Math.floor(Date.now() / 1000) + 86_400));
    }
    if (!headers.get("authorization")?.startsWith("Bearer ")) return reply("no bearer", 401);
    if (unauthorized > 0) {
      unauthorized--;
      return reply("expired", 401);
    }
    for (const [prefix, status] of Object.entries(o.failPaths ?? {})) {
      if (url.pathname.startsWith(prefix)) {
        return Promise.resolve(new Response("fail", { status, headers: o.retryAfter ? { "retry-after": o.retryAfter } : {} }));
      }
    }
    if (url.pathname === "/activitylist-service/activities/search/activities") {
      const start = Number(url.searchParams.get("start"));
      const limit = Number(url.searchParams.get("limit"));
      // As Garmin lists: the asked days only (by GMT date here), newest first.
      const from = url.searchParams.get("startDate") ?? "";
      const to = url.searchParams.get("endDate") ?? "9999-12-31";
      const at = (a: Record<string, unknown>) => String(a.startTimeGMT ?? "");
      const inRange = (o.activities ?? [])
        .filter((a) => at(a).slice(0, 10) >= from && at(a).slice(0, 10) <= to)
        .sort((a, b) => at(b).localeCompare(at(a)));
      return reply(JSON.stringify(inRange.slice(start, start + limit)));
    }
    const dl = /^\/download-service\/files\/activity\/(.+)$/.exec(url.pathname);
    if (dl) {
      const got = o.downloads?.[decodeURIComponent(dl[1])];
      if (got === undefined) return reply("missing", 404);
      if (typeof got === "number") return reply("fail", got);
      return reply(new Uint8Array(got));
    }
    if (url.pathname.startsWith("/hrv-service/hrv/daily/")) return reply(JSON.stringify(o.hrv ?? { hrvSummaries: [] }));
    if (url.pathname === "/wellness-service/wellness/dailyHeartRate") {
      return reply(JSON.stringify({ restingHeartRate: o.restingHr ?? null }));
    }
    if (url.pathname === "/sleep-service/sleep/dailySleep") {
      return reply(JSON.stringify({ dailySleepDTO: { sleepTimeSeconds: o.sleepS ?? null } }));
    }
    if (url.pathname.startsWith("/weight-service/weight/range/")) return reply(JSON.stringify(o.weights ?? {}));
    if (url.pathname.startsWith("/metrics-service/metrics/maxmet/daily/") && o.vo2max !== undefined) return reply(JSON.stringify(o.vo2max));
    if (url.pathname === "/biometric-service/heartRateZones/v2" && o.zones !== undefined) return reply(JSON.stringify(o.zones));
    return reply("not found", 404);
  };
  return m;
}

// --------------------------------------------------- synthetic GPS (ST-178)
//
// Every track the route tests use is generated here, around a point in the
// open South Atlantic: synthetic, nobody's route. Never commit a real track.

export const ORIGIN = { lat: -40, lon: -30 };
export const EARTH_R = 6371008.8;
const R = EARTH_R;

/** A point `north` and `east` metres from ORIGIN. */
export function at(north: number, east: number): TrackPoint {
  return {
    lat: ORIGIN.lat + (north / R) * (180 / Math.PI),
    lon: ORIGIN.lon + (east / (R * Math.cos((ORIGIN.lat * Math.PI) / 180))) * (180 / Math.PI),
    dist: null,
  };
}

/** Points every `step` metres along straight legs through the given corners (north, east). */
export function legs(corners: [number, number][], step = 5): TrackPoint[] {
  const out: TrackPoint[] = [at(...corners[0])];
  for (let c = 1; c < corners.length; c++) {
    const [n0, e0] = corners[c - 1];
    const [n1, e1] = corners[c];
    const n = Math.max(1, Math.round(Math.hypot(n1 - n0, e1 - e0) / step));
    for (let i = 1; i <= n; i++) out.push(at(n0 + ((n1 - n0) * i) / n, e0 + ((e1 - e0) * i) / n));
  }
  return out;
}

/** A loop of `radius` metres that starts and ends at ORIGIN. */
export function loop(radius: number, n: number): TrackPoint[] {
  const out: TrackPoint[] = [];
  for (let i = 0; i <= n; i++) {
    const a = (2 * Math.PI * i) / n;
    out.push(at(radius * Math.sin(a), radius * (1 - Math.cos(a))));
  }
  return out;
}

/** A small activity FIT with a GPS track, one record a second (positions in semicircles). */
export function gpsFit(track: TrackPoint[], o: { distance?: (i: number) => number; serial?: number; noFix?: number[] } = {}): Uint8Array {
  const M = Profile.MesgNum;
  const start = new Date("2026-03-01T07:00:00Z");
  const t = (s: number) => new Date(start.getTime() + s * 1000);
  const semi = (deg: number) => Math.round((deg * 2 ** 31) / 180);
  const enc = new Encoder();
  const on = (n: number, msg: Record<string, unknown>) => (enc.onMesg as (n: number, m: unknown) => void).call(enc, n, msg);
  on(M.FILE_ID, { type: "activity", manufacturer: "development", product: 1, serialNumber: o.serial ?? 77, timeCreated: start });
  let cum = 0;
  track.forEach((p, i) => {
    if (i > 0) cum += haversine([track[i - 1].lat, track[i - 1].lon], [p.lat, p.lon]);
    const rec: Record<string, unknown> = { timestamp: t(i), heartRate: 140, distance: o.distance ? o.distance(i) : cum };
    if (!o.noFix?.includes(i)) {
      rec.positionLat = semi(p.lat);
      rec.positionLong = semi(p.lon);
    }
    on(M.RECORD, rec);
  });
  on(M.SESSION, {
    timestamp: t(track.length - 1), startTime: start, totalElapsedTime: track.length, totalTimerTime: track.length,
    totalDistance: cum, sport: "running", subSport: "generic",
  });
  return enc.close();
}


// --------------------------------------------------- a synthetic ski day

/** One stretch of a made-up day, in seconds and metres. Skiing swings either side of the line. */
export type SkiPhase =
  | { do: "wait"; s: number }
  | { do: "lift" | "ski" | "walk"; s: number; north: number; east: number; up: number };

/** One record a second through the phases, from `ele` metres at ORIGIN. */
export function skiDay(phases: SkiPhase[], ele = 1900): { t: number; north: number; east: number; ele: number; speed: number; dist: number; phase: number }[] {
  const out = [];
  let [north, east, up, dist, t] = [0, 0, ele, 0, 0];
  let last = { north, east };
  for (const [phase, p] of phases.entries()) {
    const [n0, e0, u0] = [north, east, up];
    for (let i = 1; i <= p.s; i++, t++) {
      if (p.do !== "wait") {
        const f = i / p.s;
        const side = p.do === "ski" ? 18 * Math.sin((2 * Math.PI * i) / 14) * Math.min(1, i / 14, (p.s - i) / 14) : 0;
        const length = Math.hypot(p.north, p.east) || 1;
        north = n0 + p.north * f - (side * p.east) / length;
        east = e0 + p.east * f + (side * p.north) / length;
        up = u0 + p.up * f;
      }
      const speed = Math.hypot(north - last.north, east - last.east);
      dist += speed;
      last = { north, east };
      // A barometer wanders by a metre.
      out.push({ t, north, east, ele: up + Math.sin(t / 9) + 0.4 * Math.sin(t * 1.7), speed, dist, phase });
    }
  }
  return out;
}

/** The day as a Garmin FIT would hold it. `splits` are the watch's own legs, `laps` automatic ones. */
export function skiFit(day: ReturnType<typeof skiDay>, o: {
  subSport?: string;
  descent?: number;
  gps?: boolean;
  serial?: number;
  splits?: { type: "skiRunSplit" | "skiLiftSplit" | "descentSplit"; from: number; to: number; descent?: number; ascent?: number; distance?: number; top?: number }[];
  lapEvery?: number;
} = {}): Uint8Array {
  const M = Profile.MesgNum;
  const start = new Date("2026-02-01T17:00:00Z");
  const t = (s: number) => new Date(start.getTime() + s * 1000);
  const semi = (deg: number) => Math.round((deg * 2 ** 31) / 180);
  const enc = new Encoder();
  const on = (n: number, msg: Record<string, unknown>) => (enc.onMesg as (n: number, m: unknown) => void).call(enc, n, msg);
  on(M.FILE_ID, { type: "activity", manufacturer: "development", product: 1, serialNumber: o.serial ?? 88, timeCreated: start });
  for (const s of day) {
    const p = at(s.north, s.east);
    on(M.RECORD, {
      timestamp: t(s.t), distance: s.dist, enhancedSpeed: s.speed, enhancedAltitude: s.ele,
      ...(o.gps === false ? {} : { positionLat: semi(p.lat), positionLong: semi(p.lon) }),
    });
  }
  const end = day[day.length - 1];
  const lap = o.lapEvery ?? day.length;
  for (let i = 0; i * lap < day.length; i++) {
    const [a, b] = [day[i * lap], day[Math.min(day.length, (i + 1) * lap) - 1]];
    on(M.LAP, { messageIndex: i, timestamp: t(b.t), startTime: t(a.t), totalElapsedTime: b.t - a.t, totalTimerTime: b.t - a.t, totalDistance: b.dist - a.dist });
  }
  for (const [i, s] of (o.splits ?? []).entries()) {
    on(M.SPLIT, {
      messageIndex: i, splitType: s.type, startTime: t(s.from), endTime: t(s.to), totalElapsedTime: s.to - s.from,
      ...(s.descent === undefined ? {} : { totalDescent: s.descent }), ...(s.ascent === undefined ? {} : { totalAscent: s.ascent }),
      ...(s.distance === undefined ? {} : { totalDistance: s.distance }), ...(s.top === undefined ? {} : { maxSpeed: s.top }),
    });
  }
  on(M.SESSION, {
    timestamp: t(end.t), startTime: start, totalElapsedTime: end.t, totalTimerTime: end.t, totalDistance: end.dist,
    ...(o.descent === undefined ? {} : { totalDescent: o.descent }), sport: "alpineSkiing", subSport: o.subSport ?? "resort",
  });
  return enc.close();
}
