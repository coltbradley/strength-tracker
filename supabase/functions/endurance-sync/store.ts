// The production Store: supabase-js as the service role.
//
// Service role bypasses RLS, so every query here scopes by user_id itself. The
// Garmin key is read from Vault through integration_vault_secret (service role
// only) and never stored, logged or returned; the 24-hour bearer is cached
// encrypted in integration_tokens via the same encrypt/decrypt RPCs as every
// other provider secret.
import type { SupabaseClient } from "@supabase/supabase-js";
import type { BudgetStore } from "./budget.ts";
import type { CachedToken, WeightSample } from "./garmin.ts";
import { credentialRejectionOf, type DeviceKind, type ScheduleHold, type RouteRow, type SkiLegRow, type StatusPatch, type Store, type WellnessRow } from "./ingest.ts";
import type { Box, DueRun, Service, WeatherStore } from "./weather.ts";
import { WEATHER_VERSION } from "./weather.ts";
import { FIDELITY, type LapRow, measurementsOnly, type NormalizedActivity, type Source, type StreamRow } from "./normalize.ts";

export const BUCKET = "activity-files";

function fail(what: string, error: { message: string } | null): never {
  throw new Error(`${what}: ${error?.message ?? "unknown error"}`);
}

/**
 * The Vault secret a decrypted credentials row names, or null. No default: a
 * row without one is unusable, because the only name a default could be is
 * the deployment owner's key, and any other user would sync THAT account.
 */
export function vaultSecretName(plain: unknown): string | null {
  const name = plain !== null && typeof plain === "object" ? (plain as { vault_secret?: unknown }).vault_secret : undefined;
  return typeof name === "string" && name.trim().length > 0 ? name : null;
}

/** What findActivity reads, as HeldActivity flags (shared with the tests' fake). */
export function heldFlags(r: {
  source: string;
  duplicate_of: string | null;
  fidelity: number | null;
  raw_file_path: string | null;
  details_written_at: string | null;
}): { needs_file: boolean; details_pending: boolean } {
  const canonical = r.duplicate_of === null;
  const needsFile = canonical && r.source === "garmin" && r.fidelity === FIDELITY.apiSummary && r.raw_file_path === null;
  const interrupted = canonical && r.raw_file_path !== null && r.details_written_at === null;
  return { needs_file: needsFile, details_pending: needsFile || interrupted };
}

