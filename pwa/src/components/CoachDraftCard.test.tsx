// @vitest-environment jsdom
//
// The "Draft from your coach" card (ST-65): the lifter sees what the draft
// contains before acting, confirm and discard each write once and refresh the
// plan, a double-up is said out loud, and a failed write never reads as done.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import type { CoachDraft } from "../lib/coachDrafts";

const getCoachDrafts = vi.fn();
const confirmCoachDraft = vi.fn();
const discardCoachDraft = vi.fn();
const notifyCoachDataChanged = vi.fn();
const reportError = vi.fn();
const toast = vi.fn();

vi.mock("../lib/coachDrafts", () => ({
  DraftNotAsReviewed: class DraftNotAsReviewed extends Error {},
  getCoachDrafts: (...a: unknown[]) => getCoachDrafts(...a),
  confirmCoachDraft: (...a: unknown[]) => confirmCoachDraft(...a),
  discardCoachDraft: (...a: unknown[]) => discardCoachDraft(...a),
}));
vi.mock("../lib/coachChanges", () => ({
  notifyCoachDataChanged: (...a: unknown[]) => notifyCoachDataChanged(...a),
}));
vi.mock("../lib/errors", () => ({
  reportError: (...a: unknown[]) => reportError(...a),
  toast: (...a: unknown[]) => toast(...a),
}));

import { CoachDraftCard } from "./CoachDraftCard";

const draft = (over: Partial<CoachDraft> = {}): CoachDraft => ({
  id: "d1",
  name: "Block B",
  created_at: "2026-12-07T10:00:00Z",
  same_name_as: null,
  overlaps: [],
  review: null,
  // programs.revision as the card loaded it (#111).
  revision: 7,
  days: [
    {
      id: "w1",
      day_index: 1,
      label: "Lower",
      scheduled_date: "2026-12-09",
      exercise_count: 3,
      exercises: [
        { exercise_id: "sq", name: "Back Squat" },
        { exercise_id: "rdl", name: "Romanian Deadlift" },
      ],
    },
    // day_index is zero-based: index 0 reads DAY 1, as it does on Today.
    { id: "w2", day_index: 0, label: null, scheduled_date: null, exercise_count: 0, exercises: [] },
  ],
  ...over,
});

afterEach(() => cleanup());
beforeEach(() => {
  vi.clearAllMocks();
  getCoachDrafts.mockResolvedValue([draft()]);
  confirmCoachDraft.mockResolvedValue(undefined);
  discardCoachDraft.mockResolvedValue(undefined);
  notifyCoachDataChanged.mockResolvedValue(undefined);
});

