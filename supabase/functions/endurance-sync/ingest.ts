// The one place files and Garmin responses become rows.
//
// Everything that touches the database goes through `Store`, so this module is
// tested against an in-memory store and a mocked Garmin (ingest.test.ts) and
// runs in production against supabase-js (store.ts). Deduplication is NOT
// here: it is the before/after-insert triggers in 20261207020100, so an upload,
// the Garmin pull and any later source cannot disagree about it.
import {
  type CachedToken,
  type Fetch,
  GarminClient,
  type GarminActivitySummary,
  GarminError,
  keyFingerprint,
  mintToken,
  parseHrv,
  parseRestingHr,
  parseSleepSeconds,
  parseWeights,
  sha256Hex,
  tokenUsable,
  type WeightSample,
} from "./garmin.ts";
import {
  bpm,
  FIDELITY,
  type LapRow,
  name as cleanName,
  nonNeg,
  type NormalizedActivity,
  type Origin,
  type ParsedActivity,
  pollSince,
  secs,
  type Source,
  type StreamRow,
  whenUtc,
} from "./normalize.ts";
import { detectFormat, ParseError, parseActivityFile } from "./parse.ts";
import { isZip, unzip, ZipError } from "./zip.ts";

export interface WellnessRow {
  user_id: string;
  day: string;
  source: "garmin";
  origin: "garmin_api";
  resting_hr: number | null;
  hrv_overnight_ms: number | null;
  sleep_s: number | null;
}

export interface StatusPatch {
  last_attempt_at?: string;
  last_success_at?: string;
  last_error?: string | null;
  last_error_at?: string | null;
  last_error_retryable?: boolean | null;
  last_result?: unknown;
  key_expires_at?: string | null;
}

export interface Store {
  findActivity(userId: string, source: Source, externalId: string): Promise<{ id: string; duplicate_of: string | null } | null>;
  /** Insert; null when (user, source, external_id) already exists. */
  insertActivity(userId: string, row: NormalizedActivity): Promise<{ id: string; duplicate_of: string | null } | null>;
  insertLaps(userId: string, activityId: string, laps: LapRow[]): Promise<void>;
  insertStreams(userId: string, activityId: string, streams: StreamRow[]): Promise<void>;
  /** Idempotent: an object already at `path` is success (same content hash). */
  putRawFile(path: string, bytes: Uint8Array, contentType: string): Promise<void>;
  upsertWellness(rows: WellnessRow[]): Promise<void>;
  /** Insert scale readings, skipping sample ids already held. Returns inserted count. */
  insertBodyweight(userId: string, rows: WeightSample[]): Promise<number>;
  garminConnection(userId: string): Promise<{ vaultSecret: string; enabled: boolean; keyExpiresAt: string | null } | null>;
  readVaultSecret(name: string): Promise<string | null>;
  readToken(userId: string): Promise<CachedToken | null>;
  saveToken(userId: string, token: CachedToken): Promise<void>;
  dropToken(userId: string): Promise<void>;
  writeStatus(userId: string, provider: "garmin", patch: StatusPatch): Promise<void>;
  newestStartedAt(userId: string, source: Source): Promise<string | null>;
  garminUsers(): Promise<string[]>;
}

const EXT: Record<ParsedActivity["format"], string> = { fit: "fit", gpx: "gpx", tcx: "tcx" };
const MIME: Record<ParsedActivity["format"], string> = {
  fit: "application/vnd.ant.fit",
  gpx: "application/gpx+xml",
  tcx: "application/vnd.garmin.tcx+xml",
};

export interface IngestResult {
  name: string;
  status: "inserted" | "duplicate" | "already_held" | "rejected";
  activity_id?: string;
  duplicate_of?: string | null;
  format?: string;
  laps?: number;
  streams?: number;
  error?: string;
}

/**
 * Store the raw file, insert the activity, and (for a canonical row) its laps
 * and streams. Idempotent on (user, source, external_id): a replay returns
 * already_held and writes nothing.
 */