export function supabaseStore(db: SupabaseClient): Store {
  return {
    async findActivity(userId, source, externalId) {
      const { data, error } = await db.from("activities")
        .select("id, source, duplicate_of, fidelity, raw_sha256, raw_file_path, details_written_at")
        .eq("user_id", userId).eq("source", source).eq("external_id", externalId).maybeSingle();
      if (error) fail("find activity", error);
      if (!data) return null;
      const duplicateOf = (data.duplicate_of as string | null) ?? null;
      return {
        id: data.id as string,
        duplicate_of: duplicateOf,
        raw_sha256: (data.raw_sha256 as string | null) ?? null,
        raw_file_path: (data.raw_file_path as string | null) ?? null,
        ...heldFlags({
          source: data.source as string,
          duplicate_of: duplicateOf,
          fidelity: (data.fidelity as number | null) ?? null,
          raw_file_path: (data.raw_file_path as string | null) ?? null,
          details_written_at: (data.details_written_at as string | null) ?? null,
        }),
      };
    },

    async attachFile(userId, activityId, row: NormalizedActivity) {
      // Measurements only (the owner may have renamed it). One transaction in
      // SQL: guarded on "still no file", and matched against the other copies
      // under the lock an insert takes (attach_activity_file, ST-56).
      const { source: _s, external_id: _e, ...measurements } = measurementsOnly(row);
      const { data, error } = await db.rpc("attach_activity_file", {
        p_user_id: userId,
        p_activity_id: activityId,
        p_row: measurements,
      });
      if (error) fail("attach file", error);
      return data === true;
    },

    async insertActivity(userId, row: NormalizedActivity) {
      const { data, error } = await db.from("activities")
        .upsert({ ...row, user_id: userId }, { onConflict: "user_id,source,external_id", ignoreDuplicates: true })
        .select("id, duplicate_of");
      if (error) fail("insert activity", error);
      const first = (data ?? [])[0] as { id: string; duplicate_of: string | null } | undefined;
      return first ?? null;
    },

    async insertLaps(userId, activityId, laps: LapRow[]) {
      if (laps.length === 0) return;
      const { error } = await db.from("activity_laps").upsert(
        laps.map((l) => ({ ...l, activity_id: activityId, user_id: userId })),
        { onConflict: "activity_id,lap_index", ignoreDuplicates: true },
      );
      if (error) fail("insert laps", error);
    },

    async insertStreams(userId, activityId, streams: StreamRow[]) {
      // One request per channel: a 20 000-sample array is ~400 kB of JSON.
      for (const s of streams) {
        const { error } = await db.from("activity_streams").upsert(
          { ...s, activity_id: activityId, user_id: userId },
          { onConflict: "activity_id,channel", ignoreDuplicates: true },
        );
        if (error) fail(`insert stream ${s.channel}`, error);
      }
    },

    async markDetailsWritten(userId, activityId) {
      const { error } = await db.from("activities").update({ details_written_at: new Date().toISOString() })
        .eq("user_id", userId).eq("id", activityId);
      if (error) fail("mark details written", error);
    },

    async putRawFile(path, bytes, contentType) {
      const { error } = await db.storage.from(BUCKET).upload(path, bytes, { contentType, upsert: false });
      // The path is the content hash, so "already exists" is the same bytes.
      if (error && !/exist|duplicate/i.test(error.message)) fail("store raw file", error);
    },

    async getRawFile(path) {
      const { data, error } = await db.storage.from(BUCKET).download(path);
      if (error) {
        if (/not found|does not exist|404/i.test(error.message)) return null;
        fail("read raw file", error);
      }
      return data ? new Uint8Array(await data.arrayBuffer()) : null;
    },

    async upsertWellness(rows: WellnessRow[]) {
      const { error } = await db.from("wellness_daily").upsert(
        rows.map((r) => ({ ...r, fetched_at: new Date().toISOString() })),
        { onConflict: "user_id,day,source" },
      );
      if (error) fail("upsert wellness", error);
    },

    async upsertVo2Max(userId, rows) {
      // Only these columns are in the statement, so a day's other readings stay as they are.
      const { error } = await db.from("wellness_daily").upsert(
        rows.map((r) => ({
          user_id: userId, day: r.day, source: "garmin", origin: "garmin_api", vo2max_running: r.vo2max_running,
          fetched_at: new Date().toISOString(),
        })),
        { onConflict: "user_id,day,source" },
      );
      if (error) fail("upsert vo2max", error);
    },

    async proposeThreshold(userId, bpm) {
      const { data, error } = await db.rpc("propose_watch_threshold", { p_user: userId, p_bpm: bpm });
      if (error) fail("propose threshold", error);
      return data === true;
    },

    async insertBodyweight(userId, rows: WeightSample[]) {
      const { data, error } = await db.from("bodyweight_log").upsert(
        rows.map((w) => ({
          id: crypto.randomUUID(),
          user_id: userId,
          measured_at: w.measured_at,
          weight_kg: w.weight_kg,
          origin: "garmin_api",
          source_device: w.source_device,
          external_id: w.external_id,
        })),
        { onConflict: "user_id,origin,external_id", ignoreDuplicates: true },
      ).select("id");
      if (error) fail("insert bodyweight", error);
      return (data ?? []).length;
    },

    async garminConnection(userId) {
      const { data, error } = await db.from("integration_credentials")
        .select("secret_enc, enabled, key_expires_at, pull_mode")
        .eq("user_id", userId).eq("provider", "garmin").maybeSingle();
      if (error) fail("credentials", error);
      if (!data) return null;
      const { data: plain, error: decErr } = await db.rpc("decrypt_integration_secret", { ciphertext: data.secret_enc });
      if (decErr) fail("credentials decrypt", decErr);
      return {
        vaultSecret: vaultSecretName(plain),
        enabled: data.enabled as boolean,
        keyExpiresAt: (data.key_expires_at as string | null) ?? null,
        pullMode: data.pull_mode === "mac" || data.pull_mode === "phone" ? data.pull_mode : "server",
      };
    },

    async readVaultSecret(name) {
      const { data, error } = await db.rpc("integration_vault_secret", { secret_name: name });
      if (error) fail("vault", error);
      return typeof data === "string" && data.length > 0 ? data : null;
    },

    async readToken(userId) {
      const { data, error } = await db.from("integration_tokens")
        .select("token_enc, expires_at, key_fingerprint")
        .eq("user_id", userId).eq("provider", "garmin").maybeSingle();
      if (error) fail("token read", error);
      if (!data) return null;
      const { data: plain, error: decErr } = await db.rpc("decrypt_integration_secret", { ciphertext: data.token_enc });
      if (decErr) {
        // An unreadable cache is a miss, not a failure: the caller mints a new
        // token. Still reported, so a broken encryption key is not invisible.
        // Only an allowlisted error code is logged, never the message: a
        // database error can quote its input, and the input is the ciphertext.
        console.warn(JSON.stringify({ event: "endurance_token_cache_unreadable", user_id: userId, code: safeErrorCode(decErr) }));
        return null;
      }
      const token = (plain as { token?: unknown } | null)?.token;
      if (typeof token !== "string") return null;
      return {
        token,
        expiresAt: Math.floor(Date.parse(data.expires_at as string) / 1000),
        keyFingerprint: data.key_fingerprint as string,
      } satisfies CachedToken;
    },

    async saveToken(userId, t) {
      const { data: enc, error: encErr } = await db.rpc("encrypt_integration_secret", { plain: { token: t.token } });
      if (encErr) fail("token encrypt", encErr);
      const { error } = await db.from("integration_tokens").upsert({
        user_id: userId,
        provider: "garmin",
        token_enc: enc,
        expires_at: new Date(t.expiresAt * 1000).toISOString(),
        key_fingerprint: t.keyFingerprint,
        created_at: new Date().toISOString(),
      }, { onConflict: "user_id,provider" });
      if (error) fail("token save", error);
    },

    async dropToken(userId) {
      const { error } = await db.from("integration_tokens").delete().eq("user_id", userId).eq("provider", "garmin");
      if (error) fail("token drop", error);
    },

    async writeStatus(userId, provider, patch: StatusPatch) {
      const { error } = await db.from("integration_status").upsert(
        { user_id: userId, provider, ...patch },
        { onConflict: "user_id,provider" },
      );
      if (error) fail("status", error);
    },

    async claimRun(userId, provider, at, staleBefore) {
      // The row first (a first run has none), then one conditional UPDATE:
      // concurrent claims serialise on the row lock, and Postgres re-checks
      // the WHERE against the winner's committed row, so exactly one of them
      // matches (BE-079). No migration: last_attempt_at is the run's own stamp.
      const { error: rowErr } = await db.from("integration_status").upsert(
        { user_id: userId, provider },
        { onConflict: "user_id,provider", ignoreDuplicates: true },
      );
      if (rowErr) fail("claim run (status row)", rowErr);
      const { data, error } = await db.from("integration_status").update({ last_attempt_at: at })
        .eq("user_id", userId).eq("provider", provider)
        .or(`last_attempt_at.is.null,last_attempt_at.lt.${staleBefore}`)
        .select("last_attempt_at");
      if (error) fail("claim run", error);
      if ((data ?? []).length > 0) return { claimed: true };
      const { data: held, error: readErr } = await db.from("integration_status").select("last_attempt_at")
        .eq("user_id", userId).eq("provider", provider).maybeSingle();
      if (readErr) fail("claim run (holder)", readErr);
      return { claimed: false, lastAttemptAt: (held?.last_attempt_at as string | null | undefined) ?? null };
    },

    async scheduleHold(userId, provider) {
      const { data, error } = await db.from("integration_status").select("last_result, retry_after")
        .eq("user_id", userId).eq("provider", provider).maybeSingle();
      if (error) fail("schedule hold", error);
      return {
        rejected: credentialRejectionOf(data?.last_result ?? null),
        retry_after: (data?.retry_after as string | null | undefined) ?? null,
      } satisfies ScheduleHold;
    },

    async setGarminEnabled(userId, enabled) {
      const { data, error } = await db.from("integration_credentials").update({ enabled })
        .eq("user_id", userId).eq("provider", "garmin").is("disconnected_at", null).select("user_id");
      if (error) fail("set enabled", error);
      if ((data ?? []).length > 0) return "ok";
      const { data: row, error: readErr } = await db.from("integration_credentials").select("disconnected_at")
        .eq("user_id", userId).eq("provider", "garmin").maybeSingle();
      if (readErr) fail("set enabled (row)", readErr);
      return row ? "disconnected" : "not_connected";
    },

    async disconnectGarmin(userId) {
      const { data, error } = await db.rpc("disconnect_integration", { p_user_id: userId, p_provider: "garmin" });
      if (error) fail("disconnect", error);
      return data === true;
    },

    async readProgress(userId, provider) {
      const { data, error } = await db.from("integration_status").select("wellness_through, weight_through, wellness_backfill_next, wellness_backfill_from, activities_pending_from, weight_pending_from, activity_gaps, vo2max_through, vo2max_ask_after, threshold_ask_after")
        .eq("user_id", userId).eq("provider", provider).maybeSingle();
      if (error) fail("progress", error);
      return {
        wellness_through: (data?.wellness_through as string | null | undefined) ?? null,
        weight_through: (data?.weight_through as string | null | undefined) ?? null,
        wellness_backfill_next: (data?.wellness_backfill_next as string | null | undefined) ?? null,
        wellness_backfill_from: (data?.wellness_backfill_from as string | null | undefined) ?? null,
        activities_pending_from: (data?.activities_pending_from as string | null | undefined) ?? null,
        weight_pending_from: (data?.weight_pending_from as string | null | undefined) ?? null,
        activity_gaps: (data?.activity_gaps as Record<string, string> | null | undefined) ?? {},
        vo2max_through: (data?.vo2max_through as string | null | undefined) ?? null,
        vo2max_ask_after: (data?.vo2max_ask_after as string | null | undefined) ?? null,
        threshold_ask_after: (data?.threshold_ask_after as string | null | undefined) ?? null,
      };
    },

    async pendingDetails(userId, source: Source, limit) {
      const { data, error } = await db.from("activities").select("id, raw_file_path")
        .eq("user_id", userId).eq("source", source)
        .is("duplicate_of", null).is("details_written_at", null).not("raw_file_path", "is", null)
        .order("started_at", { ascending: true }).limit(limit);
      if (error) fail("pending details", error);
      return (data ?? []).map((r) => ({ id: r.id as string, raw_file_path: r.raw_file_path as string }));
    },

    async newestStartedAt(userId, source: Source) {
      const { data, error } = await db.from("activities").select("started_at")
        .eq("user_id", userId).eq("source", source)
        .order("started_at", { ascending: false }).limit(1).maybeSingle();
      if (error) fail("newest", error);
      return (data?.started_at as string | undefined) ?? null;
    },

    async garminUsers() {
      const { data, error } = await db.from("integration_credentials").select("user_id")
        .eq("provider", "garmin").eq("enabled", true).eq("pull_mode", "server");
      if (error) fail("garmin users", error);
      return (data ?? []).map((r) => r.user_id as string);
    },

    async resolveIngestToken(tokenSha256) {
      const { data, error } = await db.from("ingest_devices").select("id, user_id, kind")
        .eq("token_sha256", tokenSha256).eq("provider", "garmin").is("revoked_at", null)
        .gt("expires_at", new Date().toISOString()).maybeSingle();
      if (error) fail("ingest device", error);
      if (!data) return null;
      // Seen, for the owner's "last used": at most every five minutes (a
      // backfill makes thousands of calls), and best effort: a failed stamp
      // never refuses the device.
      const now = Date.now();
      const { error: stampErr } = await db.from("ingest_devices").update({ last_used_at: new Date(now).toISOString() })
        .eq("id", data.id).or(`last_used_at.is.null,last_used_at.lt.${new Date(now - 5 * 60_000).toISOString()}`);
      if (stampErr) {
        // Reported, never fatal, and never the token or its hash.
        console.warn(JSON.stringify({ event: "ingest_device_stamp_failed", device_id: data.id, error: stampErr.message.slice(0, 200) }));
      }
      return { deviceId: data.id as string, userId: data.user_id as string, kind: data.kind as DeviceKind };
    },

    async registerPhone(userId, label, tokenSha256) {
      const { data, error } = await db.rpc("register_phone_ingest", {
        p_user_id: userId, p_label: label, p_token_sha256: tokenSha256,
      });
      if (error) fail("register phone", error);
      if (data !== "ok" && data !== "not_connected") throw new Error("register phone: unexpected answer");
      return data;
    },

    async revokeIngestDevice(userId, deviceId) {
      const { error } = await db.from("ingest_devices").update({ revoked_at: new Date().toISOString() })
        .eq("id", deviceId).eq("user_id", userId).is("revoked_at", null);
      if (error) fail("revoke ingest device", error);
    },

    async routePrivacyRadius(userId) {
      const { data, error } = await db.from("user_config").select("route_privacy_radius_m")
        .eq("user_id", userId).maybeSingle();
      if (error) fail("privacy radius", error);
      const r = data?.route_privacy_radius_m;
      return typeof r === "number" ? r : null;
    },

    async upsertRoute(userId, row: RouteRow) {
      // Every column on every write (AGENTS.md, bulk inserts): a re-derivation
      // replaces the whole row, never a subset of it.
      const { error } = await db.from("activity_routes").upsert({
        activity_id: row.activity_id,
        user_id: userId,
        segments: row.segments,
        light_segments: row.light_segments,
        point_count: row.point_count,
        min_lat: row.min_lat,
        max_lat: row.max_lat,
        min_lon: row.min_lon,
        max_lon: row.max_lon,
        km_markers: row.km_markers,
        source_points: row.source_points,
        trim_radius_m: row.trim_radius_m,
        source_sha256: row.source_sha256,
        derivation_version: row.derivation_version,
        derived_at: row.derived_at,
      }, { onConflict: "activity_id" });
      // A row demoted to a duplicate meanwhile keeps no route: the database
      // drops this write (activity_routes_canonical_only).
      if (error) fail("store route", error);
    },

    async deleteRoute(userId, activityId) {
      const { error } = await db.from("activity_routes").delete().eq("user_id", userId).eq("activity_id", activityId);
      if (error) fail("remove route", error);
    },

    async replaceSkiLegs(userId, activityId, legs: SkiLegRow[]) {
      if (legs.length > 0) {
        const { error } = await db.from("activity_ski_legs").upsert(
          legs.map((l) => ({
            activity_id: activityId,
            user_id: userId,
            leg_index: l.leg_index,
            kind: l.kind,
            started_at: l.started_at,
            ended_at: l.ended_at,
            vertical_m: l.vertical_m,
            distance_m: l.distance_m,
            max_speed_mps: l.max_speed_mps,
            start_fraction: l.start_fraction,
            end_fraction: l.end_fraction,
          })),
          { onConflict: "activity_id,leg_index" },
        );
        if (error) fail("store ski legs", error);
      }
      // What an earlier derivation had past the new last one.
      const { error } = await db.from("activity_ski_legs").delete().eq("user_id", userId).eq("activity_id", activityId)
        .gte("leg_index", legs.length);
      if (error) fail("remove old ski legs", error);
    },

    async routeCandidates(userId, after, limit) {
      let q = db.from("activities").select("id, sport, raw_file_path, raw_sha256")
        .eq("user_id", userId).is("duplicate_of", null).not("raw_file_path", "is", null);
      if (after !== null) q = q.gt("id", after);
      const { data, error } = await q.order("id", { ascending: true }).limit(limit);
      if (error) fail("route candidates", error);
      const rows = (data ?? []) as { id: string; sport: string; raw_file_path: string; raw_sha256: string | null }[];
      if (rows.length === 0) return [];
      const { data: routes, error: routeErr } = await db.from("activity_routes")
        .select("activity_id, source_sha256, derivation_version, trim_radius_m")
        .eq("user_id", userId).in("activity_id", rows.map((r) => r.id));
      if (routeErr) fail("route provenance", routeErr);
      const byId = new Map((routes ?? []).map((r) => [r.activity_id as string, r]));
      return rows.map((r) => {
        const route = byId.get(r.id);
        return {
          id: r.id,
          sport: r.sport,
          raw_file_path: r.raw_file_path,
          raw_sha256: r.raw_sha256 ?? null,
          route: route
            ? {
              source_sha256: route.source_sha256 as string,
              derivation_version: route.derivation_version as number,
              trim_radius_m: route.trim_radius_m as number,
            }
            : null,
        };
      });
    },
  };
}

