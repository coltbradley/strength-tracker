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
import { handle, json } from "./handler.ts";
import { captureError, pgCodeOf, withRequestScope } from "./sentry.ts";
import { supabaseBudgetStore, supabaseStore } from "./store.ts";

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
        return await handle(req, {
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
