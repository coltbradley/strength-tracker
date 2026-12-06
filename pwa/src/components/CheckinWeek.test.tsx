// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

const h = vi.hoisted(() => ({
  serverRows: [] as any[],
  queue: [] as any[],
  owner: "owner-a",
  failure: null as unknown,
  deferred: null as null | ((value: any) => void),
  queueFails: false,
  reportError: vi.fn(),
}));

vi.mock("../lib/checkinHistory", () => ({
  addDaysIso: (iso: string, n: number) => {
    const [y, m, d] = iso.split("-").map(Number);
    const result = new Date(y, m - 1, d + n);
    return `${result.getFullYear()}-${String(result.getMonth() + 1).padStart(2, "0")}-${String(result.getDate()).padStart(2, "0")}`;
  },
  getInjuries: async () => ({ data: [], fromCache: false, stale: null }),
  getOwnerWeekCheckins: async (_week: string, owner: string) => {
    if (h.failure) throw h.failure;
    if (owner === "owner-b" && h.deferred) return new Promise((resolve) => { h.deferred = resolve; });
    return { data: h.serverRows, fromCache: false, stale: null };
  },
  localDateOf: (iso: string) => {
    const d = new Date(iso);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  },
}));
vi.mock("../lib/sessionHistory", () => ({
  weekStartIso: (iso: string) => {
    const [y, m, d] = iso.split("-").map(Number);
    const date = new Date(y, m - 1, d);
    const weekday = (date.getDay() + 6) % 7;
    date.setDate(date.getDate() - weekday);
    return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
  },
}));
vi.mock("../lib/format", () => ({ formatSessionDate: (date: string) => date }));
vi.mock("../lib/sync", () => ({ outbox: { inspect: async () => { if (h.queueFails) throw new Error("queue unavailable"); return h.queue; } } }));
vi.mock("../lib/errors", () => ({ reportError: h.reportError }));

import { CheckinWeek } from "./CheckinWeek";
import type { CheckinRow } from "../lib/types";

const TODAY = "2026-09-10";
const instant = (day: number, hour: number) => new Date(2026, 8, day, hour).toISOString();
const row = (id: string, day: number, hour: number, energy: number | null, note = ""): CheckinRow => ({
  id,
  recorded_at: instant(day, hour),
  note: note || null,
  energy,
  tags: [],
  training_impact: null,
  episode_id: null,
});
const queued = (r: CheckinRow, userId = "owner-a") => ({
  key: Math.random(),
  user_id: userId,
  op: { kind: "insert", table: "checkins", payload: { ...r, kind: "spontaneous", user_id: userId } },
});

beforeEach(() => {
  h.serverRows = [];
  h.queue = [];
  h.owner = "owner-a";
  h.failure = null;
  h.deferred = null;
  h.queueFails = false;
  h.reportError.mockReset();
});
afterEach(cleanup);