/** What weather.ts reads and writes. The box of a stored route goes no further than its rounding there. */
export function supabaseWeatherStore(db: SupabaseClient): WeatherStore {
  const box = (r: Record<string, unknown>): Box => ({
    min_lat: Number(r.min_lat), max_lat: Number(r.max_lat), min_lon: Number(r.min_lon), max_lon: Number(r.max_lon),
  });
  return {
    async due(limit, userId) {
      const { data, error } = await db.rpc("weather_due", { p_limit: limit, p_user: userId });
      if (error) fail("weather due", error);
      return (data ?? []) as DueRun[];
    },

    async boxes(runs) {
      const { data, error } = await db.from("activity_routes").select("activity_id, user_id, min_lat, max_lat, min_lon, max_lon")
        .in("user_id", [...new Set(runs.map((r) => r.user_id))]).in("activity_id", runs.map((r) => r.activity_id));
      if (error) fail("weather areas", error);
      return new Map((data ?? []).map((r) => [r.activity_id as string, box(r)]));
    },

    async holds() {
      const { data, error } = await db.from("weather_sources").select("source, held_until").gt("held_until", new Date().toISOString());
      if (error) fail("weather holds", error);
      return Object.fromEntries((data ?? []).map((r) => [r.source as Service, Date.parse(r.held_until as string)]));
    },

    async hold(service, until) {
      const { error } = await db.from("weather_sources").upsert({ source: service, held_until: until }, { onConflict: "source" });
      if (error) fail("hold weather source", error);
    },

    async saveWeather(run, row, fetchedAt) {
      const { error } = await db.from("activity_weather").upsert({
        ...row, activity_id: run.activity_id, user_id: run.user_id, fetched_at: fetchedAt, version: WEATHER_VERSION,
      }, { onConflict: "activity_id" });
      if (error) fail("store weather", error);
    },

    async saveAir(run, row) {
      const { error } = await db.from("activity_weather").update(row).eq("user_id", run.user_id).eq("activity_id", run.activity_id);
      if (error) fail("store air quality", error);
    },

    async saveState(run, state) {
      const { error } = await db.from("weather_fetches").upsert({
        ...state, activity_id: run.activity_id, user_id: run.user_id,
      }, { onConflict: "activity_id" });
      if (error) fail("store weather state", error);
    },

    async forecastDue(limit, userId) {
      const { data, error } = await db.rpc("forecast_due", { p_limit: limit, p_user: userId });
      if (error) fail("forecast due", error);
      return ((data ?? []) as { user_id: string }[]).map((r) => r.user_id);
    },

    async recentPlaces(userId, since) {
      const { data, error } = await db.from("v_live_activities").select("id").eq("user_id", userId)
        .in("sport", ["run", "trail_run", "track"]).gt("started_at", since).order("started_at", { ascending: false }).limit(30);
      if (error) fail("recent runs", error);
      const ids = (data ?? []).map((r) => r.id as string);
      if (ids.length === 0) return [];
      const [routes, heights] = await Promise.all([
        db.from("activity_routes").select("activity_id, min_lat, max_lat, min_lon, max_lon").eq("user_id", userId).in("activity_id", ids),
        db.rpc("run_heights", { p_ids: ids }),
      ]);
      if (routes.error) fail("recent areas", routes.error);
      if (heights.error) fail("recent heights", heights.error);
      const boxes = new Map((routes.data ?? []).map((r) => [r.activity_id as string, box(r)]));
      const high = new Map(((heights.data ?? []) as { activity_id: string; height_m: number }[]).map((h) => [h.activity_id, h.height_m]));
      return ids.flatMap((id) => {
        const b = boxes.get(id);
        return b ? [{ box: b, height_m: high.get(id) ?? null }] : [];
      });
    },

    async saveForecast(userId, row) {
      const { error } = await db.from("area_forecast").upsert({ ...row, user_id: userId }, { onConflict: "user_id" });
      if (error) fail("store forecast", error);
    },
  };
}

