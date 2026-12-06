// Bodyweight, on the days there is no session.
//
// `sessions.bodyweight_kg` has existed since the first schema and was written
// zero times in a month of real use, because the End screen is only reached by
// tapping Finish. Meanwhile the number matters most on the days nobody
// trained. So the capture moves to where someone already looks: one line on
// Today, showing what they last weighed and taking today's figure in a tap.
//
// It reads `v_bodyweight` through `getBodyweight`, never one table — a row
// that showed only the standalone log would go blank for a lifter who has
// only ever weighed in before training, and be confidently wrong about it.

import { useCallback, useEffect, useRef, useState } from "react";
import { Stepper } from "./Stepper";
import { NumberPad, type PadRequest } from "./NumberPad";
import {
  type BodyweightPoint,
  correctBodyweight,
  getBodyweight,
  recordBodyweight,
  removeBodyweight,
} from "../lib/data";
import { formatStoredTwin } from "../lib/format";
import { formatLoad } from "../lib/displayLoad";
import { reportError } from "../lib/errors";
import { getCurrentUserId, onUserChange } from "../lib/currentUser";
import { useUnit } from "../hooks/useUnit";
import {
  fromDisplay,
  MAX_BODYWEIGHT_KG,
  stepKg,
  toStoredKg,
} from "../lib/units";

/** Where the stepper starts when there is no history to start it from. */
const FALLBACK_KG = 80;

/**
 * How long ago the last figure is, in the least precise words that still
 * answer "do I need to do this today".
 *
 * Same calendar-day comparison the rest of the app uses rather than a 24-hour
 * one: someone who weighed in at 07:00 yesterday and reads this at 08:00 today
 * has weighed in YESTERDAY, not "23 hours ago", and the whole point of the row
 * is to say whether today's is done.
 */
export function agoLabel(measuredAt: string, now: Date): string {
  const then = new Date(measuredAt);
  const days = Math.round(
    (new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() -
      new Date(then.getFullYear(), then.getMonth(), then.getDate()).getTime()) /
      86_400_000,
  );
  if (days <= 0) return "today";
  if (days === 1) return "yesterday";
  if (days < 7) return `${days} days ago`;
  if (days < 14) return "last week";
  return `${Math.floor(days / 7)} weeks ago`;
}

