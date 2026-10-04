// @vitest-environment jsdom
//
// A DONE day used to say only "DONE" — nothing about what happened. Once
// End.tsx writes a doneSummary cache entry keyed by the planned day
// (screens/End.tsx), Today should read it back the same lazy way it
// already reads prescriptions (loadRx).

import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import type { ReactNode } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("react-router-dom", () => ({
  useNavigate: () => navigateMock,
  useLocation: () => ({ search: "" }),
  Link: ({
    to,
    children,
    ...props
  }: {
    to: string;
    children: ReactNode;
  }) => (
    <a href={to} {...props}>
      {children}
    </a>
  ),
}));

const {
  getPlannedWorkouts,
  getDoneWorkoutIds,
  getResolvedPrescriptions,
  getUnratedSession,
  syncOpenSessions,
  getPendingPlanCreatesMock,
  retryPendingPlanCreateMock,
  cancelPendingPlanCreateMock,
  getLastActualsMock,
  navigateMock,
} = vi.hoisted(() => ({
  getPlannedWorkouts: vi.fn(),
  getDoneWorkoutIds: vi.fn(),
  getResolvedPrescriptions: vi.fn(),
  getUnratedSession: vi.fn(),
  syncOpenSessions: vi.fn(),
  getPendingPlanCreatesMock: vi.fn(),
  retryPendingPlanCreateMock: vi.fn(),
  cancelPendingPlanCreateMock: vi.fn(),
  getLastActualsMock: vi.fn(),
  navigateMock: vi.fn(),
}));

vi.mock("../lib/data", () => ({
  getPlannedWorkouts: (...a: unknown[]) => getPlannedWorkouts(...a),
  getDoneWorkoutIds: (...a: unknown[]) => getDoneWorkoutIds(...a),
  getResolvedPrescriptions: (...a: unknown[]) =>
    getResolvedPrescriptions(...a),
  getUnratedSession: (...a: unknown[]) => getUnratedSession(...a),
  syncOpenSessions: (...a: unknown[]) => syncOpenSessions(...a),
  getPendingPlannedWorkoutCreations: (...a: unknown[]) => getPendingPlanCreatesMock(...a),
  retryPendingPlannedWorkoutCreation: (...a: unknown[]) => retryPendingPlanCreateMock(...a),
  cancelPendingPlannedWorkoutCreation: (...a: unknown[]) => cancelPendingPlanCreateMock(...a),
  getExercises: vi
    .fn()
    .mockResolvedValue({ data: [], fromCache: false, stale: null }),
  getLastActuals: (...a: unknown[]) => getLastActualsMock(...a),
  getServerSessionSets: vi.fn().mockResolvedValue([]),
  readServerSessionSets: vi.fn().mockResolvedValue({ data: [], complete: true, emptyConfirmed: true, fromCache: false, stale: null, cacheRevision: 1 }),
  invalidateForSessionClose: vi.fn().mockResolvedValue(undefined),
  staleReason: () => "error",
  updatePlannedWorkout: vi.fn(),
  createPlannedWorkout: vi.fn(),
  applyTemplate: vi.fn(),
  deleteTemplate: vi.fn(),
  weekOrder: (a: { day_index: number }, b: { day_index: number }) =>
    a.day_index - b.day_index,
  makeFetchWithCache:
    () => async (_key: string, fetcher: () => Promise<unknown>) => ({
      data: await fetcher(),
      fromCache: false,
      stale: null,
    }),
}));

vi.mock("../lib/sync", () => {
  const status = { pending: 0, dead: 0, held: 0, state: "idle", lastError: null };
  return {
  outbox: {
    subscribe: () => () => {},
    getStatus: () => status,
    pendingSets: vi.fn().mockResolvedValue([]),
    flush: vi.fn().mockResolvedValue(undefined),
    pendingSessionUpdateIds: vi.fn().mockResolvedValue(new Set()),
    pendingRatedSessionIds: vi.fn().mockResolvedValue(new Set()),
    inspect: vi.fn().mockResolvedValue([]),
    enqueue: vi.fn(),
  },
  };
});

vi.mock("../lib/errors", () => ({
  reportError: vi.fn(),
  toast: vi.fn(),
}));

