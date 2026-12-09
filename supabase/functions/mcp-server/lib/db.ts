// The ONLY place a Supabase client is constructed. MCP requests authenticate
// with a bearer token, not a Supabase Auth session, so there is no auth.uid()
// on this path: the service role bypasses RLS and every tool must filter and
// stamp user_id = db.ownerId itself (see docs/decisions.md).
//
// MULTI-USER: `ownerId` is now resolved PER REQUEST from the presented token
// (lib/auth.ts), not read once from an env var. The service-role client is
// still cached for the life of the isolate — it holds no user state — but the
// `Db` handed to tools is built fresh per request and must never be cached.
// Caching it is exactly how one user's id would leak into another user's call
// in a warm isolate, and every tool trusts `ownerId` completely.

import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { inChunks } from "./chunk.ts";
import { createClockSkewRetryFetch } from "./clockSkew.ts";
import { dbError, ToolError } from "./errors.ts";
import { log } from "./log.ts";
import { currentRequestId } from "./sentry.ts";

export interface Db {
  client: SupabaseClient;
  /** The user this request acts as. Resolved from the bearer token. */
  ownerId: string;
}

let cachedClient: SupabaseClient | null = null;

/** Tests inject a client so token lookup does not need network. */
export function setClientForTests(client: SupabaseClient | null): void {
  cachedClient = client;
}

/**
 * The service-role client. Stateless with respect to who is calling, so it is
 * safe (and worth it) to reuse across requests in one isolate.
 */
export function getClient(): SupabaseClient {
  if (cachedClient) return cachedClient;

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  const missing = [
    !url && "SUPABASE_URL",
    !serviceKey && "SUPABASE_SERVICE_ROLE_KEY",
  ].filter(Boolean);
  if (missing.length > 0) {
    throw new Error(`Missing required env: ${missing.join(", ")}`);
  }

  cachedClient = createClient(url!, serviceKey!, {
    auth: { persistSession: false, autoRefreshToken: false },
    // A 401 "JWT issued at future" (the gateway's and PostgREST's clocks a
    // second apart) is retried once after 1.5 s here, for every tool at once,
    // rather than surfacing as a dead read (ST-114; lib/clockSkew.ts). The
    // fetch holds no identity; the request id comes from the async scope.
    global: { fetch: clockSkewFetch() },
  });
  return cachedClient;
}

/** The service client's fetch: the platform fetch, with the clock-skew retry. */
export function clockSkewFetch(impl: typeof fetch = fetch): typeof fetch {
  return createClockSkewRetryFetch(impl, {
    onRetry: (path) =>
      log("warn", "db_clock_skew_retry", {
        request_id: currentRequestId(),
        path: new URL(path).pathname,
      }),
  });
}

/** The per-request handle every tool receives. Never cache this. */
export function dbFor(userId: string): Db {
  return { client: getClient(), ownerId: userId };
}

/** Shape of the ownership join, which PostgREST returns as an object or an
 *  array depending on how it resolved the relationship. */
interface OwnedExerciseRow {
  id: string;
  source: string;
  exercise_owners: { user_id: string }[] | { user_id: string } | null;
}

/**
 * The one visibility rule: a shared library row is everybody's, a 'custom' row
 * is only its owner's. Every read of `exercises` in this server goes through
 * this, because the server is the service role and RLS is not there to help.
 *
 * Exported for tools that fetch library rows by NAME rather than by id, where
 * neither helper below fits: resolve_exercises has no ids to check until after
 * the query that finds them. They get the rule itself instead of writing a
 * second copy of it that can drift.
 */
export function canSeeExercise(
  row: OwnedExerciseRow,
  ownerId: string,
): boolean {
  if (row.source !== "custom") return true;
  const owners = row.exercise_owners;
  const list = owners === null ? [] : Array.isArray(owners) ? owners : [owners];
  return list.some((o) => o.user_id === ownerId);
}

