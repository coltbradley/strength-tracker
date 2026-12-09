// @vitest-environment jsdom

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, render, screen, waitFor } from "@testing-library/react";
import { fireEvent } from "@testing-library/react";
import { MemoryRouter, Route, Routes, useLocation, useNavigate } from "react-router-dom";
import { TrainHome } from "../components/TrainHome";

const { getPlannedWorkouts, getResolvedPrescriptions, getExercises, updatePlannedWorkout, addPrescriptionGroups, addSupersetGroups, applyPlanEdit, cacheGet, toast } = vi.hoisted(() => ({
  getPlannedWorkouts: vi.fn(),
  getResolvedPrescriptions: vi.fn(),
  getExercises: vi.fn(),
  updatePlannedWorkout: vi.fn(),
  addPrescriptionGroups: vi.fn(),
  addSupersetGroups: vi.fn(),
  applyPlanEdit: vi.fn(),
  cacheGet: vi.fn(),
  toast: vi.fn(),
}));

vi.mock("../lib/data", () => ({
  applyPlanEdit: (...args: unknown[]) => applyPlanEdit(...args),
  getPlannedWorkouts: (...args: unknown[]) => getPlannedWorkouts(...args),
  getResolvedPrescriptions: (...args: unknown[]) => getResolvedPrescriptions(...args),
  getExercises: (...args: unknown[]) => getExercises(...args),
  updatePlannedWorkout: (...args: unknown[]) => updatePlannedWorkout(...args),
  addPrescriptionGroups: (...args: unknown[]) => addPrescriptionGroups(...args),
  addSupersetGroups: (...args: unknown[]) => addSupersetGroups(...args),
  reorderPrescriptions: vi.fn(),
  saveWorkoutAsTemplate: vi.fn(),
  deletePlannedWorkout: vi.fn(),
  deletePrescription: vi.fn(),
  PlanEditRefused: class PlanEditRefused extends Error {},
  duplicatePlannedWorkout: vi.fn(),
  swapWorkoutOrder: vi.fn(),
  isPlannedDayLocked: vi.fn().mockResolvedValue(false),
  weekOrder: (a: { day_index: number }, b: { day_index: number }) => a.day_index - b.day_index,
}));

vi.mock("../lib/db", () => ({
  cacheKeys: { activeSession: "activeSession" },
  cacheGet: (...args: unknown[]) => cacheGet(...args),
}));
vi.mock("../lib/errors", () => ({ reportError: vi.fn(), toast: (...args: unknown[]) => toast(...args) }));
vi.mock("../hooks/useUnit", () => ({ useUnit: () => "lb" }));
vi.mock("../lib/settings", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../lib/settings")>()),
  getSetting: () => ({ kg: 20, lb: 45 }),
}));
vi.mock("../hooks/useDragList", () => ({
  useDragList: (keys: string[]) => ({ order: keys, handlers: () => ({}) }),
}));
vi.mock("../components/Stepper", () => ({
  Stepper: ({ label, value, onChange }: {
    label: string;
    value: number;
    onChange: (next: number) => void;
  }) => (
    <button type="button" aria-label={`${label} plus`} onClick={() => onChange(value + 1)} />
  ),
}));
vi.mock("../components/NumberPad", () => ({ NumberPad: () => null }));
vi.mock("../components/NewExerciseSheet", () => ({ NewExerciseSheet: () => null }));
vi.mock("../components/SetSchemeSheet", () => ({
  SetSchemeSheet: ({ onSave }: { onSave: (groups: unknown[]) => void }) => (
    <button type="button" onClick={() => onSave([{
      sets: 3,
      reps_min: 8,
      reps_max: 8,
      load_kg: 20,
      set_type: "working",
      rest_seconds: 90,
      superset_group: 1,
      section: null,
      tracking: "reps",
      load_entry: "total",
      entered_load: 20,
      entered_unit: "kg",
    }])}>Save scheme</button>
  ),
}));
vi.mock("../components/Note", () => ({ Note: () => null }));
vi.mock("../components/ExercisePicker", () => ({
  ExercisePicker: ({ onPick }: { onPick: (exercise: { id: string; name: string; equipment: string }) => void }) => <>
    <button type="button" onClick={() => onPick({ id: "barbell-row", name: "Barbell Row", equipment: "barbell" })}>Pick Barbell Row</button>
    <button type="button" onClick={() => onPick({ id: "cable-row", name: "Cable Row", equipment: "cable" })}>Pick Cable Row</button>
  </>,
}));

import { Plan } from "./Plan";

// A-05: Plan starts a prescriptions read for the day in the URL and applied
// whatever came back, so a slow read for the PREVIOUS day could land after
// the new day's and fill the editor with the wrong workout's exercises, where
// an edit would then be written against the wrong rows.

