// The coach: a chat that can read the log and change the plan.
//
// Held to the same shape as the rest of the app rather than a generic chat
// widget. Two decisions worth knowing:
//
// HISTORY IS DEVICE-LOCAL. Conversations live in this browser and nowhere
// else. There is no server table of what someone asked their coach, which
// means a shared phone shares a thread and a new phone starts empty — the same
// trade the settings registry already makes, and the right one for the most
// personal thing in the app.
//
// A TURN IN FLIGHT CAN BE ABANDONED. Someone mid-session will start their next
// set halfway through an answer. Closing the sheet leaves the request running
// and keeps whatever arrived, because the tokens are already spent either way.
import { useEffect, useRef, useState } from "react";
import { Sheet } from "./Sheet";
import { Markdown } from "./Markdown";
import {
  ACCEPTED_FILES,
  askCoach,
  getCoachSpend,
  newTurnId,
  pollForAnswer,
  readAttachment,
  rewindForRetry,
  type CoachAttachment,
  type CoachSpend,
  type CoachTurn,
} from "../lib/coach";
import { reportError, toast } from "../lib/errors";
import { COACH_THREAD_KEY, cacheGet, cacheKeys } from "../lib/db";
import { coachWriteDomainsForTool, notifyCoachDataChanged } from "../lib/coachChanges";
import { outbox } from "../lib/sync";
import { useOutboxStatus } from "../hooks/useOutboxStatus";
import type { ActiveSession } from "../lib/types";
import { useNavigate } from "react-router-dom";

/**
 * Sets logged in this device's open session that are still in the outbox
 * (waiting or failed). The coach builds its picture of today from the
 * database, on the server, so these are not in it until they land, and the
 * sheet says so rather than letting "I can see your log" overclaim (ST-184,
 * audit E-6). Re-counted whenever the queue moves. Best effort: a failed read
 * shows no line, which is the state before this existed.
 */
function useUnsentSessionSets(): number {
  const status = useOutboxStatus();
  const [count, setCount] = useState(0);
  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const active = await cacheGet<ActiveSession>(cacheKeys.activeSession);
      const sets = active?.id ? await outbox.pendingSets(active.id) : [];
      if (!cancelled) setCount(sets.length);
    })().catch((e: unknown) => {
      if (!cancelled) setCount(0);
      reportError(e, "count unsent sets for the coach", { toast: false });
    });
    return () => {
      cancelled = true;
    };
  }, [status.pending, status.dead, status.held]);
  return count;
}

/** The thread key lives in lib/db.ts, beside the cache-clearing path that has
 *  to drop it. It used to be declared here and cleared nowhere: signing out
 *  and handing the phone over left the previous person's questions, and the
 *  coach's answers about their training, on screen for the next one. */
const HISTORY_KEY = COACH_THREAD_KEY;
/** Enough for a session's worth of back-and-forth; the API bills the whole
 *  thread every turn, so an unbounded one gets expensive quietly. */
const MAX_TURNS = 24;

interface Msg extends CoachTurn {
  /** set while this assistant turn is still being written */
  streaming?: boolean;
  tool?: string | null;
  /** adaptive thinking is running and no text has arrived yet */
  thinking?: boolean;
  /** the id this turn was asked under, so an answer this device did not stay
   *  connected for can be fetched back */
  turnId?: string;
  recoverable?: boolean;
  historyOmitted?: number;
}

function loadThread(): Msg[] {
  try {
    const raw = localStorage.getItem(HISTORY_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw) as Msg[];
    return Array.isArray(parsed) ? parsed.slice(-MAX_TURNS) : [];
  } catch {
    return [];
  }
}