import { Today } from "./Today";
import { cacheSet, resetDbForTests } from "../lib/db";
import { doneSummaryKey } from "./End";
import { addDays } from "../lib/calendar";
import {
  formatPlannedDate,
  parseLocalDate,
  todayLocalIso,
} from "../lib/format";

const PROGRAM = {
  id: "prog-1",
  name: "Full Body",
  source_note: null,
  created_at: "2026-09-01T00:00:00Z",
  confirmed_at: "2026-09-01T00:00:00Z",
};

// undated — the DAY 1..N fallback, whose row-detail is `dayDetail` too,
// the same function the dated week-strip card uses.
const WORKOUT = {
  id: "w-1",
  program_id: PROGRAM.id,
  day_index: 0,
  label: "Day 1",
  notes: null,
  scheduled_date: null,
  plan_note: null,
  skipped_at: null,
  exercise_count: 1,
};

beforeEach(async () => {
  globalThis.indexedDB = new IDBFactory();
  resetDbForTests();
  vi.clearAllMocks();
  getPlannedWorkouts.mockResolvedValue({
    data: { programs: [PROGRAM], workouts: [WORKOUT] },
    fromCache: false,
    stale: null,
  });
  getDoneWorkoutIds.mockResolvedValue({
    data: [WORKOUT.id],
    fromCache: false,
    stale: null,
  });
  getUnratedSession.mockResolvedValue(null);
  getPendingPlanCreatesMock.mockResolvedValue([]);
  retryPendingPlanCreateMock.mockResolvedValue({ plannedWorkoutId: "replayed-day" });
  cancelPendingPlanCreateMock.mockResolvedValue(true);
  getLastActualsMock.mockResolvedValue({ data: [], fromCache: false, stale: null });
  syncOpenSessions.mockResolvedValue({
    clearedActive: false,
    autoCompleted: 0,
    autoDiscarded: 0,
    orphan: null,
  });
  getResolvedPrescriptions.mockResolvedValue({
    data: [],
    fromCache: false,
    stale: null,
  });
  await cacheSet(doneSummaryKey(WORKOUT.id), {
    setCount: 4,
    durationSeconds: 47 * 60,
  });
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("Today: a DONE day's own summary", () => {
  it("shows the cached set count and duration once the day is expanded", async () => {
    render(<Today userId="u1" />);

    // DONE doesn't auto-expand (only TODAY does) — except that Today's own
    // undated-fallback auto-expand effect reads the CURRENT `states` map,
    // and on the very first render (before getDoneWorkoutIds has resolved)
    // this workout transiently reads as TODAY rather than DONE, which can
    // auto-open it before this assertion ever runs. Guard against clicking
    // an already-open row closed: check and click in the same tick, with no
    // `await` between them, so nothing else can interleave.
    const dayRow = await screen.findByText("Day 1");
    if (!dayRow.closest(".week-item")?.querySelector(".week-detail")) {
      fireEvent.click(dayRow);
    }

    expect(await screen.findByText(/4 sets/)).toBeTruthy();
    expect(screen.getByText(/47 MIN/)).toBeTruthy();
  });

  it("shows the selected calendar date with the Program day", async () => {
    const datedWorkout = { ...WORKOUT, scheduled_date: todayLocalIso() };
    getPlannedWorkouts.mockResolvedValue({
      data: { programs: [PROGRAM], workouts: [datedWorkout] },
      fromCache: false,
      stale: null,
    });
    render(<Today userId="u1" presentation="program" />);

    expect(
      await screen.findByText(formatPlannedDate(todayLocalIso())),
    ).toBeTruthy();
  });
});

describe("Today: saved plan write recovery", () => {
  it("retries an ambiguous template copy from its saved payload without history preflight", async () => {
    getPendingPlanCreatesMock.mockResolvedValue([{
      action: "apply-template",
      intent: "deleted-template:2026-10-04",
      operationId: "operation-1",
      createdAt: 1,
      payload: {
        programId: "program-1",
        createConfirmedProgram: false,
        workout: { label: "Saved Pull", scheduled_date: "2026-10-04", is_template: false },
        prescriptions: [],
      },
    }]);
    render(<Today userId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Retry workout" }));
    await waitFor(() => expect(retryPendingPlanCreateMock).toHaveBeenCalledWith("apply-template", "deleted-template:2026-10-04"));
    expect(getLastActualsMock).not.toHaveBeenCalled();
    expect(navigateMock).toHaveBeenCalledWith("/plan/replayed-day", expect.any(Object));
  });

  it("lets the signed-in owner explicitly cancel a held saved plan write", async () => {
    vi.spyOn(window, "confirm").mockReturnValue(true);
    getPendingPlanCreatesMock.mockResolvedValue([{
      action: "apply-template",
      intent: "template-a:2026-10-04",
      operationId: "operation-2",
      createdAt: 1,
      payload: {
        programId: null,
        createConfirmedProgram: true,
        workout: { label: "Saved Push", scheduled_date: "2026-10-04", is_template: false },
        prescriptions: [],
      },
    }]);
    render(<Today userId="u1" />);
    fireEvent.click(await screen.findByRole("button", { name: "Forget saved copy" }));
    await waitFor(() => expect(cancelPendingPlanCreateMock).toHaveBeenCalledWith("apply-template", "template-a:2026-10-04"));
  });
});

describe("Today Train week navigation", () => {
  it("opens a selected real week day in Program without starting that day", async () => {
    // Keep tomorrow inside the same displayed week regardless of the day the
    // suite happens to run (Sunday's tomorrow belongs to next week's strip).
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(2026, 9, 1, 12));
    const today = todayLocalIso();
    const tomorrow = addDays(today, 1);
    const todayButtonName = new RegExp(
      `${parseLocalDate(today).toLocaleDateString("en-GB", { weekday: "long" })} ${parseLocalDate(today).getDate()}, done, open program`,
      "i",
    );
    const todayWorkout = { ...WORKOUT, id: "today-workout", scheduled_date: today };
    const nextWorkout = {
      ...WORKOUT,
      id: "next-workout",
      label: "Next day",
      scheduled_date: tomorrow,
    };
    const laterWorkout = {
      ...WORKOUT,
      id: "later-workout",
      label: "Later week",
      scheduled_date: addDays(today, 8),
    };
    getPlannedWorkouts.mockResolvedValue({
      data: { programs: [PROGRAM], workouts: [todayWorkout, nextWorkout, laterWorkout] },
      fromCache: false,
      stale: null,
    });
    getDoneWorkoutIds.mockResolvedValue({ data: [todayWorkout.id], fromCache: false, stale: null });

    const view = render(<Today userId="u1" presentation="train" />);

    // Train's own strip (feat/train-d): one link per day of THIS week, each
    // naming its state in words and opening Program; it never starts a day.
    const week = await screen.findByRole("navigation", { name: /this week/i });
    const dayName = (iso: string) =>
      `${parseLocalDate(iso).toLocaleDateString("en-GB", { weekday: "long" })} ${parseLocalDate(iso).getDate()}`;
    const tomorrowLink = screen.getByRole("link", {
      name: new RegExp(`${dayName(tomorrow)}, upcoming, open program`, "i"),
    });
    expect(week.contains(tomorrowLink)).toBe(true);
    expect(tomorrowLink.getAttribute("href")).toBe(`/program?date=${tomorrow}`);
    expect(tomorrowLink.getAttribute("aria-current")).toBeNull();
    expect((await screen.findByRole("link", { name: todayButtonName })).getAttribute("aria-current")).toBe("date");
    expect(navigateMock).not.toHaveBeenCalledWith("/session");

    // Returning from Program after choosing an earlier week keeps Program's
    // selection there, while Train remains anchored to the live current week.
    view.rerender(<Today userId="u1" presentation="program" />);
    const earlierDate = addDays(today, -7);
    const earlierButton = view.container.querySelector<HTMLButtonElement>(
      `.week-cell[aria-label="${parseLocalDate(earlierDate).toLocaleDateString("en-GB", { weekday: "long" })} ${parseLocalDate(earlierDate).getDate()}, rest day"]`,
    );
    expect(earlierButton).not.toBeNull();
    fireEvent.click(earlierButton!);
    expect(earlierButton?.getAttribute("aria-current")).toBe("date");

    view.rerender(<Today userId="u1" presentation="train" />);
    expect(screen.getByRole("navigation", { name: /this week/i })).toBeTruthy();
    expect(screen.getByRole("link", { name: todayButtonName }).getAttribute("aria-current")).toBe("date");
  });
});
