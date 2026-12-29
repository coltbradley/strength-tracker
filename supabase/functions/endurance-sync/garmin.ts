// Garmin Connect Personal API: the owner's own account, pull only.
//
// Auth (verified 2026-12-06, matches github.com/garmin/connect-personal-api-python):
//   POST {BASE}/personalapitoken-service/personal-api/personal-api-key/token
//   with `Authorization: ApiKey <key>` and no body returns a plain-text JWT,
//   valid 24 h, no refresh. Data calls send `Authorization: Bearer <jwt>`.
// The reference client renews a cached token within an hour of expiry and ties
// the cache to a fingerprint of the key; this does the same.
//
// The KEY never leaves this module except in the one header that needs it,
// and is never logged or put in an error message. Errors carry HTTP status and
// a short reason only, because they are stored in integration_status where the
// owner reads them.
//
// Response shapes for wellness and weight are NOT documented by Garmin's README
// (only paths are). The parsers below read the field names Garmin Connect has
// used for years and treat anything else as UNKNOWN (null), never as zero. The
// first real sync should be checked against them (PR notes).

export const BASE_URL = "https://personal.connectapi.garmin.com";
export const TOKEN_PATH = "/personalapitoken-service/personal-api/personal-api-key/token";
/** Both paths are in Garmin's own client (connect-personal-api-python 1.1). */
export const VO2MAX_PATH = "/metrics-service/metrics/maxmet/daily";
export const HEART_RATE_ZONES_PATH = "/biometric-service/heartRateZones/v2";
/** Garmin answers a range over 367 days with an empty HTTP 400 (reported, not documented). */
export const VO2MAX_RANGE_DAYS = 366;
const REFRESH_WINDOW_S = 60 * 60;
/** One request; a hung Garmin must not hold the sweep past its own budget. */
const TIMEOUT_MS = 30_000;

export type Fetch = (input: string, init?: RequestInit) => Promise<Response>;

export class GarminError extends Error {
  constructor(
    message: string,
    readonly status: number | null,
    readonly retryable: boolean,
    /** Seconds the provider asked to be left alone (Retry-After), or null. */
    readonly retryAfterS: number | null = null,
  ) {
    super(message);
  }
}

const MAX_RETRY_AFTER_S = 24 * 60 * 60;

/** A Retry-After header (seconds, or an HTTP date) in seconds from now, at most a day; null when absent or unreadable. */
export function retryAfterSeconds(header: string | null, nowMs = Date.now()): number | null {
  const v = header?.trim() ?? "";
  if (v === "") return null;
  const s = /^\d+$/.test(v) ? Number(v) : Math.ceil((Date.parse(v) - nowMs) / 1000);
  return s > 0 ? Math.min(s, MAX_RETRY_AFTER_S) : null;
}

/**
 * A bound on a stretch of Garmin work (a run, or one stage of it), on top of
 * each request's own 30 s timeout (BE-076). When its signal aborts, the
 * request in flight is cut off and no new one starts.
 */
export interface Deadline {
  readonly signal: AbortSignal;
  /** How a cut-off request names it: "the activity stage's 40 s deadline". */
  readonly label: string;
}

/**
 * Garmin did not answer before a deadline passed. Garmin hanging, so
 * retryable: the stage it was in stops as for any retryable failure.
 */
export class GarminDeadlineError extends GarminError {
  constructor(what: string, readonly label: string) {
    super(`Garmin did not answer the ${what} request within ${label}.`, null, true);
  }
}

/** A deadline `ms` from now; `release` clears its timer. `ms <= 0` has already passed. */
export function startDeadline(label: string, ms: number): Deadline & { release(): void } {
  const ctl = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  if (!(ms > 0)) ctl.abort();
  else if (ms <= 2_147_483_647) timer = setTimeout(() => ctl.abort(), ms);
  return { signal: ctl.signal, label, release: () => clearTimeout(timer) };
}

/** The request's own timeout, and the deadline's signal when there is one. */
function requestSignal(deadline: Deadline | null | undefined): AbortSignal {
  const own = AbortSignal.timeout(TIMEOUT_MS);
  return deadline ? AbortSignal.any([own, deadline.signal]) : own;
}

/** The deadline error for `what` once `deadline` has passed, else null. */
function cutOff(what: string, deadline: Deadline | null | undefined): GarminDeadlineError | null {
  return deadline?.signal.aborted ? new GarminDeadlineError(what, deadline.label) : null;
}