function saveThread(msgs: Msg[]): void {
  try {
    // Attachments are stripped before storing: a few photos would blow the
    // 5 MB localStorage budget and take the settings envelope with them.
    const light = msgs.slice(-MAX_TURNS).map((m) => ({
      role: m.role,
      text: m.text,
      ...(m.turnId ? { turnId: m.turnId } : {}),
      // Kept deliberately: on reopen this is how the app knows an answer was
      // still being written when the phone locked, and goes to fetch it.
      ...(m.streaming ? { streaming: true } : {}),
      ...(m.recoverable ? { recoverable: true } : {}),
      ...(m.historyOmitted ? { historyOmitted: m.historyOmitted } : {}),
      ...(m.attachments?.length
        ? { attachments: m.attachments.map((a) => ({ ...a, data: "" })) }
        : {}),
    }));
    localStorage.setItem(HISTORY_KEY, JSON.stringify(light));
  } catch {
    // a full quota must not break the conversation in progress
  }
}

interface CoachSheetProps {
  onClose: () => void;
  /** A first turn to send the moment the sheet opens — the review after a
   *  finished session arrives this way (lib/review.ts). It is appended to the
   *  existing thread rather than starting a new one: the coach's earlier
   *  answers about this training are context a review benefits from, and
   *  MAX_TURNS bounds what the API is billed for either way. */
  prefill?: string;
  /** Unsent composition owned by the shell so it survives route changes. */
  compose?: CoachCompose;
  onComposeChange?: (next: CoachCompose) => void;
}

export interface CoachCompose {
  draft: string;
  attachments: CoachAttachment[];
}

