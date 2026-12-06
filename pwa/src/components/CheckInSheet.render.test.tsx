// @vitest-environment jsdom
// The check-in sheet as a person meets it: a note, tags, energy, and the
// injury questions that come with Pain.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  cleanup,
  act,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";

const { enqueue, enqueueBatch, inspect, toast, getInjuries, getWeekCheckins } =
  vi.hoisted(() => ({
    enqueue: vi.fn(),
    enqueueBatch: vi.fn(),
    inspect: vi.fn(),
    toast: vi.fn(),
    getInjuries: vi.fn(),
    getWeekCheckins: vi.fn(),
  }));
vi.mock("../lib/sync", () => ({ outbox: { enqueue, enqueueBatch, inspect } }));
vi.mock("../lib/errors", () => ({ reportError: vi.fn(), toast }));
vi.mock("../lib/supabase", () => ({ supabase: {
  auth: {
    getSession: async () => ({ data: { session: null }, error: null }),
    onAuthStateChange: () => ({ data: { subscription: { unsubscribe: vi.fn() } } }),
  },
} }));
// A full mock: importActual here would drag in checkinHistory's real
// imports (data.ts -> supabase.ts, sync.ts, db.ts, ...), which is more than
// this render test wants to boot. localDateOf and addDaysIso are re-derived
// here rather than imported, so this stays a self-contained mock.
vi.mock("../lib/checkinHistory", () => ({
  getInjuries,
  getWeekCheckins,
  localDateOf: (iso: string) => {
    const d = new Date(iso);
    const p = (n: number) => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
  },
  addDaysIso: (iso: string, n: number) => {
    const [y, m, d] = iso.split("-").map(Number);
    const dt = new Date(y, m - 1, d + n);
    const p = (x: number) => String(x).padStart(2, "0");
    return `${dt.getFullYear()}-${p(dt.getMonth() + 1)}-${p(dt.getDate())}`;
  },
}));

import { CheckInSheet } from "./CheckInSheet";
import type { InjuryState } from "../lib/types";

const USER = "u1";
const TODAY = "2026-09-16";

const knee: InjuryState = {
  episode_id: "ep-knee",
  body_region: "Knee",
  side: "left",
  opened_on: "2026-09-02",
  closed_on: null,
  last_reported_at: "2026-09-15T08:00:00.000Z",
  last_reported_on: "2026-09-15",
  reports: 2,
  state: "active",
};

function open() {
  const onClose = vi.fn();
  render(<CheckInSheet userId={USER} localDate={TODAY} onClose={onClose} />);
  return { onClose };
}

const submit = () =>
  screen.getByRole("button", { name: "Check in" }) as HTMLButtonElement;
const tag = (name: string) => screen.getByRole("button", { name });
// No jest-dom in this project (no other test uses it) -- these read the same
// DOM state toBeDisabled/toBeEnabled/toHaveAttribute would, without adding a
// dependency.
const isDisabled = (el: HTMLElement) => (el as HTMLButtonElement).disabled;
const pressed = (el: HTMLElement) => el.getAttribute("aria-pressed");

afterEach(cleanup);
beforeEach(() => {
  for (const f of [
    enqueue,
    enqueueBatch,
    inspect,
    toast,
    getInjuries,
    getWeekCheckins,
  ])
    f.mockReset();
  enqueue.mockResolvedValue(undefined);
  enqueueBatch.mockResolvedValue(undefined);
  inspect.mockResolvedValue([]);
  getInjuries.mockResolvedValue({ data: [], fromCache: false });
  getWeekCheckins.mockResolvedValue({ data: [], fromCache: false });
});

