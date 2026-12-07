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
import { isZip, unzip, type ZipBudget, ZipError } from "./zip.ts";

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
  /** Last day each stage has fetched through, advanced only when that stage succeeds. */
  wellness_through?: string | null;
  weight_through?: string | null;
  /** Next day of an older range a backfill asked for; null when none is pending. */
  wellness_backfill_next?: string | null;
  /** Oldest activity start not yet known complete (deferred, failed or asked for by a backfill). */
  activities_pending_from?: string | null;
  /** Start of a weight range asked for and not yet fetched. */
  weight_pending_from?: string | null;
}

export interface Progress {
  wellness_through: string | null;
  weight_through: string | null;
  wellness_backfill_next: string | null;
  activities_pending_from: string | null;
  weight_pending_from: string | null;
}

export interface HeldActivity {
  id: string;
  duplicate_of: string | null;
  /** A canonical row from a file whose laps and streams were never confirmed written. */
  details_pending: boolean;
  /** The file this row was parsed from: a repair rebuilds details from THAT file. */
  raw_sha256: string | null;
  raw_file_path: string | null;
}

export interface Store {
  findActivity(userId: string, source: Source, externalId: string): Promise<HeldActivity | null>;
  /** Insert; null when (user, source, external_id) already exists. */
  insertActivity(userId: string, row: NormalizedActivity): Promise<{ id: string; duplicate_of: string | null } | null>;
  insertLaps(userId: string, activityId: string, laps: LapRow[]): Promise<void>;
  insertStreams(userId: string, activityId: string, streams: StreamRow[]): Promise<void>;
  /** Stamp details_written_at: laps and streams are all in. */
  markDetailsWritten(userId: string, activityId: string): Promise<void>;
  /** Idempotent: an object already at `path` is success (same content hash). */
  putRawFile(path: string, bytes: Uint8Array, contentType: string): Promise<void>;
  /** The stored original, or null when there is none at `path`. */
  getRawFile(path: string): Promise<Uint8Array | null>;
  upsertWellness(rows: WellnessRow[]): Promise<void>;
  /** Insert scale readings, skipping sample ids already held. Returns inserted count. */
  insertBodyweight(userId: string, rows: WeightSample[]): Promise<number>;
  garminConnection(userId: string): Promise<{ vaultSecret: string; enabled: boolean; keyExpiresAt: string | null } | null>;
  readVaultSecret(name: string): Promise<string | null>;
  readToken(userId: string): Promise<CachedToken | null>;
  saveToken(userId: string, token: CachedToken): Promise<void>;
  dropToken(userId: string): Promise<void>;
  writeStatus(userId: string, provider: "garmin", patch: StatusPatch): Promise<void>;
  readProgress(userId: string, provider: "garmin"): Promise<Progress>;
  newestStartedAt(userId: string, source: Source): Promise<string | null>;
  /** Canonical rows of this source whose laps and streams never landed, oldest first. */
  pendingDetails(userId: string, source: Source, limit: number): Promise<{ id: string; raw_file_path: string }[]>;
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
  status: "inserted" | "duplicate" | "already_held" | "repaired" | "rejected";
  activity_id?: string;
  duplicate_of?: string | null;
  format?: string;
  laps?: number;
  streams?: number;
  error?: string;
}

/** Laps, streams, then the stamp: the stamp is what says "complete". */
async function writeDetails(store: Store, userId: string, activityId: string, parsed: ParsedActivity): Promise<void> {
  await store.insertLaps(userId, activityId, parsed.laps);
  await store.insertStreams(userId, activityId, parsed.streams);
  await store.markDetailsWritten(userId, activityId);
}