export function CoachSheet({ onClose, prefill, compose, onComposeChange }: CoachSheetProps) {
  const navigate = useNavigate();
  const [msgs, setMsgs] = useState<Msg[]>(loadThread);
  const [draft, setDraft] = useState(compose?.draft ?? "");
  const [files, setFiles] = useState<CoachAttachment[]>(compose?.attachments ?? []);
  const composeRef = useRef<CoachCompose>({
    draft: compose?.draft ?? "",
    attachments: compose?.attachments ?? [],
  });
  const [busy, setBusy] = useState(false);
  const [liveStatus, setLiveStatus] = useState("");
  const [spend, setSpend] = useState<CoachSpend | null>(null);
  const unsentSets = useUnsentSessionSets();
  const abort = useRef<AbortController | null>(null);
  const generation = useRef(0);
  const recoveryGeneration = useRef(0);
  const activeTurn = useRef<string | null>(null);
  const planWrite = useRef(false);
  const [planReady, setPlanReady] = useState(false);
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const endRef = useRef<HTMLDivElement>(null);

  const publishCompose = (next: CoachCompose) => {
    composeRef.current = next;
    setDraft(next.draft);
    setFiles(next.attachments);
    onComposeChange?.(next);
  };
  const changeDraft = (next: string) =>
    publishCompose({ ...composeRef.current, draft: next });
  const changeFiles = (next: CoachAttachment[]) =>
    publishCompose({ ...composeRef.current, attachments: next });

  useEffect(() => () => {
    ++generation.current;
    ++recoveryGeneration.current;
    activeTurn.current = null;
    abort.current?.abort();
    abort.current = null;
  }, []);

  // Follow the stream only when already at the bottom. Scrolling someone back
  // down while they are reading an earlier answer is the single most annoying
  // thing a chat can do, and it happens on every token.
  const threadRef = useRef<HTMLDivElement>(null);
  const pinned = useRef(true);
  useEffect(() => {
    const el = threadRef.current;
    if (el === null) return;
    const onScroll = () => {
      pinned.current = el.scrollHeight - el.scrollTop - el.clientHeight < 48;
    };
    el.addEventListener("scroll", onScroll, { passive: true });
    return () => el.removeEventListener("scroll", onScroll);
  }, []);
  useEffect(() => {
    if (pinned.current) endRef.current?.scrollIntoView({ block: "end" });
  }, [msgs]);

  // The keyboard halves the thread. Without this the last answer scrolls out
  // of view the moment someone taps the box to reply to it.
  useEffect(() => {
    const vv = window.visualViewport;
    if (!vv) return;
    const onResize = () => {
      if (pinned.current) endRef.current?.scrollIntoView({ block: "end" });
    };
    vv.addEventListener("resize", onResize);
    return () => vv.removeEventListener("resize", onResize);
  }, []);

  // An answer this device was not connected for. The phone locks mid-answer,
  // or the app is closed; the function finishes the turn regardless and stores
  // it. On reopen, go and get what was missed rather than leaving a truncated
  // reply on screen with no way to tell it is truncated.
  useEffect(() => {
    const last = msgs[msgs.length - 1];
    if (!last?.streaming || !last.turnId || busy) return;
    let cancelled = false;
    const recovering = last.turnId;
    void pollForAnswer(recovering, { isCancelled: () => cancelled }).then(
      (outcome) => {
        if (cancelled) return;
        setMsgs((prev) =>
          prev.map((m) => {
            // Matched by turn id, not by position: the poll can take ~24 s,
            // Ask stays enabled meanwhile, and a question sent in that window
            // puts its own placeholder last. Patching "the last row" wrote
            // the old answer into the new turn while it was still streaming.
            if (m.turnId !== recovering) return m;
            if (outcome.kind === "answer")
              return {
                ...m,
                streaming: false,
                recoverable: false,
                tool: null,
                thinking: false,
                text: outcome.text,
              };
            // Not answered yet, or we could not ask. Neither is "interrupted":
            // the server may still be writing it, and "ask again" would bill
            // the same question twice. Leave the turn recoverable (streaming
            // stays set, so the next open looks again) and say what is known.
            return {
              ...m,
              recoverable: true,
              tool: null,
              thinking: false,
              text:
                m.text ||
                (outcome.kind === "unknown"
                  ? "(Couldn't check whether this answer finished. Close and reopen the coach to look again.)"
                  : "(This answer is taking longer than usual. Close and reopen the coach to look again.)"),
            };
          }),
        );
      },
    );
    return () => {
      cancelled = true;
    };
    // Runs once per sheet open; msgs is intentionally not a dependency or the
    // recovery would re-fire on every streamed chunk.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => saveThread(msgs), [msgs]);

  // What this has cost. Shown rather than merely recorded: the person asking
  // is not the person paying, and a number nobody sees is a number nobody
  // acts on. Refreshed when a turn finishes, not on every streamed chunk.
  useEffect(() => {
    if (busy) return;
    void getCoachSpend().then(setSpend);
  }, [busy]);

  // Grow with the text rather than making someone write a paragraph through a
  // two-line slot. Capped so the thread above never disappears entirely.
  useEffect(() => {
    const el = inputRef.current;
    if (el === null) return;
    el.style.height = "auto";
    el.style.height = `${Math.min(el.scrollHeight, 160)}px`;
  }, [draft]);

  const pick = async (list: FileList | null) => {
    if (!list) return;
    const next: CoachAttachment[] = [];
    for (const f of Array.from(list)) {
      try {
        const a = await readAttachment(f);
        if (a) next.push(a);
        else
          toast(
            `Can't read ${f.name} — try a photo, PDF, CSV or text file`,
            "error",
          );
      } catch (e) {
        reportError(e, "read file");
      }
    }
    changeFiles([...composeRef.current.attachments, ...next]);
  };

  /** Send `text` with `attachments` as the lifter's turn. The compose box
   *  calls this with the draft; a prefilled opening calls it directly. */
  const sendTurn = (
    text: string,
    attachments: CoachAttachment[],
    options: { preserveCompose?: boolean } = {},
  ) => {
    if ((!text && attachments.length === 0) || busy) return;

    const mine: Msg = {
      role: "user",
      text: text || "(see attached)",
      ...(attachments.length ? { attachments } : {}),
    };
    // The placeholder assistant turn goes in immediately so the thread never
    // looks like it swallowed the question.
    const turnId = newTurnId();
    const requestGeneration = ++generation.current;
    activeTurn.current = turnId;
    const history = [...msgs, mine];
    setMsgs([
      ...history,
      { role: "assistant", text: "", streaming: true, turnId },
    ]);
    if (!options.preserveCompose) publishCompose({ draft: "", attachments: [] });
    setBusy(true);
    setLiveStatus("Generating answer");
    planWrite.current = false;
    setPlanReady(false);

    const ctrl = new AbortController();
    abort.current = ctrl;

    const isCurrent = () =>
      generation.current === requestGeneration && activeTurn.current === turnId;
    const patchTurn = (fn: (m: Msg) => Msg) => {
      if (!isCurrent()) return;
      setMsgs((prev) => prev.map((m) => m.turnId === turnId ? fn(m) : m));
    };

    void askCoach(
      history.map(({ role, text: t, attachments }) => ({
        role,
        text: t,
        ...(attachments?.length ? { attachments } : {}),
      })),
      {
        onText: (chunk) =>
          patchTurn((m) => ({
            ...m,
            text: m.text + chunk,
            tool: null,
            thinking: false,
          })),
        onThinking: () => {
          if (!isCurrent()) return;
          setLiveStatus("Thinking through your question");
          patchTurn((m) => ({ ...m, thinking: true }));
        },
        onTool: (name) => {
          if (!isCurrent()) return;
          setLiveStatus(`Checking your ${label(name)}`);
          patchTurn((m) => ({ ...m, tool: name, thinking: false }));
        },
        onToolResult: (name, isError) => {
          if (!isCurrent() || isError) return;
          const domains = coachWriteDomainsForTool(name);
          if (domains.length === 0) return;
          if (domains.includes("program")) planWrite.current = true;
          void notifyCoachDataChanged(domains, window, isCurrent).catch((e: unknown) =>
            reportError(e, "refresh coach-written data"),
          );
        },
        onHistoryTrimmed: (history) =>
          patchTurn((m) => ({ ...m, historyOmitted: history.omitted_pairs })),
        onDone: () => {
          if (!isCurrent()) return;
          patchTurn((m) => ({
            ...m,
            streaming: false,
            recoverable: false,
            tool: null,
            thinking: false,
          }));
          if (planWrite.current) {
            setPlanReady(true);
          }
          setLiveStatus("Answer complete");
          activeTurn.current = null;
          setBusy(false);
        },
        onError: (message) => {
          if (!isCurrent()) return;
          patchTurn((m) => ({
            ...m,
            streaming: false,
            recoverable: false,
            tool: null,
            thinking: false,
            text: m.text ? `${m.text}\n\n(${message})` : message,
          }));
          setLiveStatus("The coach couldn't finish that answer");
          activeTurn.current = null;
          setBusy(false);
        },
        onInterrupted: () => {
          if (!isCurrent()) return;
          patchTurn((m) => ({ ...m, streaming: true, recoverable: true }));
          setLiveStatus("Answer interrupted. You can fetch the completed answer.");
          activeTurn.current = null;
          setBusy(false);
        },
      },
      ctrl.signal,
      turnId,
    );
  };

  const send = () => sendTurn(draft.trim(), files);

  // The prefilled opening, once. A ref rather than an effect dependency on
  // `prefill`: the dock passes the same string for as long as the sheet is
  // open, and re-sending it on every render would be a review per keystroke.
  // Skipped when a turn is already in flight (the recovery effect above may
  // be fetching an interrupted answer) — the text is left in the box instead,
  // so nothing asked for is lost.
  const prefillSent = useRef(false);
  useEffect(() => {
    if (prefillSent.current || !prefill) return;
    prefillSent.current = true;
    const last = msgs[msgs.length - 1];
    if (busy || last?.streaming) return;
    sendTurn(prefill, [], { preserveCompose: true });
    // Once, on open. sendTurn closes over the thread at that moment, which is
    // exactly the thread the review should be appended to.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  /** Stop mid-answer. The tokens are spent either way, so whatever arrived
   *  is kept rather than thrown away — and the server finishes and records the
   *  turn regardless, so the full text is recoverable. */
  const stop = () => {
    const stoppedTurn = activeTurn.current;
    ++generation.current;
    activeTurn.current = null;
    abort.current?.abort();
    setBusy(false);
    setLiveStatus("Answer stopped. You can fetch the completed answer.");
    setMsgs((prev) =>
      prev.map((m) =>
        m.turnId === stoppedTurn
          ? {
              ...m,
              streaming: true,
              recoverable: true,
              tool: null,
              thinking: false,
              text: m.text || "(stopped)",
            }
          : m,
      ),
    );
  };

  const fetchCompleted = async (turnId: string) => {
    const lookupGeneration = ++recoveryGeneration.current;
    setLiveStatus("Fetching completed answer");
    const outcome = await pollForAnswer(turnId);
    if (recoveryGeneration.current !== lookupGeneration) return;
    setMsgs((prev) => prev.map((m) => {
      if (m.turnId !== turnId) return m;
      if (outcome.kind === "answer")
        return { ...m, text: outcome.text, streaming: false, recoverable: false, tool: null, thinking: false };
      return { ...m, recoverable: true };
    }));
    setLiveStatus(outcome.kind === "answer"
      ? "Answer complete"
      : outcome.kind === "pending"
        ? "Answer is still being prepared. Fetch it again in a moment."
        : "Could not check this answer. Try fetching it again.");
  };

  const discardRecoverable = (turnId: string) => {
    ++recoveryGeneration.current;
    setMsgs((prev) => {
      const answerIndex = prev.findIndex((m) => m.turnId === turnId);
      if (answerIndex < 0) return prev;
      const questionIndex = answerIndex - 1;
      return prev.filter((_, index) => index !== answerIndex && index !== questionIndex);
    });
    setLiveStatus("Interrupted answer discarded");
  };

  /** Ask the last question again: the failed answer AND the question leave the
   *  thread and the question goes back in the box, so Ask sends it once. */
  const retry = () => {
    if (busy) return;
    const back = rewindForRetry(msgs);
    if (!back) return;
    setMsgs(back.thread);
    publishCompose({ draft: back.draft, attachments: back.attachments });
    if (back.droppedFiles.length > 0)
      toast(
        `Re-attach ${back.droppedFiles.join(", ")} — files aren't kept after a reload`,
        "error",
      );
  };

  const clear = () => {
    abort.current?.abort();
    ++generation.current;
    ++recoveryGeneration.current;
    activeTurn.current = null;
    setMsgs([]);
    setBusy(false);
    try {
      localStorage.removeItem(HISTORY_KEY);
    } catch {
      // nothing to do; the in-memory thread is already gone
    }
  };

  return (
    <Sheet
      title="Coach"
      onClose={onClose}
      tall
      className="coach-sheet"
      headRight={
        msgs.length > 0 ? (
          <button type="button" className="sheet-head-action" onClick={clear}>
            NEW
          </button>
        ) : undefined
      }
    >
      <div className="coach-thread" ref={threadRef}>
        <div className="sr-only" role="status" aria-live="polite" aria-atomic="true">{liveStatus}</div>
        {msgs.length === 0 && (
          <>
            <div className="microcopy">
              Ask about your training. I can see your log and your plan, and I
              can change what’s scheduled. Send a photo for a form check, or a
              spreadsheet or PDF from another app.
            </div>
            {/* A blank box is a hard thing to start from, and these double as
                a statement of what it can actually do. */}
            <div className="coach-starters">
              {[
                "How did my last session go?",
                "What should I do today?",
                "Am I making progress on squat?",
                "This felt heavy — should I back off?",
              ].map((q) => (
                <button
                  key={q}
                  type="button"
                  className="chip"
                    onClick={() => changeDraft(q)}
                >
                  {q}
                </button>
              ))}
            </div>
          </>
        )}

        {msgs.map((m, i) => (
          <div key={i} className={`coach-msg coach-msg-${m.role}`}>
            {m.attachments && m.attachments.length > 0 && (
              <div className="coach-files">
                {m.attachments.map((a, j) => (
                  <span key={j} className="chip">
                    {a.name}
                  </span>
                ))}
              </div>
            )}
            {/* The lifter's own turns are plain text they typed; only the
                coach writes markdown. Rendering both through the parser would
                turn a question containing an asterisk into formatting. */}
            {m.role === "assistant" ? (
              <Markdown source={m.text} />
            ) : (
              <div className="coach-text">{m.text}</div>
            )}
            {m.role === "assistant" && m.historyOmitted && (
              <p className="coach-status">Some earlier conversation was left out. Restate anything the coach needs from it.</p>
            )}
            {m.role === "assistant" && !m.streaming && m.text.length > 0 && (
              <div className="coach-msg-actions">
                <button
                  type="button"
                  className="coach-msg-action"
                  onClick={() => {
                    void navigator.clipboard
                      ?.writeText(m.text)
                      .then(() => toast("Copied"))
                      .catch(() => toast("Couldn't copy", "error"));
                  }}
                >
                  Copy
                </button>
                {i === msgs.length - 1 && (
                  <button
                    type="button"
                    className="coach-msg-action"
                    onClick={retry}
                  >
                    Ask again
                  </button>
                )}
              </div>
            )}
            {m.streaming && !m.recoverable && (
              <div className="coach-status">
                {m.tool
                  ? `checking your ${label(m.tool)}…`
                  : m.thinking
                    ? "thinking it through…"
                    : "…"}
              </div>
            )}
            {m.recoverable && m.turnId && (
              <div className="coach-msg-actions">
                <button type="button" className="coach-msg-action" onClick={() => void fetchCompleted(m.turnId!)}>Fetch completed answer</button>
                <button type="button" className="coach-msg-action" onClick={() => discardRecoverable(m.turnId!)}>Discard interrupted turn</button>
              </div>
            )}
          </div>
        ))}
        <div ref={endRef} />
      </div>

      {files.length > 0 && (
        <div className="coach-files">
          {files.map((a, i) => (
            <button
              key={i}
              type="button"
              className="chip chip-on"
              aria-label={`remove ${a.name}`}
              onClick={() => changeFiles(composeRef.current.attachments.filter((_, j) => j !== i))}
            >
              {a.name} ✕
            </button>
          ))}
        </div>
      )}

      {unsentSets > 0 && (
        <p className="coach-status">
          {unsentSets === 1
            ? "1 set from this session hasn’t reached the server yet, so the coach can’t see it."
            : `${unsentSets} sets from this session haven’t reached the server yet, so the coach can’t see them.`}
        </p>
      )}

      {/* The textarea gets the full width on its own row; the controls sit
          under it. Side by side, a 44px attach button and an "Ask" button left
          the input at 213px of a 375px screen, wrapping every four words. */}
      {spend !== null && spend.costMonth > 0 && (
        <div className="coach-spend">
          {spend.turnsToday} today · ${spend.costToday.toFixed(2)} today · $
          {spend.costMonth.toFixed(2)} this month
        </div>
      )}

      {planReady && (
        <button
          type="button"
          className="btn btn-primary btn-block"
          onClick={() => {
            onClose();
            navigate("/");
          }}
        >
          Go to today’s workout
        </button>
      )}

      <div className="coach-compose">
        <textarea
          ref={inputRef}
          className="input coach-input"
          rows={3}
          aria-label="Message to your coach"
          placeholder="Squat felt heavy today — should I drop the last set?"
          value={draft}
          onChange={(e) => changeDraft(e.target.value)}
          onKeyDown={(e) => {
            // Enter inserts a newline on a phone, where it is the only way to
            // get one. Cmd/Ctrl+Enter sends, for anyone on a keyboard.
            if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) send();
          }}
        />
        <div className="coach-actions">
          <label className="btn btn-ghost coach-attach">
            <span aria-hidden="true">＋ Photo or file</span>
            <span className="sr-only">attach a photo or file</span>
            <input
              type="file"
              multiple
              accept={ACCEPTED_FILES}
              onChange={(e) => {
                void pick(e.target.files);
                e.target.value = "";
              }}
            />
          </label>
          {busy ? (
            <button
              type="button"
              className="btn btn-outline-ink coach-send"
              onClick={stop}
            >
              Stop
            </button>
          ) : (
            <button
              type="button"
              className="btn btn-primary coach-send"
              disabled={draft.trim() === "" && files.length === 0}
              onClick={send}
            >
              Ask
            </button>
          )}
        </div>
      </div>
    </Sheet>
  );
}

/** Tool names are snake_case internals; say them the way a person would. */
function label(tool: string): string {
  if (tool.includes("program")) return "plan";
  if (tool.includes("session")) return "recent sessions";
  if (tool.includes("history") || tool.includes("lift")) return "history";
  if (tool.includes("exercise")) return "exercise library";
  if (tool.includes("goal")) return "goals";
  return "log";
}
