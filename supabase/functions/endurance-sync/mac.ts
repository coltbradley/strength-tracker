// The owner's device pull, server side (decisions.md 2026-12-07, 2026-12-28).
//
// Garmin refuses a valid Personal API key from Supabase's egress and accepts
// it from the owner's own Mac or iPhone, so the device runs the pull: the Mac
// the SAME runGarmin (ingest.ts), the iPhone its Swift port
// (native/StrengthUI/Sources/GarminPull). The device fetches from Garmin; this
// side parses, validates and writes, exactly as a server pull would. The paths
// keep the Mac's name; both kinds of device use them:
//
//   POST /mac        {"op": ...} JSON operations, one per GarminTarget method,
//                    and `routes`, a page of the route backfill (ST-178)
//   POST /mac/file   ?id=<garmin activity id>&name=<activity name>, the FIT
//                    or Garmin's download as it came (a ZIP holding it) as the
//                    body: opened and parsed HERE and stored as source garmin,
//                    origin garmin_api, fidelity garminApiFit
//
// Authentication is an ingest device token (`x-ingest-token: stgd_<64 hex>`),
// stored only as its sha256 in ingest_devices, revocable, and good for one
// thing: this user's Garmin rows through these routes. It is not a Supabase
// session and opens nothing else. Every route but `connection` and `revoke`
// (a device ending its own token) also requires that user's Garmin connection
// to be enabled with pull_mode naming this device's kind, so a device cannot
// write for a connection the server, or the other kind of device, pulls.
//
// The token is never logged; neither is a body.
import { type GarminActivitySummary, sha256Hex, type Vo2MaxDay, type WeightSample } from "./garmin.ts";
import { json, readBounded } from "./http.ts";
import {
  backfillRoutes,
  type DeviceKind,
  fitFromDownload,
  type GarminDeps,
  ingestParsed,
  MAX_GAPS,
  NonFitOriginal,
  repairPendingDetails,
  type StatusPatch,
  type Store,
  summaryRow,
  UPLOAD_MAX_BYTES,
  type WellnessRow,
} from "./ingest.ts";
import { FIDELITY } from "./normalize.ts";
import { ParseError, parseActivityFile } from "./parse.ts";
import { ZipError } from "./zip.ts";

export const INGEST_TOKEN_HEADER = "x-ingest-token";
export const INGEST_TOKEN_RE = /^stgd_[0-9a-f]{64}$/;

const JSON_LIMIT = 2 * 1024 * 1024;
const MAX_WELLNESS_ROWS = 400;
const MAX_WEIGHT_SAMPLES = 20_000;
const MAX_REPAIR = 100;
/** Route backfill pages (ST-178): each activity is a Storage read and a decode. */
const DEFAULT_ROUTE_PAGE = 10;
const MAX_ROUTE_PAGE = 50;
/** A page stops early past this, inside an edge worker's 150 s, and resumes from `next`. */
export const ROUTE_PAGE_BUDGET_MS = 60_000;
const GARMIN_ID_RE = /^[0-9]{1,20}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
/** Nothing Garmin holds predates this; a day or instant before it is a bug, not history. */
export const EARLIEST_DAY = "2000-01-01";
const EARLIEST = EARLIEST_DAY;

export function isMacPath(path: string): boolean {
  return /\/mac(\/file)?\/?$/.test(path);
}

class Invalid extends Error {}

// ------------------------------------------------------------- validation

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === "object" && !Array.isArray(v);

function day(v: unknown, what: string, now = new Date()): string {
  if (typeof v !== "string" || !DAY_RE.test(v) || Number.isNaN(Date.parse(`${v}T00:00:00Z`)) ||
    new Date(`${v}T00:00:00Z`).toISOString().slice(0, 10) !== v) {
    throw new Invalid(`${what} is not a YYYY-MM-DD day`);
  }
  // Up to tomorrow in UTC: the athlete's local day can run ahead of UTC.
  const latest = new Date(now.getTime() + 86_400_000).toISOString().slice(0, 10);
  if (v < EARLIEST || v > latest) throw new Invalid(`${what} is outside ${EARLIEST}..${latest}`);
  return v;
}

function instant(v: unknown, what: string): string {
  if (typeof v !== "string" || v.length > 40) throw new Invalid(`${what} is not a timestamp`);
  const ms = Date.parse(v);
  if (Number.isNaN(ms)) throw new Invalid(`${what} is not a timestamp`);
  return new Date(ms).toISOString();
}

const nullable = <T>(v: unknown, f: (v: unknown) => T): T | null => (v === null ? null : f(v));