/**
 * Filter a list of exercise ids down to the ones this caller can see.
 *
 * The bulk counterpart to requireExercise, for tools that validate many ids at
 * once. upsert_program used to check existence with a bare
 * `.select("id").in("id", ids)`, which as the service role sees every row in
 * the table: another account's custom exercise passed the check, went into the
 * program, and came back out of get_program by name. Ids are name-derived
 * slugs, so they are guessable rather than secret.
 *
 * Returns the visible ids. Callers report the remainder as UNKNOWN — never as
 * forbidden, which would confirm the id exists.
 */
export async function visibleExerciseIds(
  db: Db,
  exerciseIds: string[],
): Promise<Set<string>> {
  if (exerciseIds.length === 0) return new Set();
  const rows = await inChunks<OwnedExerciseRow>(
    exerciseIds,
    "look up exercises",
    (ids) =>
      db.client
        .from("exercises")
        .select("id, source, exercise_owners(user_id)")
        .in("id", ids),
  );
  return new Set(
    rows.filter((r) => canSeeExercise(r, db.ownerId)).map((r) => r.id),
  );
}

/**
 * The display name of each exercise id this caller can see, for readers that
 * label rows they already hold (a set, a skip) rather than validate input.
 *
 * A bare `.select("id, name").in("id", ids)` as the service role reads every
 * row in the table, so a row of the caller's that names ANOTHER account's
 * custom exercise would hand that account's private name to the caller's
 * coach. Such a row should not exist: the insert policies refuse it since
 * 20261208020000 (ST-137), and the MCP writers check with requireExercise.
 * But rows written before that, or by any path that skipped the check, still
 * name it, so the readers filter here too. An id left out reads as unnamed.
 */
export async function visibleExerciseNames(
  db: Db,
  exerciseIds: string[],
): Promise<Map<string, string>> {
  if (exerciseIds.length === 0) return new Map();
  const rows = await inChunks<OwnedExerciseRow & { name: string }>(
    exerciseIds,
    "exercise names",
    (ids) =>
      db.client
        .from("exercises")
        .select("id, name, source, exercise_owners(user_id)")
        .in("id", ids),
  );
  return new Map(
    rows
      .filter((r) => canSeeExercise(r, db.ownerId))
      .map((r) => [r.id, r.name] as const),
  );
}

/**
 * The one reply for an exercise id this caller cannot use. A missing id and
 * another account's custom id get the same words, because telling them apart
 * confirms that the other account's id exists (#99). requireExercise and the
 * library tools (update_exercise, delete_exercise) all throw this; never write
 * a second wording for either case.
 */
export function unknownExercise(exerciseId: string): ToolError {
  return new ToolError(
    `Unknown exercise_id '${exerciseId}'. Call search_exercises to find the correct id slug.`,
  );
}

/**
 * Assert an exercise id exists AND that this caller can see it, returning its
 * row. Throws a user-facing ToolError pointing at search_exercises otherwise.
 *
 * The seeded library is shared; a custom exercise belongs to one person. This
 * runs as the service role, which bypasses RLS, so the ownership check happens
 * here or nowhere — and this is the single gate every tool that names an
 * exercise (programs, training maxes, goals) goes through. Another person's
 * custom lift reports as unknown rather than as forbidden: confirming that an
 * id exists but belongs to someone else is itself a leak.
 */
export async function requireExercise(
  db: Db,
  exerciseId: string,
): Promise<{ id: string; name: string }> {
  const { data, error } = await db.client
    .from("exercises")
    .select("id, name, source, exercise_owners(user_id)")
    .eq("id", exerciseId)
    .maybeSingle();
  if (error) throw dbError("look up exercise", error);

  const row = data as (OwnedExerciseRow & { name: string }) | null;

  if (row === null || !canSeeExercise(row, db.ownerId)) {
    throw unknownExercise(exerciseId);
  }
  return { id: row.id, name: row.name };
}

/**
 * Unwrap a PostgREST result, throwing on error. Thrown errors are treated as
 * unexpected by the guard in errors.ts: full detail is logged server-side,
 * the client gets a generic message plus request id.
 */
export function must<T>(
  res: { data: T | null; error: { message: string; code?: string | null } | null },
  what: string,
): T {
  if (res.error) throw dbError(what, res.error);
  if (res.data === null) throw new Error(`${what}: no data returned`);
  return res.data;
}
