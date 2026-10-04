// Rating a session that is already over.
//
// sRPE is captured on the End screen, and End is only reached by tapping
// Finish. The overnight sweep that completes an abandoned session never goes
// there at all. So the number load management actually runs on is missing from
// exactly the sessions that were hardest to finish — which are the ones worth
// knowing about.
//
// This asks once, from Today, for a day afterwards. Past that the answer is a
// guess, and a guess in `session_rpe` is worse than the null it replaces:
// every read downstream treats that column as measured.

import { useCallback, useEffect, useRef, useState } from "react";
import {
  getUnratedSession,
  rateSession,
  type UnratedSessionRow,
} from "../lib/data";
import { cacheEpochFor, cacheGet, cacheKeys, cacheSet } from "../lib/db";
import { outbox } from "../lib/sync";
import { reportError } from "../lib/errors";
import { SESSION_RPE_CHOICES } from "../lib/rpe";

/**
 * When the session was, in the words someone would use out loud.
 *
 * Deliberately coarse. The card exists because a workout went unrated, and
 * "yesterday evening" is enough to know which one — a timestamp would invite
 * the reader to check it against a memory they do not have.
 */
export function whenLabel(endedAt: string, now: number): string {
  const ended = new Date(endedAt).getTime();
  const hours = (now - ended) / 3_600_000;
  if (hours < 4) return "EARLIER TODAY";
  if (hours < 12) return "THIS MORNING";
  return "YESTERDAY";
}

export function RateSessionCard() {
  const [row, setRow] = useState<UnratedSessionRow | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const saving = useRef(false);
  const mounted = useRef(true);

  useEffect(() => {
    mounted.current = true;
    let cancelled = false;
    void (async () => {
      try {
        const s = await getUnratedSession();
        if (s === null || cancelled) return;
        // The server has not heard about a rating given in a basement gym.
        // Asking again for a number already given is the one thing this card
        // must never do, so a queued rating counts — dead ones too, because
        // the question has still been ANSWERED.
        const rated = await outbox.pendingRatedSessionIds();
        if (rated.has(s.id) || cancelled) return;
        // "Not now" is an answer as well, and it has to survive the remount
        // that happens every time this screen is navigated back to.
        const skipped = await cacheGet<boolean>(cacheKeys.rateSkipped(s.id));
        if (skipped === true || cancelled) return;
        setRow(s);
      } catch (e) {
        // A card that cannot load is a card that does not appear. Nothing else
        // on Today depends on this, so a failure here must not take the screen
        // down with it.
        reportError(e, "load unrated session");
      }
    })();
    return () => {
      cancelled = true;
      mounted.current = false;
    };
  }, []);

  const commit = useCallback(
    async (rating: number | null) => {
      if (row === null || saving.current) return;
      saving.current = true;
      setBusy(true);
      setError(null);
      try {
        if (rating !== null) {
          await rateSession(row.id, rating);
        } else {
          const key = cacheKeys.rateSkipped(row.id);
          const epoch = cacheEpochFor(key);
          const isCurrent = () => cacheEpochFor(key) === epoch;
          await cacheSet(key, true, isCurrent);
          if (!isCurrent()) throw new Error("Session cache changed during save");
        }
        // Admission, not the tap, proves that the answer survives a remount.
        if (mounted.current) setRow(null);
      } catch (e) {
        reportError(e, rating === null ? "skip session rating" : "rate session");
        if (mounted.current) setError("Couldn't save your answer. Please try again.");
      } finally {
        saving.current = false;
        if (mounted.current) setBusy(false);
      }
    },
    [row],
  );

  if (row === null) return null;

  return (
    <section className="rule-section rate-card" aria-busy={busy}>
      <div className="section-head">
        <span className="field-label">
          RATE {whenLabel(row.ended_at, Date.now())}
        </span>
        <span className="section-meta">HOW HARD · OPTIONAL</span>
      </div>
      {/* The heading already says the session went unrated; repeating it here
          cost a line at the top of the screen, above START SESSION. What is
          left is the part nobody can infer — where the ends of the scale are. */}
      <div className="microcopy">0 is nothing, 10 is all you had.</div>
      {/* the End screen's grid and the End screen's scale, because it is the
          same column being written */}
      <div className="rpe-grid">
        {SESSION_RPE_CHOICES.map((n) => (
          <button
            key={n}
            type="button"
            className="seg-btn rpe-btn"
            aria-label={`session rpe ${n}`}
            disabled={busy}
            onClick={() => void commit(n)}
          >
            {n}
          </button>
        ))}
      </div>
      <button type="button" className="btn btn-ghost" disabled={busy} onClick={() => void commit(null)}>
        Not now
      </button>
      {busy && <p role="status" className="microcopy">Saving your answer...</p>}
      {error && <p role="alert" className="microcopy microcopy-warn">{error}</p>}
    </section>
  );
}
