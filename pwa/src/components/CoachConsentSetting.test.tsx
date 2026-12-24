// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";

const h = vi.hoisted(() => ({
  row: null as { accepted: boolean; notice_version: number } | null,
  readError: null as { message: string } | null,
}));
vi.mock("../lib/currentUser", () => ({ getCurrentUserId: () => "u" }));
vi.mock("../lib/errors", () => ({ toast: vi.fn(), reportError: vi.fn() }));
vi.mock("../lib/supabase", () => ({
  supabase: {
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => ({ data: h.row, error: h.readError }),
        }),
      }),
      upsert: async () => ({ error: null }),
    }),
  },
}));

import { resetCoachConsentForTests } from "../lib/coachConsent";
import { CoachConsentSetting } from "./CoachConsentSetting";

beforeEach(() => {
  h.row = null;
  h.readError = null;
  resetCoachConsentForTests();
});
afterEach(() => cleanup());

it("shows the answer and changes it, both ways", async () => {
  h.row = { accepted: false, notice_version: 1 };
  render(<CoachConsentSetting />);
  fireEvent.click(await screen.findByText("OFF"));
  fireEvent.click(await screen.findByRole("button", { name: "Use the coach" }));
  fireEvent.click(await screen.findByText("ON"));
  fireEvent.click(await screen.findByRole("button", { name: "No thanks" }));
  expect(await screen.findByText("OFF")).toBeTruthy();
});

it("a failed read is not shown as an answer, and a tap reads again", async () => {
  h.readError = { message: "network" };
  render(<CoachConsentSetting />);
  const row = await screen.findByText("COULDN'T LOAD");
  h.readError = null;
  fireEvent.click(row);
  expect(await screen.findByText("NOT ANSWERED")).toBeTruthy();
});
