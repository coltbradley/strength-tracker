// @vitest-environment jsdom
//
// PLAN-5: closing the sheet after a TM write used to call
// window.location.reload(), and the gear is reachable mid-session, so staged
// reps, load and a half-typed note went with it. It now announces the change
// on the plan-changed channel and closes.

import "fake-indexeddb/auto";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
} from "@testing-library/react";
import { TrainingMaxSheet } from "./TrainingMaxSheet";
import { onPlanChanged } from "../lib/planChanges";
import { notifyCoachDataChanged } from "../lib/coachChanges";
import { resetDbForTests } from "../lib/db";
import { viWaitFor } from "../test-wait";

const h = vi.hoisted(() => ({ setTrainingMax: vi.fn(), getTrainingMaxes: vi.fn() }));

vi.mock("../lib/data", async (orig) => ({
  ...(await orig<typeof import("../lib/data")>()),
  getExercises: () => Promise.resolve({ data: [], fromCache: false }),
  getTrainingMaxes: h.getTrainingMaxes,
  getUnresolvedTmExercises: () =>
    Promise.resolve([{ exercise_id: "bench", exercise_name: "Bench Press" }]),
  setTrainingMax: h.setTrainingMax,
}));

const reload = vi.fn();
let unsubscribe: (() => void) | null = null;
const planChanged = vi.fn();

beforeEach(() => {
  resetDbForTests();
  h.setTrainingMax.mockReset();
  h.setTrainingMax.mockResolvedValue(undefined);
  h.getTrainingMaxes.mockReset();
  h.getTrainingMaxes.mockResolvedValue({ data: [], fromCache: false, stale: null });
  reload.mockReset();
  planChanged.mockReset();
  vi.spyOn(window, "location", "get").mockReturnValue({
    ...window.location,
    reload,
  } as unknown as Location);
  unsubscribe = onPlanChanged(planChanged);
});

afterEach(() => {
  unsubscribe?.();
  cleanup();
  vi.restoreAllMocks();
});

async function setBenchTm() {
  fireEvent.click(await screen.findByRole("button", { name: /Bench Press/ }));
  for (const k of ["1", "0", "0"])
    fireEvent.click(screen.getByRole("button", { name: k }));
  await act(async () => {
    fireEvent.click(screen.getByRole("button", { name: "SET TM" }));
  });
  await viWaitFor(() => expect(h.setTrainingMax).toHaveBeenCalled());
}

describe("TrainingMaxSheet", () => {
  it("PLAN-5: closing after a write notifies plan consumers and never reloads the page", async () => {
    const onClose = vi.fn();
    render(<TrainingMaxSheet onClose={onClose} />);
    await setBenchTm();
    expect(planChanged).not.toHaveBeenCalled();

    fireEvent.click(screen.getAllByRole("button", { name: /close/i })[0]!);

    expect(onClose).toHaveBeenCalledTimes(1);
    expect(planChanged).toHaveBeenCalledTimes(1);
    expect(reload).not.toHaveBeenCalled();
  });

  it("closing without a change announces nothing", async () => {
    const onClose = vi.fn();
    render(<TrainingMaxSheet onClose={onClose} />);
    await screen.findByRole("button", { name: /Bench Press/ });
    fireEvent.click(screen.getAllByRole("button", { name: /close/i })[0]!);
    expect(onClose).toHaveBeenCalledTimes(1);
    expect(planChanged).not.toHaveBeenCalled();
    expect(reload).not.toHaveBeenCalled();
  });

  it("keeps up with the clock: left open past midnight, today moves with it (ST-184, E-8)", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      vi.setSystemTime(new Date(2026, 11, 7, 23, 59, 0));
      h.getTrainingMaxes.mockResolvedValue({
        data: [
          { id: "tm1", exercise_id: "bench", value_kg: 100, effective_date: "2026-11-01" },
          { id: "tm2", exercise_id: "bench", value_kg: 105, effective_date: "2026-12-08" },
        ],
        fromCache: false,
        stale: null,
      });
      render(<TrainingMaxSheet onClose={() => {}} />);
      // Monday night: tomorrow's 105 is scheduled, and a new value defaults to today.
      expect(await screen.findByText(/SCHEDULED/)).toBeTruthy();
      const date = screen.getByLabelText("effective date for the next training max") as HTMLInputElement;
      expect(date.value).toBe("2026-12-07");

      // Past midnight, without a remount: useLocalToday re-reads the clock.
      vi.setSystemTime(new Date(2026, 11, 8, 0, 1, 0));
      await act(async () => {
        window.dispatchEvent(new Event("online"));
      });
      expect(screen.queryByText(/SCHEDULED/)).toBeNull();
      expect(date.value).toBe("2026-12-08");

      // A date the lifter picked stays picked through the next rollover.
      fireEvent.change(date, { target: { value: "2026-12-20" } });
      vi.setSystemTime(new Date(2026, 11, 9, 0, 1, 0));
      await act(async () => {
        window.dispatchEvent(new Event("online"));
      });
      expect(date.value).toBe("2026-12-20");
      // ...and TODAY goes back to following the clock.
      fireEvent.click(screen.getByRole("button", { name: "TODAY" }));
      expect(date.value).toBe("2026-12-09");
    } finally {
      vi.useRealTimers();
    }
  });

  it("refreshes its current values after a coach training-max write", async () => {
    render(<TrainingMaxSheet onClose={() => {}} />);
    await screen.findByRole("button", { name: /Bench Press/ });
    expect(h.getTrainingMaxes).toHaveBeenCalledTimes(1);

    await act(async () => notifyCoachDataChanged(["trainingMaxes"]));
    await viWaitFor(() => expect(h.getTrainingMaxes).toHaveBeenCalledTimes(2));
  });
});
