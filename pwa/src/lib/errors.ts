// Single error funnel: console + optional Sentry (VITE_SENTRY_DSN) + in-app
// toast. Never swallow; everything caught anywhere routes through reportError.
import { buildStamp } from "./build";
import { outbox } from "./sync";
import { uuid } from "./uuid";

type ToastKind = "error" | "info";
export interface Toast {
  id: number;
  kind: ToastKind;
  message: string;
}

type ToastListener = (toast: Toast) => void;

const toastListeners = new Set<ToastListener>();
let toastId = 0;

export function onToast(fn: ToastListener): () => void {
  toastListeners.add(fn);
  return () => toastListeners.delete(fn);
}

export function toast(message: string, kind: ToastKind = "info"): void {
  const t = { id: ++toastId, kind, message };
  for (const fn of toastListeners) fn(t);
}

// Sentry is loaded lazily and only when a DSN is configured; without one the
// whole integration is a no-op and the bundle never loads it. The DSN is not a
// secret (it ships in the client bundle by design and is write-only), but it
// stays an env var so a local dev run reports nothing.
type SentryApi = typeof import("@sentry/react");
let sentry: SentryApi | null = null;

export function resetSentryForTests(): void {
  sentry = null;
  pendingUserId = null;
  recentErrors.length = 0;
}

/** Whoever is signed in, so an event says which log it came from. */
let pendingUserId: string | null = null;

// The last few errors, kept so a bug report can carry what actually blew up.
// A person writing "it did something weird" cannot quote a stack trace; the
// app can. Capped, and never persisted — this is one session's tail.
const RECENT_CAP = 5;
const recentErrors: { at: string; context: string; message: string }[] = [];

export function recentErrorLog(): string {
  if (recentErrors.length === 0) return "none";
  return recentErrors
    .map((e) => `${e.at} [${e.context}] ${e.message}`)
    .join("\n");
}

/** Exported so a test pins it; see the comment at its use. */
export const TRACES_SAMPLE_RATE = 0.1;

const SCRUB = { deny: ["forwarded", "-ip", "remote-", "via", "-user"] };

/** Exported so a test pins it: the SDK 10 default, which SDK 11 no longer is. */
export const DATA_COLLECTION: NonNullable<
  Parameters<SentryApi["init"]>[0]
>["dataCollection"] = {
  userInfo: false,
  cookies: false,
  httpHeaders: { request: SCRUB, response: SCRUB },
  httpBodies: [],
  urlQueryParams: SCRUB,
  genAI: { inputs: false, outputs: false },
  databaseQueryData: false,
  queues: false,
  graphQL: { document: false, variables: false },
};

export async function initSentry(): Promise<void> {
  const dsn = import.meta.env.VITE_SENTRY_DSN;
  if (!dsn) return;
  try {
    const Sentry = await import("@sentry/react");
    Sentry.init({
      dsn,
      release: buildStamp(),
      environment: import.meta.env.DEV ? "development" : "production",
      integrations: [
        Sentry.browserTracingIntegration(),
        // Replay is why this is here: the tester is not technical and cannot
        // describe what she tapped. maskAllText/blockAllMedia are the SDK
        // defaults and stay on — a replay should show the shape of the
        // interaction, not read back someone's training log.
        // ReportBugSheet tells the sender about this and the breadcrumbs.
        Sentry.replayIntegration(),
      ],
      // One in ten. Full tracing was chosen when this was two people and no
      // quota; errors and on-error replays are unsampled either way, so what
      // this trims is performance spans, which spend the free tier's quota
      // fastest and are still statistically useful at 10% (ST-71).
      tracesSampleRate: TRACES_SAMPLE_RATE,
      // Propagate trace headers to our own API only. A wildcard would attach
      // them to every cross-origin request the app makes.
      tracePropagationTargets: [
        "localhost",
        import.meta.env.VITE_SUPABASE_URL ?? "",
      ].filter(Boolean),
      replaysSessionSampleRate: 0.1,
      replaysOnErrorSampleRate: 1.0,
      // SDK 11 made collection permissive when this is left unset: the
      // user's IP, cookies, and every request and response BODY, which here
      // are someone's training log on its way to Supabase. This is the v10
      // default, written out as the v11 migration guide gives it; nothing
      // below collects more than the SDK did before the upgrade.
      dataCollection: DATA_COLLECTION,
      // SDK 11 streams spans by default. The 10% sample above was sized
      // against transactions (ST-71); keep that model until someone
      // re-sizes it on purpose.
      traceLifecycle: "static",
    });
    sentry = Sentry;
    if (pendingUserId !== null) Sentry.setUser({ id: pendingUserId });
  } catch (e) {
    console.error("[errors] Sentry init failed", e);
  }
}

