// "Draft from your coach" (ST-65): the one place the lifter confirms or
// discards a program the in-app coach wrote. The coach cannot confirm its own
// work (`confirm_program` is off for it at the connector); this card is the
// person's yes or no, shown with what the draft contains BEFORE they act.
//
// Renders nothing when there is no draft, and nothing when the read fails: a
// card that cannot load must not take Today down with it.
import { useCallback, useEffect, useRef, useState } from "react";
import {
  confirmCoachDraft,
  discardCoachDraft,
  draftRevision,
  DraftNotAsReviewed,
  getCoachDrafts,
  type CoachDraft,
  type DraftOverlap,
} from "../lib/coachDrafts";
import { notifyCoachDataChanged } from "../lib/coachChanges";
import { reportError, toast } from "../lib/errors";
import { formatPlannedDate } from "../lib/format";
import { onPlanChanged } from "../lib/planChanges";

function dayHeading(d: { scheduled_date: string | null; day_index: number }): string {
  // day_index is zero-based; Today shows the same day as DAY n+1.
  return d.scheduled_date ? formatPlannedDate(d.scheduled_date) : `DAY ${d.day_index + 1}`;
}

function overlapLine(o: DraftOverlap): string {
  const where = o.scheduled_date ? formatPlannedDate(o.scheduled_date) : "an undated day";
  const what = o.day_label ? `${o.day_label} (${where})` : where;
  return o.reason === "same_date"
    ? `${o.program_name} already has ${what} on that date`
    : `${o.program_name} already has a similar day: ${what}`;
}

function DraftItem({
  draft,
  onDone,
}: {
  draft: CoachDraft;
  onDone: () => void;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [askDiscard, setAskDiscard] = useState(false);
  const saving = useRef(false);
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  const doubled = draft.same_name_as !== null || draft.overlaps.length > 0;

  const act = useCallback(
    async (kind: "confirm" | "discard") => {
      if (saving.current) return;
      saving.current = true;
      setBusy(true);
      setError(null);
      try {
        if (kind === "confirm")
          await confirmCoachDraft(draft.id, draftRevision(draft.days));
        else await discardCoachDraft(draft.id);
        toast(kind === "confirm" ? `${draft.name} is on your plan` : "Draft discarded");
        // Clears the cached plan and tells Today to read it again.
        await notifyCoachDataChanged(["program"]);
        onDone();
      } catch (e) {
        if (e instanceof DraftNotAsReviewed) {
          // Not a failure to retry and not a success to announce: the draft
          // was decided elsewhere (or by a retry whose first answer was
          // lost), or the coach changed it. Show what is there now.
          toast(`${e.message}. Showing the latest.`);
          await notifyCoachDataChanged(["program"]);
          onDone();
          return;
        }
        reportError(e, kind === "confirm" ? "confirm coach draft" : "discard coach draft");
        if (mounted.current) {
          setError(
            kind === "confirm"
              ? "Couldn't confirm the draft. Check your connection and try again."
              : "Couldn't discard the draft. Check your connection and try again.",
          );
        }
      } finally {
        saving.current = false;
        if (mounted.current) setBusy(false);
      }
    },
    // The whole draft, not just its id: after a reload the same program can
    // carry new days, and Confirm must send the revision now on screen.
    [draft, onDone],
  );

  return (
    <div className="draft-item" aria-busy={busy}>
      <div className="draft-name">{draft.name}</div>
      {draft.days.length === 0 ? (
        <p className="microcopy">This draft has no days yet.</p>
      ) : (
        <ul className="draft-days" aria-label={`Days in ${draft.name}`}>
          {draft.days.map((d) => (
            <li key={d.id} className="draft-day">
              <span className="week-day">{dayHeading(d)}</span>
              <span className="draft-day-body">
                {d.label && <span className="draft-day-label">{d.label}</span>}
                <span className="draft-day-exercises">
                  {d.exercises.length > 0
                    ? d.exercises.map((e) => e.name).join(" · ")
                    : "No exercises yet"}
                </span>
              </span>
            </li>
          ))}
        </ul>
      )}
      {doubled && (
        <div className="draft-warn" role="note">
          <p>Confirming this would put a second plan on the same days:</p>
          <ul>
            {draft.same_name_as !== null && (
              <li>You already have a confirmed plan called {draft.same_name_as}</li>
            )}
            {draft.overlaps.map((o, i) => (
              <li key={`${o.draft_day_id}:${i}`}>{overlapLine(o)}</li>
            ))}
          </ul>
          <p>
            If the coach meant to change your current plan, discard this draft
            and ask it to edit that plan instead.
          </p>
        </div>
      )}
      {askDiscard ? (
        <div className="draft-actions">
          <span className="microcopy">Discard this draft?</span>
          <button
            type="button"
            className="btn btn-outline-ink"
            disabled={busy}
            onClick={() => void act("discard")}
          >
            Yes, discard
          </button>
          <button
            type="button"
            className="btn btn-ghost"
            disabled={busy}
            onClick={() => setAskDiscard(false)}
          >
            Keep
          </button>
        </div>
      ) : (
        <div className="draft-actions">
          <button
            type="button"
            className="btn btn-primary"
            disabled={busy}
            onClick={() => void act("confirm")}
          >
            {doubled ? "Confirm anyway" : "Confirm"}
          </button>
          <button
            type="button"
            className="btn btn-ghost"
            disabled={busy}
            onClick={() => setAskDiscard(true)}
          >
            Discard
          </button>
        </div>
      )}
      {busy && <p role="status" className="microcopy">Saving...</p>}
      {error && <p role="alert" className="microcopy microcopy-warn">{error}</p>}
    </div>
  );
}

export function CoachDraftCard({ ownerId }: { ownerId: string }) {
  const [drafts, setDrafts] = useState<CoachDraft[]>([]);
  const gen = useRef(0);

  const load = useCallback(() => {
    const mine = ++gen.current;
    getCoachDrafts(ownerId)
      .then((d) => {
        if (mine === gen.current) setDrafts(d);
      })
      .catch((e: unknown) => {
        reportError(e, "load coach drafts");
      });
  }, [ownerId]);

  useEffect(() => {
    load();
    // A coach turn that writes a program fires this, and so does our own
    // confirm or discard, so the card follows both.
    const off = onPlanChanged(load);
    return () => {
      gen.current += 1;
      off();
    };
  }, [load]);

  if (drafts.length === 0) return null;

  return (
    <section className="rule-section draft-card" aria-label="Draft from your coach">
      <div className="section-head">
        <span className="field-label">DRAFT FROM YOUR COACH</span>
        <span className="section-meta">NOT ON YOUR PLAN YET</span>
      </div>
      <p className="microcopy">
        Check it matches what your coach sent. Nothing goes on your calendar
        until you confirm.
      </p>
      {drafts.map((d) => (
        <DraftItem key={d.id} draft={d} onDone={load} />
      ))}
    </section>
  );
}