export interface CachedToken {
  token: string;
  /** epoch seconds */
  expiresAt: number;
  keyFingerprint: string;
}

export async function sha256Hex(data: Uint8Array | string): Promise<string> {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  const digest = await crypto.subtle.digest("SHA-256", new Uint8Array(bytes));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function keyFingerprint(key: string, base = BASE_URL): Promise<string> {
  return sha256Hex(`${base}\0${key}`);
}

/** The `exp` claim of a JWT, unverified (we are its recipient, not its judge). */
export function jwtExp(token: string): number | null {
  try {
    const part = token.split(".")[1];
    if (!part) return null;
    const json = atob(part.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(part.length / 4) * 4, "="));
    const exp = (JSON.parse(json) as { exp?: unknown }).exp;
    return typeof exp === "number" && Number.isFinite(exp) ? exp : null;
  } catch {
    return null;
  }
}

/**
 * Garmin refused the key itself at the token exchange (401/403): a person has
 * to fix the key, and asking again with the same one gets the same answer.
 * Not a refused bearer on a data call, which a fresh mint can cure.
 */
export class GarminKeyRejected extends GarminError {
  constructor(message: string, status: number) {
    super(message, status, false);
  }
}

/**
 * A short one-way tag of a key Garmin rejected, kept in the owner-readable
 * status so the scheduled sweep can tell that same key from a new one. 64 bits
 * of a SHA-256 domain-separated from keyFingerprint (the token cache's), so it
 * says "same key or not" and correlates with nothing else.
 */
export async function rejectedKeyTag(key: string, base = BASE_URL): Promise<string> {
  return (await sha256Hex(`credential-rejected\0${base}\0${key}`)).slice(0, 16);
}

function statusError(what: string, status: number, headers: Headers): GarminError {
  if (status === 401 || status === 403) {
    if (what === "token") {
      return new GarminKeyRejected(
        `Garmin rejected the Personal API key (HTTP ${status}). Check the key in Vault: it is 133 characters, and a hidden password prompt can truncate it to 128.`,
        status,
      );
    }
    return new GarminError(`Garmin refused the bearer token for ${what} (HTTP ${status}).`, status, false);
  }
  if (status === 404) return new GarminError(`Garmin has no ${what} (HTTP 404).`, status, false);
  const retryable = status === 429 || status >= 500;
  return new GarminError(`Garmin ${what} failed (HTTP ${status}).`, status, retryable, retryable ? retryAfterSeconds(headers.get("retry-after")) : null);
}

/**
 * A body that fails mid-stream (headers arrived, the connection did not hold)
 * is Garmin's transient failure, not ours: retryable, and never the raw error,
 * which can quote the request.
 */
async function readBody<T>(read: () => Promise<T>, what: string, deadline?: Deadline | null): Promise<T> {
  try {
    return await read();
  } catch {
    throw cutOff(what, deadline) ?? new GarminError(`Garmin ${what} response was cut off.`, null, true);
  }
}

/** Exchange the key for a bearer token, within `deadline` too when one is given. */
export async function mintToken(key: string, fetchFn: Fetch, base = BASE_URL, deadline?: Deadline | null): Promise<CachedToken> {
  const what = "API key exchange";
  const late = cutOff(what, deadline);
  if (late) throw late;
  let res: Response;
  try {
    res = await fetchFn(`${base}${TOKEN_PATH}`, {
      method: "POST",
      headers: { Accept: "*/*", Authorization: `ApiKey ${key}` },
      signal: requestSignal(deadline),
    });
  } catch {
    throw cutOff(what, deadline) ?? new GarminError("Could not reach Garmin to exchange the API key.", null, true);
  }
  if (!res.ok) {
    await res.body?.cancel();
    throw statusError("token", res.status, res.headers);
  }
  const token = (await readBody(() => res.text(), "token", deadline)).trim();
  const exp = jwtExp(token);
  if (!exp) throw new GarminError("Garmin's token endpoint did not return a JWT with an exp claim.", res.status, false);
  return { token, expiresAt: exp, keyFingerprint: await keyFingerprint(key, base) };
}

/** A cached token is reused only for the same key and with an hour to spare. */
export function tokenUsable(cached: CachedToken | null, fingerprint: string, nowS: number): boolean {
  return cached !== null && cached.keyFingerprint === fingerprint &&
    cached.expiresAt - nowS > REFRESH_WINDOW_S;
}

