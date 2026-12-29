// The one place files and Garmin responses become rows.
//
// Everything that touches the database goes through `Store`, so this module is
// tested against an in-memory store and a mocked Garmin (ingest.test.ts) and
// runs in production against supabase-js (store.ts). Deduplication is NOT
// here: it is the before/after-insert triggers in 20261207020100, so an upload,
// the Garmin pull and any later source cannot disagree about it.
import {
  type CachedToken,
  type Deadline,
  type Fetch,
  GarminClient,
  type GarminActivitySummary,
  GarminError,
  GarminKeyRejected,
  keyFingerprint,
  mintToken,
  parseHrv,
  parseThreshold,
  parseVo2Max,
  type Vo2MaxDay,
  VO2MAX_RANGE_DAYS,
  parseRestingHr,
  parseSleepSeconds,
  parseWeights,
  rejectedKeyTag,
  sha256Hex,
  startDeadline,
  tokenUsable,
  type WeightSample,
} from "./garmin.ts";
import {
  bpm,
  FIDELITY,
  fitsNumeric,
  type LapRow,
  name as cleanName,
  type NormalizedActivity,
  type Origin,
  type ParsedActivity,
  pollSince,
  secs,
  type Source,
  type StreamRow,
  whenUtc,
} from "./normalize.ts";
import { canonicalSport, detectFormat, isFit, ParseError, parseActivityFile } from "./parse.ts";
import {
  DEFAULT_PRIVACY_RADIUS_M,
  deriveRoute,
  deriveSkiRoute,
  ROUTE_VERSION,
  type RouteGeometry,
  SKI_ROUTE_VERSION,
  trackFromFile,
} from "./route.ts";
import { deriveLegs, skiDayFromFit, skiTrack } from "./ski.ts";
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
  /** First day of that range as asked for, so a repeated request does not restart it. */
  wellness_backfill_from?: string | null;
  /** Oldest activity start not yet known complete (deferred, failed or asked for by a backfill). */
  activities_pending_from?: string | null;
  /** Start of a weight range asked for and not yet fetched. */
  weight_pending_from?: string | null;
  /** The provider's Retry-After from this run, as an instant; null when it gave none. */
  retry_after?: string | null;
  /** Last day VO2 max was asked for with an answer. */
  vo2max_through?: string | null;
  /** Not to be asked for before this instant: refused, unreadable, or (the threshold) asked lately. */
  vo2max_ask_after?: string | null;
  threshold_ask_after?: string | null;
  /** Activities that failed and are held in no form: Garmin id -> start. */
  activity_gaps?: Record<string, string>;
  /** Which side ran the pull that wrote this: Supabase ("server") or the owner's own device. */
  pulled_by?: PullMode;
}

/**
 * Where a connection's Garmin pull runs (decisions.md 2026-12-07). Garmin
 * refuses a valid Personal API key from Supabase's egress, so the owner's runs
 * on their own Mac or iPhone and the cloud sweep leaves that connection alone.
 */
export type PullMode = "server" | DeviceKind;
/** A device of the owner's that runs the pull and writes through /mac. */
export type DeviceKind = "mac" | "phone";

export interface Progress {
  wellness_through: string | null;
  weight_through: string | null;
  wellness_backfill_next: string | null;
  wellness_backfill_from: string | null;
  activities_pending_from: string | null;
  weight_pending_from: string | null;
  /** Absent from a server that predates it: read as none. */
  activity_gaps?: Record<string, string>;
  /** Absent from a server that predates them: then it cannot store them, and a device does not ask Garmin. */
  vo2max_through?: string | null;
  vo2max_ask_after?: string | null;
  threshold_ask_after?: string | null;
}

export interface HeldActivity {
  id: string;
  duplicate_of: string | null;
  /**
   * The row is not complete and the next import of the same activity should
   * finish it: a canonical row from a file whose laps and streams were never
   * confirmed written, or a canonical Garmin summary held without its file.
   */
  details_pending: boolean;
  /** The file this row was parsed from: a repair rebuilds details from THAT file. */
  raw_sha256: string | null;
  raw_file_path: string | null;
  /**
   * A canonical Garmin API summary (fidelity 10, no raw file): the FIT was not
   * available when it was held. A later download upgrades this row in place.
   */
  needs_file: boolean;
}

export interface Store {
  findActivity(userId: string, source: Source, externalId: string): Promise<HeldActivity | null>;
  /** Insert; null when (user, source, external_id) already exists. */
  insertActivity(userId: string, row: NormalizedActivity): Promise<{ id: string; duplicate_of: string | null } | null>;
  /**
   * Replace a summary-only row's measurements with its file's (and point it at
   * the file), only while it still has no raw file. False when it no longer
   * qualifies (a concurrent import got there first).
   */
  attachFile(userId: string, activityId: string, row: NormalizedActivity): Promise<boolean>;
  insertLaps(userId: string, activityId: string, laps: LapRow[]): Promise<void>;
  insertStreams(userId: string, activityId: string, streams: StreamRow[]): Promise<void>;
  /** Stamp details_written_at: laps and streams are all in. */
  markDetailsWritten(userId: string, activityId: string): Promise<void>;
  /** Idempotent: an object already at `path` is success (same content hash). */
  putRawFile(path: string, bytes: Uint8Array, contentType: string): Promise<void>;
  /** The stored original, or null when there is none at `path`. */
  getRawFile(path: string): Promise<Uint8Array | null>;
  upsertWellness(rows: WellnessRow[]): Promise<void>;
  /** Sets vo2max_running on those days and touches no other reading of theirs. */
  upsertVo2Max(userId: string, rows: Vo2MaxDay[]): Promise<void>;
  /** The watch's threshold heart rate as an unconfirmed zone set. False when there was nothing to propose. */
  proposeThreshold(userId: string, bpm: number): Promise<boolean>;
  /** Insert scale readings, skipping sample ids already held. Returns inserted count. */
  insertBodyweight(userId: string, rows: WeightSample[]): Promise<number>;
  /**
   * vaultSecret is null when the stored credentials name no Vault secret:
   * there is no default name to fall back on (that would be another
   * account's key), so the connection is unusable until it is set.
   */
  garminConnection(userId: string): Promise<GarminConnection | null>;
  readVaultSecret(name: string): Promise<string | null>;
  readToken(userId: string): Promise<CachedToken | null>;
  saveToken(userId: string, token: CachedToken): Promise<void>;
  dropToken(userId: string): Promise<void>;
  writeStatus(userId: string, provider: "garmin", patch: StatusPatch): Promise<void>;
  /**
   * Take this athlete's run slot (BE-079): set last_attempt_at to `at` only if
   * it is null or older than `staleBefore`, in one atomic statement, so of
   * several callers at once exactly one gets it. Creates the status row when
   * there is none. Not claimed: the last attempt that holds the slot.
   */
  claimRun(
    userId: string,
    provider: "garmin",
    at: string,
    staleBefore: string,
  ): Promise<{ claimed: true } | { claimed: false; lastAttemptAt: string | null }>;
  /** What the last run left behind that a scheduled pull must respect. */
  scheduleHold(userId: string, provider: "garmin"): Promise<ScheduleHold>;
  /** Pause or resume. A disconnected connection cannot be resumed, only connected again. */
  setGarminEnabled(userId: string, enabled: boolean): Promise<"ok" | "not_connected" | "disconnected">;
  /** Turn the connection off, delete its bearer and revoke its devices, in one transaction. False: none. */
  disconnectGarmin(userId: string): Promise<boolean>;
  readProgress(userId: string, provider: "garmin"): Promise<Progress>;
  newestStartedAt(userId: string, source: Source): Promise<string | null>;
  /** Canonical rows of this source whose laps and streams never landed, oldest first. */
  pendingDetails(userId: string, source: Source, limit: number): Promise<{ id: string; raw_file_path: string }[]>;
  /** Enabled Garmin connections the SERVER pulls (pull_mode 'server'); a device's are not swept. */
  garminUsers(): Promise<string[]>;
  /** A live (unrevoked, unexpired) Garmin ingest device by its token's sha256, or null. */
  resolveIngestToken(tokenSha256: string): Promise<{ deviceId: string; userId: string; kind: DeviceKind } | null>;
  /** Make a phone the one device that pulls this user's Garmin, by its token's sha256 (register_phone_ingest). */
  registerPhone(userId: string, label: string, tokenSha256: string): Promise<"ok" | "not_connected">;
  /** End one device's token. The connection and its pull_mode stay as they are. */
  revokeIngestDevice(userId: string, deviceId: string): Promise<void>;
  /** user_config.route_privacy_radius_m, or null when the user has no user_config row (the default applies). */
  routePrivacyRadius(userId: string): Promise<number | null>;
  /** Insert or replace the activity's route (activity_routes, one row per activity). */
  upsertRoute(userId: string, row: RouteRow): Promise<void>;
  /** Remove the activity's route: a re-derivation that left nothing to draw. */
  deleteRoute(userId: string, activityId: string): Promise<void>;
  /** Make these the activity's runs and lifts (activity_ski_legs), in place of any it has. */
  replaceSkiLegs(userId: string, activityId: string, legs: SkiLegRow[]): Promise<void>;
  /**
   * Up to `limit` of this user's canonical activities with a raw file, by id
   * after `after` (null: from the first), each with its route's provenance.
   */
  routeCandidates(userId: string, after: string | null, limit: number): Promise<RouteCandidate[]>;
}

/** An activity_routes row as the sync writes it. */
export interface RouteRow extends RouteGeometry {
  activity_id: string;
  source_sha256: string;
  derived_at: string;
}

/** An activity_ski_legs row, less its activity and owner. */
export interface SkiLegRow {
  leg_index: number;
  kind: "run" | "lift" | "climb";
  started_at: string;
  ended_at: string;
  vertical_m: number;
  distance_m: number | null;
  max_speed_mps: number | null;
  start_fraction: number | null;
  end_fraction: number | null;
}

/** A canonical activity with a raw file, and what its route (if any) was derived from. */
export interface RouteCandidate {
  id: string;
  /** The row's sport, so a correction to or from skiing re-derives. */
  sport: string;
  raw_file_path: string;
  raw_sha256: string | null;
  route: { source_sha256: string; derivation_version: number; trim_radius_m: number } | null;
}

/**
 * Garmin refused this connection's key at the token exchange
 * (`last_result.credential_rejected`, written by the run that was refused).
 * While the configured key is the same one (its tag matches), the hourly
 * sweep skips the connection instead of asking Garmin again; /poll, /backfill
 * and the Mac pull still try it, and any run that gets past the key exchange
 * writes a new last_result and clears it.
 */