/**
 * What a device's run may write to its own integration_status row: the run's
 * bookkeeping, each key typed. `pulled_by` is the device's registered kind,
 * never taken from it.
 */
export function validateStatusPatch(raw: unknown, by: DeviceKind = "mac"): StatusPatch {
  if (!isObj(raw)) throw new Invalid("patch must be an object");
  const out: StatusPatch = {};
  for (const [k, v] of Object.entries(raw)) {
    switch (k) {
      case "last_attempt_at":
      case "last_success_at":
        out[k] = instant(v, k);
        break;
      case "last_error_at":
      case "key_expires_at":
      case "activities_pending_from":
      case "retry_after":
      case "vo2max_ask_after":
      case "threshold_ask_after":
        out[k] = nullable(v, (x) => instant(x, k));
        break;
      case "wellness_through":
      case "weight_through":
      case "wellness_backfill_next":
      case "wellness_backfill_from":
      case "weight_pending_from":
      case "vo2max_through":
        out[k] = nullable(v, (x) => day(x, k));
        break;
      case "last_error":
        if (v !== null && typeof v !== "string") throw new Invalid("last_error must be text");
        out.last_error = v === null ? null : v.slice(0, 500);
        break;
      case "last_error_retryable":
        if (v !== null && typeof v !== "boolean") throw new Invalid("last_error_retryable must be a boolean");
        out.last_error_retryable = v;
        break;
      case "activity_gaps": {
        if (!isObj(v) || Object.keys(v).length > MAX_GAPS) throw new Invalid(`activity_gaps must be an object of at most ${MAX_GAPS}`);
        out.activity_gaps = Object.fromEntries(Object.entries(v).map(([id, start]) => [garminId(id), instant(start, `activity_gaps ${id.slice(0, 20)}`)]));
        break;
      }
      case "last_result":
        if (v !== null && !isObj(v)) throw new Invalid("last_result must be an object");
        if (JSON.stringify(v).length > 8192) throw new Invalid("last_result is too large");
        out.last_result = v;
        break;
      default:
        throw new Invalid(`unknown status field ${k}`);
    }
  }
  out.pulled_by = by;
  return out;
}

/** The bounds of wellness_daily, as garmin.ts's parsers produce them. Source and origin are set here. */
export function validateWellnessRows(raw: unknown, now = new Date()): Omit<WellnessRow, "user_id">[] {
  if (!Array.isArray(raw) || raw.length > MAX_WELLNESS_ROWS) throw new Invalid(`rows must be an array of at most ${MAX_WELLNESS_ROWS}`);
  return raw.map((r, i) => {
    if (!isObj(r)) throw new Invalid(`row ${i} is not an object`);
    const rhr = r.resting_hr ?? null;
    const hrv = r.hrv_overnight_ms ?? null;
    const sleep = r.sleep_s ?? null;
    if (rhr !== null && !(Number.isInteger(rhr) && (rhr as number) >= 20 && (rhr as number) <= 250)) throw new Invalid(`row ${i}: resting_hr`);
    if (hrv !== null && !(typeof hrv === "number" && hrv > 0 && hrv < 1000)) throw new Invalid(`row ${i}: hrv_overnight_ms`);
    if (sleep !== null && !(Number.isInteger(sleep) && (sleep as number) >= 0 && (sleep as number) <= 86400)) throw new Invalid(`row ${i}: sleep_s`);
    if (rhr === null && hrv === null && sleep === null) throw new Invalid(`row ${i} carries no value`);
    return {
      day: day(r.day, `row ${i} day`, now),
      source: "garmin" as const,
      origin: "garmin_api" as const,
      resting_hr: rhr as number | null,
      hrv_overnight_ms: hrv === null ? null : Math.round((hrv as number) * 10) / 10,
      sleep_s: sleep as number | null,
    };
  });
}

/** VO2 max days as parseVo2Max produces them. */
export function validateVo2MaxRows(raw: unknown, now = new Date()): Vo2MaxDay[] {
  if (!Array.isArray(raw) || raw.length > MAX_WELLNESS_ROWS) throw new Invalid(`rows must be an array of at most ${MAX_WELLNESS_ROWS}`);
  const days = new Set<string>();
  return raw.map((r, i) => {
    if (!isObj(r)) throw new Invalid(`row ${i} is not an object`);
    const v = r.vo2max_running;
    if (!(typeof v === "number" && v >= 10 && v < 99.95)) throw new Invalid(`row ${i}: vo2max_running`);
    const d = day(r.day, `row ${i} day`, now);
    if (days.has(d)) throw new Invalid(`row ${i}: ${d} twice`);
    days.add(d);
    return { day: d, vo2max_running: Math.round(v * 10) / 10 };
  });
}

