import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { clientInfo } from "./build";
import { createTimeoutFetch } from "./timeoutFetch";
import { createClockSkewRetryFetch } from "./clockSkew";
import { assertProductionSupabaseEnv } from "./supabaseEnv";

const url = import.meta.env.VITE_SUPABASE_URL;
const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY;
// Keep auth-js storage aligned with persistedSession.ts, which reads this
// project-scoped key during offline boot. This is the SDK's default key, made
// explicit so a future URL/configuration change cannot silently split them.
function authStorageKeyFor(configuredUrl: string | undefined): string {
  return `sb-${new URL(configuredUrl ?? "https://placeholder.supabase.co").hostname.split(".")[0]}-auth-token`;
}

// DEV-ONLY demo mode (`npm run demo`): swap in the in-memory fake from
// src/dev/ so the whole app can be driven with no Supabase and no Docker.
// The dynamic import lives behind a build-time constant, so the mock and its
// fixtures are dead-code-eliminated from the production bundle.
const demoMode = import.meta.env.VITE_DEMO === "1";

assertProductionSupabaseEnv(url, anonKey, import.meta.env.PROD, demoMode);

export const supabaseConfigured = demoMode || Boolean(url && anonKey);

// A placeholder client keeps the module import-safe when env vars are missing
// (dev convenience); the Login screen surfaces the misconfiguration.
export const supabase: SupabaseClient = demoMode
  ? ((await (
      await import("../dev/mockSupabase")
    ).createMockSupabase()) as unknown as SupabaseClient)
  : createClient(
      url ?? "https://placeholder.supabase.co",
      anonKey ?? "placeholder-anon-key",
      // every request carries a timeout, so a hanging network falls back to
      // the IndexedDB cache promptly instead of blocking a screen — see
      // lib/timeoutFetch.ts. Outside that, a 401 "JWT issued at future" (Auth
      // and PostgREST clocks a second apart, right after a token refresh) is
      // retried once after 1.5 s, each attempt with its own timeout — see
      // lib/clockSkew.ts (ST-114)
      {
        auth: { storageKey: authStorageKeyFor(url) },
        global: { fetch: createClockSkewRetryFetch(createTimeoutFetch()), clientInfo: clientInfo() },
      },
    );