const day = (id: string, label: string, day_index: number) => ({
  id,
  program_id: "program-1",
  day_index,
  label,
  notes: null,
  scheduled_date: null,
  plan_note: null,
  skipped_at: null,
  exercise_count: 1,
});

function deferred<T>() {
  let resolve!: (v: T) => void;
  let reject!: (reason?: unknown) => void;
  const promise = new Promise<T>((r, j) => { resolve = r; reject = j; });
  return { promise, resolve, reject };
}

beforeEach(() => {
  vi.clearAllMocks();
  getPlannedWorkouts.mockResolvedValue({
    data: { programs: [], workouts: [day("workout-1", "Day 1", 0), day("workout-2", "Day 2", 1)] },
  });
  getExercises.mockResolvedValue({ data: [] });
  getResolvedPrescriptions.mockResolvedValue({ data: [] });
  cacheGet.mockResolvedValue(undefined);
});

afterEach(cleanup);

function LocationProbe() {
  const location = useLocation();
  return <output aria-label="Current location">{`${location.pathname}${location.search}`}</output>;
}

function RouteControls() {
  const navigate = useNavigate();
  return <button type="button" onClick={() => navigate("/plan/workout-2")}>Open day two</button>;
}

function ProgramEntry() {
  const navigate = useNavigate();
  return <button type="button" onClick={() => navigate("/plan/workout-1", { state: { planReturn: { pathname: "/program", date: "2099-09-23" } } })}>Edit program day</button>;
}

function InvalidReturnEntry({ date }: { date: string }) {
  const navigate = useNavigate();
  return <button type="button" onClick={() => navigate("/plan/workout-1", { state: { planReturn: { pathname: "/program", date } } })}>Open with return date</button>;
}

function UnknownReturnEntry() {
  const navigate = useNavigate();
  return <button type="button" onClick={() => navigate("/plan/workout-1", { state: { planReturn: { pathname: "https://example.invalid", date: "2099-09-23" } } })}>Open with unsafe return</button>;
}

function TrainEntry() {
  const workout = {
    ...day("workout-1", "Day 1", 0),
    scheduled_date: "2099-09-23",
  } as never;
  return <TrainHome
    dateContext="TODAY · WEDNESDAY 23 SEPTEMBER"
    programName="Program"
    loading={false}
    loadIssue={null}
    workout={{ workout, state: "DRAFT" }}
    prescriptions={[]}
    prescriptionLoadState="loaded"
    active={null}
    recovery={null}
    startEnabled
    onStart={() => {}}
    onOpenCoach={() => {}}
  />;
}

function HistoryBack() {
  const navigate = useNavigate();
  return <button type="button" onClick={() => navigate(-1)}>History back</button>;
}

function TestRouter({ entries = ["/plan/workout-1"] }: { entries?: string[] }) {
  return (
    <MemoryRouter initialEntries={entries}>
      <LocationProbe />
      <HistoryBack />
      <Routes>
        <Route path="/sentinel" element={<div>Sentinel route</div>} />
        <Route path="/program" element={<ProgramEntry />} />
        <Route path="/bad-date" element={<InvalidReturnEntry date="2099-02-30" />} />
        <Route path="/unsafe" element={<UnknownReturnEntry />} />
        <Route path="/" element={<TrainEntry />} />
        <Route path="/plan/:id" element={<><Plan /><RouteControls /></>} />
      </Routes>
    </MemoryRouter>
  );
}

