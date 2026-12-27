// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { BUG_REPORT_DETAIL_MAX_CHARS } from "../lib/errors";

const { sendBugReportMock } = vi.hoisted(() => ({
  sendBugReportMock: vi.fn(),
}));
vi.mock("../lib/errors", async (importOriginal) => ({
  ...await importOriginal<typeof import("../lib/errors")>(),
  BUG_REPORT_DETAIL_MAX_CHARS: 4000,
  sendBugReport: sendBugReportMock,
}));
vi.mock("../lib/build", () => ({
  buildStamp: () => "0.1.0+1234567",
  BUILD_SHA: "1234567890abcdef1234567890abcdef12345678",
  clientInfo: () => ({ app: "pwa" }),
  BUILD_TIME: "2026-10-04T07:20:00.000Z",
}));

import { ReportBugSheet } from "./ReportBugSheet";

afterEach(cleanup);
beforeEach(() => {
  // jsdom has no matchMedia; the diagnostics read display-mode from it
  window.matchMedia = ((q: string) => ({ matches: false, media: q })) as unknown as typeof window.matchMedia;
});

describe("ReportBugSheet", () => {
  it("UI-07: the textarea has a stable accessible name", () => {
    render(<ReportBugSheet userId={null} route="/" onClose={() => undefined} />);
    const textbox = screen.getByRole("textbox", { name: "What went wrong" }) as HTMLTextAreaElement;
    expect(textbox).toBeTruthy();
    expect(textbox.maxLength).toBe(BUG_REPORT_DETAIL_MAX_CHARS);
  });

  it("PLATFORM-BUG-REPORT-DISCLOSURE: identifies workout/account and error text in diagnostics", () => {
    render(<ReportBugSheet userId="person-1" route="/session" onClose={() => undefined} />);
    expect(screen.getByText(/account and workout identifiers/i)).toBeTruthy();
    expect(screen.getByText(/workout names and error messages may contain text you entered/i)).toBeTruthy();
    expect(screen.queryByText(/Nothing you have written or logged is in here/i)).toBeNull();
    expect(screen.getByText("person-1")).toBeTruthy();
  });

  it("BE-120: names the second destination and what only it receives", () => {
    render(<ReportBugSheet userId="person-1" route="/session" onClose={() => undefined} />);
    const text = document.body.textContent ?? "";
    expect(text).toMatch(/a copy may also go to Sentry/i);
    expect(text).toMatch(/recent taps, pages, requests and error messages/i);
    expect(text).toMatch(/recording of recent screens with the text hidden/i);
  });

  it("UI-10: does not tell people to drag the header buttons", () => {
    render(<ReportBugSheet userId={null} route="/" onClose={() => undefined} />);
    expect(document.body.textContent ?? "").not.toMatch(/drag/i);
  });

  it("sends exactly the visible bounded diagnostics and keeps the draft on refusal", async () => {
    sendBugReportMock.mockResolvedValueOnce({ ok: false, message: "report refused" });
    render(<ReportBugSheet userId="person-1" route="/session" onClose={() => undefined} />);
    const textbox = screen.getByRole("textbox", { name: "What went wrong" }) as HTMLTextAreaElement;
    fireEvent.change(textbox, { target: { value: "Keep this draft" } });
    const visibleAtSubmission = [...document.querySelectorAll(".bug-diag dt")].map((label, i) => ({
      label: label.textContent ?? "",
      value: document.querySelectorAll(".bug-diag dd")[i]?.textContent ?? "",
    }));
    expect(visibleAtSubmission).toContainEqual({ label: "Source commit", value: "1234567890abcdef1234567890abcdef12345678" });
    expect(visibleAtSubmission).toContainEqual({ label: "Built at (UTC)", value: "2026-10-04T07:20:00.000Z" });
    fireEvent.click(screen.getByRole("button", { name: "Send report" }));

    await waitFor(() => expect(sendBugReportMock).toHaveBeenCalledTimes(1));
    const [report] = sendBugReportMock.mock.calls[0] as [{
      message: string;
      diagnostics: { label: string; value: string }[];
    }];
    expect(report.message).toBe("Keep this draft");
    expect(report.diagnostics).toEqual(visibleAtSubmission);
    await waitFor(() => expect(textbox.value).toBe("Keep this draft"));
  });
});