export interface CredentialRejection {
  /** The refused run's start. */
  at: string;
  http_status: number;
  /** rejectedKeyTag of the refused key: never the key, never its token-cache fingerprint. */
  key_tag: string;
  /** The last time the sweep skipped the connection for it. */
  sweep_skipped_at?: string;
  note?: string;
}

/** The marker from a stored last_result, or null for anything that is not one. */
export function credentialRejectionOf(lastResult: unknown): CredentialRejection | null {
  const m = (lastResult as { credential_rejected?: unknown } | null)?.credential_rejected as Record<string, unknown> | undefined;
  if (!m || typeof m !== "object") return null;
  if (typeof m.at !== "string" || typeof m.http_status !== "number" || typeof m.key_tag !== "string" || !/^[0-9a-f]{16}$/.test(m.key_tag)) {
    return null;
  }
  return {
    at: m.at,
    http_status: m.http_status,
    key_tag: m.key_tag,
    ...(typeof m.sweep_skipped_at === "string" ? { sweep_skipped_at: m.sweep_skipped_at } : {}),
    ...(typeof m.note === "string" ? { note: m.note } : {}),
  };
}

/** Why a scheduled pull may have to wait (ST-48): the last refused key, and the provider's Retry-After. */
export interface ScheduleHold {
  rejected: CredentialRejection | null;
  retry_after: string | null;
}

export type Skip =
  | { reason: "credential_rejected"; rejected_at: string; note: string }
  | { reason: "retry_after"; until: string; note: string };

/**
 * Whether a SCHEDULED pull leaves Garmin alone: the configured key is the one
 * Garmin last rejected, or Garmin said to come back later. One rule for the
 * hourly sweep and the Mac's hourly job; a pull a person asks for never comes
 * here. `key` null (none configured) is not a rejected key: the run says so.
 */
export async function scheduledSkip(hold: ScheduleHold, key: () => Promise<string | null>, now: Date, base?: string): Promise<Skip | null> {
  if (hold.rejected !== null) {
    const k = await key();
    if (k !== null && hold.rejected.key_tag === await rejectedKeyTag(k, base)) {
      return { reason: "credential_rejected", rejected_at: hold.rejected.at, note: REJECTED_KEY_NOTE };
    }
  }
  if (hold.retry_after !== null && Date.parse(hold.retry_after) > now.getTime()) {
    return { reason: "retry_after", until: hold.retry_after, note: "Garmin asked to be left alone until then; scheduled pulls wait." };
  }
  return null;
}

const REJECTED_KEY_NOTE =
  "Garmin rejected this key. The hourly sweep skips this connection until the key changes, and so does the Mac's hourly pull; a pull you ask for still tries it.";

export interface GarminConnection {
  vaultSecret: string | null;
  enabled: boolean;
  keyExpiresAt: string | null;
  /** Absent means "server" (a store that predates the Mac pull). */
  pullMode?: PullMode;
  /** For the Mac's scheduled pull, which cannot read integration_status itself. */
  hold?: ScheduleHold;
}

const EXT: Record<ParsedActivity["format"], string> = { fit: "fit", gpx: "gpx", tcx: "tcx" };
const MIME: Record<ParsedActivity["format"], string> = {
  fit: "application/vnd.ant.fit",
  gpx: "application/gpx+xml",
  tcx: "application/vnd.garmin.tcx+xml",
};

export interface IngestResult {
  name: string;
  status: "inserted" | "duplicate" | "already_held" | "repaired" | "upgraded" | "rejected";
  activity_id?: string;
  duplicate_of?: string | null;
  format?: string;
  laps?: number;
  streams?: number;
  error?: string;
  /**
   * The activity's route (ST-178), for a canonical row whose details this
   * import wrote: stored, none to store (no GPS, or all of it inside the
   * privacy circles), or failed. A failure never fails the import (route_error
   * says why, and the route backfill tries again); absent when no details
   * were written.
   */
  route?: RouteStatus;
  route_error?: string;
}

export type RouteStatus = "stored" | "none" | "failed";

/**
 * Derive the activity's route from the file its row came from and store it
 * (ST-178). Never throws: a failure is reported (an unreadable file is the
 * file's, not ours, so not captured) and returned. `replace`: a row this
 * re-derivation leaves with nothing to draw loses its old route, which may
 * show more than the athlete's radius now allows.
 *
 * A ski day's runs and lifts are derived with it and stored first: a route
 * that then fails is derived again by the backfill, with its legs, while legs
 * that failed after their route would look finished.
 */
export async function writeRoute(
  store: Store,
  userId: string,
  activityId: string,
  file: { name: string; bytes: Uint8Array; sha256: string },
  opts: { sport: string; replace: boolean; capture?: GarminDeps["capture"] },
): Promise<{ route: RouteStatus; route_error?: string }> {
  try {
    const radius = (await store.routePrivacyRadius(userId)) ?? DEFAULT_PRIVACY_RADIUS_M;
    let geometry: RouteGeometry | null;
    if (opts.sport !== "ski") geometry = deriveRoute(trackFromFile(file.name, file.bytes), radius);
    else if (!isFit(file.bytes)) geometry = deriveSkiRoute(trackFromFile(file.name, file.bytes), radius, []).route;
    else {
      const day = skiDayFromFit(file.bytes);
      const legs = deriveLegs(day);
      const { route, placed } = deriveSkiRoute(skiTrack(day), radius, legs.map((l) => [l.from, l.to]));
      await store.replaceSkiLegs(userId, activityId, legs.map((l, i) => ({
        leg_index: i,
        kind: l.kind,
        started_at: new Date(l.from).toISOString(),
        ended_at: new Date(l.to).toISOString(),
        vertical_m: l.vertical_m,
        distance_m: l.distance_m,
        max_speed_mps: l.max_speed_mps,
        start_fraction: placed[i]?.start ?? null,
        end_fraction: placed[i]?.end ?? null,
      })));
      geometry = route;
    }
    if (geometry === null) {
      if (opts.replace) await store.deleteRoute(userId, activityId);
      return { route: "none" };
    }
    await store.upsertRoute(userId, {
      activity_id: activityId, ...geometry, source_sha256: file.sha256, derived_at: new Date().toISOString(),
    });
    return { route: "stored" };
  } catch (e) {
    if (!(e instanceof ParseError)) {
      try {
        await opts.capture?.(e, { stage: "route", user_id: userId });
      } catch {
        // best effort; the result still says it
      }
    }
    return { route: "failed", route_error: (e instanceof Error ? e.message : String(e)).slice(0, 300) };
  }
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
  opts: {
    source: Source;
    origin: Origin;
    fidelity: number;
    externalId?: string;
    name?: string | null;
    /** Reports a route derivation that failed on our side (ST-178). */
    capture?: GarminDeps["capture"];
  },
): Promise<IngestResult> {
  const sha = await sha256Hex(bytes);
  const externalId = opts.externalId ?? sha;
  const path = `${userId}/${sha}.${EXT[parsed.format]}`;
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
  const done = (status: IngestResult["status"], id: string): IngestResult => ({
    name: fileName, status, activity_id: id, duplicate_of: null, format: parsed.format,
    laps: parsed.laps.length, streams: parsed.streams.length,
  });
  /** The route, from the file the row's details came from, after them. */
  const route = (id: string, file: { name: string; bytes: Uint8Array; sha256: string }, replace: boolean, from = parsed) =>
    writeRoute(store, userId, id, file, { sport: canonicalSport(from.activity.sport_raw), replace, capture: opts.capture });
  const thisFile = { name: fileName, bytes, sha256: sha };

  let held = await store.findActivity(userId, opts.source, externalId);
  if (held) {
    if (!held.details_pending) {
      return { name: fileName, status: "already_held", activity_id: held.id, duplicate_of: held.duplicate_of };
    }
    if (held.needs_file) {
      // A summary held while the file was unavailable: the file, then the
      // row's measurements from it, then laps and streams.
      await store.putRawFile(path, bytes, MIME[parsed.format]);
      if (await store.attachFile(userId, held.id, row)) {
        // The file's identity can show the effort is already held from another
        // source (ST-56): hidden, it gets no laps, streams or route, as an
        // inserted duplicate gets none.
        const now = await store.findActivity(userId, opts.source, externalId);
        if (now && now.duplicate_of !== null) {
          return { ...done("duplicate", held.id), duplicate_of: now.duplicate_of, laps: 0, streams: 0 };
        }
        await writeDetails(store, userId, held.id, parsed);
        return { ...done("upgraded", held.id), ...await route(held.id, thisFile, true) };
      }
      const again = await store.findActivity(userId, opts.source, externalId);
      if (!again?.details_pending || again.needs_file) {
        return { name: fileName, status: "already_held", activity_id: held.id, duplicate_of: again?.duplicate_of ?? null };
      }
      // Another request attached its file first and has not finished: the row
      // is that file's now, so the rebuild below reads it, never this one.
      held = again;
    }
    // Rebuild from the SAME file the row came from. A retry can bring a newer
    // version (Garmin re-exports an edited activity under the same id); mixing
    // its streams with the first version's laps would be neither file.
    let details = parsed;
    let routeFile = thisFile;
    if (held.raw_sha256 !== null && held.raw_sha256 !== sha && held.raw_file_path !== null) {
      const stored = await store.getRawFile(held.raw_file_path);
      if (!stored) throw new Error(`stored file ${held.raw_file_path} is missing for activity ${held.id}`);
      details = parseActivityFile(held.raw_file_path, stored);
      routeFile = { name: held.raw_file_path, bytes: stored, sha256: held.raw_sha256 };
    }
    await writeDetails(store, userId, held.id, details);
    return {
      name: fileName, status: "repaired", activity_id: held.id, duplicate_of: null, format: details.format,
      laps: details.laps.length, streams: details.streams.length,
      ...await route(held.id, routeFile, true, details),
    };
  }

  // The file first: a row must never point at a file that is not there.
  await store.putRawFile(path, bytes, MIME[parsed.format]);
  const inserted = await store.insertActivity(userId, row);
  if (!inserted) {
    const again = await store.findActivity(userId, opts.source, externalId);
    return { name: fileName, status: "already_held", activity_id: again?.id, duplicate_of: again?.duplicate_of ?? null };
  }
  // A lower-fidelity copy keeps its raw file (re-parseable) but not a second
  // set of laps and streams, nor a second route: readers take the canonical row's.
  if (inserted.duplicate_of === null) await writeDetails(store, userId, inserted.id, parsed);
  return {
    name: fileName,
    status: inserted.duplicate_of === null ? "inserted" : "duplicate",
    activity_id: inserted.id,
    duplicate_of: inserted.duplicate_of,
    format: parsed.format,
    laps: inserted.duplicate_of === null ? parsed.laps.length : 0,
    streams: inserted.duplicate_of === null ? parsed.streams.length : 0,
    ...(inserted.duplicate_of === null ? await route(inserted.id, thisFile, false) : {}),
  };
}

