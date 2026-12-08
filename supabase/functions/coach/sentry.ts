// Error tracking: Sentry when a DSN is configured, and nothing whatsoever when
// it is not.
//
// ONE MODULE, FOUR BYTE-IDENTICAL COPIES: mcp-server/lib/sentry.ts,
// coach/sentry.ts, push-alerts/lib/sentry.ts, endurance-sync/sentry.ts. Each
// function is its own Deno project with its own import map and deploy, so this
// is copied rather than shared, and scripts/shared-copies.test.mjs fails if any
// copy drifts. Edit one, copy it over the other three.
//
// This sits ALONGSIDE the structured log lines, never instead of them. The
// logs are the complete story and cost nothing, but Supabase keeps about a day
// of them and reading them means being signed into the dashboard. Logs are the
// record; this is the thing that reaches a person.
//
// INERT WITHOUT A DSN, and inert here means the SDK is never even loaded. The
// import is dynamic and is only reached once SENTRY_DSN is a non-empty string,
// so with the secret unset there is no init, no network call and no added cost
// on any path: `deno check`, `functions serve` and CI behave exactly as they
// did before. A DSN that turns out to be broken is swallowed for the same
// reason: error reporting must never become the error.
//
// NO GLOBAL SCOPE, EVER. The Deno SDK does not instrument Deno.serve, so there
// is no per-request scope separation, and edge isolates are reused across
// callers. A Sentry.setUser() here would be the same bug as caching a Db handle
// at module scope: one person's id riding along on the next person's error. So
// defaultIntegrations is off and every call passes its context directly.
//
// The one piece of per-request context held here is the REQUEST SCOPE (which
// function, which request id), and it lives in AsyncLocalStorage: bound to one
// request's async call chain, invisible to a concurrent request in the same
// isolate. It carries no user id; callers pass that as a tag. If the runtime
// cannot provide AsyncLocalStorage the scope is simply absent and the tags a
// caller passes are all that go up.
//
// NO USER CONTENT. What goes up is a scrubbed copy of the exception plus
// operational tags: request id, function, stage or tool, the user as an opaque
// id, the Postgres code. Never tool arguments, set data, exercise names, a
// prompt or an answer. The tags argument is the whole payload, so nothing can
// be attached from somewhere unseen.
//
// The exception is SCRUBBED, never sent as thrown (audit D-7). A Postgres or
// PostgREST message can quote the value it refused (`invalid input syntax for
// type uuid: "..."`), call sites rethrow `new Error(\`what: ${error.message}\`)`,
// and a thrown PostgrestError object also carries `details` (the failing row)
// and `hint`, which the SDK would serialise whole. So `sentryException` builds
// a fresh Error from the class name, the message with every quoted value, key
// or row detail and email address replaced, and the stack's frames, and that
// is all that goes up. Quoted schema names (constraint, relation, column ...)
// are kept, being the useful part and public in this repo. A value a message
// interpolates WITHOUT quotes is not caught, so a message built in code quotes
// what it interpolates. The structured log line keeps the full message.

type SentryApi = typeof import("@sentry/deno");

export interface RequestScope {
  /** Which edge function, e.g. "coach". */
  function: string;
  /** Per-request id, the same one the function's log lines carry. */
  request_id: string;
}

interface ScopeStore {
  run<T>(scope: RequestScope, fn: () => T): T;
  getStore(): RequestScope | undefined;
}

const scopes: ScopeStore | null = await (async () => {
  try {
    const { AsyncLocalStorage } = await import("node:async_hooks");
    return new AsyncLocalStorage<RequestScope>();
  } catch {
    return null;
  }
})();

/** Run one request's handler with its scope attached to every capture. */
export function withRequestScope<T>(scope: RequestScope, fn: () => T): T {
  return scopes ? scopes.run(scope, fn) : fn();
}

/** The current request's id, when called inside withRequestScope. */
export function currentRequestId(): string | undefined {
  return scopes?.getStore()?.request_id;
}

/** Postgres `query_canceled`: what a statement_timeout raises. */
export const STATEMENT_TIMEOUT = "57014";

const PG_CODE = /^(?:[0-9A-Z]{5}|PGRST\d{3})$/;
const TIMEOUT_TEXT = /canceling statement due to statement timeout/i;

/**
 * The Postgres/PostgREST code behind an error, when there is one to find: a
 * `code` property, or the statement-timeout wording for the many call sites
 * that rethrow `new Error(\`what: ${error.message}\`)` and drop the code.
 */
export function pgCodeOf(err: unknown): string | undefined {
  if (err !== null && typeof err === "object") {
    const code = (err as { code?: unknown }).code;
    if (typeof code === "string" && PG_CODE.test(code)) return code;
  }
  const message = err instanceof Error
    ? err.message
    : err !== null && typeof err === "object" &&
        typeof (err as { message?: unknown }).message === "string"
    ? (err as { message: string }).message
    : String(err);
  return TIMEOUT_TEXT.test(message) ? STATEMENT_TIMEOUT : undefined;
}

export function isStatementTimeout(err: unknown): boolean {
  return pgCodeOf(err) === STATEMENT_TIMEOUT;
}

/** Resolved once per isolate: the initialised SDK, or null for "no DSN". */
let loaded: Promise<SentryApi | null> | null = null;