export function BodyweightRow({ manage = false }: { manage?: boolean }) {
  const unit = useUnit();
  const [latest, setLatest] = useState<BodyweightPoint | null>(null);
  const [history, setHistory] = useState<BodyweightPoint[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [readFailed, setReadFailed] = useState(false);
  const [open, setOpen] = useState(false);
  const [pad, setPad] = useState(false);
  const [kg, setKg] = useState(FALLBACK_KG);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [editingSourceId, setEditingSourceId] = useState<string | null>(null);
  const [confirmRemoveId, setConfirmRemoveId] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [saveError, setSaveError] = useState<string | null>(null);
  const ownerGeneration = useRef(0);
  const mounted = useRef(false);
  const loadGeneration = useRef(0);

  const load = useCallback(async () => {
    const generation = ownerGeneration.current;
    const readGeneration = ++loadGeneration.current;
    const owner = getCurrentUserId();
    try {
      const { data } = await getBodyweight();
      if (
        !mounted.current || generation !== ownerGeneration.current ||
        readGeneration !== loadGeneration.current ||
        getCurrentUserId() !== owner
      ) return;
      const first = data[0] ?? null;
      setReadFailed(false);
      setHistory(data);
      setLatest(first);
      if (first !== null) setKg(first.weight_kg);
    } catch (e) {
      if (
        !mounted.current || generation !== ownerGeneration.current ||
        readGeneration !== loadGeneration.current
      ) return;
      setReadFailed(true);
      reportError(e, "load bodyweight");
    } finally {
      if (
        mounted.current && generation === ownerGeneration.current &&
        readGeneration === loadGeneration.current
      ) setLoaded(true);
    }
  }, []);

  useEffect(() => {
    mounted.current = true;
    void load();
    const stop = onUserChange(() => {
      ownerGeneration.current++;
      setLatest(null);
      setHistory([]);
      setLoaded(false);
      setOpen(false);
      setBusy(false);
      setEditingSourceId(null);
      setConfirmRemoveId(null);
      setSaveError(null);
      setPad(false);
      setKg(FALLBACK_KG);
      setReadFailed(false);
      void load();
    });
    return () => {
      mounted.current = false;
      ownerGeneration.current++;
      stop();
    };
  }, [load]);

  const save = useCallback(() => {
    const stored = toStoredKg(kg);
    const generation = ownerGeneration.current;
    const owner = getCurrentUserId();
    setSaveError(null);
    if (editingSourceId !== null) {
      setBusy(true);
      void correctBodyweight(editingSourceId, stored)
        .then(({ data }) => {
          if (
            !mounted.current || generation !== ownerGeneration.current ||
            getCurrentUserId() !== owner
          ) return;
          loadGeneration.current++;
          setHistory(data);
          setLatest(data[0] ?? null);
          setEditingSourceId(null);
          setOpen(false);
        })
        .catch((e: unknown) => {
          if (
            !mounted.current || generation !== ownerGeneration.current ||
            getCurrentUserId() !== owner
          ) return;
          setSaveError(
            e instanceof Error ? e.message : "Could not update this weigh-in",
          );
          reportError(e, "correct bodyweight");
        })
        .finally(() => {
          if (
            mounted.current && generation === ownerGeneration.current &&
            getCurrentUserId() === owner
          ) setBusy(false);
        });
      return;
    }
    setOpen(false);
    void recordBodyweight(stored)
      // Rendered from what was written rather than from a refetch: the refetch
      // is exactly what cannot run on a phone with no signal, and someone who
      // has just weighed in must see the row say so today.
      .then((p) => {
        if (
          !mounted.current || generation !== ownerGeneration.current ||
          getCurrentUserId() !== owner
        ) return;
        loadGeneration.current++;
        setLatest(p);
        setHistory((rows) =>
          [p, ...rows.filter((row) => row.source_id !== p.source_id)]
            .sort((a, b) => b.measured_at.localeCompare(a.measured_at))
            .slice(0, 60)
        );
      })
      .catch((e: unknown) => {
        if (
          mounted.current && generation === ownerGeneration.current &&
          getCurrentUserId() === owner
        ) {
          setSaveError(
            e instanceof Error ? e.message : "Could not record this weigh-in",
          );
          reportError(e, "record bodyweight");
        }
      });
  }, [editingSourceId, kg]);

  const remove = useCallback((sourceId: string) => {
    const generation = ownerGeneration.current;
    const owner = getCurrentUserId();
    setBusy(true);
    setSaveError(null);
    void removeBodyweight(sourceId)
      .then(({ data }) => {
        if (
          !mounted.current || generation !== ownerGeneration.current ||
          getCurrentUserId() !== owner
        ) return;
        loadGeneration.current++;
        setHistory(data);
        setLatest(data[0] ?? null);
        setConfirmRemoveId(null);
      })
      .catch((e: unknown) => {
        if (
          !mounted.current || generation !== ownerGeneration.current ||
          getCurrentUserId() !== owner
        ) return;
        setSaveError(
          e instanceof Error ? e.message : "Could not remove this weigh-in",
        );
        reportError(e, "remove bodyweight");
      })
      .finally(() => {
        if (
          mounted.current && generation === ownerGeneration.current &&
          getCurrentUserId() === owner
        ) setBusy(false);
      });
  }, []);

  const padReq: PadRequest | null = pad
    ? {
      label: `BODYWEIGHT · ${unit.toUpperCase()}`,
      action: "SET WEIGHT",
      initial: formatLoad(kg, unit),
      allowDecimal: true,
      onCommit: (v) => {
        setKg(Math.min(MAX_BODYWEIGHT_KG, Math.max(1, fromDisplay(v, unit))));
        setPad(false);
      },
      onCancel: () => setPad(false),
    }
    : null;

  // Nothing at all until the first read settles. A row that says "no weigh-ins
  // yet" for a moment and then contradicts itself is worse than a row that
  // arrives a beat late.
  if (!loaded) return null;

  const today = latest !== null &&
    agoLabel(latest.measured_at, new Date()) === "today";

  return (
    <section className="rule-section">
      <div className="section-head">
        <span className="field-label">BODYWEIGHT · {unit.toUpperCase()}</span>
        {open && (
          <span className="section-meta">{formatStoredTwin(kg, unit)}</span>
        )}
      </div>

      {open
        ? (
          <>
            <Stepper
              label="bodyweight"
              inline
              display={formatLoad(kg, unit)}
              onTapValue={() => setPad(true)}
              value={kg}
              min={1}
              max={MAX_BODYWEIGHT_KG}
              onChange={setKg}
              steps={[
                { label: "−", delta: -stepKg(unit, true) },
                { label: "+", delta: stepKg(unit, true) },
              ]}
            />
            <div className="detail-actions">
              <button
                type="button"
                className="btn btn-primary"
                onClick={save}
                disabled={busy}
              >
                {editingSourceId ? "Save correction" : "Save"}
              </button>
              <button
                type="button"
                className="btn btn-ghost"
                disabled={busy}
                onClick={() => {
                  setOpen(false);
                  setEditingSourceId(null);
                  setSaveError(null);
                }}
              >
                Cancel
              </button>
            </div>
            {saveError && <p role="alert" className="microcopy">{saveError}</p>}
          </>
        )
        : (
          <div className="bw-row">
            <span className="bw-value">
              {latest === null
                ? (
                  <span className="microcopy">
                    {readFailed ? "Weigh-ins unavailable" : "No weigh-ins yet"}
                  </span>
                )
                : (
                  <>
                    {formatLoad(latest.weight_kg, unit)} {unit}
                    <span className="bw-when">
                      {" · "}
                      {agoLabel(latest.measured_at, new Date())}
                      {latest.source === "session" && " · before training"}
                    </span>
                  </>
                )}
            </span>
            <button
              type="button"
              className="btn btn-secondary"
              onClick={() => {
                setEditingSourceId(null);
                setSaveError(null);
                setOpen(true);
              }}
            >
              {today ? "Update" : "Weigh in"}
            </button>
          </div>
        )}

      {readFailed && (
        <button
          type="button"
          className="btn btn-ghost"
          onClick={() => void load()}
        >
          Retry weigh-ins
        </button>
      )}

      {manage && (
        <div className="detail-actions">
          <button
            type="button"
            className="btn btn-ghost"
            aria-expanded={historyOpen}
            onClick={() => setHistoryOpen((value) => !value)}
          >
            Weigh-ins
          </button>
          <button
            type="button"
            className="btn btn-ghost"
            disabled={busy}
            onClick={() => void load()}
          >
            Refresh weigh-ins
          </button>
        </div>
      )}

      {manage && historyOpen && (
        <ul className="bw-history" aria-label="Weigh-ins">
          {history.map((row, index) => {
            const sourceId = row.source === "log" ? row.source_id : undefined;
            const date = new Date(row.measured_at).toLocaleDateString();
            return (
              <li
                key={`${row.source}:${
                  sourceId ?? `legacy-${index}`
                }:${row.measured_at}`}
              >
                <span>
                  {formatLoad(row.weight_kg, unit)} {unit} · {date}
                  {row.source === "session" && " · before training"}
                </span>
                {row.source === "log" && sourceId
                  ? (
                    <span className="detail-actions">
                      <button
                        type="button"
                        className="btn btn-ghost"
                        aria-label="Edit weigh-in"
                        disabled={busy}
                        onClick={() => {
                          setKg(row.weight_kg);
                          setEditingSourceId(sourceId);
                          setConfirmRemoveId(null);
                          setSaveError(null);
                          setOpen(true);
                        }}
                      >
                        Edit
                      </button>
                      {confirmRemoveId === sourceId
                        ? (
                          <>
                            <button
                              type="button"
                              className="btn btn-ghost"
                              disabled={busy}
                              onClick={() => setConfirmRemoveId(null)}
                            >
                              Cancel remove
                            </button>
                            <button
                              type="button"
                              className="btn btn-danger"
                              disabled={busy}
                              onClick={() =>
                                remove(sourceId)}
                            >
                              Confirm remove
                            </button>
                          </>
                        )
                        : (
                          <button
                            type="button"
                            className="btn btn-ghost"
                            aria-label="Remove weigh-in"
                            disabled={busy}
                            onClick={() => {
                              setSaveError(null);
                              setConfirmRemoveId(sourceId);
                            }}
                          >
                            Remove
                          </button>
                        )}
                    </span>
                  )
                  : row.source === "log"
                  ? (
                    <span className="microcopy">
                      Sync before it can be changed
                    </span>
                  )
                  : null}
              </li>
            );
          })}
          {history.length === 0 && (
            <li className="microcopy">
              {readFailed ? "Weigh-ins unavailable" : "No weigh-ins yet"}
            </li>
          )}
        </ul>
      )}

      {!open && saveError && (
        <p role="alert" className="microcopy">{saveError}</p>
      )}

      {padReq && <NumberPad req={padReq} />}
    </section>
  );
}
