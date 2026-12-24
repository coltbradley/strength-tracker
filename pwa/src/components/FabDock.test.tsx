// @vitest-environment jsdom
// D2: the Report icon carried a 9px "1" badge that read as "1 report" but was
// the outbox count. The count lives on the sync chip now; Report is just Report.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("../hooks/useFabDrag", () => ({ useOnline: () => true }));
vi.mock("../lib/coachAccess", () => ({
  getCoachAccess: () => Promise.resolve({ enabled: true }),
}));
const h = vi.hoisted(() => ({
  row: null as { accepted: boolean; notice_version: number } | null,
  readError: null as { message: string } | null,
  saveError: null as { message: string } | null,
  saved: [] as Array<Record<string, unknown>>,
  toast: vi.fn(),
}));
vi.mock("../lib/supabase", () => ({
  supabase: {
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => ({ data: h.row, error: h.readError }),
        }),
      }),
      upsert: async (row: Record<string, unknown>) => {
        if (!h.saveError) h.saved.push(row);
        return { error: h.saveError };
      },
    }),
  },
}));
vi.mock("../lib/errors", () => ({ toast: h.toast, reportError: vi.fn() }));
vi.mock("./CoachSheet", () => ({
  CoachSheet: ({
    prefill,
    compose,
    onComposeChange,
    onClose,
  }: {
    prefill?: string;
    compose: { draft: string; attachments: Array<{ name: string }> };
    onComposeChange: (next: { draft: string; attachments: Array<{ name: string }> }) => void;
    onClose: () => void;
  }) => (
    <div role="dialog" aria-label="Coach">
      {prefill && <p>sent: {prefill}</p>}
      <textarea
        aria-label="Message to your coach"
        value={compose.draft}
        onChange={(event) => onComposeChange({ ...compose, draft: event.target.value })}
      />
      <button onClick={() => onComposeChange({ ...compose, attachments: [{ name: "program.pdf" }] })}>
        Add attachment
      </button>
      {compose.attachments.map((file) => <span key={file.name}>{file.name}</span>)}
      <button onClick={onClose}>Close coach</button>
    </div>
  ),
}));
vi.mock("./ReportBugSheet", () => ({
  ReportBugSheet: ({ onClose }: { onClose: () => void }) => (
    <div role="dialog" aria-label="Report">
      <button onClick={onClose}>Close report</button>
    </div>
  ),
}));
vi.mock("../hooks/useOutboxStatus", () => ({
  useOutboxStatus: () => ({ pending: 4, dead: 0, held: 0, state: "idle", lastError: null }),
}));

import { FabDock } from "./FabDock";
import { resetCoachConsentForTests } from "../lib/coachConsent";
import { openCoach } from "../lib/coachOpen";

const YES = { accepted: true, notice_version: 1 };

beforeEach(() => {
  h.row = YES;
  h.readError = h.saveError = null;
  h.saved = [];
  h.toast.mockClear();
  resetCoachConsentForTests();
});
afterEach(() => cleanup());