/**
 * The daily budget's counter (ST-141), as the service role. app_tz is the
 * zone every SQL view buckets the athlete's calendar by; the charge is one
 * atomic statement in charge_endurance_sync_budget (20261209110000).
 */
export function supabaseBudgetStore(db: SupabaseClient): BudgetStore {
  return {
    async userTz(userId) {
      const { data, error } = await db.rpc("app_tz", { p_user_id: userId });
      if (error) fail("app_tz", error);
      return typeof data === "string" && data.length > 0 ? data : "UTC";
    },

    async charge(userId, day, add, limits) {
      const { data, error } = await db.rpc("charge_endurance_sync_budget", {
        p_user_id: userId,
        p_day: day,
        p_requests: add.requests,
        p_bytes: add.bytes,
        p_max_requests: limits.requests,
        p_max_bytes: limits.bytes,
      });
      if (error) fail("charge budget", error);
      const r = data as { ok?: unknown; requests?: unknown; bytes?: unknown } | null;
      if (typeof r?.ok !== "boolean") throw new Error("charge budget: unexpected answer");
      return { ok: r.ok, requests: Number(r.requests ?? 0), bytes: Number(r.bytes ?? 0) };
    },
  };
}

/**
 * A loggable code for a database or PostgREST error: a SQLSTATE (5 chars) or a
 * PostgREST code (PGRST + digits). Anything else is "unknown", so text that an
 * error message might quote (a token, a ciphertext) never reaches a log.
 */
export function safeErrorCode(e: unknown): string {
  const code = (e as { code?: unknown } | null)?.code;
  return typeof code === "string" && /^(?:[0-9A-Z]{5}|PGRST\d{3})$/.test(code) ? code : "unknown";
}
