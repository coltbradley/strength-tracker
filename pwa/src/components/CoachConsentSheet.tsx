// What the coach sends, to whom, and who can read it, before the first turn
// (ST-172). Closing it is not an answer: nothing is sent and it asks again.
// A change of meaning here is a new COACH_NOTICE_VERSION.
import { useState } from "react";
import { saveCoachConsent } from "../lib/coachConsent";
import { toast } from "../lib/errors";
import { Sheet } from "./Sheet";

interface Props {
  userId: string;
  onClose: () => void;
  /** Called once the answer is saved, in place of onClose. */
  onAnswered: (accepted: boolean) => void;
}

export function CoachConsentSheet({ userId, onClose, onAnswered }: Props) {
  const [busy, setBusy] = useState(false);

  const answer = async (accepted: boolean) => {
    setBusy(true);
    const saved = await saveCoachConsent(userId, accepted);
    setBusy(false);
    if (!saved) {
      toast("Couldn't save your answer, so nothing changed. Try again.", "error");
      return;
    }
    onAnswered(accepted);
  };

  return (
    <Sheet title="Before you use the coach" onClose={onClose}>
      <div className="coach-consent">
        <p>
          The coach is Claude, an AI made by Anthropic. To answer you, the app
          sends Anthropic:
        </p>
        <ul>
          <li>your messages, and any photos or files you attach</li>
          <li>your training: sets, plans, goals, bodyweight and runs</li>
          <li>
            your check-ins, notes and injuries, and any health answers you
            choose to share with it
          </li>
        </ul>
        <p>
          When you save a check-in or a workout note, it reads that too, to
          remember things that matter later. GPS routes are not sent.
        </p>
        <p>
          The person who runs this app can read your messages and the coach’s
          answers. Other lifters can’t.
        </p>
        <p>
          If you say no, everything else works the same. You can change your
          answer in Settings.
        </p>
      </div>
      <button
        type="button"
        className="btn btn-primary"
        disabled={busy}
        onClick={() => void answer(true)}
      >
        Use the coach
      </button>
      <button
        type="button"
        className="btn btn-ghost"
        disabled={busy}
        onClick={() => void answer(false)}
      >
        No thanks
      </button>
    </Sheet>
  );
}
