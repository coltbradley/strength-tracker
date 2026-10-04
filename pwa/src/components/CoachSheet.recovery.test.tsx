// @vitest-environment jsdom
// A reopened sheet polls for an answer it was not connected for (up to ~24 s).
// Ask stays enabled meanwhile, so a new question can land first; the recovered
// answer must go to ITS turn, never onto the new placeholder that is now last.

import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

let resolvePoll: (v: { kind: "answer"; text: string } | { kind: "pending" } | { kind: "unknown" }) => void = () => {};

vi.mock("../lib/coach", async (orig) => {
  const real = await orig<typeof import("../lib/coach")>();
  return {
    ...real,
    askCoach: vi.fn(() => new Promise(() => {})),
    getCoachSpend: vi.fn(() => Promise.resolve(null)),
    newTurnId: vi.fn(() => "turn-new"),
    pollForAnswer: vi.fn(
      () =>
        new Promise((r) => {
          resolvePoll = r;
        }),
    ),
  };
});
vi.mock("../lib/errors", () => ({ reportError: vi.fn(), toast: vi.fn() }));
const coachChangeMocks = vi.hoisted(() => ({ publish: vi.fn().mockResolvedValue(undefined) }));
vi.mock("../lib/coachChanges", async (orig) => ({
  ...(await orig<typeof import("../lib/coachChanges")>()),
  notifyCoachDataChanged: coachChangeMocks.publish,
}));

import { CoachSheet } from "./CoachSheet";
import { COACH_THREAD_KEY } from "../lib/db";
import { askCoach, pollForAnswer } from "../lib/coach";