describe("CoachDraftCard", () => {
  it("renders nothing when there is no draft", async () => {
    getCoachDrafts.mockResolvedValue([]);
    const { container } = render(<CoachDraftCard ownerId="u1" />);
    await waitFor(() => expect(getCoachDrafts).toHaveBeenCalledWith("u1"));
    expect(container.innerHTML).toBe("");
  });

  it("shows the days, dates and exercise names before acting", async () => {
    render(<CoachDraftCard ownerId="u1" />);
    expect(await screen.findByText("DRAFT FROM YOUR COACH")).toBeTruthy();
    expect(screen.getByText("Block B")).toBeTruthy();
    expect(screen.getByText("WED 9 DEC")).toBeTruthy();
    expect(screen.getByText("Lower")).toBeTruthy();
    expect(screen.getByText("Back Squat · Romanian Deadlift")).toBeTruthy();
    expect(screen.getByText("DAY 1")).toBeTruthy();
    expect(screen.queryByText("DAY 0")).toBeNull();
    expect(screen.getByText("No exercises yet")).toBeTruthy();
    expect(confirmCoachDraft).not.toHaveBeenCalled();
    expect(discardCoachDraft).not.toHaveBeenCalled();
  });

  it("confirms on tap, then refreshes the plan", async () => {
    getCoachDrafts.mockResolvedValueOnce([draft()]).mockResolvedValue([]);
    render(<CoachDraftCard ownerId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Confirm" }));
    // The revision the lifter reviewed travels with the confirm.
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenCalledWith("d1", 7));
    await waitFor(() => expect(notifyCoachDataChanged).toHaveBeenCalledWith(["program"]));
    expect(toast).toHaveBeenCalledWith("Block B is on your plan");
    expect(discardCoachDraft).not.toHaveBeenCalled();
    await waitFor(() => expect(screen.queryByText("Block B")).toBeNull());
  });

  it("discards only after a second, explicit yes", async () => {
    render(<CoachDraftCard ownerId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Discard" }));
    expect(discardCoachDraft).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Keep" }));
    fireEvent.click(screen.getByRole("button", { name: "Discard" }));
    fireEvent.click(screen.getByRole("button", { name: "Yes, discard" }));
    await waitFor(() => expect(discardCoachDraft).toHaveBeenCalledWith("d1"));
    await waitFor(() => expect(notifyCoachDataChanged).toHaveBeenCalledWith(["program"]));
    expect(confirmCoachDraft).not.toHaveBeenCalled();
  });

  it("names a double-up and makes confirming it a deliberate choice", async () => {
    getCoachDrafts.mockResolvedValue([
      draft({
        same_name_as: "Block B",
        overlaps: [
          {
            draft_day_id: "w1",
            program_name: "Block A",
            day_label: "Push",
            scheduled_date: "2026-12-09",
            reason: "same_date",
          },
        ],
      }),
    ]);
    render(<CoachDraftCard ownerId="u1" />);
    expect(await screen.findByText(/second plan on the same days/)).toBeTruthy();
    expect(screen.getByText("You already have a confirmed plan called Block B")).toBeTruthy();
    expect(screen.getByText("Block A already has Push (WED 9 DEC) on that date")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Confirm" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Confirm anyway" }));
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenCalledWith("d1", 7));
  });

  it("says a failed confirm failed and keeps the draft on screen", async () => {
    confirmCoachDraft.mockRejectedValue(new Error("Failed to fetch"));
    render(<CoachDraftCard ownerId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Confirm" }));
    expect((await screen.findByRole("alert")).textContent).toMatch(/Couldn't confirm/);
    expect(reportError).toHaveBeenCalled();
    expect(notifyCoachDataChanged).not.toHaveBeenCalled();
    expect(toast).not.toHaveBeenCalled();
    expect(screen.getByText("Block B")).toBeTruthy();
  });

  it("a draft that is no longer as reviewed reloads instead of asking for a retry", async () => {
    const { DraftNotAsReviewed } = await import("../lib/coachDrafts");
    confirmCoachDraft.mockRejectedValue(
      new DraftNotAsReviewed("That draft is no longer waiting for an answer"),
    );
    getCoachDrafts.mockResolvedValueOnce([draft()]).mockResolvedValue([]);
    render(<CoachDraftCard ownerId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Confirm" }));
    await waitFor(() => expect(notifyCoachDataChanged).toHaveBeenCalledWith(["program"]));
    expect(toast).toHaveBeenCalledWith(
      "That draft is no longer waiting for an answer. Showing the latest.",
    );
    expect(toast).not.toHaveBeenCalledWith("Block B is on your plan");
    expect(reportError).not.toHaveBeenCalled();
    expect(screen.queryByRole("alert")).toBeNull();
    await waitFor(() => expect(screen.queryByText("Block B")).toBeNull());
  });

  it("after a reload with new days, Confirm sends the revision now on screen", async () => {
    // Same program id and name, but the coach appended a day (and the
    // database bumped the revision with it).
    const appended = draft({
      revision: 8,
      days: [
        ...draft().days,
        { id: "w3", day_index: 2, label: "Upper", scheduled_date: null, exercise_count: 1, exercises: [{ exercise_id: "bp", name: "Bench" }] },
      ],
    });
    getCoachDrafts.mockResolvedValueOnce([draft()]).mockResolvedValue([appended]);
    render(<CoachDraftCard ownerId="u1" />);
    await screen.findByText("Block B");
    window.dispatchEvent(new Event("plan:changed"));
    await screen.findByText("Upper");
    fireEvent.click(screen.getByRole("button", { name: "Confirm" }));
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenCalledWith("d1", 8));
  });

  it("#111: a confirm refused because the coach changed the draft says so, reloads, and confirms the new revision only when asked again", async () => {
    // The lifter opened revision 7. Before their confirm landed, the coach
    // edited the draft (revision 8, a new day): the confirm's own UPDATE
    // matched nothing.
    const edited = draft({
      revision: 8,
      days: [
        ...draft().days,
        { id: "w3", day_index: 2, label: "Upper", scheduled_date: null, exercise_count: 1, exercises: [{ exercise_id: "bp", name: "Bench" }] },
      ],
    });
    const { DraftNotAsReviewed } = await import("../lib/coachDrafts");
    confirmCoachDraft
      .mockRejectedValueOnce(new DraftNotAsReviewed("The coach changed this draft since you opened it"))
      .mockResolvedValue(undefined);
    getCoachDrafts.mockResolvedValueOnce([draft()]).mockResolvedValue([edited]);
    // The reload follows the plan-changed signal the card raises.
    notifyCoachDataChanged.mockImplementation(async () => {
      window.dispatchEvent(new Event("plan:changed"));
    });
    render(<CoachDraftCard ownerId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Confirm" }));
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenCalledWith("d1", 7));
    expect(await screen.findByText("Upper")).toBeTruthy();
    expect(toast).toHaveBeenCalledWith(
      "The coach changed this draft since you opened it. Showing the latest.",
    );
    expect(toast).not.toHaveBeenCalledWith("Block B is on your plan");
    expect(reportError).not.toHaveBeenCalled();
    expect(screen.queryByRole("alert")).toBeNull();
    // Nothing is retried for them: one confirm so far, for what they saw.
    expect(confirmCoachDraft).toHaveBeenCalledTimes(1);
    // Confirming what is on screen now sends the new revision.
    fireEvent.click(screen.getByRole("button", { name: "Confirm" }));
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenLastCalledWith("d1", 8));
  });

  it("refetches when the coach changes the plan", async () => {
    render(<CoachDraftCard ownerId="u1" />);
    await screen.findByText("Block B");
    expect(getCoachDrafts).toHaveBeenCalledTimes(1);
    window.dispatchEvent(new Event("plan:changed"));
    await waitFor(() => expect(getCoachDrafts).toHaveBeenCalledTimes(2));
  });

  it("shows the stored guardrail warnings and makes the lifter attest a claimed coach program before Confirm", async () => {
    getCoachDrafts.mockResolvedValue([
      draft({
        review: {
          authored_by: "human_coach",
          warnings: [
            {
              rule: "concurrent.race_week",
              reason: "5 lower-body sets 3 days before an A race.",
              scheduled_date: "2026-12-09",
              downgraded_from: "block",
            },
          ],
        },
      }),
    ]);
    render(<CoachDraftCard ownerId="u1" />);
    expect(await screen.findByText(/5 lower-body sets 3 days before an A race/)).toBeTruthy();
    expect(screen.getByText(/would have been refused/)).toBeTruthy();
    const confirm = screen.getByRole("button", { name: "Confirm" }) as HTMLButtonElement;
    expect(confirm.disabled).toBe(true);
    fireEvent.click(screen.getByLabelText("This is the program my coach wrote"));
    expect(confirm.disabled).toBe(false);
    fireEvent.click(confirm);
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenCalledTimes(1));
  });

  it("a rewrite of the same pending program clears the attestation (ST-184)", async () => {
    const claimed = (warnings: string[], revision: number) =>
      draft({
        revision,
        review: {
          authored_by: "human_coach",
          warnings: warnings.map((reason) => ({ rule: "r", reason, scheduled_date: null, downgraded_from: null })),
        },
      });
    getCoachDrafts
      .mockResolvedValueOnce([claimed(["Heavy week."], 7)])
      // an unrelated refetch: same content, same revision
      .mockResolvedValueOnce([claimed(["Heavy week."], 7)])
      // the coach rewrote the review (record_program_guardrail_review bumps
      // the revision): rows unchanged, a new warning
      .mockResolvedValue([claimed(["Heavy week.", "Race in 3 days."], 8)]);
    render(<CoachDraftCard ownerId="u1" />);
    const box = () => screen.getByLabelText("This is the program my coach wrote") as HTMLInputElement;
    const confirm = () => screen.getByRole("button", { name: "Confirm" }) as HTMLButtonElement;
    await screen.findByText("Heavy week.");
    fireEvent.click(box());
    expect(box().checked).toBe(true);
    expect(confirm().disabled).toBe(false);

    // Nothing changed: the tick stands.
    window.dispatchEvent(new Event("plan:changed"));
    await waitFor(() => expect(getCoachDrafts).toHaveBeenCalledTimes(2));
    await screen.findByText("Heavy week.");
    expect(box().checked).toBe(true);

    // The content changed under the same program id: the tick is gone.
    window.dispatchEvent(new Event("plan:changed"));
    await screen.findByText("Race in 3 days.");
    expect(box().checked).toBe(false);
    expect(confirm().disabled).toBe(true);
    fireEvent.click(box());
    fireEvent.click(confirm());
    await waitFor(() => expect(confirmCoachDraft).toHaveBeenCalledWith("d1", 8));
  });

  it("a rewrite of the rows alone clears the attestation too", async () => {
    const review = {
      authored_by: "human_coach" as const,
      warnings: [{ rule: "r", reason: "Heavy week.", scheduled_date: null, downgraded_from: null }],
    };
    // update_planned_workout replaced the day's rows: same exercises on
    // screen, a new revision in the database.
    const rewritten = draft({ review, revision: 8 });
    getCoachDrafts.mockResolvedValueOnce([draft({ review })]).mockResolvedValue([rewritten]);
    render(<CoachDraftCard ownerId="u1" />);
    await screen.findByText("Heavy week.");
    const box = () => screen.getByLabelText("This is the program my coach wrote") as HTMLInputElement;
    fireEvent.click(box());
    expect(box().checked).toBe(true);
    window.dispatchEvent(new Event("plan:changed"));
    await waitFor(() => expect(box().checked).toBe(false));
    expect((screen.getByRole("button", { name: "Confirm" }) as HTMLButtonElement).disabled).toBe(true);
  });

  it("shows warnings on the coach's own program without asking for an attestation", async () => {
    getCoachDrafts.mockResolvedValue([
      draft({
        review: {
          authored_by: "claude",
          warnings: [{ rule: "pain.lifting", reason: "Pain was worse the next morning.", scheduled_date: null, downgraded_from: null }],
        },
      }),
    ]);
    render(<CoachDraftCard ownerId="u1" />);
    expect(await screen.findByText(/worse the next morning/)).toBeTruthy();
    expect(screen.queryByLabelText("This is the program my coach wrote")).toBeNull();
    expect((screen.getByRole("button", { name: "Confirm" }) as HTMLButtonElement).disabled).toBe(false);
  });
});