export async function ingestParsed(
  store: Store,
  userId: string,
  fileName: string,
  bytes: Uint8Array,
  parsed: ParsedActivity,
  opts: { source: Source; origin: Origin; fidelity: number; externalId?: string; name?: string | null },
): Promise<IngestResult> {
  const sha = await sha256Hex(bytes);
  const externalId = opts.externalId ?? sha;
  const held = await store.findActivity(userId, opts.source, externalId);
  if (held) return { name: fileName, status: "already_held", activity_id: held.id, duplicate_of: held.duplicate_of };

  const path = `${userId}/${sha}.${EXT[parsed.format]}`;
  // The file first: a row must never point at a file that is not there.
  await store.putRawFile(path, bytes, MIME[parsed.format]);

  const row: NormalizedActivity = {
    ...parsed.activity,
    name: cleanName(opts.name ?? parsed.activity.name ?? null),
    source: opts.source,
    external_id: externalId,
    origin: opts.origin,
    fidelity: opts.fidelity,
    raw_sha256: sha,
    raw_file_path: path,
  };
  const inserted = await store.insertActivity(userId, row);
  if (!inserted) {
    const again = await store.findActivity(userId, opts.source, externalId);
    return { name: fileName, status: "already_held", activity_id: again?.id, duplicate_of: again?.duplicate_of ?? null };
  }
  // A lower-fidelity copy keeps its raw file (re-parseable) but not a second
  // set of laps and streams: readers take the canonical row's.
  if (inserted.duplicate_of === null) {
    await store.insertLaps(userId, inserted.id, parsed.laps);
    await store.insertStreams(userId, inserted.id, parsed.streams);
  }
  return {
    name: fileName,
    status: inserted.duplicate_of === null ? "inserted" : "duplicate",
    activity_id: inserted.id,
    duplicate_of: inserted.duplicate_of,
    format: parsed.format,
    laps: inserted.duplicate_of === null ? parsed.laps.length : 0,
    streams: inserted.duplicate_of === null ? parsed.streams.length : 0,
  };
}

// ------------------------------------------------------------------ uploads

export const UPLOAD_MAX_BYTES = 25 * 1024 * 1024;
const UPLOAD_MAX_FILES = 200;

/**
 * An athlete's own file: FIT, GPX, TCX, or a ZIP of them (Export Original, a
 * Strava or Garmin export split small enough to send). One level of nested ZIP
 * is opened, which is how Garmin's account export packs its originals. The
 * content hash is the external id, so uploading the same file twice is a no-op.
 */
export async function ingestUpload(
  store: Store,
  userId: string,
  fileName: string,
  bytes: Uint8Array,
): Promise<IngestResult[]> {
  const files: { name: string; bytes: Uint8Array }[] = [];
  if (isZip(bytes)) {
    for (const e of await unzip(bytes)) {
      if (isZip(e.bytes)) {
        for (const inner of await unzip(e.bytes)) files.push({ name: `${e.name}/${inner.name}`, bytes: inner.bytes });
      } else {
        files.push(e);
      }
    }
  } else {
    files.push({ name: fileName, bytes });
  }
  const candidates = files.filter((f) => detectFormat(f.name, f.bytes) !== null);
  if (candidates.length === 0) {
    return [{ name: fileName, status: "rejected", error: "No FIT, GPX or TCX file found." }];
  }
  if (candidates.length > UPLOAD_MAX_FILES) {
    return [{ name: fileName, status: "rejected", error: `More than ${UPLOAD_MAX_FILES} activity files; split the archive.` }];
  }
  const source: Source = candidates.length === 1 ? "fit_upload" : "archive";
  const results: IngestResult[] = [];
  for (const f of candidates) {
    try {
      const parsed = parseActivityFile(f.name, f.bytes);
      const fidelity = parsed.format === "fit" ? FIDELITY.athleteFit : FIDELITY.gpxOrTcx;
      results.push(await ingestParsed(store, userId, f.name, f.bytes, parsed, { source, origin: "athlete_file", fidelity }));
    } catch (e) {
      if (!(e instanceof ParseError) && !(e instanceof ZipError)) throw e;
      results.push({ name: f.name, status: "rejected", error: e.message });
    }
  }
  return results;
}

// ------------------------------------------------------------- Garmin pull

export interface GarminDeps {
  fetchFn: Fetch;
  now: () => Date;
  base?: string;
}

export interface GarminRunResult {
  status: "not_connected" | "disabled" | "ok" | "failed";
  activities?: { listed: number; inserted: number; duplicates: number; already_held: number; summary_only: number; deferred: number };
  wellness_days?: number;
  weights_inserted?: number;
  key_expires_at?: string | null;
  errors?: string[];
  retryable?: boolean;
}

const OVERLAP_MS = 48 * 3_600_000;
const FIRST_SYNC_DAYS = 30;
const PAGE = 100;
const MAX_PAGES = 20;
/** Downloads per run. Oldest first, so the next run resumes where this stopped. */
export const MAX_DOWNLOADS_PER_RUN = 25;

const isoDate = (d: Date) => d.toISOString().slice(0, 10);

