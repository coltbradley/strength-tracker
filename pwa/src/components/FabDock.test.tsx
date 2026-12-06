// @vitest-environment jsdom
// D2: the Report icon carried a 9px "1" badge that read as "1 report" but was
// the outbox count. The count lives on the sync chip now; Report is just Report.
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";

vi.mock("../hooks/useFabDrag", () => ({ useOnline: () => true }));
vi.mock("../lib/coachAccess", () => ({
  getCoachAccess: () => Promise.resolve({ enabled: true }),
}));
vi.mock("./CoachSheet", () => ({
  CoachSheet: ({
    compose,
    onComposeChange,
    onClose,
  }: {
    compose: { draft: string; attachments: Array<{ name: string }> };
    onComposeChange: (next: { draft: string; attachments: Array<{ name: string }> }) => void;
    onClose: () => void;
  }) => (
    <div role="dialog" aria-label="Coach">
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
    fireEvent.change(screen.getByLabelText("Message to your coach"), {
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
