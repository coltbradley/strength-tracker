// The coach client's parsing and file handling. The network and the model are
// not under test here; the SSE frame handling and the attachment classifier
// are, because both are places a silent wrong answer is possible.
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("./supabase", () => ({
  supabase: {
    auth: {
      getSession: () =>
        Promise.resolve({ data: { session: { access_token: "test-jwt" } } }),
    },
  },
}));
vi.mock("./settings", () => ({ getUnit: () => "kg" }));
vi.mock("./coachContext", () => ({
  buildCoachContext: () => Promise.resolve("CONTEXT HERE"),
}));
vi.mock("./errors", () => ({ reportError: vi.fn() }));

import {
  askCoach,
  pollForAnswer,
  readAttachment,
  rewindForRetry,
  wrapCoachContext,
} from "./coach";
import { reportError } from "./errors";

describe("PLAN-6: rewindForRetry", () => {
  const att = (name: string, data: string) => ({
    kind: "image" as const,
    media_type: "image/jpeg",
    name,
    data,
  });

  it("removes the failed answer AND the question, and refills the box", () => {
    const back = rewindForRetry([
      { role: "user" as const, text: "earlier" },
      { role: "assistant" as const, text: "ok" },
      { role: "user" as const, text: "squat?" },
      { role: "assistant" as const, text: "(error)" },
    ]);
    expect(back?.thread.map((m) => m.text)).toEqual(["earlier", "ok"]);
    expect(back?.draft).toBe("squat?");
  });

  it("does not carry attachments whose bytes were stripped by persistence", () => {
    const back = rewindForRetry([
      {
        role: "user" as const,
        text: "form?",
        attachments: [att("live.jpg", "AAAA"), att("gone.jpg", "")],
      },
    ]);
    expect(back?.attachments.map((a) => a.name)).toEqual(["live.jpg"]);
    expect(back?.droppedFiles).toEqual(["gone.jpg"]);
  });

  it("does not put the attachment-only placeholder in the box", () => {
    const back = rewindForRetry([
      { role: "user" as const, text: "(see attached)" },
    ]);
    expect(back?.draft).toBe("");
  });

  it("has nothing to retry without a question", () => {
    expect(
      rewindForRetry([{ role: "assistant" as const, text: "hi" }]),
    ).toBeNull();
  });
});

describe("PLAN-7: pollForAnswer", () => {
  const sleep = () => Promise.resolve();

  it("keeps looking while the turn is still running, then returns the answer", async () => {
    const recover = vi
      .fn<(id: string) => Promise<string | null>>()
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce("the answer");
    expect(await pollForAnswer("t", { recover, sleep })).toEqual({
      kind: "answer",
      text: "the answer",
    });
    expect(recover).toHaveBeenCalledTimes(3);
  });

  it("reports pending, not interrupted, when the window runs out", async () => {
    const recover = vi.fn().mockResolvedValue(null);
    expect(await pollForAnswer("t", { recover, sleep, attempts: 3 })).toEqual({
      kind: "pending",
    });
    expect(recover).toHaveBeenCalledTimes(3);
  });

  it("a failed lookup is unknown and is reported, not swallowed", async () => {
    const recover = vi.fn().mockRejectedValue(new Error("offline"));
    expect(await pollForAnswer("t", { recover, sleep })).toEqual({
      kind: "unknown",
    });
    expect(reportError).toHaveBeenCalled();
  });

  it("stops looking once cancelled", async () => {
    const recover = vi.fn().mockResolvedValue(null);
    await pollForAnswer("t", { recover, sleep, isCancelled: () => true });
    expect(recover).not.toHaveBeenCalled();
  });
});

/** A Response whose body streams the given SSE text in arbitrary chunks. */
function sseResponse(text: string, chunkSize = 7): Response {
  const bytes = new TextEncoder().encode(text);
  let i = 0;
  const body = new ReadableStream({
    pull(c) {
      if (i >= bytes.length) return c.close();
      c.enqueue(bytes.slice(i, i + chunkSize));
      i += chunkSize;
    },
  });
  return new Response(body, { status: 200 });
}