describe("Plan navigation between days", () => {
  it("never shows the previous day's prescriptions after the route changes (A-05)", async () => {
    const slowDay1 = deferred<{ data: unknown[] }>();
    getResolvedPrescriptions.mockImplementation((id: string) =>
      id === "workout-1"
        ? slowDay1.promise
        : Promise.resolve({ data: [{ ...prescription("press", "Overhead press", 0, null), planned_workout_id: "workout-2" }] }),
    );

    render(<TestRouter />);
    fireEvent.click(screen.getByRole("button", { name: "Open day two" }));
    expect(await screen.findByRole("button", { name: /Overhead press/ })).toBeTruthy();

    // Day 1's read finally answers, after Day 2's.
    slowDay1.resolve({ data: [prescription("squat", "Back squat", 0, null)] });
    await new Promise((r) => setTimeout(r, 20));

    expect(screen.queryByRole("button", { name: /Back squat/ })).toBeNull();
    expect(screen.getByRole("button", { name: /Overhead press/ })).toBeTruthy();
  });

  it("returns a Program-origin edit to the selected date and replaces the editor history entry", async () => {
    render(<TestRouter entries={["/sentinel", "/program?date=2099-09-23"]} />);
    fireEvent.click(screen.getByRole("button", { name: "Edit program day" }));
    expect(await screen.findByRole("button", { name: /PROGRAM/i })).toBeTruthy();
    fireEvent.click(await screen.findByRole("button", { name: "Done planning" }));
    await waitFor(() => expect(screen.getByLabelText("Current location").textContent).toBe("/program?date=2099-09-23"));
    fireEvent.click(await screen.findByRole("button", { name: "History back" }));
    expect(await screen.findByRole("button", { name: "Edit program day" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Done planning" })).toBeNull();
  });

  it("returns a Train-origin edit to Train with its selected date", async () => {
    render(<TestRouter entries={["/sentinel", "/?date=2099-09-23"]} />);
    fireEvent.click(screen.getByRole("link", { name: "Fill in this day" }));
    expect(await screen.findByRole("button", { name: /TRAIN/i })).toBeTruthy();
    fireEvent.click(await screen.findByRole("button", { name: "Done planning" }));
    await waitFor(() => expect(screen.getByLabelText("Current location").textContent).toBe("/?date=2099-09-23"));
  });

  it("uses Train as the safe default for a direct editor link", async () => {
    render(<TestRouter entries={["/plan/workout-1"]} />);
    expect(await screen.findByRole("button", { name: /TRAIN/i })).toBeTruthy();
    fireEvent.click(await screen.findByRole("button", { name: "Done planning" }));
    await waitFor(() => expect(screen.getByLabelText("Current location").textContent).toBe("/"));
  });

  it("drops impossible dates from the validated return destination", async () => {
    render(<TestRouter entries={["/bad-date"]} />);
    fireEvent.click(screen.getByRole("button", { name: "Open with return date" }));
    fireEvent.click(await screen.findByRole("button", { name: "Done planning" }));
    await waitFor(() => expect(screen.getByLabelText("Current location").textContent).toBe("/program"));
  });

  it("rejects an unknown return path instead of navigating externally", async () => {
    render(<TestRouter entries={["/unsafe"]} />);
    fireEvent.click(screen.getByRole("button", { name: "Open with unsafe return" }));
    fireEvent.click(await screen.findByRole("button", { name: "Done planning" }));
    await waitFor(() => expect(screen.getByLabelText("Current location").textContent).toBe("/"));
  });

  it("does not let a late old-day read error replace the current day's success", async () => {
    const lateError = deferred<{ data: unknown[] }>();
    getResolvedPrescriptions.mockImplementation((id: string) => id === "workout-1"
      ? lateError.promise
      : Promise.resolve({ data: [{ ...prescription("press", "Overhead press", 0, null), planned_workout_id: "workout-2" }] }));
    render(<TestRouter />);
    fireEvent.click(screen.getByRole("button", { name: "Open day two" }));
    expect(await screen.findByRole("button", { name: /Overhead press/ })).toBeTruthy();
    lateError.reject(new Error("old day failed"));
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(screen.queryByText(/couldn't load exercises/i)).toBeNull();
    expect(screen.getByRole("button", { name: /Overhead press/ })).toBeTruthy();
  });
});

describe("Plan editor's today", () => {
  it("keeps up with the clock: past midnight a day dated today stops offering Today (ST-184, E-8)", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      vi.setSystemTime(new Date(2026, 11, 7, 23, 59, 0));
      getPlannedWorkouts.mockResolvedValue({
        data: { programs: [], workouts: [{ ...day("workout-1", "Day 1", 0), scheduled_date: "2026-12-08" }] },
      });
      render(<TestRouter />);
      // Monday night, a Tuesday day: "Today" moves it to Monday.
      expect(await screen.findByRole("button", { name: "Today" })).toBeTruthy();

      // Past midnight, without a remount: the day IS today now.
      vi.setSystemTime(new Date(2026, 11, 8, 0, 1, 0));
      await act(async () => {
        window.dispatchEvent(new Event("online"));
      });
      expect(screen.queryByRole("button", { name: "Today" })).toBeNull();
    } finally {
      vi.useRealTimers();
    }
  });
});

function prescription(
  exercise_id: string,
  exercise_name: string,
  position: number,
  superset_group: number | null,
) {
  return {
    id: `${exercise_id}-rx`,
    planned_workout_id: "workout-1",
    exercise_id,
    exercise_name,
    position,
    sets: 3,
    reps_min: 8,
    reps_max: 8,
    rest_seconds: null,
    notes: null,
    load_kg: 20,
    load_pct_tm: null,
    tm_kg: null,
    resolved_load_kg: 20,
    plate_load_kg: null,
    superset_group,
    section: null,
    tracking: "reps",
    set_type: "working",
    load_entry: null,
  };
}
