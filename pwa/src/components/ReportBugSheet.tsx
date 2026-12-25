// "Something's wrong" for someone who cannot read a stack trace.
//
// The app knows far more about a failure than the person holding it does, so
// the report carries the diagnostics automatically and asks the human for the
// one thing only they have: what they were trying to do. Everything below the
// textarea is collected, not typed.
//
// It is also SHOWN. Attaching someone's app version, sync state and open
// session without putting them on screen is asking them to send a sealed
// envelope; the list under the box is the same array that goes in the
// payload, so what they read is what leaves the phone.
//
// The floating button that opens this lives in FabDock, which it shares with
// the coach.
import { Fragment, useEffect, useState } from "react";
import { Sheet } from "./Sheet";
import { useOutboxStatus } from "../hooks/useOutboxStatus";
import { useUnit } from "../hooks/useUnit";
import { cacheGet, cacheKeys } from "../lib/db";
import {
  appOpenedAt,
  BUG_REPORT_DETAIL_MAX_CHARS,
  buildBugDiagnostics,
  recentErrorLog,
  reportError,
  sendBugReport,
  toast,
  type BugDiagnostic,
} from "../lib/errors";
import { BUILD_SHA, BUILD_TIME, buildStamp } from "../lib/build";
import type { ActiveSession } from "../lib/types";

interface ReportBugSheetProps {
  userId: string | null;
  route: string;
  onClose: () => void;
}

export function ReportBugSheet({
  userId,
  route,
  onClose,
}: ReportBugSheetProps) {
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [session, setSession] = useState<ActiveSession | null>(null);
  const status = useOutboxStatus();
  const unit = useUnit();

  // Whether a session is open right now, and which one. Half the reports
  // worth reading are about mid-workout behaviour, and "was there a session
  // running?" is the first question every one of them raises.
  useEffect(() => {
    let cancelled = false;
    void cacheGet<ActiveSession>(cacheKeys.activeSession)
      .then((s) => {
        if (!cancelled) setSession(s ?? null);
      })
      .catch((e: unknown) => reportError(e, "read open session for report"));
    return () => {
      cancelled = true;
    };
  }, []);

  // Built on every render rather than memoised: the clock and the open-session
  // age are in here, and a list that says 14:02 while sending 14:19 is the
  // exact dishonesty this display exists to remove.
  const diagnostics = (): BugDiagnostic[] =>
    buildBugDiagnostics({
      build: buildStamp(),
      buildSha: BUILD_SHA,
      buildTime: BUILD_TIME,
      route,
      userId,
      online: navigator.onLine,
      standalone: window.matchMedia("(display-mode: standalone)").matches,
      viewport: { w: window.innerWidth, h: window.innerHeight },
      screen: {
        w: window.screen.width,
        h: window.screen.height,
        dpr: window.devicePixelRatio,
      },
      now: new Date(),
      timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      unit,
      openedAt: appOpenedAt(),
      session:
        session === null
          ? null
          : {
              id: session.id,
              label: session.workout_label,
              startedAt: session.started_at,
            },
      queued: status.pending,
      dead: status.dead,
      syncState: status.state,
      syncError: status.lastError,
      recentErrors: recentErrorLog(),
      userAgent: navigator.userAgent,
    });

  const rows = diagnostics();

  const submit = async () => {
    setBusy(true);
    const result = await sendBugReport({
      message: text.trim(),
      diagnostics: rows,
    });
    setBusy(false);
    if (!result.ok) {
      // Keep the sheet and its text intact so a failed network write can be
      // retried instead of making someone type their report again.
      toast(result.message, "error");
      return;
    }
    onClose();
    setText("");
    toast("Report saved. Thank you.", "info");
  };

  return (
    <Sheet title="Report a problem" onClose={onClose}>
      <div className="field-label">WHAT WENT WRONG?</div>
      <textarea
        className="input bug-text"
        data-sheet-autofocus
        rows={4}
        aria-label="What went wrong"
        placeholder="What were you doing, and what happened instead?"
        maxLength={BUG_REPORT_DETAIL_MAX_CHARS}
        value={text}
        onChange={(e) => setText(e.target.value)}
      />
      <div className="microcopy" aria-live="polite">
        {text.length} / {BUG_REPORT_DETAIL_MAX_CHARS} characters
      </div>

      <div className="field-label">SENT WITH IT</div>
      <div className="microcopy">
        The diagnostics below include account and workout identifiers. Workout
        names and error messages may contain text you entered. Review these
        details before sending them with your report.
      </div>
      {/* The Sentry mirror in sendBugReport carries more than the list: its
          breadcrumbs, and the session replay when one is running (masked,
          the SDK default). Change this if initSentry's collection changes. */}
      <div className="microcopy">
        A copy may also go to Sentry, the service that tracks this app's
        errors. It adds a trail of recent taps, pages, requests and error
        messages, and sometimes a recording of recent screens with the text
        hidden.
      </div>
      <dl className="bug-diag">
        {rows.map((r) => (
          <Fragment key={r.label}>
            <dt>{r.label}</dt>
            <dd>{r.value}</dd>
          </Fragment>
        ))}
      </dl>

      <button
        type="button"
        className="btn btn-primary"
        disabled={busy || text.trim().length < 3}
        aria-busy={busy}
        onClick={submit}
      >
        {busy ? "Sending…" : "Send report"}
      </button>
    </Sheet>
  );
}