function sentry(): Promise<SentryApi | null> {
  if (loaded) return loaded;
  const dsn = Deno.env.get("SENTRY_DSN")?.trim();
  if (!dsn) {
    loaded = Promise.resolve(null);
    return loaded;
  }
  loaded = (async () => {
    try {
      const Sentry = await import("@sentry/deno");
      Sentry.init({ dsn, defaultIntegrations: false });
      return Sentry;
    } catch (e) {
      console.error(
        JSON.stringify({
          level: "error",
          event: "sentry_init_failed",
          error: e instanceof Error ? e.message : String(e),
        }),
      );
      return null;
    }
  })();
  return loaded;
}

/**
 * The tags that would go up with `err`, without sending anything. Exported so
 * tests can pin the payload with no DSN and no network.
 */
export function sentryTags(
  err: unknown,
  tags: Record<string, string | undefined> = {},
): Record<string, string> {
  const scope = scopes?.getStore();
  const clean: Record<string, string> = {};
  if (scope) {
    clean.function = scope.function;
    clean.request_id = scope.request_id;
  }
  for (const [k, v] of Object.entries(tags)) {
    if (v !== undefined) clean[k] = v;
  }
  const code = pgCodeOf(err);
  if (code !== undefined && clean.pg_code === undefined) clean.pg_code = code;
  if (code === STATEMENT_TIMEOUT) clean.statement_timeout = "true";
  return clean;
}

/** The message scrub keeps at most this much: an error, not a document. */
const MESSAGE_LIMIT = 300;

/** A quoted name in one of these positions is a schema identifier, not input. */
const IDENTIFIER_POSITION =
  /\b(?:constraint|relation|column|table|function|index|schema|view|trigger|policy|type|sequence|extension|role|operator)\s*$/i;

/**
 * An error message with the values it may quote taken out: double-quoted text
 * (except a schema name in an identifier position), single-quoted text, the
 * `=(...)` of a key detail, everything after "Failing row contains", and email
 * addresses. Bounded to MESSAGE_LIMIT characters.
 */
export function scrubMessage(message: string): string {
  const out = message
    .replace(/failing row contains[\s\S]*/gi, "Failing row contains (…)")
    .replace(/=\([^)]*\)/g, "=(…)")
    .replace(/"[^"]*"/g, (quoted, at: number, whole: string) =>
      IDENTIFIER_POSITION.test(whole.slice(0, at)) ? quoted : '"…"')
    .replace(/'[^']*'/g, "'…'")
    .replace(/[^\s@"'()<>,;:]+@[^\s@"'()<>,;:]+\.[^\s@"'()<>,;:]+/g, "…@…");
  return out.length > MESSAGE_LIMIT ? `${out.slice(0, MESSAGE_LIMIT - 1)}…` : out;
}

const ERROR_NAME = /^[A-Za-z_$][\w$]{0,63}$/;

/**
 * The exception that goes up for `err`: a fresh Error carrying the class name,
 * the scrubbed message and the original stack's frames, and no other property
 * (no `cause`, `details`, `hint` or anything an SDK could serialise). Exported
 * so tests can pin the payload with no DSN and no network.
 */
export function sentryException(err: unknown): Error {
  const raw = err instanceof Error
    ? err.message
    : err !== null && typeof err === "object" &&
        typeof (err as { message?: unknown }).message === "string"
    ? (err as { message: string }).message
    : typeof err === "string"
    ? err
    : `non-error value thrown (${err === null ? "null" : typeof err})`;
  const rawName = err !== null && typeof err === "object"
    ? (err as { name?: unknown }).name
    : undefined;
  const name = typeof rawName === "string" && ERROR_NAME.test(rawName) ? rawName : "Error";
  const message = scrubMessage(raw);
  const out = new Error(message);
  out.name = name;
  // The frames only: V8's first line repeats the raw message, so it is rebuilt.
  const stack = err instanceof Error && typeof err.stack === "string" ? err.stack : "";
  const frames = stack.split("\n").filter((line) => /^\s+at /.test(line));
  out.stack = [`${name}: ${message}`, ...frames].join("\n");
  return out;
}

/**
 * Send one exception, with operational tags and nothing else.
 *
 * Awaited by callers, and it flushes before returning: an edge isolate can be
 * frozen the moment its response is handed back, and a fire-and-forget capture
 * is how an event gets dropped exactly when it mattered. Callers are already
 * on a failure path, so the wait costs nothing anyone is waiting on.
 *
 * A statement timeout is grouped as its own issue per function and stage, not
 * by stack: the stack is the client library's, and every slow query would
 * otherwise land in one undifferentiated bucket.
 */
export async function captureError(
  err: unknown,
  tags: Record<string, string | undefined> = {},
): Promise<void> {
  try {
    const Sentry = await sentry();
    if (!Sentry) return;
    const clean = sentryTags(err, tags);
    const fingerprint = clean.statement_timeout === "true"
      ? [
        "statement-timeout",
        clean.function ?? "unknown",
        clean.tool ?? clean.stage ?? clean.route ?? "unknown",
      ]
      : undefined;
    Sentry.captureException(sentryException(err), {
      tags: clean,
      ...(fingerprint ? { fingerprint } : {}),
    });
    await Sentry.flush(2000);
  } catch {
    // Never let error reporting throw into the path it is reporting on.
  }
}