export class GarminClient {
  /** The current stage's deadline (BE-076); null leaves each request its own timeout alone. */
  private deadline: Deadline | null = null;

  constructor(
    private token: string,
    private readonly fetchFn: Fetch,
    private readonly base = BASE_URL,
    /** Called once on a 401 with the old token; returns a fresh one, within the deadline it is given. */
    private readonly renew: ((deadline: Deadline | null) => Promise<string>) | null = null,
  ) {}

  /** Bound every request from now on by `d` as well as its own timeout; null lifts it. */
  setDeadline(d: Deadline | null): void {
    this.deadline = d;
  }

  private read<T>(read: () => Promise<T>, what: string): Promise<T> {
    return readBody(read, what, this.deadline);
  }

  private async get(path: string, what: string, accept = "application/json"): Promise<Response> {
    for (let attempt = 0; attempt < 2; attempt++) {
      // A deadline that has passed starts nothing.
      const late = cutOff(what, this.deadline);
      if (late) throw late;
      let res: Response;
      try {
        res = await this.fetchFn(`${this.base}${path}`, {
          headers: { Accept: accept, Authorization: `Bearer ${this.token}` },
          signal: requestSignal(this.deadline),
        });
      } catch {
        throw cutOff(what, this.deadline) ?? new GarminError(`Could not reach Garmin for ${what}.`, null, true);
      }
      if (res.status === 401 && attempt === 0 && this.renew) {
        await res.body?.cancel();
        this.token = await this.renew(this.deadline);
        continue;
      }
      if (!res.ok) {
        await res.body?.cancel();
        throw statusError(what, res.status, res.headers);
      }
      return res;
    }
    throw new GarminError(`Garmin refused ${what} after renewing the token.`, 401, false);
  }

  async json(path: string, what: string): Promise<unknown> {
    const res = await this.get(path, what);
    const text = await this.read(() => res.text(), what);
    if (text.trim() === "") return null;
    try {
      return JSON.parse(text);
    } catch {
      throw new GarminError(`Garmin ${what} was not JSON.`, res.status, true);
    }
  }

  /**
   * One page of the activity list, newest first. Only a JSON array of at most
   * `limit` activities, each an object with an activityId, is a page; `[]` and
   * a 204 are an honest "nothing". Anything else that comes back as a success
   * (Garmin's error page, an error object, null, an empty body, a changed
   * envelope) throws, retryable: read as "no new activities" it would let the
   * run record success and clear a pending backfill over activities it never
   * saw (A-76). The message gives the status and the body's shape, never its
   * content, which can hold the owner's data.
   */
  async listActivities(start: number, limit: number, startDate: string, endDate: string): Promise<GarminActivitySummary[]> {
    const q = new URLSearchParams({ start: String(start), limit: String(limit), startDate, endDate });
    const what = "activity list";
    const res = await this.get(`/activitylist-service/activities/search/activities?${q}`, what);
    if (res.status === 204) {
      await res.body?.cancel();
      return [];
    }
    const text = await this.read(() => res.text(), what);
    const malformed = (shape: string) =>
      new GarminError(
        `Garmin ${what} (${startDate} to ${endDate}, from row ${start}) answered HTTP ${res.status} with ${shape}, not a list of activities.`,
        res.status,
        true,
      );
    if (text.trim() === "") throw malformed("an empty body");
    let body: unknown;
    try {
      body = JSON.parse(text);
    } catch {
      throw malformed(`a body that is not JSON (${mediaType(res.headers.get("content-type"))})`);
    }
    if (!Array.isArray(body)) throw malformed(shapeOf(body));
    if (body.length > limit) throw malformed(`an array of ${body.length}, more than the ${limit} asked for`);
    const bad = body.filter((row) => !isActivity(row)).length;
    if (bad > 0) throw malformed(`an array of ${body.length}, ${bad} of them not an activity (no activityId)`);
    return body as GarminActivitySummary[];
  }

  /** The original file: a ZIP holding `<id>_ACTIVITY.fit` (byte-identical to the watch's, ST-104). */
  async downloadActivity(id: string): Promise<Uint8Array> {
    const res = await this.get(
      `/download-service/files/activity/${encodeURIComponent(id)}`,
      `activity ${id} file`,
      "application/zip, application/x-zip-compressed, application/octet-stream",
    );
    return new Uint8Array(await this.read(() => res.arrayBuffer(), `activity ${id} file`));
  }