describe("CheckinWeek merged row set", () => {
  it("shows queued rows in device-local energy buckets, count and details, unchanged after ACK", async () => {
    const rows = [
      row("m-energy", 9, 9, 4), row("m-none", 9, 10, null),
      row("d-energy", 9, 12, 3), row("d-none", 9, 15, null),
      row("e-energy", 9, 17, 2), row("e-none", 9, 20, null),
      row("acked", 9, 18, 5),
    ];
    h.queue = rows.map((r) => queued(r));
    h.queue.push(queued(row("foreign", 9, 9, 1), "owner-b"));
    const view = render(<CheckinWeek today={TODAY} userId="owner-a" />);
    await screen.findByLabelText(/Morning Wed: average energy 4 from 2 check-ins/);
    expect(screen.getByRole("table").textContent).toContain("Device-local energy by time of day, provisional display");
    expect(screen.getByLabelText(/Morning Wed: average energy 4 from 2 check-ins/)).toBeTruthy();
    expect(screen.getByLabelText(/Midday Wed: average energy 3 from 2 check-ins/)).toBeTruthy();
    expect(screen.getByLabelText(/Evening Wed: average energy 3.5 from 3 check-ins/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Wed, 7 check-ins" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Wed, 7 check-ins" }));
    expect(document.querySelectorAll(".checkin-entry")).toHaveLength(7);
    expect(screen.queryByText("foreign")).toBeNull();

    h.serverRows = rows;
    h.queue = [];
    view.rerender(<CheckinWeek today="2026-09-11" userId="owner-a" />);
    await screen.findByLabelText(/Morning Wed: average energy 4 from 2 check-ins/);
    fireEvent.click(screen.getByRole("button", { name: "Wed, 7 check-ins" }));
    await waitFor(() => expect(document.querySelectorAll(".checkin-entry")).toHaveLength(7));
    expect(screen.getByLabelText(/Morning Wed: average energy 4 from 2 check-ins/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Wed, 7 check-ins" })).toBeTruthy();
  });

  it("clears the previous owner's grid while the next owner's read is pending", async () => {
    h.serverRows = [row("private-a", 9, 9, 5, "private note")];
    const view = render(<CheckinWeek today={TODAY} userId="owner-a" />);
    await screen.findByLabelText(/Morning Wed: average energy 5 from 1 check-in/);
    fireEvent.click(screen.getByRole("button", { name: "Wed, 1 check-ins" }));
    await screen.findByText("private note");
    h.deferred = () => undefined;
    view.rerender(<CheckinWeek today={TODAY} userId="owner-b" />);
    await waitFor(() => expect(screen.getByLabelText("Morning Wed: no check-ins")).toBeTruthy());
    expect(screen.queryByText("private note")).toBeNull();
    expect(screen.getByText("Loading…")).toBeTruthy();
  });

  it("does not call an empty state success when the server and owner cache both fail", async () => {
    h.failure = new Error("offline with no cache");
    render(<CheckinWeek today={TODAY} userId="owner-a" />);
    expect((await screen.findByRole("alert")).textContent).toContain("Check-ins couldn't be loaded");
    expect(screen.queryByText("No check-ins.")).toBeNull();
  });

  it("keeps server rows visible but marks the result incomplete when pending queue inspection fails", async () => {
    h.serverRows = [row("known-server", 9, 9, 4, "saved row")];
    h.queueFails = true;
    render(<CheckinWeek today={TODAY} userId="owner-a" />);
    await screen.findByText("Pending check-ins couldn't be checked, so this list may be incomplete.");
    fireEvent.click(screen.getByRole("button", { name: "Wed, 1 check-ins" }));
    expect(await screen.findByText("saved row")).toBeTruthy();
    expect(screen.getByText("Pending check-ins couldn't be checked, so this list may be incomplete.")).toBeTruthy();
    expect(screen.queryByText("No check-ins.")).toBeNull();
  });

  it("retains previously read local rows when a later queue inspection fails", async () => {
    h.queue = [queued(row("local-pending", 9, 9, 4, "local row"))];
    const view = render(<CheckinWeek today={TODAY} userId="owner-a" />);
    await screen.findByRole("button", { name: "Wed, 1 check-ins" });
    fireEvent.click(screen.getByRole("button", { name: "Wed, 1 check-ins" }));
    await screen.findByText("local row");
    h.serverRows = [row("local-pending", 9, 9, 5, "server copy")];
    h.queueFails = true;
    view.rerender(<CheckinWeek today="2026-09-11" userId="owner-a" />);
    await screen.findByText("Pending check-ins couldn't be checked, so this list may be incomplete.");
    fireEvent.click(screen.getByRole("button", { name: "Wed, 1 check-ins" }));
    expect(screen.getByText("server copy")).toBeTruthy();
    expect(screen.queryByText("local row")).toBeNull();
    expect(screen.queryByText("No check-ins.")).toBeNull();
  });
});