describe("CheckInSheet", () => {
  const reportSamePain = () => {
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Knee" }));
    fireEvent.click(screen.getByRole("button", { name: "Left" }));
    fireEvent.click(screen.getByRole("button", { name: "Modified" }));
  };

  it("creates a new same-side episode after a durable close in this sheet", async () => {
    getInjuries.mockResolvedValue({ data: [knee], fromCache: false });
    open();
    fireEvent.click(await screen.findByRole("button", { name: "Cleared up" }));
    await waitFor(() => expect(screen.queryByText(/Still feeling/)).toBeNull());
    reportSamePain();
    fireEvent.click(submit());
    await waitFor(() => expect(enqueueBatch).toHaveBeenCalledTimes(1));
    const ops = enqueueBatch.mock.calls[0][0];
    expect(ops[0].table).toBe("symptom_episodes");
    expect(ops[0].payload.id).not.toBe(knee.episode_id);
    expect(ops[1].payload.episode_id).toBe(ops[0].payload.id);
  });

  it("keeps a failed close actionable without claiming success", async () => {
    getInjuries.mockResolvedValue({ data: [knee], fromCache: false });
    enqueue.mockRejectedValueOnce(new Error("disk full"));
    open();
    fireEvent.click(await screen.findByRole("button", { name: "Cleared up" }));
    await screen.findByRole("alert");
    expect(screen.getByRole("button", { name: "Cleared up" })).toBeTruthy();
    expect(toast).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Cleared up" }));
    await waitFor(() => expect(screen.queryByText(/Still feeling/)).toBeNull());
    expect(enqueue).toHaveBeenCalledTimes(2);
  });

  it("does not submit Pain with unknown injury history and can retry the read", async () => {
    getInjuries.mockRejectedValueOnce(new Error("offline"));
    open();
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Hip" }));
    fireEvent.click(screen.getByRole("button", { name: "Right" }));
    fireEvent.click(screen.getByRole("button", { name: "Modified" }));
    expect((await screen.findByRole("alert")).textContent).toContain("Injury history couldn't be loaded");
    expect(isDisabled(submit())).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: "Retry" }));
    await waitFor(() => expect(isDisabled(submit())).toBe(false));
    fireEvent.click(submit());
    await waitFor(() => expect(enqueueBatch).toHaveBeenCalledTimes(1));
    expect(enqueueBatch.mock.calls[0][0][1].payload.user_id).toBe(USER);
  });

  it("gates Pain while a same-owner date refresh rereads injury history", async () => {
    let resolveRefresh!: (value: { data: InjuryState[]; fromCache: boolean }) => void;
    getInjuries
      .mockResolvedValueOnce({ data: [], fromCache: false })
      .mockReturnValueOnce(new Promise((resolve) => { resolveRefresh = resolve; }));
    const view = render(<CheckInSheet userId={USER} localDate={TODAY} onClose={() => undefined} />);
    await waitFor(() => expect(screen.queryByText(/Checking injury history/)).toBeNull());
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Hip" }));
    fireEvent.click(screen.getByRole("button", { name: "Right" }));
    fireEvent.click(screen.getByRole("button", { name: "Modified" }));

    view.rerender(<CheckInSheet userId={USER} localDate="2026-09-17" onClose={() => undefined} />);
    expect(isDisabled(submit())).toBe(true);
    expect(screen.getByText(/Checking injury history before saving Pain/)).toBeTruthy();
    fireEvent.click(submit());
    expect(enqueueBatch).not.toHaveBeenCalled();

    await act(async () => resolveRefresh({ data: [], fromCache: false }));
    await waitFor(() => expect(isDisabled(submit())).toBe(false));
  });

  it("serializes pain submission behind an in-flight close admission", async () => {
    getInjuries.mockResolvedValue({ data: [knee], fromCache: false });
    let resolve!: () => void;
    enqueue.mockReturnValueOnce(new Promise<void>((r) => { resolve = r; }));
    open();
    const close = await screen.findByRole("button", { name: "Cleared up" });
    act(() => { fireEvent.click(close); fireEvent.click(close); });
    expect(enqueue).toHaveBeenCalledTimes(1);
    reportSamePain();
    expect(isDisabled(submit())).toBe(true);
    fireEvent.click(submit());
    expect(enqueueBatch).not.toHaveBeenCalled();
    await act(async () => resolve());
    fireEvent.click(submit());
    await waitFor(() => expect(enqueueBatch).toHaveBeenCalledTimes(1));
    const ops = enqueueBatch.mock.calls[0][0];
    expect(ops[0].table).toBe("symptom_episodes");
    expect(ops[1].payload.episode_id).toBe(ops[0].payload.id);
  });

  it("clears the previous owner's injury and draft while the new owner's read is pending", async () => {
    let resolveNewOwner!: (value: { data: InjuryState[]; fromCache: boolean }) => void;
    getInjuries
      .mockResolvedValueOnce({ data: [knee], fromCache: false })
      .mockReturnValueOnce(new Promise((resolve) => { resolveNewOwner = resolve; }));
    const view = render(<CheckInSheet userId="owner-a" localDate={TODAY} onClose={() => undefined} />);
    const note = await screen.findByLabelText("How are you feeling?") as HTMLTextAreaElement;
    await screen.findByText(/Still feeling your left knee\?/);
    fireEvent.change(note, { target: { value: "owner A private note" } });

    view.rerender(<CheckInSheet userId="owner-b" localDate={TODAY} onClose={() => undefined} />);
    expect((screen.getByLabelText("How are you feeling?") as HTMLTextAreaElement).value).toBe("");
    expect(screen.queryByText(/Still feeling your left knee\?/)).toBeNull();
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Knee" }));
    fireEvent.click(screen.getByRole("button", { name: "Left" }));
    fireEvent.click(screen.getByRole("button", { name: "Modified" }));
    expect(isDisabled(submit())).toBe(true);
    fireEvent.click(submit());
    expect(enqueueBatch).not.toHaveBeenCalled();

    await act(async () => resolveNewOwner({ data: [], fromCache: false }));
    await waitFor(() => expect(isDisabled(submit())).toBe(false));
    fireEvent.click(submit());
    await waitFor(() => expect(enqueueBatch).toHaveBeenCalledTimes(1));
    const ops = enqueueBatch.mock.calls[0][0];
    expect(ops[0].payload.user_id).toBe("owner-b");
    expect(ops[0].table).toBe("symptom_episodes");
    expect(ops[0].payload.id).not.toBe(knee.episode_id);
    expect(ops[1].payload.episode_id).toBe(ops[0].payload.id);
  });

  it("fences an admitted close when the sheet changes owner and releases the new owner's action lock", async () => {
    let resolveOldClose!: () => void;
    const shoulder: InjuryState = {
      ...knee,
      episode_id: "ep-shoulder",
      body_region: "Shoulder",
      side: "right",
    };
    enqueue.mockReturnValueOnce(new Promise<void>((resolve) => { resolveOldClose = resolve; }));
    getInjuries
      .mockResolvedValueOnce({ data: [knee], fromCache: false })
      .mockResolvedValueOnce({ data: [shoulder], fromCache: false });
    const view = render(<CheckInSheet userId="owner-a" localDate={TODAY} onClose={() => undefined} />);
    fireEvent.click(await screen.findByRole("button", { name: "Cleared up" }));
    view.rerender(<CheckInSheet userId="owner-b" localDate={TODAY} onClose={() => undefined} />);
    const newOwnerClose = await screen.findByRole("button", { name: "Cleared up" });
    await screen.findByText(/Still feeling your right shoulder\?/);
    fireEvent.click(newOwnerClose);
    await waitFor(() => expect(enqueue).toHaveBeenCalledTimes(2));
    await act(async () => resolveOldClose());
    expect(toast).toHaveBeenCalledTimes(1);
    expect(toast).toHaveBeenCalledWith("Marked your right shoulder as cleared up");
    expect(screen.queryByText(/Still feeling your left knee\?/)).toBeNull();
  });

  it("keeps an admitted check-in bound to its original owner after unmount", async () => {
    let resolveAdmission!: () => void;
    enqueueBatch.mockReturnValueOnce(new Promise<void>((resolve) => { resolveAdmission = resolve; }));
    const view = render(<CheckInSheet userId="owner-a" localDate={TODAY} onClose={() => undefined} />);
    fireEvent.click(tag("Great"));
    fireEvent.click(submit());
    expect(enqueueBatch.mock.calls[0][0][0].payload.user_id).toBe("owner-a");
    view.unmount();
    await act(async () => resolveAdmission());
    expect(toast).not.toHaveBeenCalled();
  });

  it("puts the note first and disables Check in until something is filled in", async () => {
    open();
    const note = screen.getByLabelText("How are you feeling?");
    const labels = screen
      .getAllByText(/How are you feeling\?|Tags|Energy/)
      .map((n) => n.textContent);
    expect(labels[0]).toBe("How are you feeling?");
    expect(isDisabled(submit())).toBe(true);
    fireEvent.change(note, { target: { value: "hips tight" } });
    expect(isDisabled(submit())).toBe(false);
  });

  it("enables Check in for a tag alone and for energy alone", () => {
    open();
    fireEvent.click(tag("Great"));
    expect(isDisabled(submit())).toBe(false);
    fireEvent.click(tag("Great"));
    expect(isDisabled(submit())).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: "Energy 2 of 5" }));
    expect(isDisabled(submit())).toBe(false);
  });

  it("queues one check-in with tags and energy, then closes", async () => {
    const { onClose } = open();
    fireEvent.click(tag("Stressed"));
    fireEvent.click(screen.getByRole("button", { name: "Energy 3 of 5" }));
    fireEvent.click(submit());
    await waitFor(() => expect(enqueueBatch).toHaveBeenCalledTimes(1));
    const ops = enqueueBatch.mock.calls[0][0];
    expect(ops).toHaveLength(1);
    expect(ops[0].payload).toMatchObject({
      user_id: USER,
      tags: ["stressed"],
      energy: 3,
      note: null,
    });
    expect(toast).toHaveBeenCalledWith("Checked in");
    expect(onClose).toHaveBeenCalled();
  });

  it("shows the pain questions only while Pain is on, and clears them when it goes off", () => {
    open();
    expect(screen.queryByText("Where")).toBeNull();
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Ankle" }));
    expect(pressed(screen.getByRole("button", { name: "Ankle" }))).toBe("true");
    fireEvent.click(tag("Pain"));
    expect(screen.queryByText("Where")).toBeNull();
    fireEvent.click(tag("Pain"));
    expect(pressed(screen.getByRole("button", { name: "Ankle" }))).toBe(
      "false",
    );
  });

  it("opens a new injury ahead of the check-in when nothing matches", async () => {
    open();
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Hip" }));
    fireEvent.click(screen.getByRole("button", { name: "Right" }));
    fireEvent.click(screen.getByRole("button", { name: "Modified" }));
    await waitFor(() => expect(isDisabled(submit())).toBe(false));
    fireEvent.click(submit());
    await waitFor(() => expect(enqueueBatch).toHaveBeenCalled());
    const ops = enqueueBatch.mock.calls[0][0];
    expect(ops.map((o: { table: string }) => o.table)).toEqual([
      "symptom_episodes",
      "checkins",
    ]);
    expect(ops[1].payload.episode_id).toBe(ops[0].payload.id);
    expect(ops[1].payload.training_impact).toBe("modified");
  });

  it("says which injury a pain answer adds to", async () => {
    getInjuries.mockResolvedValue({ data: [knee], fromCache: false });
    open();
    await screen.findByText(/Still feeling your left knee\?/);
    fireEvent.click(tag("Pain"));
    fireEvent.click(screen.getByRole("button", { name: "Knee" }));
    fireEvent.click(screen.getByRole("button", { name: "Left" }));
    expect(screen.getByText(/Adds to left knee/)).toBeTruthy();
  });

  it("Still there fills in Pain, region and side", async () => {
    getInjuries.mockResolvedValue({ data: [knee], fromCache: false });
    open();
    fireEvent.click(await screen.findByRole("button", { name: "Still there" }));
    expect(pressed(tag("Pain"))).toBe("true");
    expect(pressed(screen.getByRole("button", { name: "Knee" }))).toBe("true");
    expect(pressed(screen.getByRole("button", { name: "Left" }))).toBe("true");
  });

  it("Cleared up queues the close on its own and hides the question", async () => {
    getInjuries.mockResolvedValue({ data: [knee], fromCache: false });
    open();
    fireEvent.click(await screen.findByRole("button", { name: "Cleared up" }));
    await waitFor(() =>
      expect(enqueue).toHaveBeenCalledWith({
        kind: "update",
        table: "symptom_episodes",
        id: "ep-knee",
        patch: { closed_on: TODAY },
      }),
    );
    expect(screen.queryByText(/Still feeling your left knee\?/)).toBeNull();
  });

  it("does not ask about an injury already reported today", async () => {
    getInjuries.mockResolvedValue({
      data: [{ ...knee, last_reported_on: TODAY }],
      fromCache: false,
    });
    open();
    await waitFor(() => expect(getInjuries).toHaveBeenCalled());
    expect(screen.queryByText(/Still feeling/)).toBeNull();
  });

  it("lists today's earlier check-ins", async () => {
    getWeekCheckins.mockResolvedValue({
      data: [
        {
          id: "a",
          recorded_at: new Date(2026, 8, 16, 7, 18).toISOString(),
          note: null,
          energy: 3,
          tags: [],
          training_impact: null,
          episode_id: null,
        },
        {
          id: "b",
          recorded_at: new Date(2026, 8, 15, 20, 0).toISOString(),
          note: null,
          energy: 1,
          tags: [],
          training_impact: null,
          episode_id: null,
        },
      ],
      fromCache: false,
    });
    open();
    const earlier = await screen.findByLabelText("Earlier today");
    // Only the energy scores, not the times, which contain digits too.
    const scores = [...earlier.querySelectorAll("b")].map((b) => b.textContent);
    expect(scores).toEqual(["3"]);
  });
});