function summaryRow(s: GarminActivitySummary): NormalizedActivity | null {
  const started = whenUtc(s.startTimeGMT);
  const elapsed = secs(s.elapsedDuration ?? s.duration);
  if (!started || elapsed === null || s.activityId === undefined) return null;
  return {
    source: "garmin",
    external_id: String(s.activityId),
    sport_raw: String(s.activityType?.typeKey ?? "unknown").slice(0, 80),
    started_at: started,
    elapsed_s: elapsed,
    moving_s: secs(s.movingDuration),
    distance_m: nonNeg(s.distance),
    ascent_m: nonNeg(s.elevationGain),
    descent_m: nonNeg(s.elevationLoss),
    avg_hr: bpm(s.averageHR),
    max_hr: bpm(s.maxHR),
    avg_power_w: nonNeg(s.avgPower),
    avg_cadence: nonNeg(s.averageRunningCadenceInStepsPerMinute),
    name: cleanName(s.activityName),
    origin: "garmin_api",
    fidelity: FIDELITY.apiSummary,
    source_device: null,
    power_source: null,
    fit_file_id: null,
    raw_sha256: null,
    raw_file_path: null,
  };
}

async function fitFromDownload(bytes: Uint8Array, id: string): Promise<Uint8Array> {
  if (!isZip(bytes)) return bytes;
  const entries = await unzip(bytes);
  const fit = entries.find((e) => e.name.toLowerCase() === `${id}_activity.fit`) ??
    entries.find((e) => e.name.toLowerCase().endsWith(".fit"));
  if (!fit) throw new ParseError(`download for ${id} held no .fit file`);
  return fit.bytes;
}

async function bearer(store: Store, userId: string, key: string, deps: GarminDeps): Promise<{ token: string; renew: () => Promise<string> }> {
  const fp = await keyFingerprint(key, deps.base);
  const nowS = Math.floor(deps.now().getTime() / 1000);
  const mint = async () => {
    const t = await mintToken(key, deps.fetchFn, deps.base);
    await store.saveToken(userId, t);
    return t.token;
  };
  const cached = await store.readToken(userId);
  const token = tokenUsable(cached, fp, nowS) ? cached!.token : await mint();
  return {
    token,
    renew: async () => {
      await store.dropToken(userId);
      return await mint();
    },
  };
}

/**
 * Pull new activities (original FIT), wellness and scale weight for one user.
 * Each of the three parts runs even if another failed; the run's outcome and
 * the first error are written to integration_status for the owner to see.
 */