  hrvRange(start: string, end: string): Promise<unknown> {
    return this.json(`/hrv-service/hrv/daily/${start}/${end}`, "HRV");
  }

  dailyHeartRate(date: string): Promise<unknown> {
    return this.json(`/wellness-service/wellness/dailyHeartRate?date=${date}`, "daily heart rate");
  }

  dailySleep(date: string): Promise<unknown> {
    return this.json(`/sleep-service/sleep/dailySleep?date=${date}`, "sleep");
  }

  weightRange(start: string, end: string): Promise<unknown> {
    return this.json(`/weight-service/weight/range/${start}/${end}?includeAll=true`, "weight");
  }

  /** At most VO2MAX_RANGE_DAYS days; the filter leaves out what a walk or a ride changed. */
  vo2MaxRange(start: string, end: string): Promise<unknown> {
    return this.json(`${VO2MAX_PATH}/${start}/${end}?sport=RUNNING`, "VO2 max");
  }

  heartRateZones(): Promise<unknown> {
    return this.json(HEART_RATE_ZONES_PATH, "heart rate zones");
  }
}

// ------------------------------------------------------------ response shapes

export interface GarminActivitySummary {
  activityId?: number | string;
  activityName?: string;
  startTimeGMT?: string;
  activityType?: { typeKey?: string };
  duration?: number;
  elapsedDuration?: number;
  movingDuration?: number;
  distance?: number;
  elevationGain?: number;
  elevationLoss?: number;
  averageHR?: number;
  maxHR?: number;
  avgPower?: number;
  averageRunningCadenceInStepsPerMinute?: number;
  [k: string]: unknown;
}

const obj = (v: unknown): Record<string, unknown> | null =>
  v !== null && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const arr = (v: unknown): unknown[] => (Array.isArray(v) ? v : []);

/** A listed activity: an object with an id the download can name. */
function isActivity(v: unknown): boolean {
  const id = obj(v)?.activityId;
  return (typeof id === "number" && Number.isFinite(id)) || (typeof id === "string" && id.trim() !== "");
}

/**
 * What a JSON body is, never what it says: an error object can quote the
 * account, and this text is stored in integration_status and logged.
 */
export function shapeOf(body: unknown): string {
  if (body === null) return "null";
  if (Array.isArray(body)) return `an array of ${body.length}`;
  if (typeof body === "object") {
    const n = Object.keys(body as object).length;
    return `an object with ${n} key${n === 1 ? "" : "s"}`;
  }
  return `a ${typeof body}`;
}

/** The response's media type when it looks like one ("text/html"), else a placeholder. */
function mediaType(header: string | null): string {
  const t = (header ?? "").split(";")[0].trim().toLowerCase();
  return /^[a-z0-9.+-]{1,40}\/[a-z0-9.+-]{1,60}$/.test(t) ? t : "no readable content type";
}

/**
 * HRV: { hrvSummaries: [{ calendarDate, lastNightAvg }] } -> date -> ms.
 * wellness_daily.hrv_overnight_ms is numeric(6,1) in (0, 1000): anything
 * outside is a broken reading and is dropped, not stored.
 */
export function parseHrv(body: unknown): Map<string, number> {
  const out = new Map<string, number>();
  for (const s of arr(obj(body)?.hrvSummaries)) {
    const o = obj(s);
    const d = typeof o?.calendarDate === "string" ? o.calendarDate : null;
    const raw = typeof o?.lastNightAvg === "number" ? Math.round(o.lastNightAvg * 10) / 10 : null;
    const v = raw !== null && raw > 0 && raw < 1000 ? raw : null;
    if (d && v !== null) out.set(d, v);
  }
  return out;
}

/** Daily heart rate: { restingHeartRate } (sometimes nested). */
export function parseRestingHr(body: unknown): number | null {
  const o = obj(body);
  const v = o?.restingHeartRate ?? obj(o?.heartRateDTO)?.restingHeartRate;
  return typeof v === "number" && v >= 20 && v <= 250 ? Math.round(v) : null;
}

/** Sleep: { dailySleepDTO: { sleepTimeSeconds } }. */
export function parseSleepSeconds(body: unknown): number | null {
  const dto = obj(obj(body)?.dailySleepDTO) ?? obj(body);
  const v = dto?.sleepTimeSeconds;
  return typeof v === "number" && v >= 0 && v <= 86400 ? Math.round(v) : null;
}

export interface Vo2MaxDay {
  day: string;
  vo2max_running: number;
}