/**
 * Tag events with the signed-in user id. Called on every auth transition, and
 * buffered when Sentry has not finished loading yet (init is lazy). Sign-out
 * passes null, which clears it — the next person on this device is not the
 * last one.
 */
export function setSentryUser(userId: string | null): void {
  pendingUserId = userId;
  sentry?.setUser(userId === null ? null : { id: userId });
}

/**
 * When this tab loaded. A report twenty seconds after a cold start and one
 * from a PWA left open for three days are different animals — the second is
 * where stale caches and expired tokens live.
 */
const OPENED_AT = Date.now();

export function appOpenedAt(): number {
  return OPENED_AT;
}

/** One labelled line of a bug report, worded for the person sending it. */
export interface BugDiagnostic {
  label: string;
  value: string;
}

export const BUG_REPORT_DETAIL_MAX_CHARS = 4_000;
export const BUG_REPORT_CONTEXT_MAX_CHARS = 16_000;
export const BUG_REPORT_DIAGNOSTIC_VALUE_MAX_CHARS = 512;
const DIAGNOSTIC_TRUNCATION_MARKER = "… [truncated]";

function boundDiagnosticValue(value: string): string {
  if (value.length <= BUG_REPORT_DIAGNOSTIC_VALUE_MAX_CHARS) return value;
  return `${value.slice(
    0,
    BUG_REPORT_DIAGNOSTIC_VALUE_MAX_CHARS - DIAGNOSTIC_TRUNCATION_MARKER.length,
  )}${DIAGNOSTIC_TRUNCATION_MARKER}`;
}

/**
 * What the app knows about itself at the moment someone hits report.
 *
 * Passed in rather than read off `window` in here, so the formatting below is
 * pure and testable, and so the list in the sheet and the payload cannot
 * drift apart: both come from one call to buildBugDiagnostics.
 */
export interface BugFacts {
  build: string;
  buildSha?: string | null;
  buildTime?: string | null;
  route: string;
  userId: string | null;
  online: boolean;
  standalone: boolean;
  viewport: { w: number; h: number };
  screen: { w: number; h: number; dpr: number };
  now: Date;
  /** IANA zone. A "my workout is on the wrong day" report is unanswerable
   *  without it — calendar days in this app are the DEVICE's days. */
  timeZone: string;
  unit: string;
  openedAt: number;
  /** The session running right now, if there is one. */
  session: { id: string; label: string | null; startedAt: string } | null;
  queued: number;
  dead: number;
  syncState: string;
  syncError: string | null;
  recentErrors: string;
  userAgent: string;
}

const ROUTE_NAMES: Record<string, string> = {
  "/": "Today",
  "/session": "Session",
  "/history": "History",
  "/end": "Finishing a session",
};

/** Route as a place the sender recognises, with the raw path kept: the id in
 *  `/plan/<uuid>` is the only pointer to WHICH day they were editing. */
function routeLabel(route: string): string {
  if (route.startsWith("/plan/")) return `Plan editor · ${route}`;
  const name = ROUTE_NAMES[route];
  return name === undefined ? route : `${name} · ${route}`;
}

/** "12 min" / "3h 05m" — durations a reader holds in their head. */
function duration(ms: number): string {
  const mins = Math.max(0, Math.round(ms / 60000));
  if (mins < 60) return `${mins} min`;
  return `${Math.floor(mins / 60)}h ${String(mins % 60).padStart(2, "0")}m`;
}

/**
 * The report as a list a non-technical person can read before sending it.
 *
 * Ordered by what the SENDER recognises — where they were, what they were
 * doing — before what a debugger wants. Every row is rendered in the sheet
 * and every row is sent, because the payload is literally this array: there
 * is no second place for a field to be attached from unseen.
 */