/** Scale readings as parseWeights produces them: a UTC instant, kg at two decimals. */
export function validateWeightSamples(raw: unknown, now: Date): WeightSample[] {
  if (!Array.isArray(raw) || raw.length > MAX_WEIGHT_SAMPLES) throw new Invalid(`samples must be an array of at most ${MAX_WEIGHT_SAMPLES}`);
  return raw.map((s, i) => {
    if (!isObj(s)) throw new Invalid(`sample ${i} is not an object`);
    const id = s.external_id;
    if (typeof id !== "string" || id.length === 0 || id.length > 80) throw new Invalid(`sample ${i}: external_id`);
    const at = instant(s.measured_at, `sample ${i} measured_at`);
    if (Date.parse(at) > now.getTime() + 86_400_000) throw new Invalid(`sample ${i} is in the future`);
    if (at < `${EARLIEST}T00:00:00.000Z`) throw new Invalid(`sample ${i} is before ${EARLIEST}`);
    const kg = s.weight_kg;
    if (typeof kg !== "number" || !(kg > 0 && kg < 1000)) throw new Invalid(`sample ${i}: weight_kg`);
    const dev = s.source_device ?? null;
    if (dev !== null && typeof dev !== "string") throw new Invalid(`sample ${i}: source_device`);
    return {
      external_id: id,
      measured_at: at,
      weight_kg: Math.round(kg * 100) / 100,
      source_device: dev === null ? null : dev.slice(0, 120),
    };
  });
}

/** A route backfill cursor: an activity id, lowercase as Postgres prints it. */
function activityCursor(v: unknown): string {
  if (typeof v !== "string" || !UUID_RE.test(v)) throw new Invalid("after must be an activity id (a lowercase uuid)");
  return v;
}

function garminId(v: unknown): string {
  const id = typeof v === "number" && Number.isSafeInteger(v) ? String(v) : v;
  if (typeof id !== "string" || !GARMIN_ID_RE.test(id)) throw new Invalid("not a Garmin activity id");
  return id;
}

// ------------------------------------------------------------------ routes

export interface MacDeps {
  log: (fields: Record<string, unknown>) => void;
  capture?: GarminDeps["capture"];
  now?: () => Date;
}

/** The device behind the token header, or null. Constant work whatever the token. */
async function resolveDevice(req: Request, store: Store): Promise<{ deviceId: string; userId: string; kind: DeviceKind } | null> {
  const token = req.headers.get(INGEST_TOKEN_HEADER)?.trim() ?? "";
  if (!INGEST_TOKEN_RE.test(token)) return null;
  return await store.resolveIngestToken(await sha256Hex(token));
}