// ------------------------------------------------------------------ uploads

export const UPLOAD_MAX_BYTES = 25 * 1024 * 1024;
export const UPLOAD_MAX_FILES = 200;
/** What one upload may inflate to in total, and how many entries, across nesting. */
const UPLOAD_MAX_INFLATED = 128 * 1024 * 1024;
const UPLOAD_MAX_ENTRIES = 1000;
/**
 * What one entry of an uploaded ZIP may inflate to (a nested ZIP included).
 * Lower than the Garmin download's cap: an athlete's archive is untrusted and
 * one FIT is a few MB, so 16 MB per file bounds what parsing it can hold.
 */
export const UPLOAD_MAX_ENTRY_BYTES = 16 * 1024 * 1024;

/**
 * An athlete's own file: FIT, GPX, TCX, or a ZIP of them (Export Original, a
 * Strava or Garmin export split small enough to send). One level of nested ZIP
 * is opened, which is how Garmin's account export packs its originals. The
 * content hash is the external id, so uploading the same file twice is a no-op.
 */
/** The files an upload holds: itself, or what its ZIP holds, one archive deep. */
export async function uploadedFiles(fileName: string, bytes: Uint8Array): Promise<{ name: string; bytes: Uint8Array }[]> {
  const files: { name: string; bytes: Uint8Array }[] = [];
  if (isZip(bytes)) {
    // One budget for the whole upload, outer and nested archives together, so
    // a hundred small nested ZIPs cannot each claim the full limit.
    const budget: ZipBudget = { bytes: UPLOAD_MAX_INFLATED, entries: UPLOAD_MAX_ENTRIES };
    for (const e of await unzip(bytes, { budget, maxEntryBytes: UPLOAD_MAX_ENTRY_BYTES })) {
      if (isZip(e.bytes)) {
        // The nested archive's own bytes stay counted: they are still held,
        // so the budget is an honest bound on what this upload keeps in memory.
        for (const inner of await unzip(e.bytes, { budget, maxEntryBytes: UPLOAD_MAX_ENTRY_BYTES })) files.push({ name: `${e.name}/${inner.name}`, bytes: inner.bytes });
      } else {
        files.push(e);
      }
    }
  } else {
    files.push({ name: fileName, bytes });
  }
  return files;
}

export async function ingestUpload(
  store: Store,
  userId: string,
  fileName: string,
  bytes: Uint8Array,
  capture?: GarminDeps["capture"],
): Promise<IngestResult[]> {
  const files = await uploadedFiles(fileName, bytes);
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
      results.push(await ingestParsed(store, userId, f.name, f.bytes, parsed, { source, origin: "athlete_file", fidelity, capture }));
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
  /** Milliseconds for run budgets (monotonic enough; default Date.now). Tests inject a slow clock. */
  elapsedMs?: () => number;
  base?: string;
  /** Report an error that is OURS (the database, a bug), never Garmin saying no. */
  capture?: (e: unknown, tags: Record<string, string | undefined>) => Promise<void> | void;
  /** One structured log line (counts and dates only, never a body, key or token). */
  log?: (fields: Record<string, unknown>) => void;
}

export interface GarminRunResult {
  /**
   * `partial` (BE-077): every data stage succeeded and what it fetched is
   * saved, but a status or token-cache write failed (`bookkeeping_errors`);
   * retryable, and never presented as success. `busy` (BE-079): another
   * server run holds this athlete's slot, so this one called no one.
   * `skipped`: a scheduled pull left the connection alone (scheduledSkip).
   */
  status: "not_connected" | "disabled" | "mac_pull" | "phone_pull" | "ok" | "partial" | "failed" | "busy" | "skipped";
  activities?: {
    /** Activities read from list windows listed to their end. */
    listed: number;
    /** Activity-list requests this run made. */
    list_pages: number;
    /**
     * The run's list pages ran out before the window reached today. What was
     * not listed is pending from activities_pending_from, and the next run
     * lists on from there (A-75).
     */
    list_capped: boolean;
    inserted: number;
    duplicates: number;
    already_held: number;
    repaired: number;
    upgraded: number;
    summary_only: number;
    /**
     * Activities this run found with no original file (the download was HTTP
     * 404: a manually entered activity, say), each held as its summary. Not
     * an error: the summary stands in for the effort and is upgraded in place
     * if a file ever appears. The ids are in the run's
     * garmin_activity_no_file log line (#162).
     */
    no_file: number;
    /**
     * Activities whose original is not a FIT (the download is a ZIP holding a
     * GPX or TCX: an activity imported into Garmin from a file), each held as
     * its summary, on the same terms as no_file: not an error, upgraded in
     * place if a FIT ever appears. The ids and extensions are in the run's
     * garmin_activity_non_fit_file log line.
     */
    non_fit_file: number;
    deferred: number;
  };
  wellness_days?: number;
  weights_inserted?: number;
  /** Scale readings left out, and why (never guessed into a time). */
  weights_skipped?: { count: number; reason: string };
  /** What came of asking for VO2 max and the threshold; absent when neither was due. Never a failure of the run. */
  fitness?: { vo2max?: FitnessOutcome; vo2max_days?: number; threshold?: FitnessOutcome | "proposed" };
  key_expires_at?: string | null;
  errors?: string[];
  retryable?: boolean;
  /**
   * Bookkeeping writes that failed (BE-077): integration_status writes and
   * the token cache. The counts above are what was saved regardless; a later
   * run repeats the bookkeeping and imports nothing twice.
   */
  bookkeeping_errors?: string[];
  /** With bookkeeping_errors: whether this run's outcome reached integration_status. */
  status_saved?: boolean;
  /** `busy`: when the run holding the slot started, and seconds until another may. */
  busy?: { since: string | null; retry_after_s: number };
  /** `skipped`: why, and since when. */
  skipped?: Skip;
}

/**
 * Everything one Garmin run needs besides Garmin itself, for ONE user. On the
 * server it is the Store (storeTarget); on the owner's Mac it is the Keychain
 * for the key and token and endurance-sync's /mac routes for the rest
 * (scripts/garmin-mac/remote_target.ts). The run's logic is runGarmin, shared:
 * the Mac pull is not a second implementation of it.
 *
 * The write methods are coarse on purpose: the Mac hands over a Garmin
 * original file, a Garmin summary or parsed wellness/weight values, and the
 * SERVER parses, validates and writes the rows.
 */
export interface GarminTarget {
  connection(): Promise<GarminConnection | null>;
  readSecret(name: string): Promise<string | null>;
  readToken(): Promise<CachedToken | null>;
  saveToken(token: CachedToken): Promise<void>;
  dropToken(): Promise<void>;
  writeStatus(patch: StatusPatch): Promise<void>;
  readProgress(): Promise<Progress>;
  newestStartedAt(): Promise<string | null>;
  findActivity(garminId: string): Promise<HeldActivity | null>;
  /**
   * Store a Garmin original (already parsed by the caller, so a file that will
   * not parse never leaves it) as source garmin, origin garmin_api.
   */
  ingestGarminFile(garminId: string, fileName: string, fit: Uint8Array, parsed: ParsedActivity, name: string | null): Promise<IngestResult>;
  /** Hold a summary whose file is unavailable; false when the row exists already. */
  holdSummary(summary: GarminActivitySummary): Promise<boolean>;
  /** Rebuild laps and streams of rows whose details never landed, from their stored files. */
  repairPending(limit: number): Promise<RepairResult>;
  upsertWellness(rows: Omit<WellnessRow, "user_id">[]): Promise<void>;
  upsertVo2Max(rows: Vo2MaxDay[]): Promise<void>;
  proposeThreshold(bpm: number): Promise<boolean>;
  insertBodyweight(samples: WeightSample[]): Promise<number>;
}

export interface RepairResult {
  repaired: number;
  errors: { message: string; status: number | null; retryable: boolean }[];
}

/**
 * `refused`: Garmin does not give this to this key. `later`: it did not answer
 * now. `unreadable`: it answered with something else. `not_saved`: ours failed.
 */
export type FitnessOutcome = "read" | "refused" | "later" | "unreadable" | "not_saved";

/** Tunables of one run. The server keeps the defaults; the Mac backfill raises them. */
export interface RunLimits {
  /** How far back any stage may reach, in days. */
  floorDays?: number;
  maxDownloads?: number;
  maxListPages?: number;
  wellnessDaysPerRun?: number;
  wellnessBudgetMs?: number;
  /** Days per weight call; unset is one call for the whole range. A backfill of years splits it. */
  weightChunkDays?: number;
  /**
   * Wall time for all of one run's Garmin work (BE-076). Each stage's
   * deadline is the smaller of its own budget and what is left of this.
   */
  runBudgetMs?: number;
  /** The activity stage's Garmin work: listing and downloads. */
  activityBudgetMs?: number;
  /** The weight stage's Garmin work. */
  weightBudgetMs?: number;
}

/** Failed activities remembered at most (integration_status.activity_gaps). */
export const MAX_GAPS = 100;
const OVERLAP_MS = 48 * 3_600_000;
const FIRST_SYNC_DAYS = 30;
/** Days re-read behind a stage's progress: Garmin fills a night's data in late. */
const STAGE_OVERLAP_DAYS = 2;
/** Rows asked for per activity-list request. */
export const LIST_PAGE = 100;
/** Activity-list requests per run (the Mac backfill passes more). */
const MAX_PAGES = 20;
/**
 * Days per activity-list window. Garmin lists newest first by offset, so a
 * run whose pages ran out part-way through ONE window over the whole range
 * would have read only its newest end, and the next run, starting from the
 * same day, would read that same end again and never reach the rest. The
 * range is therefore listed a window at a time, oldest window first, and only
 * a window listed to its end is used: a capped run leaves only newer windows
 * for the next one, which starts at the first window it did not finish (A-75).
 * Wide enough that an hourly poll and a first 30-day sync are one window.
 */
