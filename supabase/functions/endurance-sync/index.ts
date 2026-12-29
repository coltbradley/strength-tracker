// Endurance actuals into `activities`, `activity_laps`, `activity_streams`,
// `wellness_daily` and (scale weight) `bodyweight_log`. E-B of the adaptive
// training spec (ST-96, ST-109).
//
// The source is the Garmin Connect Personal API (decisions.md 2026-12-06): its
// FIT download is byte-identical to the watch original, so this stores that
// file and parses it here rather than trusting a summary. The athlete's own
// file upload is the second door. intervals.icu and Strava were retired the
// same day; their adapters are gone and their rows, if any, stay readable.
//
// Deployed with the gateway's JWT check OFF (config.toml, deploy.yml): the
// hourly cron has no Supabase JWT and authenticates /sweep with a shared
// secret, and every user route checks the caller with auth.getUser itself.
//
// The endurance half may never become a dependency of the strength half. A
// failure here is recorded in integration_status and nowhere else.
import { createClient } from "@supabase/supabase-js";
import { budgetLimitsFromEnv } from "./budget.ts";
import { handle, json, routeOf } from "./handler.ts";
import { captureError, pgCodeOf, withRequestScope } from "./sentry.ts";
import { supabaseBudgetStore, supabaseStore, supabaseWeatherStore } from "./store.ts";
import { ARRIVAL_RUNS, runWeather, SWEEP_RUNS } from "./weather.ts";

// Provided by the Supabase edge runtime; absent under plain `deno run`.
declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void } | undefined;

function serviceClient() {
  return createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    { auth: { persistSession: false } },
  );
}

async function resolveUser(req: Request): Promise<string | null> {
  const jwt = /^Bearer\s+(.+)$/i.exec(req.headers.get("authorization") ?? "")?.[1]?.trim();
  if (!jwt) return null;
  const client = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_ANON_KEY") ?? "",
    { auth: { persistSession: false }, global: { headers: { Authorization: `Bearer ${jwt}` } } },
  );
  const { data, error } = await client.auth.getUser();
  return error || !data.user ? null : data.user.id;
}

/**
 * Liveness without a database round trip or a Garmin call: is this function
 * configured to run (ST-71). The gateway no longer checks JWTs for this
 * function, so a monitor needs no bearer.
 */
export function enduranceHealth(): Response {
  const configured = Boolean(
    Deno.env.get("SUPABASE_URL") && Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  );
  return json(
    { status: configured ? "ok" : "unavailable", function: "endurance-sync" },
    configured ? 200 : 503,
  );
}

/** One at a time in this worker, a minute apart: a device that sends ten files asks once. */
let weatherRunning = false;
let weatherLast = 0;
const WEATHER_APART_MS = 60_000;

/**
 * The weather of runs that lack it, after the answer has gone out: it can
 * neither delay a sync nor fail one (weather.ts). The hourly sweep takes everyone's
 * runs, a request that may have brought one a few of the newest.
 */
export function weatherAfter(req: Request, res: Response, start: (limit: number) => Promise<unknown>, now = Date.now()): Promise<unknown> | null {
  const route = routeOf(new URL(req.url).pathname);
  const limit = route === "sweep" ? SWEEP_RUNS : route === "poll" || route === "backfill" || route === "upload" || route === "mac" || route === "mac/file" ? ARRIVAL_RUNS : 0;
  // A refused request (no secret, no token, over budget) starts nothing.
  if (limit === 0 || !res.ok || weatherRunning) return null;
  if (route !== "sweep" && now - weatherLast < WEATHER_APART_MS) return null;
  weatherRunning = true;
  weatherLast = now;
  return start(limit).catch(() => null).finally(() => {
    weatherRunning = false;
  });
}

/** One request id per request, carried by every Sentry capture below it. */
export function handleSyncRequest(req: Request): Promise<Response> {
  const requestId = crypto.randomUUID();
  return withRequestScope(
    { function: "endurance-sync", request_id: requestId },
    async () => {
      if (req.method === "GET" && new URL(req.url).pathname.endsWith("/health")) {
        return enduranceHealth();
      }
      try {
        const db = serviceClient();
        const res = await handle(req, {
          store: supabaseStore(db),
          // ST-141: per-athlete daily request and byte budget for /upload,
          // /poll and /backfill (docs/deploy.md has the settings).
          budget: {
            store: supabaseBudgetStore(db),
            limits: budgetLimitsFromEnv((name) => Deno.env.get(name)),
            now: () => new Date(),
          },
          garmin: {
            fetchFn: (input, init) => fetch(input, init),
            now: () => new Date(),
            // A stage's own error is recorded and the run goes on; it is still ours to see.
            capture: (e, tags) => captureError(e, tags),
            log: (f) => console.log(JSON.stringify({ fn: "endurance-sync", ...f })),
          },
          resolveUser,
          sweepSecret: Deno.env.get("ENDURANCE_SWEEP_SECRET") || null,
          capture: (e, tags) => captureError(e, tags),
        });
        const weather = weatherAfter(req, res, (limit) =>
          runWeather({
            store: supabaseWeatherStore(db),
            fetchFn: (url, init) => fetch(url, init),
            now: () => new Date(),
            log: (f) => console.log(JSON.stringify({ fn: "endurance-sync", ...f })),
            capture: (e, tags) => captureError(e, tags),
          }, { limit }));
        if (weather && typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(weather);
        return res;
      } catch (e) {
        // Structured, and never the request body or a credential.
        console.error(JSON.stringify({
          event: "endurance_sync_unhandled",
          request_id: requestId,
          pg_code: pgCodeOf(e),
          error: e instanceof Error ? e.message : String(e),
        }));
        await captureError(e, { stage: "unhandled" });
        return json({
          error: "Endurance sync failed; nothing about strength logging is affected.",
          request_id: requestId,
        }, 500);
      }
    },
  );
}

if (import.meta.main) Deno.serve(handleSyncRequest);