export function buildBugDiagnostics(f: BugFacts): BugDiagnostic[] {
  return [
    { label: "App version", value: f.build },
    { label: "Source commit", value: f.buildSha ?? "unknown (local build)" },
    { label: "Built at (UTC)", value: f.buildTime ?? "unknown (local build)" },
    { label: "Screen you were on", value: routeLabel(f.route) },
    {
      label: "Workout in progress",
      value:
        f.session === null
          ? "none"
          : [
              f.session.label ?? "unnamed workout",
              `started ${duration(
                f.now.getTime() - new Date(f.session.startedAt).getTime(),
              )} ago`,
              f.session.id,
            ].join(" · "),
    },
    {
      label: "Connection",
      value: `${f.online ? "online" : "offline"} · ${
        f.standalone ? "installed to the home screen" : "in a browser tab"
      }`,
    },
    {
      // The single most useful line here: "my sets vanished" and "my sets are
      // sitting in the outbox" look identical from the couch. Depth, state and
      // the last failure are one row because they are one question.
      label: "Waiting to sync",
      value: [
        f.queued === 0 && f.dead === 0
          ? "nothing waiting"
          : `${f.queued} queued · ${f.dead} failed`,
        f.syncState,
        ...(f.syncError === null ? [] : [`last error: ${f.syncError}`]),
      ].join(" · "),
    },
    { label: "Weights shown in", value: f.unit },
    {
      // Both sizes, because a layout complaint is about the window and a
      // "everything is tiny" one is about the device.
      label: "Screen size",
      value: `${f.viewport.w}×${f.viewport.h} in ${f.screen.w}×${f.screen.h} · ${f.screen.dpr}x`,
    },
    {
      label: "Device clock",
      value: `${f.now.toLocaleString("en-GB")} · ${f.timeZone}`,
    },
    { label: "App open for", value: duration(f.now.getTime() - f.openedAt) },
    { label: "Signed in as", value: f.userId ?? "signed out" },
    { label: "Recent errors", value: f.recentErrors },
    { label: "Browser", value: f.userAgent },
  ].map((diagnostic) => ({
    ...diagnostic,
    value: boundDiagnosticValue(diagnostic.value),
  }));
}

export interface BugReport {
  message: string;
  /** Exactly the rows the sender was shown. */
  diagnostics: BugDiagnostic[];
}

export type BugReportResult = { ok: true } | { ok: false; message: string };

// It no longer means "the network request failed" — the outbox absorbs
// that. It now means the local IndexedDB write itself failed, which is
// rare and not a connectivity problem, so the old wording would mislead.
const BUG_REPORT_RETRY_MESSAGE =
  "Couldn't save the report on this device. Try again.";

/**
 * Persist a user-written bug report before giving success UI. Sentry is still
 * useful for the replay and diagnostic context, but it is only a mirror: a
 * remote inbox can filter, retain, or fail independently of the app's record.
 *
 * The feedback table derives user_id from the authenticated RLS session. The
 * PWA deliberately never supplies it, so a client cannot file on another
 * person's behalf.
 */
export async function sendBugReport(
  report: BugReport,
): Promise<BugReportResult> {
  const message = report.message.trim();
  if (message.length > BUG_REPORT_DETAIL_MAX_CHARS) {
    return {
      ok: false,
      message: `Keep the report to ${BUG_REPORT_DETAIL_MAX_CHARS} characters or fewer.`,
    };
  }
  const title = message.replace(/\s+/g, " ").slice(0, 200);
  if (!title) {
    return { ok: false, message: "Describe the problem before sending it." };
  }

  const context = report.diagnostics
    .map((diagnostic) => `${diagnostic.label}: ${diagnostic.value}`)
    .join("\n");
  if (context.length > BUG_REPORT_CONTEXT_MAX_CHARS) {
    return {
      ok: false,
      message: "The report diagnostics are too long to save. Review them and try again.",
    };
  }

  try {
    // Queued like a set, not inserted directly: sync noise reading as
    // data loss was exactly the bug (2026-09-16 spec) — a report typed
    // in a dead spot used to need a live connection at the instant
    // someone hit send. The `feedback` table's `id` accepts an explicit
    // client UUID (its `default gen_random_uuid()` only fires when the
    // column is omitted), so replay after a partial flush is the SAME
    // report, not a second one.
    await outbox.enqueue({
      kind: "insert",
      table: "feedback",
      payload: {
        id: uuid(),
        kind: "bug",
        title,
        detail: message,
        context,
        source: "user",
      },
    });
  } catch (error) {
    // enqueue() only throws if IndexedDB itself failed — genuinely
    // nowhere to put it, unlike an ordinary network failure, which the
    // outbox now absorbs on its own.
    reportError(error, "queue bug report", { toast: false });
    return { ok: false, message: BUG_REPORT_RETRY_MESSAGE };
  }

  // This deliberately comes after the durable write. Sentry feedback is useful
  // for replay and aggregation, but it must never turn a saved report into a
  // failed one or a failed mirror into a false thank-you.
  try {
    sentry?.withScope((scope) => {
      scope.setContext(
        "diagnostics",
        Object.fromEntries(report.diagnostics.map((d) => [d.label, d.value])),
      );
      scope.setTag("source", "in-app-report");
      sentry?.captureFeedback({
        message,
        source: "in-app-report",
      });
    });
  } catch (error) {
    reportError(error, "mirror bug report to Sentry");
  }

  return { ok: true };
}