export const LIST_WINDOW_DAYS = 90;
/** Downloads per run. Oldest first, so the next run resumes where this stopped. */
export const MAX_DOWNLOADS_PER_RUN = 25;
/** The server's reach (an edge worker's budget); the Mac backfill may pass more. */
export const FLOOR_DAYS = 400;

const DAY_MS = 86_400_000;
/** Wellness days per chunk (each chunk is saved before the next starts). */
const WELLNESS_CHUNK_DAYS = 7;
/** At most this many wellness days a run (two calls a day)... */
const WELLNESS_DAYS_PER_RUN = 30;
/** ...and no longer than this: an edge worker's lifetime is 150 s on Free. */
const WELLNESS_BUDGET_MS = 60_000;
/**
 * A server run's Garmin work, every stage and the token exchange together
 * (BE-076): inside the 150 s edge worker with room for the bookkeeping writes
 * after it. A request in flight when a deadline passes is cut off.
 */
export const RUN_BUDGET_MS = 120_000;
/** The activity stage: up to 20 list pages and 25 downloads, normally a few seconds. */
export const ACTIVITY_BUDGET_MS = 40_000;
/** The weight stage: one range call on the server. */
export const WEIGHT_BUDGET_MS = 15_000;
/** VO2 max and the threshold: two short requests, after everything else. */
const FITNESS_BUDGET_MS = 10_000;
/** The first ask reaches back a year, which is one request. */
const FITNESS_FIRST_DAYS = 365;
const FITNESS_WEEK_MS = 7 * DAY_MS;
/**
 * How long one athlete's server run holds its slot (BE-079): no second
 * server run for the athlete starts within this of the last one's start. The
 * run budget plus room for the bookkeeping after it, so a run is over before
 * its lease is.
 */
export const RUN_LEASE_MS = 150_000;

/** "40 s", "45 min", "50 ms": a budget as a message says it. */
function duration(ms: number): string {
  if (ms >= 60_000 && ms % 60_000 === 0) return `${ms / 60_000} min`;
  return ms >= 1_000 ? `${Math.round(ms / 1_000)} s` : `${Math.max(0, Math.round(ms))} ms`;
}

const isoDate = (d: Date) => d.toISOString().slice(0, 10);
const dayMs = (d: string) => Date.parse(`${d}T00:00:00Z`);
const addDays = (d: string, n: number) => isoDate(new Date(dayMs(d) + n * DAY_MS));
const daysBetween = (a: string, b: string) => Math.round((dayMs(b) - dayMs(a)) / DAY_MS);
const maxDay = (a: string, b: string) => (a > b ? a : b);
const minDay = (a: string, b: string) => (a < b ? a : b);

interface ActivityListing {
  /** Every activity of the windows listed to their end. */
  rows: GarminActivitySummary[];
  pages: number;
  /** The first window the pages ran out in, or null when the whole range was listed. */
  capped: { from: string; to: string; resumeFrom: string } | null;
}

/**
 * The activity list from `since` through `endDay`, a window at a time, oldest
 * window first, within `maxPages` requests. A window is complete at its first
 * short page; the rows of a window the pages ran out in are not returned, so
 * every row returned is older than `capped.resumeFrom`, where the next run
 * starts. A malformed page throws (GarminClient.listActivities).
 */
async function listActivityWindows(client: GarminClient, since: Date, endDay: string, maxPages: number): Promise<ActivityListing> {
  const out: ActivityListing = { rows: [], pages: 0, capped: null };
  let from = isoDate(since);
  let resumeFrom = since.toISOString();
  while (from <= endDay) {
    const to = minDay(addDays(from, LIST_WINDOW_DAYS - 1), endDay);
    const rows: GarminActivitySummary[] = [];
    let complete = false;
    for (let start = 0; out.pages < maxPages; start += LIST_PAGE) {
      const page = await client.listActivities(start, LIST_PAGE, from, to);
      out.pages++;
      rows.push(...page);
      if (page.length < LIST_PAGE) {
        complete = true;
        break;
      }
    }
    if (!complete) {
      out.capped = { from, to, resumeFrom };
      break;
    }
    out.rows.push(...rows);
    from = addDays(to, 1);
    resumeFrom = `${from}T00:00:00.000Z`;
  }
  return out;
}