export async function handleMac(req: Request, path: string, store: Store, deps: MacDeps): Promise<Response> {
  const device = await resolveDevice(req, store);
  if (!device) return json({ error: "Unknown or revoked ingest device." }, 401);
  const userId = device.userId;
  const now = deps.now?.() ?? new Date();
  const started = Date.now();

  const conn = await store.garminConnection(userId);
  const isFile = /\/mac\/file\/?$/.test(path);

  try {
    let op = "file";
    let body: Record<string, unknown> = {};
    if (!isFile) {
      const raw = await readBounded(req, JSON_LIMIT);
      if (raw === null) return json({ error: `Body is over ${JSON_LIMIT} bytes.` }, 413);
      try {
        const parsed = JSON.parse(new TextDecoder().decode(raw));
        if (!isObj(parsed) || typeof parsed.op !== "string") throw new Error();
        body = parsed;
        op = parsed.op;
      } catch {
        return json({ error: 'Send JSON with an "op".' }, 400);
      }
      if (op === "connection") {
        return json({
          connection: conn
            ? {
              enabled: conn.enabled,
              key_expires_at: conn.keyExpiresAt,
              pull_mode: conn.pullMode ?? "server",
              // A device's scheduled pull never passes the sweep, so it asks here (ST-48).
              hold: await store.scheduleHold(userId, "garmin"),
            }
            : null,
        });
      }
      if (op === "revoke") {
        // Sign-out, or the owner turning the pull off: a device can always end
        // its own token, and only its own.
        await store.revokeIngestDevice(userId, device.deviceId);
        deps.log({ mode: device.kind, op, user_id: userId, device_id: device.deviceId, ms: Date.now() - started });
        return json({ ok: true });
      }
    }
    if (!conn || !conn.enabled) return json({ error: "Garmin is not connected or is disabled for this account." }, 409);
    if (conn.pullMode !== device.kind) {
      return json({ error: `This Garmin connection is not pulled by this device (pull_mode is not '${device.kind}').` }, 409);
    }

    if (isFile) {
      const url = new URL(req.url);
      const id = garminId(url.searchParams.get("id"));
      const name = url.searchParams.get("name");
      const bytes = await readBounded(req, UPLOAD_MAX_BYTES);
      if (bytes === null) return json({ error: `File is over ${UPLOAD_MAX_BYTES} bytes.` }, 413);
      if (bytes.length === 0) return json({ error: "Empty file." }, 400);
      let fit: Uint8Array;
      let parsed;
      try {
        fit = await fitFromDownload(bytes, id);
        parsed = parseActivityFile(`${id}.fit`, fit);
      } catch (e) {
        if (e instanceof NonFitOriginal) return json({ error: e.message, parse_error: true, non_fit: e.extensions }, 422);
        if (e instanceof ParseError || e instanceof ZipError) return json({ error: e.message, parse_error: true }, 422);
        throw e;
      }
      if (parsed.format !== "fit") return json({ error: "A Garmin original must be a FIT file.", parse_error: true }, 422);
      const result = await ingestParsed(store, userId, `${id}.fit`, fit, parsed, {
        source: "garmin", origin: "garmin_api", fidelity: FIDELITY.garminApiFit, externalId: id,
        name: name === null ? null : name.slice(0, 200), capture: deps.capture,
      });
      deps.log({
        mode: device.kind, op, user_id: userId, device_id: device.deviceId, ms: Date.now() - started, status: result.status,
        ...(result.route ? { route: result.route } : {}),
      });
      return json({ result });
    }

    let out: unknown;
    switch (op) {
      case "progress":
        out = { progress: await store.readProgress(userId, "garmin") };
        break;
      case "newest":
        out = { started_at: await store.newestStartedAt(userId, "garmin") };
        break;
      case "find":
        out = { held: await store.findActivity(userId, "garmin", garminId(body.id)) };
        break;
      case "status":
        await store.writeStatus(userId, "garmin", validateStatusPatch(body.patch, device.kind));
        out = { ok: true };
        break;
      case "summary": {
        if (!isObj(body.summary)) throw new Invalid("summary must be an object");
        const s = body.summary as GarminActivitySummary;
        garminId(s.activityId);
        const row = summaryRow(s);
        out = { held: row ? (await store.insertActivity(userId, row)) !== null : false };
        break;
      }
      case "repair": {
        const limit = typeof body.limit === "number" ? Math.max(1, Math.min(MAX_REPAIR, Math.floor(body.limit))) : 25;
        out = await repairPendingDetails(store, userId, limit, deps.capture);
        break;
      }
      case "routes": {
        // The route backfill (ST-178), a page at a time: derived here from
        // the stored files, so the device never sees one. `after` is the last
        // page's `next`.
        const after = body.after === undefined || body.after === null ? null : activityCursor(body.after);
        const limit = typeof body.limit === "number"
          ? Math.max(1, Math.min(MAX_ROUTE_PAGE, Math.floor(body.limit)))
          : DEFAULT_ROUTE_PAGE;
        out = await backfillRoutes(store, userId, { after, limit, budgetMs: ROUTE_PAGE_BUDGET_MS, capture: deps.capture });
        break;
      }
      case "wellness": {
        const rows = validateWellnessRows(body.rows, now);
        if (rows.length) await store.upsertWellness(rows.map((r) => ({ ...r, user_id: userId })));
        out = { upserted: rows.length };
        break;
      }
      case "vo2max": {
        const rows = validateVo2MaxRows(body.rows, now);
        if (rows.length) await store.upsertVo2Max(userId, rows);
        out = { upserted: rows.length };
        break;
      }
      case "threshold": {
        const bpm = body.bpm;
        if (!(Number.isInteger(bpm) && (bpm as number) >= 80 && (bpm as number) <= 230)) throw new Invalid("bpm");
        out = { proposed: await store.proposeThreshold(userId, bpm as number) };
        break;
      }
      case "weight": {
        const samples = validateWeightSamples(body.samples, now);
        out = { inserted: samples.length ? await store.insertBodyweight(userId, samples) : 0 };
        break;
      }
      default:
        return json({ error: `Unknown op ${op}.` }, 400);
    }
    if (op !== "find" && op !== "progress" && op !== "newest") {
      deps.log({ mode: device.kind, op, user_id: userId, device_id: device.deviceId, ms: Date.now() - started });
    }
    return json(out);
  } catch (e) {
    if (e instanceof Invalid) return json({ error: e.message }, 400);
    throw e;
  }
}