describe("CoachSheet recovery", () => {
  afterEach(() => cleanup());
  beforeEach(() => {
    // jsdom has no layout; the sheet scrolls its last message into view.
    Element.prototype.scrollIntoView = vi.fn();
    localStorage.clear();
    vi.clearAllMocks();
    localStorage.setItem(
      COACH_THREAD_KEY,
      JSON.stringify([
        { role: "user", text: "old question" },
        { role: "assistant", text: "", turnId: "turn-old", streaming: true },
      ]),
    );
  });

  it("keeps a visible omission notice on its own answer after reopen", async () => {
    localStorage.setItem(COACH_THREAD_KEY, "[]");
    const view = render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "question" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const events = vi.mocked(askCoach).mock.calls.at(-1)![1];
    act(() => {
      events.onHistoryTrimmed?.({ included_pairs: 1, omitted_pairs: 19, omitted_bytes: 700000 });
      events.onText("Answer");
      events.onDone();
    });
    expect(screen.getByText(/Some earlier conversation was left out/)).toBeTruthy();
    const saved = JSON.parse(localStorage.getItem(COACH_THREAD_KEY)!);
    expect(saved.find((m: { turnId?: string }) => m.turnId === "turn-new").historyOmitted).toBe(19);
    view.unmount();
    render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    expect(screen.getByText(/Some earlier conversation was left out/)).toBeTruthy();
  });

  it("FINAL-1: a recovered answer patches its own turn, not a newer one", async () => {
    render(
      <MemoryRouter>
        <CoachSheet onClose={() => {}} />
      </MemoryRouter>,
    );
    fireEvent.change(screen.getByLabelText("Message to your coach"), {
      target: { value: "new question" },
    });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));

    await act(async () => {
      resolvePoll({ kind: "answer", text: "OLD ANSWER" });
    });

    const saved = JSON.parse(localStorage.getItem(COACH_THREAD_KEY) ?? "[]");
    const old = saved.find((m: { turnId?: string }) => m.turnId === "turn-old");
    const fresh = saved.find((m: { turnId?: string }) => m.turnId === "turn-new");
    expect(old.text).toBe("OLD ANSWER");
    expect(old.streaming).toBeUndefined();
    expect(fresh.text).not.toContain("OLD ANSWER");
    expect(fresh.streaming).toBe(true);
  });

  it("ignores a stopped turn's late text, tool and done events after a new turn starts", async () => {
    localStorage.setItem(COACH_THREAD_KEY, "[]");
    const { newTurnId } = await import("../lib/coach");
    vi.mocked(newTurnId).mockReturnValueOnce("turn-A").mockReturnValueOnce("turn-B");
    render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "question A" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const first = vi.mocked(askCoach).mock.calls.at(-1)!;
    const firstEvents = first[1];
    fireEvent.click(screen.getByRole("button", { name: /^stop$/i }));

    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "question B" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    act(() => {
      firstEvents.onHistoryTrimmed?.({ included_pairs: 1, omitted_pairs: 19, omitted_bytes: 700000 });
      firstEvents.onText("late A");
      firstEvents.onTool("update_planned_workout");
      firstEvents.onToolResult?.("update_planned_workout", false);
      firstEvents.onDone();
    });

    expect(screen.getByRole("button", { name: /^stop$/i })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /go to today/i })).toBeNull();
    const saved = JSON.parse(localStorage.getItem(COACH_THREAD_KEY) ?? "[]");
    const a = saved.find((m: { turnId?: string }) => m.turnId === "turn-A");
    const b = saved.find((m: { turnId?: string }) => m.turnId === "turn-B");
    expect(saved.some((m: { text?: string }) => m.text === "late A")).toBe(false);
    expect(screen.queryByText(/Some earlier conversation was left out/)).toBeNull();
    expect(a.streaming).toBe(true);
    expect(b.streaming).toBe(true);
    expect(coachChangeMocks.publish).not.toHaveBeenCalled();
  });

  it("invalidates only after a successful completed MCP write result", async () => {
    localStorage.setItem(COACH_THREAD_KEY, "[]");
    render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "set a goal" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const events = vi.mocked(askCoach).mock.calls.at(-1)![1];
    act(() => {
      events.onTool("set_goal");
      events.onDone();
    });
    expect(coachChangeMocks.publish).not.toHaveBeenCalled();

    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "try again" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const retryEvents = vi.mocked(askCoach).mock.calls.at(-1)![1];
    act(() => {
      retryEvents.onTool("set_goal");
      retryEvents.onToolResult?.("set_goal", true);
      retryEvents.onTool("set_goal");
      retryEvents.onToolResult?.("set_goal", false);
      retryEvents.onError("A later response frame failed");
    });
    expect(coachChangeMocks.publish).toHaveBeenCalledTimes(1);
    expect(coachChangeMocks.publish).toHaveBeenCalledWith(
      ["goals"],
      window,
      expect.any(Function),
    );
  });

  it("fetches a stopped answer by its original turn ID without asking again", async () => {
    localStorage.setItem(COACH_THREAD_KEY, JSON.stringify([
      { role: "user", text: "question" },
      { role: "assistant", text: "partial", turnId: "turn-stopped", streaming: true, recoverable: true },
    ]));
    render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    // Resolve the automatic first recovery check as pending. The explicit
    // button below then exercises a fresh read for the same persisted turn.
    await act(async () => resolvePoll({ kind: "pending" }));
    expect(screen.getByRole("button", { name: "Fetch completed answer" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Fetch completed answer" }));
    await act(async () => resolvePoll({ kind: "answer", text: "completed answer" }));
    expect(vi.mocked(askCoach)).not.toHaveBeenCalled();
    expect(screen.getByText("completed answer")).toBeTruthy();
    expect(vi.mocked(pollForAnswer).mock.calls.map((call) => call[0])).toEqual(["turn-stopped", "turn-stopped"]);
  });

  it("does not let recovery lookup A invalidate live turn B", async () => {
    localStorage.setItem(COACH_THREAD_KEY, JSON.stringify([
      { role: "user", text: "question A" },
      { role: "assistant", text: "partial A", turnId: "turn-A", streaming: true, recoverable: true },
    ]));
    const { newTurnId } = await import("../lib/coach");
    vi.mocked(newTurnId).mockReturnValueOnce("turn-B");
    render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    await act(async () => resolvePoll({ kind: "pending" }));
    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "question B" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const eventsB = vi.mocked(askCoach).mock.calls.at(-1)![1];
    fireEvent.click(screen.getAllByRole("button", { name: "Fetch completed answer" })[0]!);
    act(() => eventsB.onDone());
    expect(screen.queryByRole("button", { name: /^stop$/i })).toBeNull();
    expect(screen.getByRole("status").textContent).toBe("Answer complete");
  });

  it("aborts the active request and ignores callbacks when unmounted", async () => {
    localStorage.setItem(COACH_THREAD_KEY, "[]");
    const view = render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "question" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const [turns, events, signal] = vi.mocked(askCoach).mock.calls.at(-1)!;
    expect((turns[0] as { text: string }).text).toBe("question");
    const before = localStorage.getItem(COACH_THREAD_KEY);
    view.unmount();
    expect(signal?.aborted).toBe(true);
    act(() => {
      events.onText("late after close");
      events.onDone();
    });
    expect(localStorage.getItem(COACH_THREAD_KEY)).toBe(before);
  });

  it("keeps one stable polite live region while streamed tokens change", async () => {
    localStorage.setItem(COACH_THREAD_KEY, "[]");
    render(<MemoryRouter><CoachSheet onClose={() => {}} /></MemoryRouter>);
    fireEvent.change(screen.getByLabelText("Message to your coach"), { target: { value: "question" } });
    fireEvent.click(screen.getByRole("button", { name: /^ask$/i }));
    const events = vi.mocked(askCoach).mock.calls.at(-1)![1];
    const status = screen.getByRole("status");
    expect(status.getAttribute("aria-live")).toBe("polite");
    const initial = status.textContent;
    act(() => events.onText("first token"));
    act(() => events.onText(" second token"));
    expect(screen.getByRole("status").textContent).toBe(initial);
    expect(screen.getAllByRole("status")).toHaveLength(1);
  });

  it.each(["success", "failure"] as const)("sends an automatic prefill without replacing or spending the saved manual draft on %s", async (outcome) => {
    localStorage.setItem(COACH_THREAD_KEY, "[]");
    const compose = {
      draft: "manual question I have not asked",
      attachments: [{ kind: "pdf" as const, media_type: "application/pdf", name: "plan.pdf", data: "data" }],
    };
    const onComposeChange = vi.fn();
    render(
      <MemoryRouter>
        <CoachSheet onClose={() => {}} prefill="Review this finished session" compose={compose} onComposeChange={onComposeChange} />
      </MemoryRouter>,
    );

    expect(await screen.findByRole("button", { name: /^stop$/i })).toBeTruthy();
    expect(screen.getByLabelText("Message to your coach")).toHaveProperty("value", compose.draft);
    expect(screen.getByRole("button", { name: "remove plan.pdf" })).toBeTruthy();
    expect(vi.mocked(askCoach)).toHaveBeenCalledTimes(1);
    const turns = vi.mocked(askCoach).mock.calls[0]![0];
    expect(turns.map((turn) => turn.text)).toEqual(["Review this finished session"]);
    expect(turns.some((turn) => turn.text.includes("manual question"))).toBe(false);
    expect(onComposeChange).not.toHaveBeenCalledWith({ draft: "", attachments: [] });
    const events = vi.mocked(askCoach).mock.calls[0]![1];
    await act(async () => {
      if (outcome === "success") events.onDone();
      else events.onError("network unavailable");
    });
    expect(screen.getByLabelText("Message to your coach")).toHaveProperty("value", compose.draft);
    expect(screen.getByRole("button", { name: "remove plan.pdf" })).toBeTruthy();
  });
});
