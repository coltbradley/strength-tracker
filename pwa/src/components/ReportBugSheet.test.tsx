// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";
import { ReportBugSheet } from "./ReportBugSheet";

afterEach(cleanup);
beforeEach(() => {
  // jsdom has no matchMedia; the diagnostics read display-mode from it
  window.matchMedia = ((q: string) => ({ matches: false, media: q })) as unknown as typeof window.matchMedia;
});

describe("ReportBugSheet", () => {
  it("UI-07: the textarea has a stable accessible name", () => {
    render(<ReportBugSheet userId={null} route="/" onClose={() => undefined} />);
    expect(screen.getByRole("textbox", { name: "What went wrong" })).toBeTruthy();
  });

  it("PLATFORM-BUG-REPORT-DISCLOSURE: identifies workout/account and error text in diagnostics", () => {
    render(<ReportBugSheet userId="person-1" route="/session" onClose={() => undefined} />);
    expect(screen.getByText(/account and workout identifiers/i)).toBeTruthy();
    expect(screen.getByText(/workout names and error messages may contain text you entered/i)).toBeTruthy();
    expect(screen.queryByText(/Nothing you have written or logged is in here/i)).toBeNull();
    expect(screen.getByText("person-1")).toBeTruthy();
  });

  it("UI-10: does not tell people to drag the header buttons", () => {
    render(<ReportBugSheet userId={null} route="/" onClose={() => undefined} />);
    expect(document.body.textContent ?? "").not.toMatch(/drag/i);
  });
});