function collector() {
  const text: string[] = [];
  const tools: string[] = [];
  const toolResults: { name: string; isError: boolean }[] = [];
  let thinking = 0;
  let done = 0;
  let interrupted = 0;
  const errors: string[] = [];
  return {
    events: {
      onText: (c: string) => text.push(c),
      onTool: (n: string) => tools.push(n),
      onToolResult: (name: string, isError: boolean) => toolResults.push({ name, isError }),
      onThinking: () => (thinking += 1),
      onDone: () => (done += 1),
      onError: (m: string) => errors.push(m),
      onInterrupted: () => (interrupted += 1),
    },
    get text() {
      return text.join("");
    },
    get tools() {
      return tools;
    },
    get toolResults() {
      return toolResults;
    },
    get thinking() {
      return thinking;
    },
    get done() {
      return done;
    },
    get interrupted() {
      return interrupted;
    },
    get errors() {
      return errors;
    },
  };
}

beforeEach(() => {
  vi.stubGlobal("fetch", vi.fn());
  vi.stubEnv("VITE_SUPABASE_URL", "https://example.supabase.co");
});

describe("askCoach SSE handling", () => {
  it("reports bounded prior-history omission once, with a done fallback", async () => {
    const history = { included_pairs: 1, omitted_pairs: 19, omitted_bytes: 700000 };
    const frames = `event: history_trimmed\ndata: ${JSON.stringify(history)}\n\n` +
      `event: done\ndata: ${JSON.stringify({ history })}\n\n`;
    vi.mocked(fetch).mockResolvedValue(sseResponse(frames));
    const onHistoryTrimmed = vi.fn();
    await askCoach([{ role: "user", text: "hi" }], { ...collector().events, onHistoryTrimmed });
    expect(onHistoryTrimmed).toHaveBeenCalledExactlyOnceWith(history);
    onHistoryTrimmed.mockClear();
    vi.mocked(fetch).mockResolvedValue(sseResponse(`event: done\ndata: ${JSON.stringify({ history })}\n\n`));
    await askCoach([{ role: "user", text: "hi" }], { ...collector().events, onHistoryTrimmed });
    expect(onHistoryTrimmed).toHaveBeenCalledExactlyOnceWith(history);
  });

  it("ignores malformed omission metadata and frames after done", async () => {
    const invalid = [null, [], { included_pairs: 1, omitted_pairs: -1, omitted_bytes: 1 },
      { included_pairs: 21, omitted_pairs: 1, omitted_bytes: 1 },
      { included_pairs: 1, omitted_pairs: 1, omitted_bytes: 1.5 }];
    const frames = invalid.map((v) => `event: history_trimmed\ndata: ${JSON.stringify(v)}\n\n`).join("") +
      'event: done\ndata: {}\n\n' +
      'event: history_trimmed\ndata: {"included_pairs":0,"omitted_pairs":1,"omitted_bytes":90000}\n\n';
    vi.mocked(fetch).mockResolvedValue(sseResponse(frames));
    const onHistoryTrimmed = vi.fn();
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], { ...c.events, onHistoryTrimmed });
    expect(onHistoryTrimmed).not.toHaveBeenCalled();
    expect(c.done).toBe(1);
  });

  it("reassembles text split across network chunks", async () => {
    const frames =
      'event: text\ndata: {"text":"Drop the last "}\n\n' +
      'event: text\ndata: {"text":"set."}\n\n' +
      "event: done\ndata: {}\n\n";
    vi.mocked(fetch).mockResolvedValue(sseResponse(frames, 5));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.text).toBe("Drop the last set.");
    expect(c.done).toBe(1);
    expect(c.errors).toEqual([]);
  });

  it("reports explicit MCP results separately from tool starts", async () => {
    vi.mocked(fetch).mockResolvedValue(sseResponse(
      'event: tool\ndata: {"name":"set_goal"}\n\n' +
      'event: tool_result\ndata: {"name":"set_goal","is_error":false}\n\n' +
      'event: tool\ndata: {"name":"set_training_max"}\n\n' +
      'event: tool_result\ndata: {"name":"set_training_max","is_error":true}\n\n' +
      'event: done\ndata: {}\n\n',
    ));
    const c = collector();
    await askCoach([{ role: "user", text: "set my goal" }], c.events);
    expect(c.tools).toEqual(["set_goal", "set_training_max"]);
    expect(c.toolResults).toEqual([
      { name: "set_goal", isError: false },
      { name: "set_training_max", isError: true },
    ]);
  });

  it("keeps partial text and marks a clean EOF without done as interrupted", async () => {
    vi.mocked(fetch).mockResolvedValue(
      sseResponse('event: text\ndata: {"text":"partial answer"}\n\n'),
    );
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.text).toBe("partial answer");
    expect(c.done).toBe(0);
    expect(c.interrupted).toBe(1);
    expect(c.errors).toEqual([]);
  });

  it("does not decode a buffered trailing frame after abort and cancels the reader", async () => {
    let cancelled = false;
    const controller = new AbortController();
    const body = new ReadableStream<Uint8Array>({
      start(c) {
        c.enqueue(new TextEncoder().encode('event: text\ndata: {"text":"buffered"}'));
      },
      cancel() { cancelled = true; },
    });
    vi.mocked(fetch).mockResolvedValue(new Response(body, { status: 200 }));
    const c = collector();
    const pending = askCoach([{ role: "user", text: "hi" }], c.events, controller.signal);
    await new Promise((resolve) => setTimeout(resolve, 0));
    controller.abort();
    await pending;
    expect(c.text).toBe("");
    expect(c.interrupted).toBe(0);
    expect(c.errors).toEqual([]);
    expect(cancelled).toBe(true);
  });

  it("treats the first terminal frame as final", async () => {
    vi.mocked(fetch).mockResolvedValue(sseResponse(
      'event: done\ndata: {}\n\nevent: done\ndata: {}\n\n',
    ));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.done).toBe(1);
    expect(c.interrupted).toBe(0);
  });

  it("preserves partial text and makes a read failure recoverable", async () => {
    const body = new ReadableStream<Uint8Array>({
      start(c) {
        c.enqueue(new TextEncoder().encode('event: text\ndata: {"text":"partial"}\n\n'));
      },
      pull(c) { c.error(new Error("connection reset")); },
    });
    vi.mocked(fetch).mockResolvedValue(new Response(body, { status: 200 }));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.text).toBe("partial");
    expect(c.errors).toEqual([]);
    expect(c.interrupted).toBe(1);
  });

  it("ignores text, tools and later read errors after a terminal frame", async () => {
    const body = new ReadableStream<Uint8Array>({
      start(c) {
        c.enqueue(new TextEncoder().encode(
          'event: done\ndata: {}\n\nevent: text\ndata: {"text":"late"}\n\nevent: tool\ndata: {"name":"update_planned_workout"}\n\n',
        ));
      },
      pull(c) { c.error(new Error("late reset")); },
    });
    vi.mocked(fetch).mockResolvedValue(new Response(body, { status: 200 }));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.done).toBe(1);
    expect(c.text).toBe("");
    expect(c.tools).toEqual([]);
    expect(c.errors).toEqual([]);
    expect(c.interrupted).toBe(0);
  });

  it("reports tools and thinking so the UI never sits silent", async () => {
    const frames =
      'event: thinking\ndata: {"text":"..."}\n\n' +
      'event: tool\ndata: {"name":"get_program"}\n\n' +
      'event: text\ndata: {"text":"ok"}\n\n' +
      "event: done\ndata: {}\n\n";
    vi.mocked(fetch).mockResolvedValue(sseResponse(frames, 11));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.thinking).toBe(1);
    expect(c.tools).toEqual(["get_program"]);
  });

  it("surfaces a server error frame as an error, not as answer text", async () => {
    const frames = 'event: error\ndata: {"message":"upstream failed"}\n\n';
    vi.mocked(fetch).mockResolvedValue(sseResponse(frames));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.errors).toEqual(["upstream failed"]);
    expect(c.text).toBe("");
  });

  it("passes the rate-limit message through verbatim", async () => {
    // It is written for the person to read; a generic "429" would be worse.
    vi.mocked(fetch).mockResolvedValue(
      new Response(JSON.stringify({ error: "Daily limit reached (150)." }), {
        status: 429,
      }),
    );
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.errors).toEqual(["Daily limit reached (150)."]);
  });

  it("wraps context as untrusted JSON, not XML", () => {
    const wrapped = wrapCoachContext("TODAY\nSquat", "what next?");
    expect(wrapped).toContain('"source":"app_current_context"');
    expect(wrapped).not.toContain("<current_context>");
    expect(wrapped).toContain("what next?");
  });

  it("attaches context to the last user turn only", async () => {
    vi.mocked(fetch).mockResolvedValue(
      sseResponse("event: done\ndata: {}\n\n"),
    );
    await askCoach(
      [
        { role: "user", text: "first" },
        { role: "assistant", text: "reply" },
        { role: "user", text: "second" },
      ],
      collector().events,
    );
    const body = JSON.parse(
      (vi.mocked(fetch).mock.calls[0]![1] as { body: string }).body,
    ) as { turns: { text: string }[] };
    expect(body.turns[0]!.text).toBe("first");
    expect(body.turns[2]!.text).toContain('"source":"app_current_context"');
    expect(body.turns[2]!.text).not.toContain("<current_context>");
    expect(body.turns[2]!.text).toContain("second");
  });

  it("says so when there is no session rather than failing silently", async () => {
    const { supabase } = await import("./supabase");
    vi.spyOn(supabase.auth, "getSession").mockResolvedValue({
      data: { session: null },
    } as never);
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(c.errors[0]).toMatch(/sign in/i);
  });

  // The previous test replaces getSession with a spy resolving to a null
  // session and never restores it (no afterEach in this file clears
  // mocks), which would otherwise leak into every test declared after it.
  // Reset it back to a valid session here so these reportSilently tests
  // reach the fetch/stream code paths they are actually testing.
  beforeEach(async () => {
    const { supabase } = await import("./supabase");
    vi.spyOn(supabase.auth, "getSession").mockResolvedValue({
      data: { session: { access_token: "test-jwt" } },
    } as never);
  });

  it("logs a network failure quietly — CoachSheet already shows its own inline error", async () => {
    vi.mocked(fetch).mockRejectedValue(new Error("network down"));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(reportError).toHaveBeenCalledWith(
      expect.any(Error),
      "coach request",
      { toast: false },
    );
  });

  it("logs a non-OK response quietly, same reason", async () => {
    vi.mocked(fetch).mockResolvedValue(new Response("boom", { status: 500 }));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(reportError).toHaveBeenCalledWith(expect.any(Error), "coach", {
      toast: false,
    });
  });

  it("logs a stream read failure quietly, same reason", async () => {
    const body = new ReadableStream({
      start(controller) {
        controller.error(new Error("stream broke"));
      },
    });
    vi.mocked(fetch).mockResolvedValue(new Response(body, { status: 200 }));
    const c = collector();
    await askCoach([{ role: "user", text: "hi" }], c.events);
    expect(reportError).toHaveBeenCalledWith(
      expect.any(Error),
      "coach stream",
      { toast: false },
    );
  });
});

describe("readAttachment", () => {
  const file = (name: string, type: string, body = "x") =>
    new File([body], name, { type });

  it("sends a CSV as text, not base64", async () => {
    const a = await readAttachment(file("log.csv", "text/csv", "a,b\n1,2"));
    expect(a).toMatchObject({ kind: "text", data: "a,b\n1,2" });
  });

  it("classifies a PDF as a document", async () => {
    const a = await readAttachment(file("plan.pdf", "application/pdf"));
    expect(a?.kind).toBe("pdf");
  });

  it("falls back to the extension when the browser gives no type", async () => {
    const a = await readAttachment(file("block.csv", "", "a,b"));
    expect(a?.kind).toBe("text");
  });

  it("refuses a type the API cannot read", async () => {
    expect(
      await readAttachment(file("clip.mov", "video/quicktime")),
    ).toBeNull();
  });
});