export async function syncGarmin(
  store: Store,
  userId: string,
  deps: GarminDeps,
  opts: { since?: Date } = {},
): Promise<GarminRunResult> {
  const conn = await store.garminConnection(userId);
  if (!conn) return { status: "not_connected" };
  if (!conn.enabled) return { status: "disabled" };
  const now = deps.now();
  const errors: GarminError[] = [];
  await store.writeStatus(userId, "garmin", { last_attempt_at: now.toISOString(), key_expires_at: conn.keyExpiresAt });

  const fail = async (e: GarminError): Promise<GarminRunResult> => {
    await store.writeStatus(userId, "garmin", {
      last_error: e.message.slice(0, 500), last_error_at: now.toISOString(), last_error_retryable: e.retryable,
    });
    return { status: "failed", errors: [e.message], retryable: e.retryable, key_expires_at: conn.keyExpiresAt };
  };

  const key = await store.readVaultSecret(conn.vaultSecret);
  if (!key) return await fail(new GarminError(`No Garmin Personal API key in Vault under "${conn.vaultSecret}".`, null, false));

  let client: GarminClient;
  try {
    const b = await bearer(store, userId, key, deps);
    client = new GarminClient(b.token, deps.fetchFn, deps.base, b.renew);
  } catch (e) {
    if (e instanceof GarminError) return await fail(e);
    throw e;
  }

  // --- activities
  const acts = { listed: 0, inserted: 0, duplicates: 0, already_held: 0, summary_only: 0, deferred: 0 };
  const since = opts.since ??
    pollSince(await store.newestStartedAt(userId, "garmin"), now.getTime(), OVERLAP_MS, FIRST_SYNC_DAYS);
  try {
    const listed: GarminActivitySummary[] = [];
    for (let page = 0; page < MAX_PAGES; page++) {
      const rows = await client.listActivities(page * PAGE, PAGE, isoDate(since), isoDate(new Date(now.getTime() + 86_400_000)));
      listed.push(...rows);
      if (rows.length < PAGE) break;
    }
    acts.listed = listed.length;
    // Oldest first, so a capped run leaves only NEWER work for the next one,
    // which resumes from the newest row held.
    listed.sort((a, b) => String(a.startTimeGMT ?? "").localeCompare(String(b.startTimeGMT ?? "")));
    let downloads = 0;
    for (const s of listed) {
      if (s.activityId === undefined) continue;
      const id = String(s.activityId);
      if (await store.findActivity(userId, "garmin", id)) {
        acts.already_held++;
        continue;
      }
      if (downloads >= MAX_DOWNLOADS_PER_RUN) {
        acts.deferred++;
        continue;
      }
      downloads++;
      let result: IngestResult | null = null;
      try {
        const fit = await fitFromDownload(await client.downloadActivity(id), id);
        const parsed = parseActivityFile(`${id}.fit`, fit);
        result = await ingestParsed(store, userId, `${id}.fit`, fit, parsed, {
          source: "garmin", origin: "garmin_api", fidelity: FIDELITY.garminApiFit, externalId: id, name: s.activityName ?? null,
        });
      } catch (e) {
        // A retryable failure stops the activity part so nothing newer is
        // held ahead of it; the next run starts again from here.
        if (e instanceof GarminError && e.retryable) throw e;
        if (!(e instanceof GarminError) && !(e instanceof ParseError) && !(e instanceof ZipError)) throw e;
        // No usable file: hold the summary so the effort still counts, at the
        // lowest fidelity, and say so.
        const row = summaryRow(s);
        if (row) {
          const ins = await store.insertActivity(userId, row);
          if (ins) acts.summary_only++;
        }
        errors.push(new GarminError(`activity ${id}: ${e.message}`, e instanceof GarminError ? e.status : null, false));
        continue;
      }
      if (result.status === "inserted") acts.inserted++;
      else if (result.status === "duplicate") acts.duplicates++;
      else acts.already_held++;
    }
  } catch (e) {
    if (!(e instanceof GarminError)) throw e;
    errors.push(e);
  }

  // --- wellness: resting HR, overnight HRV, sleep (never a composite)
  let wellnessDays = 0;
  const days = Math.min(FIRST_SYNC_DAYS, Math.max(1, Math.ceil((now.getTime() - since.getTime()) / 86_400_000)));
  try {
    const first = new Date(now.getTime() - (days - 1) * 86_400_000);
    const hrv = parseHrv(await client.hrvRange(isoDate(first), isoDate(now)));
    const rows: WellnessRow[] = [];
    for (let i = 0; i < days; i++) {
      const day = isoDate(new Date(first.getTime() + i * 86_400_000));
      const resting = parseRestingHr(await client.dailyHeartRate(day));
      const sleep = parseSleepSeconds(await client.dailySleep(day));
      const h = hrv.get(day) ?? null;
      if (resting === null && sleep === null && h === null) continue;
      rows.push({ user_id: userId, day, source: "garmin", origin: "garmin_api", resting_hr: resting, hrv_overnight_ms: h, sleep_s: sleep });
    }
    if (rows.length) await store.upsertWellness(rows);
    wellnessDays = rows.length;
  } catch (e) {
    if (!(e instanceof GarminError)) throw e;
    errors.push(e);
  }

  // --- scale bodyweight, through bodyweight_log (ST-109)
  let weights = 0;
  try {
    const w = parseWeights(await client.weightRange(isoDate(new Date(now.getTime() - days * 86_400_000)), isoDate(now)));
    if (w.length) weights = await store.insertBodyweight(userId, w);
  } catch (e) {
    if (!(e instanceof GarminError)) throw e;
    errors.push(e);
  }

  const result: GarminRunResult = {
    status: errors.length === 0 ? "ok" : "failed",
    activities: acts,
    wellness_days: wellnessDays,
    weights_inserted: weights,
    key_expires_at: conn.keyExpiresAt,
  };
  if (errors.length === 0) {
    await store.writeStatus(userId, "garmin", {
      last_success_at: now.toISOString(), last_error: null, last_error_at: null, last_error_retryable: null,
      last_result: { activities: acts, wellness_days: wellnessDays, weights_inserted: weights },
    });
    return result;
  }
  result.errors = errors.map((e) => e.message);
  result.retryable = errors.every((e) => e.retryable);
  await store.writeStatus(userId, "garmin", {
    last_error: errors.map((e) => e.message).join(" | ").slice(0, 500),
    last_error_at: now.toISOString(),
    last_error_retryable: result.retryable,
    last_result: { activities: acts, wellness_days: wellnessDays, weights_inserted: weights },
  });
  return result;
}