/** The column bounds of `activities` (20260907030000), as in parse.ts. */
export function summaryRow(s: GarminActivitySummary): NormalizedActivity | null {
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
    distance_m: fitsNumeric(s.distance, 10, 1, { min: 0 }),
    ascent_m: fitsNumeric(s.elevationGain, 8, 1, { min: 0 }),
    descent_m: fitsNumeric(s.elevationLoss, 8, 1, { min: 0 }),
    avg_hr: bpm(s.averageHR),
    max_hr: bpm(s.maxHR),
    avg_power_w: fitsNumeric(s.avgPower, 6, 1, { min: 0 }),
    avg_cadence: fitsNumeric(s.averageRunningCadenceInStepsPerMinute, 5, 1, { min: 0 }),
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

/**
 * Garmin's download is a readable ZIP whose files include no FIT: the original
 * was a GPX or TCX (an activity imported into Garmin from a file), which this
 * sync does not parse. Like a 404, nothing is wrong on either side, so once
 * its summary is held it is counted (activities.non_fit_file), not an error.
 * Its own class, and not a ParseError, so it is never confused with a FIT
 * that will not parse: that is our parser's bug and stays an error.
 */
export class NonFitOriginal extends Error {
  /**
   * Each file's extension, lowercased, distinct and sorted ("(none)" for a
   * file without one, "(other)" for one that is not short and alphanumeric).
   * Never a file name or a byte of content: this goes to the log.
   */
  readonly extensions: string[];
  constructor(readonly garminId: string, names: string[]) {
    const extensions = [...new Set(names.map(fileExtension))].sort();
    super(`download for ${garminId} held no .fit file, only ${extensions.map((x) => x.startsWith("(") ? x : `.${x}`).join(", ")}`);
    this.extensions = extensions;
  }
}

function fileExtension(name: string): string {
  const base = name.split(/[\\/]/).pop() ?? "";
  const dot = base.lastIndexOf(".");
  if (dot < 0 || dot === base.length - 1) return "(none)";
  const ext = base.slice(dot + 1).toLowerCase();
  return /^[a-z0-9]{1,10}$/.test(ext) ? ext : "(other)";
}

/**
 * The FIT inside Garmin's download (a ZIP holding `<id>_ACTIVITY.fit`), or the
 * bytes as they came. A ZIP of files with no FIT among them is a
 * NonFitOriginal; one with no files at all is a ParseError, as is a FIT that
 * will not parse, and a corrupt archive is a ZipError.
 */
export async function fitFromDownload(bytes: Uint8Array, id: string): Promise<Uint8Array> {
  if (!isZip(bytes)) return bytes;
  const entries = await unzip(bytes);
  const fit = entries.find((e) => e.name.toLowerCase() === `${id}_activity.fit`) ??
    entries.find((e) => e.name.toLowerCase().endsWith(".fit"));
  if (fit) return fit.bytes;
  if (entries.length === 0) throw new ParseError(`download for ${id} held no files`);
  throw new NonFitOriginal(id, entries.map((e) => e.name));
}

/**
 * Garmin refused the bearer (401 after one renewal, or 403). Every later call
 * this run would be refused the same way, and the activity is not at fault: no
 * row for it, the stage stops, and the next run tries again.
 */
function authRefused(e: unknown): boolean {
  return e instanceof GarminError && (e.status === 401 || e.status === 403);
}

/**
 * The file is honestly unavailable (Garmin has none, its original is not a
 * FIT, or what it has is not a readable FIT): only then is the summary held
 * in its place.
 */
function noUsableFile(e: unknown): boolean {
  return e instanceof ParseError || e instanceof ZipError || e instanceof NonFitOriginal || noOriginalFile(e);
}

/**
 * Garmin keeps no original file for the activity (HTTP 404 on its download; a
 * manually entered activity has none). Unlike a file that will not parse,
 * nothing is wrong on either side, so once its summary is held it is counted
 * (activities.no_file), not an error (#162).
 */
function noOriginalFile(e: unknown): boolean {
  return e instanceof GarminError && e.status === 404;
}

/**
 * The bearer for this run: the cached one, or minted within `deadline`. The
 * cache only saves a later run a mint, so a failed save or drop is reported
 * through `cacheFailed` (BE-077) and the run carries on with the token it has.
 */
async function bearer(
  t: GarminTarget,
  key: string,
  deps: GarminDeps,
  deadline: Deadline,
  cacheFailed: (what: string, e: unknown) => Promise<void>,
): Promise<{ token: string; renew: (d: Deadline | null) => Promise<string> }> {
  const fp = await keyFingerprint(key, deps.base);
  const nowS = Math.floor(deps.now().getTime() / 1000);
  const mint = async (d: Deadline | null) => {
    const tok = await mintToken(key, deps.fetchFn, deps.base, d);
    try {
      await t.saveToken(tok);
    } catch (e) {
      await cacheFailed("token cache save", e);
    }
    return tok.token;
  };
  const cached = await t.readToken();
  const token = tokenUsable(cached, fp, nowS) ? cached!.token : await mint(deadline);
  return {
    token,
    renew: async (d) => {
      try {
        await t.dropToken();
      } catch (e) {
        await cacheFailed("token cache drop", e);
      }
      return await mint(d);
    },
  };
}

/**
 * Rows whose laps and streams never landed, rebuilt from their own stored
 * file. One row's failure (a bad file, a row the database refuses) is that
 * row's alone: reported, and the next one is tried. Server-side only: the
 * stored files are in Storage.
 */
export async function repairPendingDetails(
  store: Store,
  userId: string,
  limit: number,
  capture?: GarminDeps["capture"],
): Promise<RepairResult> {
  const out: RepairResult = { repaired: 0, errors: [] };
  for (const p of await store.pendingDetails(userId, "garmin", limit)) {
    try {
      const bytes = await store.getRawFile(p.raw_file_path);
      if (!bytes) {
        out.errors.push({ message: `activity ${p.id}: stored file ${p.raw_file_path} is missing`, status: null, retryable: false });
        continue;
      }
      const parsed = parseActivityFile(p.raw_file_path, bytes);
      await writeDetails(store, userId, p.id, parsed);
      out.repaired++;
      // Its route too (ST-178), from the same file; a failure is reported by
      // writeRoute and never costs the repair.
      await writeRoute(store, userId, p.id, { name: p.raw_file_path, bytes, sha256: await sha256Hex(bytes) }, {
        sport: canonicalSport(parsed.activity.sport_raw), replace: true, capture,
      });
    } catch (e) {
      if (e instanceof ParseError || e instanceof ZipError) {
        out.errors.push({ message: `activity ${p.id}: ${e.message}`, status: null, retryable: false });
        continue;
      }
      try {
        await capture?.(e, { stage: "activities", user_id: userId });
      } catch {
        // best effort; the error is still returned
      }
      out.errors.push({ message: `activity ${p.id}: ${e instanceof Error ? e.message : String(e)}`, status: null, retryable: true });
    }
  }
  return out;
}

/** One page of a route backfill (ST-178). */
export interface RouteBackfillPage {
  /** Activities this page looked at. */
  checked: number;
  /** Routes derived and stored (new, or replacing a stale one). */
  stored: number;
  /** Activities left without a route: no GPS, or every point inside the privacy circles. */
  none: number;
  /** Routes already current (same file, derivation version and radius): no download. */
  unchanged: number;
  /** Activities whose route could not be derived, and why; the next backfill tries again. */
  failed: { activity_id: string; error: string }[];
  /** The id to pass as `after` for the next page, or null when this was the last. */
  next: string | null;
}

/**
 * Derive missing or stale routes for one user's canonical activities with a
 * raw file, a page at a time by id (ST-178). Idempotent: a current route (the
 * same file, its sport's version and the privacy radius) is skipped without reading the
 * file, a stale one is replaced, and one a re-derivation leaves empty is
 * removed. Resumable: `next` is where the following page starts, and a re-run
 * from the start redoes only what is not current. Stops early, after at
 * least one activity, once `budgetMs` has passed; `next` then resumes there.
 * Server-side only: the files are in Storage.
 */
export async function backfillRoutes(
  store: Store,
  userId: string,
  o: { after: string | null; limit: number; budgetMs?: number; elapsedMs?: () => number; capture?: GarminDeps["capture"] },
): Promise<RouteBackfillPage> {
  const page = await store.routeCandidates(userId, o.after, o.limit);
  const radius = (await store.routePrivacyRadius(userId)) ?? DEFAULT_PRIVACY_RADIUS_M;
  const out: RouteBackfillPage = { checked: 0, stored: 0, none: 0, unchanged: 0, failed: [], next: null };
  const clock = o.elapsedMs ?? Date.now;
  const started = clock();
  for (const c of page) {
    if (out.checked > 0 && o.budgetMs !== undefined && clock() - started >= o.budgetMs) {
      // Out of time: the next page starts after the last activity done.
      out.next = page[out.checked - 1].id;
      return out;
    }
    out.checked++;
    const r = c.route;
    if (r && c.raw_sha256 !== null && r.source_sha256 === c.raw_sha256 && r.derivation_version === (c.sport === "ski" ? SKI_ROUTE_VERSION : ROUTE_VERSION) &&
      r.trim_radius_m === radius) {
      out.unchanged++;
      continue;
    }
    try {
      const bytes = await store.getRawFile(c.raw_file_path);
      if (!bytes) {
        out.failed.push({ activity_id: c.id, error: `stored file ${c.raw_file_path} is missing` });
        continue;
      }
      const sha = c.raw_sha256 ?? await sha256Hex(bytes);
      const w = await writeRoute(store, userId, c.id, { name: c.raw_file_path, bytes, sha256: sha }, {
        sport: c.sport, replace: true, capture: o.capture,
      });
      if (w.route === "stored") out.stored++;
      else if (w.route === "none") out.none++;
      else out.failed.push({ activity_id: c.id, error: w.route_error ?? "route failed" });
    } catch (e) {
      // Reading the file failed (Storage, not the file): this activity's alone.
      try {
        await o.capture?.(e, { stage: "route", user_id: userId });
      } catch {
        // best effort
      }
      out.failed.push({ activity_id: c.id, error: (e instanceof Error ? e.message : String(e)).slice(0, 300) });
    }
  }
  out.next = page.length < o.limit || page.length === 0 ? null : page[page.length - 1].id;
  return out;
}

/** The server's target: the Store, scoped to one user. */
export function storeTarget(store: Store, userId: string, capture?: GarminDeps["capture"]): GarminTarget {
  return {
    connection: () => store.garminConnection(userId),
    readSecret: (name) => store.readVaultSecret(name),
    readToken: () => store.readToken(userId),
    saveToken: (t) => store.saveToken(userId, t),
    dropToken: () => store.dropToken(userId),
    writeStatus: (patch) => store.writeStatus(userId, "garmin", patch),
    readProgress: () => store.readProgress(userId, "garmin"),
    newestStartedAt: () => store.newestStartedAt(userId, "garmin"),
    findActivity: (id) => store.findActivity(userId, "garmin", id),
    ingestGarminFile: (id, fileName, fit, parsed, name) =>
      ingestParsed(store, userId, fileName, fit, parsed, {
        source: "garmin", origin: "garmin_api", fidelity: FIDELITY.garminApiFit, externalId: id, name, capture,
      }),
    holdSummary: async (s) => {
      const row = summaryRow(s);
      return row ? (await store.insertActivity(userId, row)) !== null : false;
    },
    repairPending: (limit) => repairPendingDetails(store, userId, limit, capture),
    upsertWellness: (rows) => store.upsertWellness(rows.map((r) => ({ ...r, user_id: userId }))),
    upsertVo2Max: (rows) => store.upsertVo2Max(userId, rows),
    proposeThreshold: (bpm) => store.proposeThreshold(userId, bpm),
    insertBodyweight: (samples) => store.insertBodyweight(userId, samples),
  };
}

/**
 * The server's pull for one user (/sweep, /poll, /backfill). A connection the
 * owner's Mac or iPhone pulls is left alone: Garmin refuses the key from here, and a run
 * that can only fail would overwrite the device's honest status with an error.
 *
 * With `claimLeaseMs` (the handler's runs), the run first takes the athlete's
 * slot (BE-079): of several requests at once exactly one runs, and the rest
 * are `busy` without a Garmin call. Only a run that would reach Garmin
 * claims, so a user with nothing connected gets no status row.
 *
 * `scheduled` (the hourly sweep) leaves alone a connection whose configured
 * key is the one Garmin last rejected (CredentialRejection), or whose
 * Retry-After has not passed: scheduledSkip. A rejected key's skip is recorded
 * in last_result, never silent; a changed key runs again, and so do /poll and
 * /backfill, which never pass `scheduled`.
 */
export async function syncGarmin(
  store: Store,
  userId: string,
  deps: GarminDeps,
  opts: { since?: Date; limits?: RunLimits; claimLeaseMs?: number; scheduled?: boolean } = {},
): Promise<GarminRunResult> {
  const conn = await store.garminConnection(userId);
  if (conn?.pullMode === "mac" || conn?.pullMode === "phone") {
    return { status: conn.pullMode === "mac" ? "mac_pull" : "phone_pull", key_expires_at: conn.keyExpiresAt };
  }
  if (opts.scheduled && conn?.enabled && conn.vaultSecret !== null) {
    const hold = await store.scheduleHold(userId, "garmin");
    // Reading the key is a Vault read, not a Garmin call.
    const vaultSecret = conn.vaultSecret;
    const skipped = await scheduledSkip(hold, () => store.readVaultSecret(vaultSecret), deps.now(), deps.base);
    if (skipped !== null) {
      const result: GarminRunResult = { status: "skipped", skipped, key_expires_at: conn.keyExpiresAt };
      // A wait is already in retry_after, where it was read from.
      if (skipped.reason === "retry_after" || hold.rejected === null) return result;
      const marker: CredentialRejection = { ...hold.rejected, sweep_skipped_at: deps.now().toISOString(), note: REJECTED_KEY_NOTE };
      try {
        await store.writeStatus(userId, "garmin", { last_result: { credential_rejected: marker } });
      } catch (e) {
        // Checked like any bookkeeping write (BE-077): the result says so.
        try {
          await deps.capture?.(e, { stage: "bookkeeping", user_id: userId });
        } catch {
          // best effort
        }
        result.bookkeeping_errors = [`status (sweep skip): ${e instanceof Error ? e.message : String(e)}`.slice(0, 300)];
        result.status_saved = false;
      }
      return result;
    }
  }
  if (opts.claimLeaseMs !== undefined && conn?.enabled) {
    const lease = opts.claimLeaseMs;
    const at = deps.now();
    const claim = await store.claimRun(userId, "garmin", at.toISOString(), new Date(at.getTime() - lease).toISOString());
    if (!claim.claimed) {
      const last = claim.lastAttemptAt === null ? NaN : Date.parse(claim.lastAttemptAt);
      const left = Number.isNaN(last) ? lease : last + lease - at.getTime();
      return {
        status: "busy",
        busy: { since: claim.lastAttemptAt, retry_after_s: Math.min(Math.ceil(lease / 1000), Math.max(1, Math.ceil(left / 1000))) },
        key_expires_at: conn.keyExpiresAt,
      };
    }
  }
  return await runGarmin(storeTarget(store, userId, deps.capture), deps, {
    since: opts.since, limits: opts.limits, pulledBy: "server", userId,
  });
}

/**
 * Pull new activities (original FIT), wellness and scale weight for one user.
 * Each of the three stages runs even if another failed, whatever the failure
 * (Garmin's or ours); the run's outcome and every error are written to
 * integration_status for the owner to see.
 *
 * Every stage's Garmin work runs under a deadline within the run's own
 * (BE-076), and every bookkeeping write is checked (BE-077): a failed one
 * never stops a stage, is repaired in the outcome write, and makes the run
 * `partial`, never `ok`.
 */
export async function runGarmin(
  t: GarminTarget,
  deps: GarminDeps,
  opts: { since?: Date; limits?: RunLimits; pulledBy?: PullMode; userId?: string } = {},
): Promise<GarminRunResult> {
  const conn = await t.connection();
  if (!conn) return { status: "not_connected" };
  if (!conn.enabled) return { status: "disabled" };
  const now = deps.now();
  const errors: GarminError[] = [];
  const lim = {
    floorDays: opts.limits?.floorDays ?? FLOOR_DAYS,
    maxDownloads: opts.limits?.maxDownloads ?? MAX_DOWNLOADS_PER_RUN,
    maxListPages: opts.limits?.maxListPages ?? MAX_PAGES,
    wellnessDaysPerRun: opts.limits?.wellnessDaysPerRun ?? WELLNESS_DAYS_PER_RUN,
    wellnessBudgetMs: opts.limits?.wellnessBudgetMs ?? WELLNESS_BUDGET_MS,
    weightChunkDays: opts.limits?.weightChunkDays ?? Infinity,
    runBudgetMs: opts.limits?.runBudgetMs ?? RUN_BUDGET_MS,
    activityBudgetMs: opts.limits?.activityBudgetMs ?? ACTIVITY_BUDGET_MS,
    weightBudgetMs: opts.limits?.weightBudgetMs ?? WEIGHT_BUDGET_MS,
  };
  const stamp = opts.pulledBy ? { pulled_by: opts.pulledBy } : {};
  /** Wall clock (not deps.now, which tests pin): when this run's Garmin work must be over. */
  const runEnds = Date.now() + lim.runBudgetMs;
  const runLabel = `the run's ${duration(lim.runBudgetMs)} deadline`;

  // --- bookkeeping (BE-077). Every integration_status write, and the token
  // cache, is checked here and never thrown: the imports are idempotent, so a
  // stage carries on, and what a failed write would have said is re-sent with
  // the outcome write (`repair`). The run is then `partial`, not `ok`.
  const bookkeepingErrors: string[] = [];
  let repair: StatusPatch = {};
  const noteBookkeeping = async (what: string, e: unknown, quote = true): Promise<void> => {
    const msg = quote ? `${what}: ${e instanceof Error ? e.message : String(e)}` : `${what} failed`;
    bookkeepingErrors.push(msg.slice(0, 300));
    // Ours (the database, Storage, the Keychain) is reported; the Mac's call
    // to our own routes failing (a GarminError) is the server's to report.
    if (e instanceof GarminError) return;
    try {
      await deps.capture?.(e, { stage: "bookkeeping", user_id: opts.userId });
    } catch {
      // reporting is best effort, as in record(); the error is still returned
    }
  };
  const bookkeep = async (what: string, patch: StatusPatch): Promise<boolean> => {
    try {
      await t.writeStatus(patch);
    } catch (e) {
      repair = { ...repair, ...patch };
      await noteBookkeeping(`status (${what})`, e);
      return false;
    }
    // Written now: nothing of these fields is left to repair.
    for (const k of Object.keys(patch) as (keyof StatusPatch)[]) delete repair[k];
    return true;
  };
  const bookkeepingInfo = (saved: boolean): Pick<GarminRunResult, "bookkeeping_errors" | "status_saved"> =>
    bookkeepingErrors.length > 0 ? { bookkeeping_errors: [...bookkeepingErrors], status_saved: saved } : {};

  if (conn.vaultSecret === null) {
    // Fail closed: never a default secret name, which would be another
    // account's key synced into this user's rows.
    const msg = "Garmin is connected but its credentials name no Vault secret; reconnect Garmin.";
    const saved = await bookkeep("run outcome", {
      ...stamp, last_attempt_at: now.toISOString(), key_expires_at: conn.keyExpiresAt,
      last_error: msg, last_error_at: now.toISOString(), last_error_retryable: false,
    });
    return { status: "not_connected", errors: [msg], retryable: false, key_expires_at: conn.keyExpiresAt, ...bookkeepingInfo(saved) };
  }

  await bookkeep("attempt", { ...stamp, last_attempt_at: now.toISOString(), key_expires_at: conn.keyExpiresAt });

  /** When Garmin said to come back: the latest of what this run was told. */
  const retryAt = (es: GarminError[]): string | null => {
    const s = Math.max(0, ...es.map((e) => e.retryAfterS ?? 0));
    return s > 0 ? new Date(now.getTime() + s * 1000).toISOString() : null;
  };

  const fail = async (e: GarminError, lastResult?: Record<string, unknown>): Promise<GarminRunResult> => {
    const saved = await bookkeep("run outcome", {
      ...repair, last_error: e.message.slice(0, 500), last_error_at: now.toISOString(), last_error_retryable: e.retryable,
      retry_after: retryAt([e]),
      ...(lastResult ? { last_result: lastResult } : {}),
    });
    return { status: "failed", errors: [e.message], retryable: e.retryable, key_expires_at: conn.keyExpiresAt, ...bookkeepingInfo(saved) };
  };

  const key = await t.readSecret(conn.vaultSecret);
  if (!key) return await fail(new GarminError(`No Garmin Personal API key in Vault under "${conn.vaultSecret}".`, null, false));

  let client: GarminClient;
  const mintDeadline = startDeadline(runLabel, runEnds - Date.now());
  try {
    // Never the cache error's text: a failed encrypt can quote its input, the bearer.
    const b = await bearer(t, key, deps, mintDeadline, (what, e) => noteBookkeeping(what, e, false));
    client = new GarminClient(b.token, deps.fetchFn, deps.base, b.renew);
  } catch (e) {
    if (e instanceof GarminKeyRejected) {
      // The key itself was refused: marked, so the hourly sweep stops asking
      // with this same key (syncGarmin `scheduled`). A tag of it, never it.
      const marker: CredentialRejection = {
        at: now.toISOString(), http_status: e.status ?? 401, key_tag: await rejectedKeyTag(key, deps.base), note: REJECTED_KEY_NOTE,
      };
      return await fail(e, { credential_rejected: marker });
    }
    if (e instanceof GarminError) return await fail(e);
    throw e;
  } finally {
    mintDeadline.release();
  }

  /**
   * Start one stage's Garmin work under its deadline (BE-076): the smaller of
   * its own budget and what is left of the run's. A request in flight when it
   * passes is cut off (GarminDeadlineError, retryable) and the stage's catch
   * records it like any retryable failure. `ms` is the budget the stage got;
   * `end` (in the stage's finally) lifts the deadline. A run whose deadline
   * passed before the stage began skips it, retryably.
   */
  const beginStage = (name: string, budgetMs: number): { deadline: Deadline; ms: number; end: () => void } => {
    const left = runEnds - Date.now();
    if (left <= 0) {
      throw new GarminError(`The run's ${duration(lim.runBudgetMs)} deadline passed before the ${name} stage began; the next run does it.`, null, true);
    }
    const ms = Math.min(budgetMs, left);
    const d = startDeadline(budgetMs <= left ? `the ${name} stage's ${duration(budgetMs)} deadline` : runLabel, ms);
    client.setDeadline(d);
    return {
      deadline: d,
      ms,
      end: () => {
        client.setDeadline(null);
        d.release();
      },
    };
  };

  /**
   * An error as one the owner can read: Garmin's as it is, ours (the database,
   * a bug) reported and kept retryable, since nothing about the account is
   * wrong. Never rethrown: one stage's failure must not cost the others.
   */
  const record = async (stage: string, e: unknown, prefix = ""): Promise<void> => {
    if (e instanceof GarminError) {
      errors.push(prefix ? new GarminError(`${prefix}${e.message}`, e.status, e.retryable, e.retryAfterS) : e);
      return;
    }
    const msg = e instanceof Error ? e.message : String(e);
    try {
      await deps.capture?.(e, { stage, user_id: opts.userId });
    } catch {
      // reporting is best effort; the status row below still says it
    }
    errors.push(new GarminError(`${prefix || `${stage}: `}${msg}`, null, true));
  };

  // --- activities
  const acts = {
    listed: 0, list_pages: 0, list_capped: false,
    inserted: 0, duplicates: 0, already_held: 0, repaired: 0, upgraded: 0, summary_only: 0, no_file: 0, non_fit_file: 0,
    deferred: 0,
  };
  /** The Garmin ids behind acts.no_file, for the log line only (last_result has a size cap). */
  const noFileIds: string[] = [];
  /** What acts.non_fit_file counts, for its log line only: Garmin ids and file extensions. */
  const nonFit: { activity_id: string; extensions: string[] }[] = [];
  const progress = await t.readProgress();

  // Rows whose details never landed are rebuilt from their own stored file,
  // wherever they fall: the listing below only covers the poll window, and an
  // interrupted backfill of an older month would otherwise stay half-written.
  try {
    const r = await t.repairPending(lim.maxDownloads);
    acts.repaired += r.repaired;
    for (const e of r.errors) errors.push(new GarminError(e.message, e.status, e.retryable));
  } catch (e) {
    await record("activities", e);
  }

  // The listing window: from the newest row held (less an overlap), or from
  // an older start still pending (a backfill, or a run that stopped early),
  // whichever is earlier. The pending start is saved BEFORE the listing so a
  // run killed mid-way still resumes from it.
  const normalSince = pollSince(await t.newestStartedAt(), now.getTime(), OVERLAP_MS, FIRST_SYNC_DAYS);
  const floor = now.getTime() - lim.floorDays * DAY_MS;
  let since = normalSince;
  const pendingMs = progress.activities_pending_from ? Date.parse(progress.activities_pending_from) : NaN;
  if (!Number.isNaN(pendingMs) && pendingMs < since.getTime()) since = new Date(pendingMs);
  if (opts.since && opts.since.getTime() < since.getTime()) since = opts.since;
  if (since.getTime() < floor) since = new Date(floor);
  if (since.getTime() < normalSince.getTime() && progress.activities_pending_from !== since.toISOString()) {
    // Not saved (BE-077): the outcome write repairs it, and the import is idempotent.
    await bookkeep("activities_pending_from", { activities_pending_from: since.toISOString() });
  }
  let stoppedAt: string | null = null;
  /** GMT day of the oldest activity this run brought in: a VO2 max can only be new from there. */
  let newRunDay: string | null = null;
  // Activities known to have failed and held in no form (spec section 10, 3).
  // The listing moves past one once something newer lands, so without this the
  // hole would be invisible.
  const gapsBefore = progress.activity_gaps ?? {};
  const gaps: Record<string, string> = { ...gapsBefore };
  /** Downloads left for the next run because the stage's deadline passed between them, not while Garmin was answering. */
  let deadlineDeferred = 0;
  let endActivityStage = () => {};
  try {
    const stage = beginStage("activity", lim.activityBudgetMs);
    endActivityStage = stage.end;
    const listing = await listActivityWindows(client, since, isoDate(new Date(now.getTime() + DAY_MS)), lim.maxListPages);
    const listed = listing.rows;
    acts.listed = listed.length;
    acts.list_pages = listing.pages;
    if (listing.capped) {
      // Not silent: flagged in the result and logged. Where the next run
      // starts is saved below, after this run's downloads.
      const c = listing.capped;
      acts.list_capped = true;
      deps.log?.({
        event: "garmin_activity_list_capped", user_id: opts.userId, pages: listing.pages, listed: listed.length,
        window: `${c.from}..${c.to}`, resume_from: c.resumeFrom,
      });
      // Stalled: the pages ran out in the run's first window, or no further on
      // than where the last run's ran out. The next run starts no later than
      // this one did and stops here the same way, so say so rather than
      // report a capped run, hourly, that never moves. (pendingMs is NaN when
      // nothing was pending, and no comparison with NaN holds.)
      if (c.resumeFrom === since.toISOString() || Date.parse(c.resumeFrom) <= pendingMs) {
        errors.push(new GarminError(
          `Garmin's activity list from ${isoDate(since)} to ${c.to} needs more than the ${lim.maxListPages} list pages one run may use, so the activity import cannot get past ${c.from}.`,
          null,
          false,
        ));
      }
    }
    // Oldest first, so a capped run leaves only NEWER work for the next one,
    // which resumes from the newest row held.
    if (!listing.capped) {
      // Listed to today and not there: deleted at Garmin, so nothing is missing.
      const ids = new Set(listed.map((s) => String(s.activityId)));
      for (const [id, start] of Object.entries(gaps)) {
        if (Date.parse(start) >= since.getTime() + DAY_MS && !ids.has(id)) delete gaps[id];
      }
    }
    listed.sort((a, b) => String(a.startTimeGMT ?? "").localeCompare(String(b.startTimeGMT ?? "")));
    let downloads = 0;
    for (const s of listed) {
      if (s.activityId === undefined) continue;
      const id = String(s.activityId);
      let held: HeldActivity | null = null;
      let result: IngestResult;
      try {
        held = await t.findActivity(id);
        if (held && !held.details_pending) {
          acts.already_held++;
          delete gaps[id];
          continue;
        }
        // The download cap, or the stage's deadline passing between downloads
        // (time spent on our side, not waiting on Garmin): what is left is the
        // next run's, oldest first, and not an error (BE-076).
        const outOfTime = stage.deadline.signal.aborted;
        if (downloads >= lim.maxDownloads || outOfTime) {
          if (outOfTime) deadlineDeferred++;
          acts.deferred++;
          stoppedAt ??= whenUtc(s.startTimeGMT);
          continue;
        }
        downloads++;
        const fit = await fitFromDownload(await client.downloadActivity(id), id);
        const parsed = parseActivityFile(`${id}.fit`, fit);
        result = await t.ingestGarminFile(id, `${id}.fit`, fit, parsed, s.activityName ?? null);
      } catch (e) {
        // Garmin down, or refusing this token: every later call fails the
        // same way. Stop the stage so nothing newer is held ahead of this one;
        // the next run starts again from here. No row: the activity is not
        // at fault, and a summary would stand in for its file for good.
        if ((e instanceof GarminError && e.retryable) || authRefused(e)) {
          stoppedAt ??= whenUtc(s.startTimeGMT);
          throw e;
        }
        // A summary this activity already holds in place of its file.
        let summaryHeld = held?.needs_file === true;
        if (noUsableFile(e) && !held) {
          // No usable file: hold the summary so the effort still counts, at
          // the lowest fidelity, and say so. A later run that gets the file
          // upgrades this row (needs_file).
          try {
            if (await t.holdSummary(s)) {
              acts.summary_only++;
              summaryHeld = true;
            }
          } catch (insertErr) {
            await record("activities", insertErr, `activity ${id} summary: `);
          }
        }
        const start = whenUtc(s.startTimeGMT);
        if (held || summaryHeld) delete gaps[id];
        else if (start !== null) gaps[id] = start;
        // Garmin has no original file and the summary is held: counted, not
        // an error, so the run (and a Mac backfill pass) is not failed by it.
        // A held summary stays needs_file, so every run that lists it asks
        // again (an hourly poll lists only its overlap window) and picks the
        // file up the day one appears; each ask is counted again, never failed.
        // Not held (the summary has no start or duration, or the insert
        // failed): still the error below, since nothing stands in for it.
        if (noOriginalFile(e) && summaryHeld) {
          acts.no_file++;
          noFileIds.push(id);
          continue;
        }
        // The same for an original that is not a FIT (a GPX or TCX imported
        // into Garmin): this sync does not parse those, and the summary stands
        // in. A FIT that will not parse and a corrupt archive are not this
        // case: they fall through to the error below.
        if (e instanceof NonFitOriginal && summaryHeld) {
          acts.non_fit_file++;
          nonFit.push({ activity_id: id, extensions: e.extensions });
          continue;
        }
        // Anything else (a row the database refused, a bug) is this activity's
        // alone: recorded, and the loop moves on. A row already written stays
        // details_pending and is finished by a later run.
        await record("activities", e, `activity ${id}: `);
        continue;
      }
      delete gaps[id];
      const startDay = whenUtc(s.startTimeGMT)?.slice(0, 10);
      if (startDay && (result.status === "inserted" || result.status === "duplicate") && (newRunDay === null || startDay < newRunDay)) newRunDay = startDay;
      if (result.route === "failed") {
        // The activity is in; only its route is missing (ST-178). Not a run
        // error: logged (the server reported it), and the route backfill
        // tries again.
        deps.log?.({ event: "route_failed", user_id: opts.userId, activity_id: id, error: result.route_error ?? null });
      }
      if (result.status === "inserted") acts.inserted++;
      else if (result.status === "duplicate") acts.duplicates++;
      else if (result.status === "repaired") acts.repaired++;
      else if (result.status === "upgraded") acts.upgraded++;
      else acts.already_held++;
    }
    // Every row handled above is older than the window the pages ran out in,
    // so the next run starts there (or at an older deferred download).
    if (listing.capped) stoppedAt ??= listing.capped.resumeFrom;
  } catch (e) {
    // A failed or malformed list page lands here too: nothing listed this run
    // is used, and the pending start stays where it was (A-76). So does a
    // request the stage's deadline cut off (BE-076).
    await record("activities", e);
    // The stage stopped: everything from `since` is still pending, unless a
    // later start was already noted.
    stoppedAt ??= since.toISOString();
  } finally {
    endActivityStage();
  }
  if (deadlineDeferred > 0) {
    deps.log?.({ event: "garmin_stage_deadline", user_id: opts.userId, stage: "activity", deferred: deadlineDeferred });
  }
  if (noFileIds.length > 0) {
    // The owner's view of what acts.no_file counts: Garmin ids only, never a body.
    deps.log?.({ event: "garmin_activity_no_file", user_id: opts.userId, count: noFileIds.length, activity_ids: noFileIds });
  }
  if (nonFit.length > 0) {
    // The owner's view of what acts.non_fit_file counts: Garmin ids and each
    // original's extension, never a file name or content.
    deps.log?.({ event: "garmin_activity_non_fit_file", user_id: opts.userId, count: nonFit.length, activities: nonFit });
  }
  // The oldest are what complete_through needs; the cap only bounds the row.
  const kept = Object.entries(gaps).sort((a, b) => a[1].localeCompare(b[1])).slice(0, MAX_GAPS);
  const canon = (es: [string, string][]) => JSON.stringify(es.sort((a, b) => a[0].localeCompare(b[0])));
  if (canon([...kept]) !== canon(Object.entries(gapsBefore))) {
    await bookkeep("activity_gaps", { activity_gaps: Object.fromEntries(kept) });
  }
  // Save where unfinished work starts, or clear it once a run got through.
  if (stoppedAt !== null) {
    await bookkeep("activities_pending_from", { activities_pending_from: stoppedAt });
  } else if (progress.activities_pending_from !== null || since.getTime() < normalSince.getTime()) {
    await bookkeep("activities_pending_from", { activities_pending_from: null });
  }

  // --- wellness and weight: each from ITS OWN last successful day, not from
  // the activity part's, so a stage that failed retries its whole missing
  // range next run. A first run (no progress yet) reaches back FIRST_SYNC_DAYS.
  const today = isoDate(now);
  const floorDay = isoDate(new Date(now.getTime() - lim.floorDays * DAY_MS));
  const stageStart = (through: string | null): Date => {
    if (opts.since) return opts.since;
    if (through) return new Date(Date.parse(`${through}T00:00:00Z`) - STAGE_OVERLAP_DAYS * DAY_MS);
    return new Date(now.getTime() - (FIRST_SYNC_DAYS - 1) * DAY_MS);
  };

  // resting HR, overnight HRV, sleep (never a composite). Two calls a day, so
  // the work is chunked: each chunk is written and its progress saved before
  // the next, and the stage stops at wellnessDaysPerRun days or
  // wellnessBudgetMs, whichever comes first. A worker killed mid-stage loses
  // at most one chunk, and the next run resumes from what was saved.
  //
  // Two ranges: forward (from the stage's own progress to today) first, then
  // an older range a backfill asked for, kept in its own checkpoint
  // (wellness_backfill_next) so it advances run by run without pulling the
  // forward progress back.
  //
  // A checkpoint write that fails (BE-077) does not stop the stage: the rows
  // are upserts, the in-memory checkpoint goes on, and the outcome write
  // repairs the saved one.
  let wellnessDays = 0;
  let endWellnessStage = () => {};
  try {
    const stage = beginStage("wellness", lim.wellnessBudgetMs);
    endWellnessStage = stage.end;
    let through = progress.wellness_through;
    let backfillNext = progress.wellness_backfill_next;
    let backfillFrom = progress.wellness_backfill_from;
    // Starts (or widens) the older range. A range already in flight that
    // covers `asked` keeps its checkpoint: repeating a request never refetches
    // days it has already done.
    const askBackfill = async (asked: string) => {
      const inFlight = backfillNext !== null && backfillFrom !== null && asked >= backfillFrom;
      if (inFlight) return;
      if (backfillNext !== null && asked >= backfillNext) return;
      backfillNext = asked;
      backfillFrom = asked;
      await bookkeep("wellness_backfill", { wellness_backfill_next: asked, wellness_backfill_from: asked });
    };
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
      if (backfillNext === null && firstStart < today) await askBackfill(firstStart);
    }
    if (opts.since) {
      const asked = maxDay(isoDate(opts.since), floorDay);
      if (asked < forwardStart) await askBackfill(asked);
    }
    // The budget is checked before EVERY Garmin request, not between chunks:
    // a slow upstream stops the stage within one request of the budget, and
    // the days done so far are written and their progress saved. A request
    // still in flight when the stage's deadline passes is cut off (BE-076).
    const clock = deps.elapsedMs ?? Date.now;
    const started = clock();
    const inBudget = () => clock() - started < stage.ms;
    let daysLeft = lim.wellnessDaysPerRun;
    const more = () => daysLeft > 0 && inBudget();
    /** Fetches from `from`; returns the last day done, or the day before `from` if none. */
    const chunk = async (from: string, lastAllowed: string): Promise<string> => {
      const n = Math.min(WELLNESS_CHUNK_DAYS, daysLeft, daysBetween(from, lastAllowed) + 1);
      const hrv = parseHrv(await client.hrvRange(from, addDays(from, n - 1)));
      const rows: Omit<WellnessRow, "user_id">[] = [];
      let done = 0;
      for (let i = 0; i < n && inBudget(); i++) {
        const day = addDays(from, i);
        const resting = parseRestingHr(await client.dailyHeartRate(day));
        if (!inBudget()) break;
        const sleep = parseSleepSeconds(await client.dailySleep(day));
        done = i + 1;
        const h = hrv.get(day) ?? null;
        if (resting === null && sleep === null && h === null) continue;
        rows.push({ day, source: "garmin", origin: "garmin_api", resting_hr: resting, hrv_overnight_ms: h, sleep_s: sleep });
      }
      if (rows.length) await t.upsertWellness(rows);
      wellnessDays += rows.length;
      daysLeft -= Math.max(done, 1);
      return addDays(from, done - 1);
    };

    for (let from = forwardStart; from <= today && more();) {
      const last = await chunk(from, today);
      if (last < from) break;
      // Never move progress backwards.
      if (!through || last > through) {
        await bookkeep("wellness_through", { wellness_through: last });
        through = last;
      }
      from = addDays(last, 1);
    }
    if (backfillNext !== null) {
      const end = addDays(forwardStart, -1);
      for (let from: string = backfillNext; from <= end && more();) {
        const last = await chunk(from, end);
        if (last < from) break;
        from = addDays(last, 1);
        const done = from > end;
        backfillNext = done ? null : from;
        if (done) backfillFrom = null;
        await bookkeep("wellness_backfill", { wellness_backfill_next: backfillNext, ...(done ? { wellness_backfill_from: null } : {}) });
      }
      if (backfillNext !== null && backfillNext > end) {
        backfillNext = null;
        backfillFrom = null;
        await bookkeep("wellness_backfill", { wellness_backfill_next: null, wellness_backfill_from: null });
      }
    }
  } catch (e) {
    await record("wellness", e);
  } finally {
    endWellnessStage();
  }

  // scale bodyweight, through bodyweight_log (ST-109). One range call.
  let weights = 0;
  let weightsSkipped: GarminRunResult["weights_skipped"];
  let endWeightStage = () => {};
  try {
    endWeightStage = beginStage("weight", lim.weightBudgetMs).end;
    // The start is the earliest of: the stage's own progress less the overlap
    // (or the first-run window), a backfill's `since`, and a start saved by an
    // earlier run that failed. It is saved before the call, so a failure keeps
    // the same start for the next run instead of a window shifted by a day.
    // A save that fails (BE-077) is repaired in the outcome write; readings
    // are inserted by sample id, so a repeat stores none twice.
    let first = maxDay(isoDate(stageStart(progress.weight_through)), floorDay);
    if (progress.weight_pending_from && progress.weight_pending_from < first) first = maxDay(progress.weight_pending_from, floorDay);
    if (first !== progress.weight_pending_from) {
      await bookkeep("weight_pending_from", { weight_pending_from: first });
    }
    // Chunk by chunk, oldest first; each chunk's end is saved as the next
    // start, so a failure part-way keeps what landed and resumes after it.
    let skipped = 0;
    for (let from = first; from <= today;) {
      const last = Number.isFinite(lim.weightChunkDays) ? addDays(from, lim.weightChunkDays - 1) : today;
      const to = last < today ? last : today;
      const w = parseWeights(await client.weightRange(from, to));
      if (w.samples.length) weights += await t.insertBodyweight(w.samples);
      skipped += w.skippedNoUtcTime;
      from = addDays(to, 1);
      if (from <= today) await bookkeep("weight_pending_from", { weight_pending_from: from });
    }
    if (skipped > 0) {
      weightsSkipped = {
        count: skipped,
        reason: "Garmin sent no UTC time (timestampGMT) for these readings, only local wall-clock time, so they were not placed.",
      };
    }
    await bookkeep("weight_through", {
      weight_pending_from: null,
      ...(!progress.weight_through || today > progress.weight_through ? { weight_through: today } : {}),
    });
  } catch (e) {
    await record("weight", e);
  } finally {
    endWeightStage();
  }

  // VO2 max and the threshold heart rate the watch works out. Extras: last, on
  // little time, and only after a run Garmin otherwise answered. Garmin saying
  // no, saying nothing or saying something else is remembered (a week, or a
  // day when it may pass) and is never an error of the run.
  const fitness: NonNullable<GarminRunResult["fitness"]> = {};
  const due = (after: string | null | undefined) => !after || !(Date.parse(after) > now.getTime());
  const later = (ms: number) => new Date(now.getTime() + ms).toISOString();
  if (progress.vo2max_through !== undefined && !errors.some((e) => e.retryable || authRefused(e)) && runEnds - Date.now() > 1_000) {
    const stage = beginStage("fitness", FITNESS_BUDGET_MS);
    const patch: StatusPatch = {};
    /** One question: what was said, or why nothing was. */
    const ask = async <T>(name: "vo2max" | "threshold", get: () => Promise<unknown>, parse: (b: unknown) => T | null): Promise<T | null> => {
      try {
        const said = parse(await get());
        fitness[name] = said === null ? "unreadable" : "read";
        return said;
      } catch (e) {
        if (!(e instanceof GarminError)) throw e;
        fitness[name] = e.retryable ? "later" : "refused";
        return null;
      }
    };
    /** Storing it is ours: reported, and tried again tomorrow. */
    const keep = async (name: "vo2max" | "threshold", write: () => Promise<void>): Promise<boolean> => {
      try {
        await write();
        return true;
      } catch (e) {
        fitness[name] = "not_saved";
        if (!(e instanceof GarminError)) {
          try {
            await deps.capture?.(e, { stage: name, user_id: opts.userId });
          } catch {
            // reporting is best effort; the result says it was not saved
          }
        }
        return false;
      }
    };
    const wait = (o: FitnessOutcome | "proposed" | undefined) =>
      later(o === "later" || o === "not_saved" ? DAY_MS : FITNESS_WEEK_MS);
    try {
      const through = progress.vo2max_through;
      if (due(progress.vo2max_ask_after) && (opts.since || through === null || through < today || newRunDay !== null)) {
        const first = addDays(today, -FITNESS_FIRST_DAYS);
        let from = through === null ? first : addDays(through, -STAGE_OVERLAP_DAYS);
        // A GMT day can be one ahead of the athlete's.
        if (newRunDay !== null) from = minDay(from, addDays(newRunDay, -1));
        if (opts.since) from = minDay(from, isoDate(opts.since));
        from = maxDay(from, floorDay);
        // More than one request: where it starts is kept first, so a run that stops goes on from there.
        if (from < first) await bookkeep("vo2max_through", { vo2max_through: from });
        while (from <= today) {
          const to = minDay(addDays(from, VO2MAX_RANGE_DAYS - 1), today), start = from;
          const said = await ask("vo2max", () => client.vo2MaxRange(start, to), parseVo2Max);
          const rows = said?.filter((r) => r.day >= start && r.day <= to);
          if (!rows || (rows.length && !await keep("vo2max", () => t.upsertVo2Max(rows)))) break;
          fitness.vo2max_days = (fitness.vo2max_days ?? 0) + rows.length;
          patch.vo2max_through = to;
          from = addDays(to, 1);
          if (from <= today) await bookkeep("vo2max_through", { vo2max_through: to });
        }
        if (fitness.vo2max !== "read") patch.vo2max_ask_after = wait(fitness.vo2max);
        else if (progress.vo2max_ask_after) patch.vo2max_ask_after = null;
      }
      // Turned away just now: one question less.
      if (due(progress.threshold_ask_after) && fitness.vo2max !== "later") {
        const bpm = (await ask("threshold", () => client.heartRateZones(), parseThreshold))?.bpm ?? null;
        if (bpm !== null) {
          await keep("threshold", async () => {
            if (await t.proposeThreshold(bpm)) fitness.threshold = "proposed";
          });
        }
        patch.threshold_ask_after = wait(fitness.threshold);
      }
    } finally {
      stage.end();
    }
    if (Object.keys(patch).length > 0) await bookkeep("fitness", patch);
  }

  const summary = {
    activities: acts,
    wellness_days: wellnessDays,
    weights_inserted: weights,
    ...(weightsSkipped ? { weights_skipped: weightsSkipped } : {}),
    ...(Object.keys(fitness).length > 0 ? { fitness } : {}),
  };
  // The outcome, carrying every field a failed write left behind (the
  // repair). A run with a failed bookkeeping write is never stamped a
  // success: it records why, so the owner's health view shows it failing
  // until a clean run (BE-077). Its counts are what was saved regardless.
  const dataFailed = errors.length > 0;
  const lastResult = (): Record<string, unknown> =>
    bookkeepingErrors.length > 0 ? { ...summary, bookkeeping_errors: bookkeepingErrors.slice(0, 5) } : summary;
  const outcome: StatusPatch = dataFailed
    ? {
      last_error: errors.map((e) => e.message).join(" | ").slice(0, 500),
      last_error_at: now.toISOString(),
      last_error_retryable: errors.every((e) => e.retryable),
      last_result: lastResult(),
    }
    : bookkeepingErrors.length > 0
    ? {
      last_error: `Status bookkeeping failed (${bookkeepingErrors.join(" | ")}); the data this run fetched is saved, and the next run repeats the bookkeeping.`.slice(0, 500),
      last_error_at: now.toISOString(),
      last_error_retryable: true,
      last_result: lastResult(),
    }
    : { last_success_at: now.toISOString(), last_error: null, last_error_at: null, last_error_retryable: null, last_result: summary };
  const saved = await bookkeep("run outcome", { ...repair, ...outcome, retry_after: retryAt(errors) });
  // A failed outcome write is a bookkeeping error too: an otherwise clean run
  // whose success could not be recorded is partial, not ok.
  const result: GarminRunResult = {
    status: dataFailed ? "failed" : bookkeepingErrors.length > 0 ? "partial" : "ok",
    ...summary,
    key_expires_at: conn.keyExpiresAt,
    ...bookkeepingInfo(saved),
  };
  if (dataFailed) {
    result.errors = errors.map((e) => e.message);
    result.retryable = errors.every((e) => e.retryable);
  } else if (result.status === "partial") {
    result.retryable = true;
  }
  return result;
}