/**
 * Store the raw file, insert the activity, and (for a canonical row) its laps
 * and streams. Idempotent on (user, source, external_id): a replay returns
 * already_held and writes nothing, unless the earlier import stopped between
 * the row and its details, in which case the replay writes what is missing
 * (laps and streams insert with on-conflict-do-nothing, so a concurrent
 * import writing the same rows is harmless) and returns repaired.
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
  if (held) {
    if (!held.details_pending) {
      return { name: fileName, status: "already_held", activity_id: held.id, duplicate_of: held.duplicate_of };
    }
    // Rebuild from the SAME file the row came from. A retry can bring a newer
    // version (Garmin re-exports an edited activity under the same id); mixing
    // its streams with the first version's laps would be neither file.
    let details = parsed;
    if (held.raw_sha256 !== null && held.raw_sha256 !== sha && held.raw_file_path !== null) {
      const stored = await store.getRawFile(held.raw_file_path);
      if (!stored) throw new Error(`stored file ${held.raw_file_path} is missing for activity ${held.id}`);
      details = parseActivityFile(held.raw_file_path, stored);
    }
    await writeDetails(store, userId, held.id, details);
    return {
      name: fileName, status: "repaired", activity_id: held.id, duplicate_of: null, format: details.format,
      laps: details.laps.length, streams: details.streams.length,
    };
  }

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
  if (inserted.duplicate_of === null) await writeDetails(store, userId, inserted.id, parsed);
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
/** What one upload may inflate to in total, and how many entries, across nesting. */
const UPLOAD_MAX_INFLATED = 128 * 1024 * 1024;
const UPLOAD_MAX_ENTRIES = 1000;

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
    // One budget for the whole upload, outer and nested archives together, so
    // a hundred small nested ZIPs cannot each claim the full limit.
    const budget: ZipBudget = { bytes: UPLOAD_MAX_INFLATED, entries: UPLOAD_MAX_ENTRIES };
    for (const e of await unzip(bytes, { budget })) {
      if (isZip(e.bytes)) {
        // The nested archive's own bytes stay counted: they are still held,
        // so the budget is an honest bound on what this upload keeps in memory.
        for (const inner of await unzip(e.bytes, { budget })) files.push({ name: `${e.name}/${inner.name}`, bytes: inner.bytes });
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
  activities?: {
    listed: number;
    inserted: number;
    duplicates: number;
    already_held: number;
    repaired: number;
    summary_only: number;
    deferred: number;
  };
  wellness_days?: number;
  weights_inserted?: number;
  key_expires_at?: string | null;
  errors?: string[];
  retryable?: boolean;
}

const OVERLAP_MS = 48 * 3_600_000;
const FIRST_SYNC_DAYS = 30;
/** Days re-read behind a stage's progress: Garmin fills a night's data in late. */
const STAGE_OVERLAP_DAYS = 2;
const PAGE = 100;
const MAX_PAGES = 20;
/** Downloads per run. Oldest first, so the next run resumes where this stopped. */
export const MAX_DOWNLOADS_PER_RUN = 25;

const DAY_MS = 86_400_000;
/** Wellness days per chunk (each chunk is saved before the next starts). */
const WELLNESS_CHUNK_DAYS = 7;
/** At most this many wellness days a run (two calls a day)... */
const WELLNESS_DAYS_PER_RUN = 30;
/** ...and no longer than this: an edge worker's lifetime is 150 s on Free. */
const WELLNESS_BUDGET_MS = 60_000;

const isoDate = (d: Date) => d.toISOString().slice(0, 10);
const dayMs = (d: string) => Date.parse(`${d}T00:00:00Z`);
const addDays = (d: string, n: number) => isoDate(new Date(dayMs(d) + n * DAY_MS));
const daysBetween = (a: string, b: string) => Math.round((dayMs(b) - dayMs(a)) / DAY_MS);
const maxDay = (a: string, b: string) => (a > b ? a : b);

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
  const acts = { listed: 0, inserted: 0, duplicates: 0, already_held: 0, repaired: 0, summary_only: 0, deferred: 0 };
  const progress = await store.readProgress(userId, "garmin");

  // Rows whose details never landed are rebuilt from their own stored file,
  // wherever they fall: the listing below only covers the poll window, and an
  // interrupted backfill of an older month would otherwise stay half-written.
  try {
    for (const p of await store.pendingDetails(userId, "garmin", MAX_DOWNLOADS_PER_RUN)) {
      const bytes = await store.getRawFile(p.raw_file_path);
      if (!bytes) {
        errors.push(new GarminError(`activity ${p.id}: stored file ${p.raw_file_path} is missing`, null, false));
        continue;
      }
      try {
        await writeDetails(store, userId, p.id, parseActivityFile(p.raw_file_path, bytes));
        acts.repaired++;
      } catch (e) {
        if (!(e instanceof ParseError) && !(e instanceof ZipError)) throw e;
        errors.push(new GarminError(`activity ${p.id}: ${e.message}`, null, false));
      }
    }
  } catch (e) {
    if (!(e instanceof GarminError)) throw e;
    errors.push(e);
  }

  // The listing window: from the newest row held (less an overlap), or from
  // an older start still pending (a backfill, or a run that stopped early),
  // whichever is earlier. The pending start is saved BEFORE the listing so a
  // run killed mid-way still resumes from it.
  const normalSince = pollSince(await store.newestStartedAt(userId, "garmin"), now.getTime(), OVERLAP_MS, FIRST_SYNC_DAYS);
  const floor = now.getTime() - 400 * DAY_MS;
  let since = normalSince;
  const pendingMs = progress.activities_pending_from ? Date.parse(progress.activities_pending_from) : NaN;
  if (!Number.isNaN(pendingMs) && pendingMs < since.getTime()) since = new Date(pendingMs);
  if (opts.since && opts.since.getTime() < since.getTime()) since = opts.since;
  if (since.getTime() < floor) since = new Date(floor);
  if (since.getTime() < normalSince.getTime() && progress.activities_pending_from !== since.toISOString()) {
    await store.writeStatus(userId, "garmin", { activities_pending_from: since.toISOString() });
  }
  let stoppedAt: string | null = null;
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
      const held = await store.findActivity(userId, "garmin", id);
      if (held && !held.details_pending) {
        acts.already_held++;
        continue;
      }
      if (downloads >= MAX_DOWNLOADS_PER_RUN) {
        acts.deferred++;
        stoppedAt ??= whenUtc(s.startTimeGMT);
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
        if (e instanceof GarminError && e.retryable) {
          stoppedAt ??= whenUtc(s.startTimeGMT);
          throw e;
        }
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
      else if (result.status === "repaired") acts.repaired++;
      else acts.already_held++;
    }
  } catch (e) {
    if (!(e instanceof GarminError)) throw e;
    errors.push(e);
    // The listing itself failed: everything from `since` is still pending.
    stoppedAt ??= since.toISOString();
  }
  // Save where unfinished work starts, or clear it once a run got through.
  if (stoppedAt !== null) {
    await store.writeStatus(userId, "garmin", { activities_pending_from: stoppedAt });
  } else if (progress.activities_pending_from !== null || since.getTime() < normalSince.getTime()) {
    await store.writeStatus(userId, "garmin", { activities_pending_from: null });
  }

  // --- wellness and weight: each from ITS OWN last successful day, not from
  // the activity part's, so a stage that failed retries its whole missing
  // range next run. A first run (no progress yet) reaches back FIRST_SYNC_DAYS.
  const today = isoDate(now);
  const floorDay = isoDate(new Date(now.getTime() - 400 * DAY_MS));
  const stageStart = (through: string | null): Date => {
    if (opts.since) return opts.since;
    if (through) return new Date(Date.parse(`${through}T00:00:00Z`) - STAGE_OVERLAP_DAYS * DAY_MS);
    return new Date(now.getTime() - (FIRST_SYNC_DAYS - 1) * DAY_MS);
  };

  // resting HR, overnight HRV, sleep (never a composite). Two calls a day, so
  // the work is chunked: each chunk is written and its progress saved before
  // the next, and the stage stops at WELLNESS_DAYS_PER_RUN days or
  // WELLNESS_BUDGET_MS, whichever comes first. A worker killed mid-stage loses
  // at most one chunk, and the next run resumes from what was saved.
  //
  // Two ranges: forward (from the stage's own progress to today) first, then
  // an older range a backfill asked for, kept in its own checkpoint
  // (wellness_backfill_next) so it advances run by run without pulling the
  // forward progress back.
  let wellnessDays = 0;
  try {
    let through = progress.wellness_through;
    let backfillNext = progress.wellness_backfill_next;
    let forwardStart: string;
    if (through) {
      forwardStart = maxDay(addDays(through, -STAGE_OVERLAP_DAYS), floorDay);
    } else {
      // No progress yet: the forward range is today alone, and the rest of the
      // first FIRST_SYNC_DAYS runs as a backfill whose start is saved before
      // any call. A failed first run then retries the SAME days the next day,
      // not a window shifted forward by a day.
      forwardStart = today;
      const firstStart = maxDay(addDays(today, -(FIRST_SYNC_DAYS - 1)), floorDay);
      if (backfillNext === null && firstStart < today) {
        backfillNext = firstStart;
        await store.writeStatus(userId, "garmin", { wellness_backfill_next: backfillNext });
      }
    }
    if (opts.since) {
      const asked = maxDay(isoDate(opts.since), floorDay);
      if (asked < forwardStart && (backfillNext === null || asked < backfillNext)) {
        backfillNext = asked;
        await store.writeStatus(userId, "garmin", { wellness_backfill_next: asked });
      }
    }
    const started = Date.now();
    let daysLeft = WELLNESS_DAYS_PER_RUN;
    const more = () => daysLeft > 0 && Date.now() - started < WELLNESS_BUDGET_MS;
    const chunk = async (from: string, lastAllowed: string): Promise<string> => {
      const n = Math.min(WELLNESS_CHUNK_DAYS, daysLeft, daysBetween(from, lastAllowed) + 1);
      const last = addDays(from, n - 1);
      const hrv = parseHrv(await client.hrvRange(from, last));
      const rows: WellnessRow[] = [];
      for (let i = 0; i < n; i++) {
        const day = addDays(from, i);
        const resting = parseRestingHr(await client.dailyHeartRate(day));
        const sleep = parseSleepSeconds(await client.dailySleep(day));
        const h = hrv.get(day) ?? null;
        if (resting === null && sleep === null && h === null) continue;
        rows.push({ user_id: userId, day, source: "garmin", origin: "garmin_api", resting_hr: resting, hrv_overnight_ms: h, sleep_s: sleep });
      }
      if (rows.length) await store.upsertWellness(rows);
      wellnessDays += rows.length;
      daysLeft -= n;
      return last;
    };

    for (let from = forwardStart; from <= today && more();) {
      const last = await chunk(from, today);
      // Never move progress backwards.
      if (!through || last > through) {
        await store.writeStatus(userId, "garmin", { wellness_through: last });
        through = last;
      }
      from = addDays(last, 1);
    }
    if (backfillNext !== null) {
      const end = addDays(forwardStart, -1);
      for (let from = backfillNext; from <= end && more();) {
        const last = await chunk(from, end);
        from = addDays(last, 1);
        backfillNext = from <= end ? from : null;
        await store.writeStatus(userId, "garmin", { wellness_backfill_next: backfillNext });
      }
      if (backfillNext !== null && backfillNext > end) {
        await store.writeStatus(userId, "garmin", { wellness_backfill_next: null });
      }
    }
  } catch (e) {
    if (!(e instanceof GarminError)) throw e;
    errors.push(e);
  }

  // scale bodyweight, through bodyweight_log (ST-109). One range call.
  let weights = 0;
  try {
    // The start is the earliest of: the stage's own progress less the overlap
    // (or the first-run window), a backfill's `since`, and a start saved by an
    // earlier run that failed. It is saved before the call, so a failure keeps
    // the same start for the next run instead of a window shifted by a day.
    let first = maxDay(isoDate(stageStart(progress.weight_through)), floorDay);
    if (progress.weight_pending_from && progress.weight_pending_from < first) first = maxDay(progress.weight_pending_from, floorDay);
    if (first !== progress.weight_pending_from) {
      await store.writeStatus(userId, "garmin", { weight_pending_from: first });
    }
    const w = parseWeights(await client.weightRange(first, today));
    if (w.length) weights = await store.insertBodyweight(userId, w);
    await store.writeStatus(userId, "garmin", {
      weight_pending_from: null,
      ...(!progress.weight_through || today > progress.weight_through ? { weight_through: today } : {}),
    });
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
