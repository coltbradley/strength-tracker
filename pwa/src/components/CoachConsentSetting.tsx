// Settings: read the coach notice again and change the answer (ST-172).
import { useState } from "react";
import {
  loadCoachConsent,
  useCoachConsent,
  type CoachConsent,
} from "../lib/coachConsent";
import { getCurrentUserId } from "../lib/currentUser";
import { CoachConsentSheet } from "./CoachConsentSheet";

const VALUE: Record<CoachConsent, string> = {
  unknown: "…",
  failed: "COULDN'T LOAD",
  unanswered: "NOT ANSWERED",
  accepted: "ON",
  declined: "OFF",
};

export function CoachConsentSetting() {
  const userId = getCurrentUserId();
  const consent = useCoachConsent(userId);
  const [open, setOpen] = useState(false);
  if (!userId) return null;

  return (
    <section className="settings-group">
      <div className="field-label">COACH</div>
      <button
        type="button"
        className="sheet-row sheet-row-btn"
        onClick={() =>
          consent === "failed" ? void loadCoachConsent(userId) : setOpen(true)
        }
      >
        <span>AI coach</span>
        <span className="sheet-row-value">{VALUE[consent]}</span>
      </button>
      <div className="microcopy">
        What the coach sends to Anthropic, who can read it, and your answer. It
        holds on every device you sign in to.
      </div>
      {open && (
        <CoachConsentSheet
          userId={userId}
          onClose={() => setOpen(false)}
          onAnswered={() => setOpen(false)}
        />
      )}
    </section>
  );
}
