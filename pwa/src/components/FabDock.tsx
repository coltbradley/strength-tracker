// Coach and problem reporting stay available from a quiet top-bar access row.
//
// OFFLINE is shown here rather than discovered on tap. The rest of this app
// works underground on purpose — sets queue and sync later — but the coach is
// an API call and simply cannot. A disabled button that says why is honest;
// one that looks live and fails after a spinner is not.
import { useEffect, useLayoutEffect, useState } from "react";
import { useOnline } from "../hooks/useFabDrag";
import { CoachSheet, type CoachCompose } from "./CoachSheet";
import { ReportBugSheet } from "./ReportBugSheet";
import { onCoachOpen } from "../lib/coachOpen";
import { getCoachAccess } from "../lib/coachAccess";
import { toast } from "../lib/errors";

interface FabDockProps {
  userId: string | null;
  route: string;
  routeKey?: string;
}

export function FabDock({ userId, route, routeKey }: FabDockProps) {
  const online = useOnline();
  const [open, setOpen] = useState<"coach" | "bug" | null>(null);
  // The per-person switch (coach_access). Starts ON and stays on unless a row
  // says otherwise: the edge function is the boundary and answers 403 on its
  // own, so this only decides whether to OFFER the button. Anything uncertain
  // -- no row, a failed read, signed out -- resolves to on, because a dock that
  // disappears on a flaky connection is worse than a clear refusal.
  const [coachOff, setCoachOff] = useState<string | null>(null);
  /** a first turn a screen asked to have sent when the coach opens */
  const [prefill, setPrefill] = useState<string | undefined>(undefined);
  const [compose, setCompose] = useState<CoachCompose>({ draft: "", attachments: [] });

  useLayoutEffect(() => {
    setOpen(null);
    setPrefill(undefined);
  }, [routeKey ?? route]);

  useEffect(() => {
    let live = true;
    getCoachAccess(userId).then((a) => {
      if (live) setCoachOff(a.enabled ? null : (a.reason ?? "The coach is switched off for this account."));
    });
    return () => {
      live = false;
    };
  }, [userId]);

  const offlineNote = () =>
    toast(
      "The coach needs a connection. Your sets still log offline as usual.",
      "info",
    );

  const tap = (what: "coach" | "bug") => () => {
    if (what === "coach" && coachOff) {
      toast(coachOff, "info");
      return;
    }
    if (what === "coach" && !online) {
      offlineNote();
      return;
    }
    setPrefill(undefined);
    setOpen(what);
  };

  // Screens open the coach through this rather than mounting their own sheet
  // (lib/coachOpen.ts). Same offline rule as the button: a review that cannot
  // be sent is a toast, not a sheet with a spinner.
  useEffect(
    () =>
      onCoachOpen((req) => {
        // Screens ask for the coach through here, so the switch has to be
        // honoured on this path as well as on the button, or Today can still
        // mount a sheet whose every turn is refused.
        if (coachOff) {
          toast(coachOff, "info");
          return;
        }
        if (!online) {
          offlineNote();
          return;
        }
        setPrefill(req.prefill);
        setOpen("coach");
      }),
    [online, coachOff],
  );

  const close = () => {
    setOpen(null);
    setPrefill(undefined);
  };

  return (
    <>
      <div
        className="header-actions"
        role="group"
        aria-label="Coach and recovery"
      >
        {/* Hidden, not disabled, when the coach is switched off for this
            person. A greyed-out button invites a tap and a explanation; an
            absent one just leaves the dock with the bug button, which is what
            someone without the coach should see. The toast still explains it
            if a screen asks for the coach programmatically. */}
        {!coachOff && (
          <button
            type="button"
            className={`header-action header-action-coach${
              online ? "" : " header-action-off"
            }`}
            aria-label={
              online
                ? "ask the coach"
                : "ask the coach — offline, needs a connection"
            }
            aria-disabled={!online}
            onClick={tap("coach")}
          >
            <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
              <g fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
                <path d="M4.5 6.5h15v10h-8l-4.5 3.5v-3.5h-2.5z" />
                <path d="M9 10.5h6M9 13h4" />
              </g>
            </svg>
            <span>Coach</span>
            {!online && <span className="fab-off-dot" aria-hidden="true" />}
          </button>
        )}

        <button
          type="button"
          className="header-action header-action-report"
          aria-label="report a problem"
          onClick={tap("bug")}
        >
          <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
            <g fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round">
              <rect x="8" y="7.5" width="8" height="12" rx="4" />
              <path d="M8 11.5H4M8 15.5H4.5M8 19H5M16 11.5h4M16 15.5h3.5M16 19h3" />
              <path d="M9.5 7a2.5 2.5 0 0 1 5 0" />
            </g>
          </svg>
          <span>Report</span>
        </button>
      </div>

      {open === "coach" && (
        <CoachSheet
          onClose={close}
          prefill={prefill}
          compose={compose}
          onComposeChange={setCompose}
        />
      )}
      {open === "bug" && (
        <ReportBugSheet userId={userId} route={route} onClose={close} />
      )}
    </>
  );
}