export interface ReportErrorOptions {
  /** Set false when the caller already shows its own toast for this failure
   *  (e.g. a friendlier, retry-worded one). Console logging, Sentry, and the
   *  recent-errors buffer still happen either way — this only skips the
   *  toast, never the report. Defaults to true. */
  toast?: boolean;
}

// Remote tags accept only app-owned operation labels, never arbitrary context
// text. Add new fixed labels here when adding a reportError caller. Unknown or
// user-derived context stays available locally and is tagged "other" remotely.
const SENTRY_OPERATIONS = new Set([
  "add exercise", "cache active session for start", "cache rest clock", "cache session sets",
  "cache session targets for start", "cache set notes", "cache skips", "cache substitutions",
  "cache voids", "check active workout", "check discard status", "checkin memory extraction",
  "clear cache for signed-in user", "clear rest clock", "close injury", "coach",
  "coach context", "coach request", "coach stream", "confirm session is empty",
  "correct set load", "delete coach observation", "delete template", "discard open session",
  "discard session", "end session", "export", "export the write queue",
  "finish session cleanup", "flush finished session", "getCoachAccess", "load adherence",
  "load bodyweight", "load check-ins", "load coach observations", "load exercise demo",
  "load exercises", "load goals", "load history", "load injuries",
  "load plan", "load prescriptions", "load record index", "load reviewable sessions",
  "load session", "load session log", "load session notes", "load session sets",
  "load set notes", "load templates", "load training maxes", "load unrated session",
  "load week state", "load weekly summary", "load workouts", "mirror bug report to Sentry",
  "move workout to today", "oauth.approve", "oauth.deny", "oauth.getAuthorizationDetails",
  "oauth.listGrants", "oauth.revokeGrant", "plan a day", "prefetch exercise list",
  "prefetch last actuals", "queue bug report", "queue exercise setting", "queue set",
  "rate session", "read active session", "read exact set receipt evidence", "read file",
  "read finished session receipts", "read last bodyweight", "read open session for report", "read pending set notes",
  "read session preferences", "read session summary", "read settings", "read the signed-in user",
  "read the stored session", "read the write queue", "read unsent sets", "record bodyweight",
  "recover coach answer", "recover open session", "refresh goals", "refresh set receipt queue snapshot",
  "remove set", "remove training max", "repair failed set", "repair failed sets",
  "rest alert cancel", "rest alert permission", "rest alert schedule", "rest alert state",
  "rest alert subscribe", "rest alert test", "rest alert unsubscribe", "rest alerts",
  "restore end-of-session draft", "retry active session cache", "retry failed writes", "save check-in",
  "save end-of-session draft", "save session order", "save session unit", "save set note",
  "save settings", "save training max", "share the write queue", "sign out",
  "skip session rating", "start session", "uncaught", "unhandled rejection",
  "use template", "verify code",
]);

export function reportError(
  err: unknown,
  context?: string,
  opts?: ReportErrorOptions,
): void {
  const prefix = context ? `[${context}]` : "[error]";
  console.error(prefix, err);
  try {
    sentry?.captureException(err, {
      tags: { operation: context && SENTRY_OPERATIONS.has(context) ? context : "other" },
    });
  } catch {
    // never let error reporting throw
  }
  const message = err instanceof Error ? err.message : String(err);
  recentErrors.push({
    at: new Date().toISOString(),
    context: context ?? "error",
    message,
  });
  if (recentErrors.length > RECENT_CAP) recentErrors.shift();
  if (opts?.toast !== false) {
    toast(context ? `${context}: ${message}` : message, "error");
  }
}

export function installGlobalHandlers(): void {
  window.addEventListener("error", (e) => {
    reportError(e.error ?? e.message, "uncaught");
  });
  window.addEventListener("unhandledrejection", (e) => {
    reportError(e.reason, "unhandled rejection");
  });
}
