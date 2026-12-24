// Coach and problem reporting stay available from a quiet top-bar access row.
//
// OFFLINE is shown here rather than discovered on tap. The rest of this app
// works underground on purpose — sets queue and sync later — but the coach is
// an API call and simply cannot. A disabled button that says why is honest;
// one that looks live and fails after a spinner is not.
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { useOnline } from "../hooks/useFabDrag";
import { CoachConsentSheet } from "./CoachConsentSheet";
import { CoachSheet, type CoachCompose } from "./CoachSheet";
import { ReportBugSheet } from "./ReportBugSheet";
import { onCoachOpen } from "../lib/coachOpen";
import { getCoachAccess } from "../lib/coachAccess";
import {
  coachConsentOf,
  loadCoachConsent,
  useCoachConsent,
} from "../lib/coachConsent";
import { toast } from "../lib/errors";

interface FabDockProps {
  userId: string | null;
  route: string;
  routeKey?: string;
}

export function FabDock({ userId, route, routeKey }: FabDockProps) {
  const online = useOnline();
  const [open, setOpen] = useState<"coach" | "consent" | "bug" | null>(
    null,
  );
  const consent = useCoachConsent(userId);
  /** changes when the person moves on, so a slow check opens nothing late */
  const visit = useRef(0);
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
    visit.current++;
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

  // The one way in, for the button and for a screen that asks. A first turn a
  // screen wants sent (`first`) waits behind the notice until the person says
  // yes, because CoachSheet sends it on opening.
  const openCoachSheet = async (first?: string) => {
    if (coachOff) {
      toast(coachOff, "info");
      return;
    }
    if (!online) {
      offlineNote();
      return;
    }
    let answer = coachConsentOf(userId);
    if (answer === "unknown" || answer === "failed") {
      const at = ++visit.current;
      answer = await loadCoachConsent(userId);
      if (at !== visit.current) return;
    }
    if (answer === "accepted" || answer === "unanswered") {
      setPrefill(first);
      setOpen(answer === "accepted" ? "coach" : "consent");
    } else if (answer === "declined") {
      toast("You turned the coach off. You can turn it on in Settings.", "info");
    } else {
      toast("Couldn't check your coach setting. Try again.", "error");
    }
  };

  const openBug = () => {
    visit.current++;
    setPrefill(undefined);
    setOpen("bug");
  };

  // Screens open the coach through this rather than mounting their own sheet
  // (lib/coachOpen.ts). Same offline rule as the button: a review that cannot
  // be sent is a toast, not a sheet with a spinner.
  useEffect(
    () =>
      onCoachOpen((req) => {
        void openCoachSheet(req.prefill);
      }),
    // openCoachSheet is remade each render; these are what it reads.
    [online, coachOff, userId],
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
            person, or when they said no to it (Settings brings it back). A greyed-out button invites a tap and a explanation; an
            absent one just leaves the dock with the bug button, which is what
            someone without the coach should see. The toast still explains it
            if a screen asks for the coach programmatically. */}
        {!coachOff && consent !== "declined" && (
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
            onClick={() => void openCoachSheet()}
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
          onClick={openBug}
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

      {open === "consent" && userId && (
        <CoachConsentSheet
          userId={userId}
          onClose={close}
          onAnswered={(accepted) => (accepted ? setOpen("coach") : close())}
        />
      )}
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
