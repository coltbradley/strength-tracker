// End session: sRPE 0-10, optional bodyweight (steppers + pad), optional
// note — the one allowed OS-keyboard field. The end write is an update,
// queued like everything else.

import { useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { Stepper } from "../components/Stepper";
import { SESSION_RPE_CHOICES } from "../lib/rpe";
import { NumberPad, type PadRequest } from "../components/NumberPad";
import {
  cacheGet,
  cacheSet,
  cacheKeys,
} from "../lib/db";
import {
  countServerSessionSets,
  resolveSessionSetCount,
} from "../lib/data";
import { outbox } from "../lib/sync";
import { reportError, toast } from "../lib/errors";
import { getCurrentUserId } from "../lib/currentUser";
import { readPersistedUserId } from "../lib/persistedSession";
import { captureSessionCleanupFence, cleanupClosedSessionCaches } from "../lib/sessionCleanup";
import {
  readFinishedSessionProof,
  type FinishedSessionProof,
} from "../lib/finishedProof";
import { useOnline } from "../hooks/useFabDrag";
import { useUnit } from "../hooks/useUnit";
import {
  fromDisplay,
  MAX_BODYWEIGHT_KG,
  stepKg,
  toStoredKg,
} from "../lib/units";
import { formatLoad } from "../lib/displayLoad";
import { formatStoredTwin } from "../lib/format";
import {
  isExerciseSkipped,
  readSkipsCache,
  sessionSkipRows,
  type SkipRecord,
} from "../lib/skips";
import type {
  ActiveSession,
  ResolvedPrescriptionRow,
  SessionPatch,
  SessionSkipInsert,
  SetInsert,
} from "../lib/types";

// Mirror of the DB check: sessions.session_rpe between 0 and 10
// (supabase/migrations/20260825120001_schema.sql) — keep in sync.
const LAST_BW_KEY = "lastBodyweightKg";
/**
 * Raw cache key (see LAST_BW_KEY above — not a `cacheKeys` entry), keyed
 * by the PLANNED DAY rather than the session: Today reads this after
 * `activeSession` is already gone, and it never knew the session's id in
 * the first place, only the day's. Exported so Today.tsx imports this
 * exact function rather than keeping its own copy of the template
 * string, which is how the two would drift.
 */
export const doneSummaryKey = (plannedWorkoutId: string): string =>
  `doneSummary:${plannedWorkoutId}`;

/** What Today's DONE card shows for a day it has no other way to
 *  summarise once the session that finished it is gone. Deliberately NOT
 *  working volume/tonnage — that is a derived metric owned by
 *  `v_weekly_volume`'s filtering rules, and re-deriving it here would be a
 *  second, driftable definition of the same number. */
export interface DoneSummary {
  setCount: number;
  durationSeconds: number;
}
const NOTE_CHIPS = [
  "Felt strong",
  "Sleep was short",
  "Bar speed good",
];
/** the summary's elapsed figure is minute-resolution, so a minute is as
 *  often as it can change */
const DURATION_TICK_MS = 60_000;

/** "47 MIN" / "1H 12M" — session length. formatClock would render 72 minutes
 *  as "72:00", which reads as seventy-two seconds at a glance. */
export function formatDuration(seconds: number): string {
  const m = Math.floor(seconds / 60);
  if (m < 60) return `${m} MIN`;
  return `${Math.floor(m / 60)}H ${String(m % 60).padStart(2, "0")}M`;
}

/** Staged End-screen input, kept across a "Back to session" round trip. */
interface EndDraft {
  rpe: number | null;
  bwOpen: boolean;
  bwKg: number;
  note: string;
  noteOpen: boolean;
}

interface FinishOperation {
  ownerId: string;
  sessionId: string;
  endedAtMs: number;
  patch: SessionPatch;
  skipRows: SessionSkipInsert[];
}

/**
 * What the two receipt tiles may say. Only a proof read by exact set UUID
 * (`readFinishedSessionProof`) puts a number on ON SERVER; a server-confirmed
 * zero is the one other thing that is known. Everything else is "unknown" and
 * the tile says so instead of guessing.
 */
export type EndReceipts =
  | { known: true; onServer: number; onPhone: number }
  | { known: false; reason: "checking" | "offline" | "unavailable" };

export function endReceipts({
  proof,
  confirmedEmpty,
  online,
  readSettled,
}: {
  proof: FinishedSessionProof | null;
  confirmedEmpty: boolean;
  online: boolean;
  readSettled: boolean;
}): EndReceipts {
  if (confirmedEmpty) return { known: true, onServer: 0, onPhone: 0 };
  if (proof) {
    return { known: true, onServer: proof.confirmed, onPhone: proof.unconfirmed };
  }
  if (!online) return { known: false, reason: "offline" };
  return { known: false, reason: readSettled ? "unavailable" : "checking" };
}

export function End() {
  const navigate = useNavigate();
  const unit = useUnit();
  const online = useOnline();
  const [proof, setProof] = useState<FinishedSessionProof | null>(null);
  const [proofSettled, setProofSettled] = useState(false);
  // bumps whenever the queue moves, so the tiles follow a flush that lands
  const [queueTick, setQueueTick] = useState(0);
  const [active, setActive] = useState<ActiveSession | null | undefined>(
    undefined,
  );
  const [rpe, setRpe] = useState<number | null>(null);
  const [bwOpen, setBwOpen] = useState(false);
  const [bwKg, setBwKg] = useState(80);
  const [bwPad, setBwPad] = useState(false);
  const [note, setNote] = useState("");
  const [noteOpen, setNoteOpen] = useState(false);
  const [setCount, setSetCount] = useState(0);
  /** false until the count is known to be right; gates Discard-as-primary */
  const [countKnown, setCountKnown] = useState(false);
  const [discardAttemptAt, setDiscardAttemptAt] = useState<string | null>(null);
  const [discardNotice, setDiscardNotice] = useState<string | null>(null);
  const [exercisesDone, setExercisesDone] = useState(0);
  const [exercisesTotal, setExercisesTotal] = useState(0);
  // ticks so a summary left open while writing a note stays honest
  const [now, setNow] = useState(() => Date.now());
  // the draft is persisted on unmount, but not once the session is closed
  const closedRef = useRef(false);
  /** One lock for BOTH terminal actions, End and Discard; a ref, because
   *  state is batched. Separate guards let a fast second tap queue an
   *  ended_at and a discarded_at for the same session (A-06). */
  const terminalRef = useRef<"end" | "discard" | null>(null);
  /** the same lock, for rendering disabled buttons */
  const [terminalAction, setTerminalAction] = useState<"end" | "discard" | null>(null);
  const takeTerminal = (action: "end" | "discard"): boolean => {
    if (terminalRef.current !== null) return false;
    terminalRef.current = action;
    setTerminalAction(action);
    return true;
  };
  const releaseTerminal = () => {
    terminalRef.current = null;
    setTerminalAction(null);
  };
  const discardResolvingRef = useRef<string | null>(null);
  const discardResolvedRef = useRef(false);
  const resolveDiscardRef = useRef<((attemptAt: string) => Promise<void>) | null>(null);
  const activeIdRef = useRef<string | null>(null);
  activeIdRef.current = active?.id ?? null;
  const activeOwnerRef = useRef<{ sessionId: string; ownerId: string | null } | null>(null);
  const draftRef = useRef<EndDraft | null>(null);
  draftRef.current = { rpe, bwOpen, bwKg, note, noteOpen };

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      // EVERY read here is guarded. `active === undefined` renders nothing
      // but a spinner, so an unguarded throw used to leave the finish screen
      // permanently blank with an open session and no way out of it.
      let a: ActiveSession | null | undefined;
      try {
        a = await cacheGet<ActiveSession>(cacheKeys.activeSession);
      } catch (e) {
        reportError(e, "read active session");
        a = null;
      }
      if (cancelled) return;
      if (a && activeOwnerRef.current?.sessionId !== a.id)
        activeOwnerRef.current = {
          sessionId: a.id,
          ownerId: getCurrentUserId() ?? readPersistedUserId(),
        };
      setActive(a ?? null);
      if (!a) return;

      try {
        const draft = await cacheGet<EndDraft>(cacheKeys.sessionEndDraft(a.id));
        if (!cancelled && draft) {
          setRpe(draft.rpe);
          setBwOpen(draft.bwOpen);
          setBwKg(draft.bwKg);
          setNote(draft.note);
          setNoteOpen(draft.noteOpen);
        }
      } catch (e) {
        reportError(e, "restore end-of-session draft");
      }

      let localCount = 0;
      try {
        const cached =
          (await cacheGet<SetInsert[]>(cacheKeys.sessionSets(a.id))) ?? [];
        const pending = await outbox.pendingSets(a.id);
        // pending (and re-cached server rows) can still contain sets whose
        // void hasn't flushed — the counts must match what Session shows
        const voided = new Set(
          (await cacheGet<string[]>(cacheKeys.sessionVoids(a.id))) ?? [],
        );
        const all = new Map(
          [...cached, ...pending]
            .filter((s) => !voided.has(s.id))
            .map((s) => [s.id, s]),
        );
        localCount = all.size;
        const exercisesLogged = new Set(
          [...all.values()].map((s) => s.exercise_id),
        );
        if (!cancelled) setExercisesDone(exercisesLogged.size);
        const rxCached =
          (await cacheGet<ResolvedPrescriptionRow[]>(
            cacheKeys.sessionRx(a.id),
          )) ?? [];
        const extras =
          (await cacheGet<Array<{ exercise_id: string }>>(
            cacheKeys.sessionExtras(a.id),
          )) ?? [];
        const skipMap = readSkipsCache(
          (await cacheGet<string[] | Record<string, SkipRecord>>(
            cacheKeys.sessionSkips(a.id),
          )) ?? {},
        );
        const skipped = new Set(
          Object.keys(skipMap).filter((key) => isExerciseSkipped(skipMap, key)),
        );
        // skip keys are the exercise's FIRST bracket id (grouped entries),
        // so resolve skips to exercise ids before counting
        const skippedExercises = new Set(
          rxCached.filter((r) => skipped.has(r.id)).map((r) => r.exercise_id),
        );
        const planned = new Set<string>();
        for (const r of rxCached)
          if (!skippedExercises.has(r.exercise_id)) planned.add(r.exercise_id);
        for (const e of extras)
          if (!skipped.has(`extra:${e.exercise_id}`))
            planned.add(e.exercise_id);
        for (const id of exercisesLogged) planned.add(id);
        if (!cancelled) setExercisesTotal(planned.size);
      } catch (e) {
        reportError(e, "read session summary");
      }

      // A local zero is NOT proof of an empty session — an adopted orphan
      // whose server fetch failed looks exactly like one. Only the server
      // can confirm emptiness, and only then may Discard lead.
      let server: number | null = null;
      if (localCount === 0) {
        try {
          server = await countServerSessionSets(a.id);
        } catch (e) {
          reportError(e, "confirm session is empty");
        }
      }
      if (cancelled) return;
      const verdict = resolveSessionSetCount(localCount, server);
      setSetCount(verdict.count);
      setCountKnown(verdict.authoritative);

      try {
        const lastBw = await cacheGet<number>(LAST_BW_KEY);
        if (!cancelled && lastBw) setBwKg(lastBw);
      } catch (e) {
        reportError(e, "read last bodyweight");
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    if (active === null) navigate("/", { replace: true });
  }, [active, navigate]);

  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), DURATION_TICK_MS);
    return () => clearInterval(t);
  }, []);

  useEffect(() => {
    const unsubscribe = outbox.subscribe(() => setQueueTick((n) => n + 1));
    return unsubscribe;
  }, []);

  // Receipts for the two tiles. Evidence only ever adds: a read that cannot
  // run (offline, no known owner, a failed request) leaves `proof` null and the
  // tile says it does not know.
  const activeId = active?.id ?? null;
  useEffect(() => {
    const owner = getCurrentUserId();
    if (activeId === null || !online || !owner) {
      setProof(null);
      setProofSettled(false);
      return;
    }
    let cancelled = false;
    void readFinishedSessionProof(activeId, owner).then((p) => {
      if (cancelled) return;
      setProof(p);
      setProofSettled(true);
    });
    return () => {
      cancelled = true;
    };
  }, [activeId, online, queueTick, setCount]);

  // A discard queued while offline may settle later from the global outbox
  // online/foreground retry. Keep the End screen authoritative until that
  // exact operation is accepted or refused.
  useEffect(() => {
    if (discardAttemptAt === null) return;
    const check = () => {
      const resolve = resolveDiscardRef.current;
      if (resolve) void resolve(discardAttemptAt);
    };
    const unsubscribe = outbox.subscribe(check);
    check();
    return unsubscribe;
  }, [discardAttemptAt]);

  // sRPE / bodyweight / note survive a "Back to session" round trip
  useEffect(
    () => () => {
      const id = activeIdRef.current;
      const d = draftRef.current;
      if (closedRef.current || id === null || d === null) return;
      // nothing staged, nothing to keep
      if (d.rpe === null && !d.bwOpen && !d.noteOpen && d.note === "") return;
      void cacheSet(cacheKeys.sessionEndDraft(id), d).catch((e: unknown) =>
        reportError(e, "save end-of-session draft"),
      );
    },
    [],
  );

  if (active === undefined) return <div className="screen muted">Loading…</div>;
  if (active === null) return null;

  /** One `session_skips` row per entry STILL skipped when Finish is tapped
   *  (spec: "session_skips"). An un-skip earlier in the session never
   *  reaches the network — only this snapshot does — and a session that is
   *  never finished loses its skips (accepted, see docs/decisions.md). A
   *  legacy (pre-reason) cache entry carries no exercise; resolve it from
   *  `rx`/`extras` the same way the summary above already does, or drop it
   *  rather than violate the `exercises` FK with an empty string. */
  const buildSessionSkipRows = async (sessionId: string) => {
    const skipMap = readSkipsCache(
      (await cacheGet<string[] | Record<string, SkipRecord>>(
        cacheKeys.sessionSkips(sessionId),
      )) ?? {},
    );
    const raw = Object.values(skipMap);
    if (raw.length === 0) return [];
    const rxCached =
      (await cacheGet<ResolvedPrescriptionRow[]>(
        cacheKeys.sessionRx(sessionId),
      )) ?? [];
    const extras =
      (await cacheGet<Array<{ exercise_id: string }>>(
        cacheKeys.sessionExtras(sessionId),
      )) ?? [];
    const resolved = raw
      .map((skip) => {
        if (skip.exerciseId !== "") return skip;
        const rx = rxCached.find((r) => r.id === skip.entryKey);
        // A legacy skip's entryKey IS the prescription id (the same
        // assumption the summary block above makes matching skipped
        // entries against rxCached by `r.id`), so resolving the exercise
        // from rx also resolves the prescription it was recorded against.
        if (rx)
          return { ...skip, exerciseId: rx.exercise_id, prescriptionId: rx.id };
        const extraId = skip.entryKey.startsWith("extra:")
          ? skip.entryKey.slice("extra:".length)
          : null;
        const extra = extraId
          ? extras.find((e) => e.exercise_id === extraId)
          : undefined;
        return extra ? { ...skip, exerciseId: extra.exercise_id } : null;
      })
      .filter((skip): skip is SkipRecord => skip !== null);
    return resolved.length === 0 ? [] : sessionSkipRows(sessionId, resolved);
  };

  const finishOperation = async (sessionId: string): Promise<FinishOperation> => {
    const bound = activeOwnerRef.current;
    if (bound?.sessionId === sessionId && bound.ownerId) {
      const liveOwner = getCurrentUserId();
      if (liveOwner !== null && liveOwner !== bound.ownerId)
        throw new Error("This session belongs to a different signed-in account.");
    }
    const ownerId =
      bound?.sessionId === sessionId && bound.ownerId
        ? bound.ownerId
        : getCurrentUserId() ?? readPersistedUserId() ?? "unknown";
    const key = cacheKeys.sessionFinish(ownerId, sessionId);
    const saved = await cacheGet<FinishOperation>(key);
    if (saved?.ownerId === ownerId && saved.sessionId === sessionId) return saved;
    const endedAtMs = Math.max(Date.now(), Date.parse(active.started_at) || 0);
    const operation: FinishOperation = {
      ownerId,
      sessionId,
      endedAtMs,
      patch: {
        ended_at: new Date(endedAtMs).toISOString(),
        session_rpe: rpe,
        bodyweight_kg: bwOpen ? toStoredKg(bwKg) : null,
        notes: note.trim() === "" ? null : note.trim(),
      },
      skipRows: await buildSessionSkipRows(sessionId),
    };
    // IDs and the exact close payload are durable before either write can be
    // admitted. A remount after a partial enqueue therefore replays this same
    // operation, including the same skip UUIDs.
    await cacheSet(key, operation);
    return operation;
  };

  const assertFinishOwner = (ownerId: string) => {
    const currentOwner = getCurrentUserId() ?? readPersistedUserId() ?? "unknown";
    if (currentOwner !== ownerId)
      throw new Error("This session belongs to a different or unresolved account.");
  };

  const end = async () => {
    // A ref, not state: React batches a state update, so a genuine double-tap
    // (or a tap that lands twice through a slow frame) reads the old value and
    // runs the whole close twice — two queued updates, markPlannedDayDone
    // twice, two navigations.
    if (!takeTerminal("end")) return;
    let admitted = false;
    const cleanupFence = captureSessionCleanupFence(
      activeOwnerRef.current?.ownerId ?? getCurrentUserId() ?? readPersistedUserId(),
    );
    try {
      const operation = await finishOperation(active.id);
      const { endedAtMs } = operation;
      if (operation.ownerId !== cleanupFence.ownerId || !cleanupFence.isCurrent())
        throw new Error("The signed-in account changed while ending this session.");
      // Queue skips first. If the close admission then fails, the persisted
      // snapshot lets a remount retry the same rows and their same UUIDs.
      if (operation.skipRows.length > 0) {
        assertFinishOwner(operation.ownerId);
        await outbox.enqueueBatch(
          operation.skipRows.map((payload) => ({
            kind: "insert" as const,
            table: "session_skips" as const,
            payload,
          })),
        );
      }
      assertFinishOwner(operation.ownerId);
      await outbox.enqueue({
        kind: "update",
        table: "sessions",
        id: active.id,
        // Persisted with the skip snapshot so retries enqueue the same close.
        patch: operation.patch,
      });
      admitted = true;
      // Today remounts fresh the instant we navigate and reads DONE
      // online-first (fetchWithCache tries the server before the cache).
      // enqueue() above only FIRES a flush, it doesn't wait for one — so
      // without this, Today's read could win the race against our own
      // write and come back "not done" for a session that just ended.
      // Same fix History.tsx's voidPastSet/discardSession already use:
      // wait for the queue to be walked so this is on the server before
      // anything asks the server what is live. Offline it's a no-op
      // (doFlush leaves everything queued), which is exactly why
      // markPlannedDayDone below still runs regardless. Bounded: on gym
      // wifi that hangs, a flush can take the full request timeout, and
      // Finish must never sit waiting on the network. After 1.5 s Today
      // falls back to the local done state written below.
      try {
        await Promise.race([
          outbox.flush(),
          new Promise<void>((resolve) => window.setTimeout(resolve, 1500)),
        ]);
      } catch (e) {
        // Admission succeeded. A flush failure leaves the writes queued and
        // must not tell the lifter Finish failed or create a new operation.
        if (cleanupFence.isCurrent()) reportError(e, "flush finished session");
      }
      closedRef.current = true;
      const cleaned = await cleanupClosedSessionCaches({
          fence: cleanupFence,
          sessionId: active.id,
          expectedActiveSessionId: active.id,
          disposition: "finished",
          clearActivePointer: true,
          plannedWorkoutId: active.planned_workout_id,
          ...(bwOpen ? { lastBodyweightKg: bwKg } : {}),
          ...(active.planned_workout_id
            ? {
              doneSummary: {
                setCount,
                durationSeconds: Math.max(
                  0,
                  (endedAtMs - Date.parse(active.started_at)) / 1000,
                ),
              },
            }
            : {}),
        });
      if (!cleaned) return;
      // Keep the operation as a recovery witness. The queue can be offline or
      // held for its owner; local cleanup cannot prove exact receipts for both
      // the close and every skip.
      if (!cleanupFence.isCurrent()) return;
      const afterClosePointer = await cacheGet<ActiveSession>(cacheKeys.activeSession);
      if (!cleanupFence.isCurrent() || afterClosePointer) return;
      toast(
        `Session done — ${setCount} set${setCount === 1 ? "" : "s"} logged${
          rpe !== null ? `, sRPE ${rpe}` : ""
        }`,
      );
      navigate("/", { replace: true });
    } catch (e) {
      if (admitted) {
        // All writes entered the queue. A later failure cannot relabel the
        // accepted Finish or invite a new set of skip IDs.
        closedRef.current = true;
        if (cleanupFence.isCurrent()) {
          reportError(e, "finish session cleanup");
          const pointer = await cacheGet<ActiveSession>(cacheKeys.activeSession);
          if (cleanupFence.isCurrent() && pointer?.id === active.id)
            navigate("/", { replace: true });
          else
            releaseTerminal();
        }
      } else {
        // A failure before all writes entered the queue is retryable with the
        // same saved operation snapshot.
        releaseTerminal();
        if (cleanupFence.isCurrent()) reportError(e, "end session");
      }
    } finally {
      cleanupFence.release();
    }
  };

  /** Close locally only after the discard update has left the outbox. */
  const finishDiscard = async (fence: ReturnType<typeof captureSessionCleanupFence>) => {
    if (discardResolvedRef.current) return;
    discardResolvedRef.current = true;
    closedRef.current = true;
    setDiscardAttemptAt(null);
    setDiscardNotice(null);
    const cleaned = await cleanupClosedSessionCaches({
      fence,
      sessionId: active.id,
      expectedActiveSessionId: active.id,
      disposition: "discarded",
      clearActivePointer: true,
    });
    if (!cleaned) return;
    if (!fence.isCurrent() || await cacheGet<ActiveSession>(cacheKeys.activeSession)) return;
    if (!fence.isCurrent()) return;
    toast("Session discarded");
    navigate("/", { replace: true });
  };

  const resolveDiscard = async (
    attemptAt: string,
    existingFence?: ReturnType<typeof captureSessionCleanupFence>,
  ) => {
    if (discardResolvingRef.current === attemptAt || discardResolvedRef.current)
      return;
    discardResolvingRef.current = attemptAt;
    const fence = existingFence ?? captureSessionCleanupFence(
      activeOwnerRef.current?.ownerId ?? getCurrentUserId() ?? readPersistedUserId(),
    );
    try {
      const matching = (await outbox.inspect()).find(
        (entry) =>
          entry.op !== null && entry.state !== "held" && entry.op.kind === "update" &&
          entry.op.table === "sessions" &&
          entry.op.id === active.id &&
          "discarded_at" in entry.op.patch &&
          entry.op.patch.discarded_at === attemptAt,
      );
      if (!fence.isCurrent()) return;
      if (!matching) {
        await finishDiscard(fence);
        return;
      }
      if (matching.state === "dead") {
        setDiscardAttemptAt(null);
        // The session is still open, so End has to be available again.
        releaseTerminal();
        if (/cannot discard a session that contains sets/i.test(matching.last_error ?? "")) {
          const message =
            "A set from another device reached this session first. The workout is staying in your history, so end the session instead.";
          setDiscardNotice(message);
          toast(message, "error");
          reportError(new Error(matching.last_error ?? message), "discard session", {
            toast: false,
          });
        } else {
          const message =
            "The server refused this discard. The session is still open; check Sync status for details.";
          setDiscardNotice(message);
          reportError(new Error(matching.last_error ?? message), "discard session");
        }
        return;
      }
      setDiscardNotice(
        "Discard is waiting to sync. The session stays open until the server confirms it.",
      );
    } catch (e) {
      reportError(e, "check discard status");
    } finally {
      if (discardResolvingRef.current === attemptAt)
        discardResolvingRef.current = null;
      fence.release();
    }
  };
  resolveDiscardRef.current = resolveDiscard;

  /** Soft delete an accidental, server-confirmed empty session. */
  const discard = async () => {
    if (!takeTerminal("discard")) return;
    const fence = captureSessionCleanupFence(
      activeOwnerRef.current?.ownerId ?? getCurrentUserId() ?? readPersistedUserId(),
    );
    const attemptedAt = new Date().toISOString();
    try {
      if (!fence.isCurrent()) throw new Error("The signed-in account is not confirmed for this session.");
      await outbox.enqueue({
        kind: "update",
        table: "sessions",
        id: active.id,
        patch: { discarded_at: attemptedAt },
      });
      setDiscardNotice(null);
      setDiscardAttemptAt(attemptedAt);
      await outbox.flush();
      await resolveDiscard(attemptedAt, fence);
    } catch (e) {
      setDiscardAttemptAt(null);
      releaseTerminal();
      if (fence.isCurrent()) reportError(e, "discard session");
      fence.release();
    }
  };

  const addChip = (chip: string) => {
    setNote((n) => (n.trim() === "" ? chip : `${n.trimEnd()}. ${chip}`));
  };

  // ONLY a server-confirmed zero may lead with Discard
  const confirmedEmpty = countKnown && setCount === 0;

  /** Wall-clock length of the session so far — `started_at` to now, which is
   *  what `ended_at` is about to be. Suppressed when the arithmetic can't be
   *  trusted (a clock change, a corrupt cache) rather than shown wrong; the
   *  overnight sweep bounds a real session to one local day. */
  const startedMs = Date.parse(active.started_at);
  const elapsedSeconds = Number.isFinite(startedMs)
    ? (now - startedMs) / 1000
    : Number.NaN;
  const duration =
    Number.isFinite(elapsedSeconds) &&
    elapsedSeconds >= 0 &&
    elapsedSeconds < 24 * 3600
      ? formatDuration(elapsedSeconds)
      : null;

  const bwSub = formatStoredTwin(bwKg, unit);

  const bwPadReq: PadRequest | null = bwPad
    ? {
        label: `BODYWEIGHT · ${unit.toUpperCase()}`,
        action: "SET WEIGHT",
        initial: formatLoad(bwKg, unit),
        allowDecimal: true,
        onCommit: (v) => {
          const kg = Math.min(MAX_BODYWEIGHT_KG, Math.max(1, fromDisplay(v, unit)));
          setBwKg(toStoredKg(kg));
          setBwPad(false);
        },
        onCancel: () => setBwPad(false),
      }
    : null;

  const receipts = endReceipts({
    proof,
    confirmedEmpty,
    online,
    readSettled: proofSettled,
  });
  const unknownCopy = (r: Extract<EndReceipts, { known: false }>): string =>
    r.reason === "checking"
      ? "checking…"
      : r.reason === "offline"
        ? "offline, can’t check"
        : "can’t confirm yet";

  return (
    <div className="screen end-screen">
      <h1 className="end-title">That’s the session.</h1>
      {/* the exercise breakdown is device-local; when the set count came from
          the server instead (cold cache) there is no breakdown to show, and
          "0 OF 7 EXERCISES" next to "3 SETS LOGGED" would just be wrong */}
      <section className="end-summary-block" aria-label="Session summary">
        <p className="end-summary">
          {duration !== null && `${duration} · `}
          {countKnown
            ? `${setCount} ${setCount === 1 ? "SET" : "SETS"} LOGGED`
            : "SET COUNT UNKNOWN OFFLINE"}
          {exercisesDone > 0 &&
            ` · ${exercisesDone} OF ${Math.max(
              exercisesTotal,
              exercisesDone,
            )} EXERCISES`}
        </p>
      </section>

      {/* Receipts, not hopes: ON SERVER counts only sets the server returned
          by exact UUID. Anything unconfirmed is ON PHONE, and when the read
          itself cannot be made the tile says so. */}
      <section className="end-tiles" aria-label="Where this session’s sets are">
        <div className="end-tile end-tile-server">
          <span className="end-tile-label">✓ ON SERVER</span>
          <span className="end-tile-value">
            {receipts.known ? receipts.onServer : "—"}
          </span>
          {!receipts.known && (
            <span className="end-tile-note" role="status">
              {unknownCopy(receipts)}
            </span>
          )}
        </div>
        <div className="end-tile end-tile-phone">
          <span className="end-tile-label">◐ ON PHONE</span>
          <span className="end-tile-value">
            {receipts.known ? receipts.onPhone : "—"}
          </span>
          {!receipts.known && (
            <span className="end-tile-note">
              {receipts.reason === "checking" ? "checking…" : "not confirmed"}
            </span>
          )}
        </div>
      </section>

      <section className="end-block" aria-labelledby="end-rpe-label">
        <div id="end-rpe-label" className="end-question">
          How hard was it overall?
        </div>
        <div className="rpe-grid">
          {SESSION_RPE_CHOICES.map((n) => (
            <button
              key={n}
              type="button"
              className={`seg-btn rpe-btn ${rpe === n ? "seg-on" : ""}`}
              aria-pressed={rpe === n}
              onClick={() => setRpe(rpe === n ? null : n)}
            >
              {n}
            </button>
          ))}
        </div>
      </section>

      <div className="end-add-row">
        {bwOpen ? (
          <section className="end-bw" aria-label="Bodyweight">
            <div className="end-bw-head">
              <span className="end-question">Bodyweight · {unit}</span>
              <span className="section-meta">{bwSub}</span>
            </div>
            <Stepper
              label="bodyweight"
              inline
              display={formatLoad(bwKg, unit)}
              onTapValue={() => setBwPad(true)}
              value={bwKg}
              min={1}
              max={MAX_BODYWEIGHT_KG}
              onChange={setBwKg}
              steps={[
                { label: "−", delta: -stepKg(unit, true) },
                { label: "+", delta: stepKg(unit, true) },
              ]}
            />
          </section>
        ) : (
          <button
            type="button"
            className="end-add-btn"
            onClick={() => setBwOpen(true)}
          >
            + Bodyweight
          </button>
        )}
        {!noteOpen && (
          <button
            type="button"
            className="end-add-btn"
            onClick={() => setNoteOpen(true)}
          >
            + Note
          </button>
        )}
      </div>
      {noteOpen && (
        <section className="end-block" aria-label="Note">
          <textarea
            className="input note-input"
            placeholder="How did it go?"
            aria-label="Session note"
            rows={3}
            autoFocus
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          <div className="chip-row">
            {NOTE_CHIPS.map((c) => (
              <button
                key={c}
                type="button"
                className="chip"
                onClick={() => addChip(c)}
              >
                {c}
              </button>
            ))}
          </div>
        </section>
      )}

      {confirmedEmpty ? (
        <>
          <div className="end-note">
            The server confirms nothing was logged. Discard it, or end it and
            count the day as done.
          </div>
          {/* an accidental start must not mark the planned day DONE — with
              nothing logged AND the server agreeing, discard is the honest
              default. An UNCONFIRMED zero never gets here. */}
          <button
            type="button"
            className="btn btn-primary btn-block"
            onClick={() => void discard()}
            disabled={terminalAction !== null || discardAttemptAt !== null}
          >
            {discardAttemptAt === null ? "Discard empty session" : "Discard waiting for sync…"}
          </button>
          <button
            type="button"
            className="btn btn-ghost btn-block"
            onClick={() => void end()}
            disabled={terminalAction !== null || discardAttemptAt !== null}
          >
            End anyway (counts as done)
          </button>
        </>
      ) : (
        <button
          type="button"
          className="btn btn-primary btn-block"
          onClick={() => void end()}
        >
          End session
        </button>
      )}
      {discardNotice !== null && (
        <div className="microcopy" role="status">
          {discardNotice}
          {discardAttemptAt !== null && (
            <button
              type="button"
              className="btn btn-secondary btn-block"
              onClick={() => {
                const fence = captureSessionCleanupFence(
                  activeOwnerRef.current?.ownerId ?? getCurrentUserId() ?? readPersistedUserId(),
                );
                void outbox.flush()
                  .then(() => resolveDiscard(discardAttemptAt, fence))
                  .catch((e: unknown) => reportError(e, "check discard status"))
                  .finally(() => fence.release());
              }}
            >
              Check discard sync
            </button>
          )}
        </div>
      )}
      {!countKnown ? (
        <div className="microcopy">
          Couldn’t reach the server to check this session’s sets, so nothing
          here is offered as empty. Ending is safe. Discard is available only
          when the server confirms there are no sets.
        </div>
      ) : setCount > 0 ? (
        <div className="microcopy">
          Sets still on this phone keep sending after you end.
        </div>
      ) : null}
      <button
        type="button"
        className="btn btn-ghost btn-block"
        aria-label="Back to session"
        onClick={() => navigate("/session")}
        disabled={discardAttemptAt !== null}
      >
        ‹ Back
      </button>


      {bwPadReq && <NumberPad req={bwPadReq} />}
    </div>
  );
}
