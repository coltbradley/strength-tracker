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
import { handle, json } from "./handler.ts";
import { supabaseStore } from "./store.ts";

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

Deno.serve(async (req: Request) => {
  try {
    return await handle(req, {
      store: supabaseStore(serviceClient()),
      garmin: { fetchFn: (input, init) => fetch(input, init), now: () => new Date() },
      resolveUser,
      sweepSecret: Deno.env.get("ENDURANCE_SWEEP_SECRET") || null,
    });
  } catch (e) {
    // Structured, and never the request body or a credential.
    console.error(JSON.stringify({ fn: "endurance-sync", error: e instanceof Error ? e.message : String(e) }));
    return json({ error: "Endurance sync failed; nothing about strength logging is affected." }, 500);
  }
});