describe("FabDock", () => {
  it("shows no count badge on the Report icon even with writes queued", () => {
    render(<FabDock userId="u" route="/session" />);
    const report = screen.getByRole("button", { name: "report a problem" });
    expect(report.textContent).toBe("Report");
    expect(report.querySelector(".fab-queue")).toBeNull();
  });

  it("closes on route-key changes and restores unsent compose state on reopen", async () => {
    const view = render(<FabDock userId="u" route="/session" routeKey="one" />);
    fireEvent.click(await screen.findByRole("button", { name: /ask the coach/ }));
    fireEvent.change(await screen.findByLabelText("Message to your coach"), {
      target: { value: "Keep this draft" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Add attachment" }));

    view.rerender(<FabDock userId="u" route="/history" routeKey="two" />);
    expect(screen.queryByRole("dialog", { name: "Coach" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: /ask the coach/ }));
    expect(screen.getByLabelText("Message to your coach")).toHaveProperty("value", "Keep this draft");
    expect(screen.getByText("program.pdf")).toBeTruthy();
  });

  it("closes the Report sheet on browser route changes", () => {
    const view = render(<FabDock userId="u" route="/" routeKey="one" />);
    fireEvent.click(screen.getByRole("button", { name: "report a problem" }));
    expect(screen.getByRole("dialog", { name: "Report" })).toBeTruthy();
    view.rerender(<FabDock userId="u" route="/history" routeKey="two" />);
    expect(screen.queryByRole("dialog", { name: "Report" })).toBeNull();
  });
});

// ST-172: what the coach sends is said, and agreed to, before anything is sent.
describe("FabDock coach notice", () => {
  const NOTICE = { name: "Before you use the coach" };
  const coachButton = () => screen.queryByRole("button", { name: /ask the coach/ });
  const ask = (prefill?: string) => act(async () => openCoach({ prefill }));

  it("asks first, and holds a screen's first turn until the yes is saved", async () => {
    h.row = null;
    render(<FabDock userId="u" route="/" />);
    await ask("Review my session");
    expect(await screen.findByRole("dialog", NOTICE)).toBeTruthy();
    expect(screen.queryByText("sent: Review my session")).toBeNull();

    fireEvent.click(screen.getByRole("button", { name: "Use the coach" }));
    expect(await screen.findByText("sent: Review my session")).toBeTruthy();
    expect(h.saved).toEqual([{ user_id: "u", accepted: true, notice_version: 1 }]);
  });

  it("a no hides the coach, and a screen that asks is told where to change it", async () => {
    h.row = null;
    render(<FabDock userId="u" route="/" />);
    fireEvent.click(coachButton()!);
    fireEvent.click(await screen.findByRole("button", { name: "No thanks" }));
    await waitFor(() => expect(coachButton()).toBeNull());
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(h.saved).toEqual([{ user_id: "u", accepted: false, notice_version: 1 }]);

    await ask("Review my session");
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(h.toast).toHaveBeenCalledWith(expect.stringContaining("Settings"), "info");
  });

  it("closing the notice is not an answer", async () => {
    h.row = null;
    render(<FabDock userId="u" route="/" />);
    fireEvent.click(coachButton()!);
    fireEvent.keyDown(await screen.findByRole("dialog", NOTICE), { key: "Escape" });
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(h.saved).toEqual([]);
    fireEvent.click(coachButton()!);
    expect(await screen.findByRole("dialog", NOTICE)).toBeTruthy();
  });

  it("an answer that did not save leaves the notice up", async () => {
    h.row = null;
    h.saveError = { message: "network" };
    render(<FabDock userId="u" route="/" />);
    fireEvent.click(coachButton()!);
    fireEvent.click(await screen.findByRole("button", { name: "Use the coach" }));
    await waitFor(() => expect(h.toast).toHaveBeenCalledWith(expect.stringContaining("Couldn't save"), "error"));
    expect(screen.getByRole("dialog", NOTICE)).toBeTruthy();
    expect(screen.queryByRole("dialog", { name: "Coach" })).toBeNull();
  });

  it("a failed read opens neither, and the next tap reads again", async () => {
    h.readError = { message: "network" };
    render(<FabDock userId="u" route="/" />);
    fireEvent.click(coachButton()!);
    await waitFor(() => expect(h.toast).toHaveBeenCalledWith(expect.stringContaining("Couldn't check"), "error"));
    expect(screen.queryByRole("dialog")).toBeNull();

    h.readError = null;
    fireEvent.click(coachButton()!);
    expect(await screen.findByRole("dialog", { name: "Coach" })).toBeTruthy();
  });

  it("asks again when the notice has changed since the answer", async () => {
    h.row = { accepted: true, notice_version: 0 };
    render(<FabDock userId="u" route="/" />);
    fireEvent.click(coachButton()!);
    expect(await screen.findByRole("dialog", NOTICE)).toBeTruthy();
  });

  it("one person's yes is not the next person's", async () => {
    const view = render(<FabDock userId="u" route="/" />);
    fireEvent.click(coachButton()!);
    expect(await screen.findByRole("dialog", { name: "Coach" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Close coach" }));

    h.row = null;
    view.rerender(<FabDock userId="other" route="/" />);
    fireEvent.click(coachButton()!);
    expect(await screen.findByRole("dialog", NOTICE)).toBeTruthy();
  });
});
