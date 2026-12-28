// The GarminTarget the owner's Mac pull runs against (decisions.md
// 2026-12-07): the key and the 24-hour Garmin bearer come from the Mac's own
// Keychain (injected as `secrets`), everything else goes through
// endurance-sync's /mac routes (mac.ts), which parse, validate and write.
//
// Not part of the deployed function (index.ts does not import it). It lives
// here so the run logic it serves and its tests stay in one place; the Mac's
// entry point is scripts/garmin-mac/pull.ts.
import { type CachedToken, type Fetch, type GarminActivitySummary, GarminError, type Vo2MaxDay, type WeightSample } from "./garmin.ts";
import type {
  GarminConnection,
  GarminTarget,
  HeldActivity,
  IngestResult,
  Progress,
  PullMode,
  RepairResult,
  RouteBackfillPage,
  ScheduleHold,
  StatusPatch,
  WellnessRow,
} from "./ingest.ts";
import type { ParsedActivity } from "./normalize.ts";
import { ParseError } from "./parse.ts";
import { INGEST_TOKEN_HEADER } from "./mac.ts";

/** The Mac's own secret store (the Keychain in production). */
export interface MacSecrets {
  /** The Garmin Personal API key. */
  garminKey(): Promise<string | null>;
  readBearer(): Promise<CachedToken | null>;
  saveBearer(t: CachedToken): Promise<void>;
  dropBearer(): Promise<void>;
}

/** The name the run sees in place of a Vault secret: the key is the Keychain's, not Vault's. */
export const MAC_KEY_SOURCE = "mac-keychain";

/**
 * A failure of OUR side (the function, or the network to it). A GarminError so
 * the run treats it the way it treats Garmin's: an outage (no answer, 429,
 * 5xx) is retryable and stops the stage, so nothing newer is held ahead of the
 * activity that failed; a 401/403 (the device was revoked) stops it too; a
 * refusal of one request (400, 409, 413) is that item's alone.
 */
export class RemoteError extends GarminError {
  constructor(message: string, status: number | null) {
    super(message, status, status === null || status === 429 || status >= 500);
  }
}

const REQUEST_TIMEOUT_MS = 120_000;

/** The route backfill (ST-178) through /mac: the server derives, the Mac only pages. */
export interface RouteBackfillTarget {
  backfillRoutes(after: string | null, limit: number): Promise<RouteBackfillPage>;
}

export function remoteTarget(opts: {
  /** e.g. https://<ref>.supabase.co/functions/v1/endurance-sync */
  functionUrl: string;
  ingestToken: string;
  fetchFn: Fetch;
  secrets: MacSecrets;
}): GarminTarget & RouteBackfillTarget {
  const base = opts.functionUrl.replace(/\/+$/, "");

  async function send(path: string, init: RequestInit, what: string): Promise<unknown> {
    let res: Response;
    try {
      res = await opts.fetchFn(`${base}${path}`, {
        ...init,
        method: "POST",
        headers: { ...(init.headers as Record<string, string> | undefined), [INGEST_TOKEN_HEADER]: opts.ingestToken },
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      });
    } catch (e) {
      throw new RemoteError(`Could not reach endurance-sync for ${what}: ${e instanceof Error ? e.name : "error"}.`, null);
    }
    const text = await res.text().catch(() => "");
    let body: Record<string, unknown> = {};
    try {
      body = text ? JSON.parse(text) : {};
    } catch {
      // not JSON: a gateway page; the status says enough
    }
    if (!res.ok) {
      const msg = typeof body.error === "string" ? body.error.slice(0, 300) : `HTTP ${res.status}`;
      if (res.status === 422 && body.parse_error === true) throw new ParseError(msg);
      throw new RemoteError(`endurance-sync ${what} failed (HTTP ${res.status}): ${msg}`, res.status);
    }
    return body;
  }

  const op = (name: string, extra: Record<string, unknown> = {}) =>
    send("/mac", { headers: { "content-type": "application/json" }, body: JSON.stringify({ op: name, ...extra }) }, name) as Promise<
      Record<string, unknown>
    >;

  return {
    async connection(): Promise<GarminConnection | null> {
      const c = (await op("connection")).connection as
        | { enabled: boolean; key_expires_at: string | null; pull_mode: PullMode; hold?: ScheduleHold }
        | null;
      if (!c) return null;
      return { vaultSecret: MAC_KEY_SOURCE, enabled: c.enabled, keyExpiresAt: c.key_expires_at, pullMode: c.pull_mode, hold: c.hold };
    },
    async readSecret(name) {
      return name === MAC_KEY_SOURCE ? await opts.secrets.garminKey() : null;
    },
    readToken: () => opts.secrets.readBearer(),
    saveToken: (t) => opts.secrets.saveBearer(t),
    dropToken: () => opts.secrets.dropBearer(),
    async writeStatus(patch: StatusPatch) {
      // pulled_by is stamped by the server; it never takes the client's word for it.
      const { pulled_by: _p, ...rest } = patch;
      await op("status", { patch: rest });
    },
    async readProgress() {
      return (await op("progress")).progress as Progress;
    },
    async newestStartedAt() {
      return ((await op("newest")).started_at as string | null) ?? null;
    },
    async findActivity(id) {
      return ((await op("find", { id })).held as HeldActivity | null) ?? null;
    },
    async ingestGarminFile(id: string, _fileName: string, fit: Uint8Array, _parsed: ParsedActivity, name: string | null) {
      const q = new URLSearchParams({ id });
      if (name !== null) q.set("name", name);
      const body = await send(
        `/mac/file?${q}`,
        { headers: { "content-type": "application/vnd.ant.fit" }, body: new Uint8Array(fit) },
        `activity ${id} file`,
      ) as { result: IngestResult };
      return body.result;
    },
    async holdSummary(summary: GarminActivitySummary) {
      return (await op("summary", { summary })).held === true;
    },
    async repairPending(limit) {
      return (await op("repair", { limit })) as unknown as RepairResult;
    },
    async backfillRoutes(after, limit) {
      return (await op("routes", { after, limit })) as unknown as RouteBackfillPage;
    },
    async upsertWellness(rows: Omit<WellnessRow, "user_id">[]) {
      await op("wellness", { rows });
    },
    async upsertVo2Max(rows: Vo2MaxDay[]) {
      await op("vo2max", { rows });
    },
    async proposeThreshold(bpm: number) {
      return (await op("threshold", { bpm })).proposed === true;
    },
    async insertBodyweight(samples: WeightSample[]) {
      // Chunked: a decade of daily weigh-ins is one Garmin response but not one request.
      let n = 0;
      for (let i = 0; i < samples.length; i += 2000) {
        n += Number((await op("weight", { samples: samples.slice(i, i + 2000) })).inserted ?? 0);
      }
      return n;
    },
  };
}