/**
 * VO2 max: [{ generic: { calendarDate, vo2MaxPreciseValue, vo2MaxValue } }],
 * one entry for each day a run changed the estimate. Null when this is not
 * that: the names are not documented (seen on the owner's own key 2026-12-28), so an answer that holds readings none of
 * which can be read is "could not be read", never "no readings". An empty body
 * is an honest nothing.
 */
export function parseVo2Max(body: unknown): Vo2MaxDay[] | null {
  if (body === null) return [];
  if (!Array.isArray(body)) return null;
  const out = new Map<string, number>();
  let readings = 0;
  for (const entry of body) {
    if (obj(entry) === null) return null;
    const g = obj(obj(entry)?.generic);
    if (g === null) continue;
    readings++;
    const v = typeof g.vo2MaxPreciseValue === "number" ? g.vo2MaxPreciseValue : g.vo2MaxValue;
    if (typeof g.calendarDate !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(g.calendarDate) || typeof v !== "number") continue;
    const rounded = Math.round(v * 10) / 10;
    if (rounded >= 10 && rounded < 100) out.set(g.calendarDate, rounded);
  }
  if (readings > 0 && out.size === 0) return null;
  return [...out].map(([day, vo2max_running]) => ({ day, vo2max_running })).sort((a, b) => (a.day < b.day ? -1 : 1));
}

/**
 * Heart rate zones: [{ sport, lactateThresholdHeartRateUsed, ... }]. The
 * running profile's threshold, else the default one's; `bpm` null when it has
 * none. Null when this is not a list of profiles.
 */
export function parseThreshold(body: unknown): { bpm: number | null } | null {
  if (!Array.isArray(body) || body.some((p) => typeof obj(p)?.sport !== "string")) return null;
  const read = (sport: string) => {
    const v = obj(body.find((p) => obj(p)?.sport === sport))?.lactateThresholdHeartRateUsed;
    return typeof v === "number" && v >= 80 && v <= 230 ? Math.round(v) : null;
  };
  return { bpm: read("RUNNING") ?? read("DEFAULT") };
}

export interface WeightSample {
  external_id: string;
  measured_at: string;
  weight_kg: number;
  source_device: string | null;
}

export interface ParsedWeights {
  samples: WeightSample[];
  /**
   * Readings left out because they carry only Garmin's `date`, which is the
   * scale's LOCAL wall-clock time encoded as if it were UTC epoch ms. Read as
   * UTC it is off by the athlete's offset, and the zone the scale was in when
   * it weighed (travel) is not in the response, so the reading cannot be
   * placed honestly. Skipped and counted, never guessed.
   */
  skippedNoUtcTime: number;
}

/**
 * Weight: { dailyWeightSummaries: [{ allWeightMetrics: [ { samplePk,
 * timestampGMT (UTC ms), date (local ms), weight (grams), sourceType } ] }] },
 * or a flat dateWeightList. Only `timestampGMT` places a reading. Grams to kg
 * at two decimals (bodyweight_log is numeric(5,2)).
 */
export function parseWeights(body: unknown): ParsedWeights {
  const o = obj(body);
  const metrics: unknown[] = [];
  for (const day of arr(o?.dailyWeightSummaries)) metrics.push(...arr(obj(day)?.allWeightMetrics));
  metrics.push(...arr(o?.dateWeightList));
  const seen = new Set<string>();
  const out: WeightSample[] = [];
  const skipped = new Set<string>();
  for (const m of metrics) {
    const x = obj(m);
    if (!x) continue;
    const id = x.samplePk ?? x.samplePK;
    const g = typeof x.weight === "number" ? x.weight : null;
    if ((typeof id !== "number" && typeof id !== "string") || g === null) continue;
    const key = String(id);
    const ms = typeof x.timestampGMT === "number" && Number.isFinite(x.timestampGMT) ? x.timestampGMT : null;
    if (ms === null) {
      if (!seen.has(key)) skipped.add(key);
      continue;
    }
    const kg = Math.round(g / 10) / 100;
    if (!(kg > 0 && kg < 1000)) continue;
    if (seen.has(key)) continue;
    seen.add(key);
    skipped.delete(key);
    out.push({
      external_id: key.slice(0, 80),
      measured_at: new Date(ms).toISOString(),
      weight_kg: kg,
      source_device: typeof x.sourceType === "string" ? x.sourceType.slice(0, 120) : null,
    });
  }
  return { samples: out, skippedNoUtcTime: skipped.size };
}
