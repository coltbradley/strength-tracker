// @vitest-environment jsdom
//
// Supersets, member by member, end to end through Session. A round is A1 then
// A2: each member is its own durable write, the NOW member owns the dock, and
// the rest runs once, after the round's last member. Regressions here:
//  H1 a skipped member counts as finished, so the partner is never stranded
//  H3 the in-round gap is not a rest: A2 records rest_seconds_actual null
//     and the next A1 carries the measured rest of the whole round

import "fake-indexeddb/auto";

import { IDBFactory } from "fake-indexeddb";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, configure, fireEvent, render, screen, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { cacheDelete, cacheGet, cacheKeys, cacheSet, resetDbForTests } from "../lib/db";
import { resetAllSettings } from "../lib/settings";
import type { ActiveSession, ResolvedPrescriptionRow, SetInsert } from "../lib/types";

const extraCache = vi.hoisted(() => ({ blocked: false, write: vi.fn() }));
vi.mock("../lib/db", async (original) => {
  const actual = await original<typeof import("../lib/db")>();
  return { ...actual, cacheSet: async (...args: Parameters<typeof actual.cacheSet>) => {
    if (extraCache.blocked && args[0] === actual.cacheKeys.sessionExtras("session-aud-1")) await extraCache.write();
    await actual.cacheSet(...args);
  } };
});

vi.mock("../lib/data", async () => {
  const actual =
    await vi.importActual<typeof import("../lib/data")>("../lib/data");
  const serverSets = vi.fn(async (_sessionId: string) => [] as SetInsert[] | null);
  return {
    ...actual,
    getExercises: vi.fn(async () => ({ data: [] })),
    getLastActuals: vi.fn(async () => ({ data: {} })),
    getServerSessionSets: serverSets,
    readServerSessionSets: async (sessionId: string) => {
      const data = await serverSets(sessionId) as SetInsert[] | null;
      return { data: data ?? [], complete: data !== null, emptyConfirmed: data?.length === 0, fromCache: false, stale: null, cacheRevision: 1 };
    },
    getSetNotesByIds: vi.fn(async () => ({})),
    getExactSetReceiptIds: vi.fn(async () => ({ setIds: new Set<string>(), voidIds: new Set<string>() })),
  };
});

vi.mock("../lib/currentUser", () => ({
  getCurrentUserId: () => "aaaaaaaa-1111-4111-8111-111111111111",
  onUserChange: () => () => undefined,
}));

vi.mock("../lib/sync", () => ({
  outbox: {
    pendingSets: vi.fn(async () => []),
    pendingVoidIds: vi.fn(async () => new Set<string>()),
    enqueue: vi.fn(async () => undefined),
    enqueueBatch: vi.fn(async () => undefined),
    enqueueCorrection: vi.fn(async () => undefined),
    inspect: vi.fn(async () => []),
    correctionLinks: vi.fn(async () => ({})),
    subscribe: vi.fn(() => () => undefined),
    subscribeSynced: vi.fn(() => () => undefined),
    getStatus: vi.fn(() => ({ pending: 0, dead: 0, held: 0, state: "idle", lastError: null })),
    isStatusKnown: vi.fn(() => true),
  },
}));

import { Session } from "./Session";
import { outbox } from "../lib/sync";
import { getExercises, getLastActuals, getServerSessionSets } from "../lib/data";

// #148: every wait in this file is bounded at 5 s, not the 1 s default of
// findBy* and vi.waitFor, and each test and hook at 30 s, not 5 and 10 s. On
// a throttled CPU the first render alone (IndexedDB cache reads, the mocked
// fetches, several effects) took over a second, so the verdict depended on
// the machine's speed. A wait still fails when what it waits for never
// happens.
configure({ asyncUtilTimeout: 5_000 });
vi.setConfig({ testTimeout: 30_000, hookTimeout: 30_000 });
function waitFor<T>(check: () => T | Promise<T>) {
  return vi.waitFor(check, { timeout: 5_000 });
}

const active: ActiveSession = {
  id: "session-aud-1",
  planned_workout_id: "workout-1",
  started_at: "2026-09-12T12:00:00.000Z",
  workout_label: "Push",
  plan_note: null,
  coach_note: null,
};

function pair(sets = 2): ResolvedPrescriptionRow[] {
  return [
    { ...rx("bench", "bench-press", "Bench Press", 20, sets), superset_group: 1 },
    { ...rx("row", "barbell-row", "Barbell Row", 20, sets), superset_group: 1, position: 1 },
  ];
}

function rx(
  id: string,
  exerciseId: string,
  name: string,
  loadKg: number | null,
  sets = 3,
): ResolvedPrescriptionRow {
  return {
    id,
    planned_workout_id: "workout-1",
    exercise_id: exerciseId,
    exercise_name: name,
    position: 0,
    sets,
    reps_min: 5,
    reps_max: 5,
    rest_seconds: 90,
    notes: null,
    load_kg: loadKg,
    load_pct_tm: null,
    tm_kg: null,
    resolved_load_kg: loadKg,
    plate_load_kg: null,
    superset_group: null,
    tracking: "reps",
  };
}

async function seed(rows: ResolvedPrescriptionRow[], sets: SetInsert[] = []) {
  await cacheSet(cacheKeys.activeSession, active);
  await cacheSet(cacheKeys.sessionRx(active.id), rows);
  await cacheSet(cacheKeys.sessionSets(active.id), sets);
  vi.mocked(getServerSessionSets).mockResolvedValue(sets as never);
}

function equipment(...rows: Array<[string, string, string]>) {
  vi.mocked(getExercises).mockResolvedValue({
    data: rows.map(([id, name, eq]) => ({ id, name, equipment: eq })),
  } as never);
}

function renderSession() {
  render(
    <MemoryRouter>
      <Session />
    </MemoryRouter>,
  );
}

function queuedSets(): SetInsert[] {
  return vi
    .mocked(outbox.enqueue)
    .mock.calls.map(([op]) => op)
    .filter((op) => op.kind === "insert" && op.table === "sets")
    .map((op) => (op as { payload: SetInsert }).payload);
}

beforeEach(() => {
  extraCache.blocked = false;
  extraCache.write.mockReset();
  globalThis.indexedDB = new IDBFactory();
  resetDbForTests();
  resetAllSettings();
  vi.clearAllMocks();
  vi.mocked(getExercises).mockResolvedValue({ data: [] } as never);
  vi.mocked(getLastActuals).mockResolvedValue({
    data: {},
    fromCache: false,
    stale: null,
  } as never);
  vi.mocked(outbox.enqueue).mockResolvedValue(undefined);
  vi.mocked(outbox.enqueueBatch).mockResolvedValue(undefined);
  vi.mocked(outbox.enqueueCorrection).mockResolvedValue(undefined);
  vi.mocked(outbox.inspect).mockResolvedValue([]);
  vi.mocked(outbox.correctionLinks).mockResolvedValue({});
  vi.mocked(outbox.subscribe).mockReturnValue(() => undefined);
  vi.mocked(outbox.subscribeSynced).mockReturnValue(() => undefined);
  vi.mocked(outbox.getStatus).mockReturnValue({ pending: 0, dead: 0, held: 0, state: "idle", lastError: null });
  vi.mocked(outbox.isStatusKnown).mockReturnValue(true);
});

afterEach(() => {
  cleanup();
  resetAllSettings();
});


const pause = (ms = 260) =>
  act(async () => {
    await new Promise((r) => setTimeout(r, ms));
  });

async function logMember(tag: string, expectedWrites: number) {
  fireEvent.click(await screen.findByRole("button", { name: `Log ${tag}` }));
  await waitFor(() => expect(queuedSets()).toHaveLength(expectedWrites));
  // the duplicate-tap lock holds for 200 ms
  await pause();
}

const exList = () => equipment(
  ["bench-press","Bench Press","barbell"],["barbell-row","Barbell Row","barbell"],
  ["back-squat","Back Squat","barbell"],["fly","Dumbbell Fly","dumbbell"]);


const today = () => fireEvent.click(screen.getByRole("button", { name: /^Today's workout/ }));

describe("N1 staged warmup never leaks into another exercise", () => {
  it("jumping from a warmup-staged squat to a superset logs a WORKING set", async () => {
    exList();
    await seed([
      { ...rx("sqw", "back-squat", "Back Squat", 60, 1), set_type: "warmup" },
      { ...rx("sq", "back-squat", "Back Squat", 100, 2) },
      { ...rx("bench", "bench-press", "Bench Press", 20, 2), superset_group: 1, position: 2 },
      { ...rx("row", "barbell-row", "Barbell Row", 20, 2), superset_group: 1, position: 3 },
    ]);
    renderSession();
    await screen.findByRole("heading", { name: "Back Squat" });
    await pause(120);
    today();
    fireEvent.click(await screen.findByRole("button", { name: /^A1 · Bench Press/ }));
    await screen.findByText("round 1 of 2");
    await pause(150);
    fireEvent.click(screen.getByRole("button", { name: "Log A1" }));
    await waitFor(() => expect(queuedSets()).toHaveLength(1));
    expect(queuedSets()[0].exercise_id).toBe("bench-press");
    expect(queuedSets()[0].set_type).toBe("working");
  });

  it("squat(warmup) -> bench -> squat -> bench still logs bench as working", async () => {
    exList();
    await seed([
      { ...rx("sqw", "back-squat", "Back Squat", 60, 1), set_type: "warmup" },
      { ...rx("sq", "back-squat", "Back Squat", 100, 2) },
      { ...rx("bench", "bench-press", "Bench Press", 60, 2), position: 2 },
    ]);
    renderSession();
    await screen.findByRole("heading", { name: "Back Squat" });
    await pause(120);
    const go = async (name: RegExp) => {
      today();
      fireEvent.click(await screen.findByRole("button", { name }));
      await pause(150);
    };
    await go(/^Bench Press/);
    await go(/^Back Squat/);
    await go(/^Bench Press/);
    fireEvent.click(document.querySelector(".focus-log") as HTMLElement);
    await waitFor(() => expect(queuedSets()).toHaveLength(1));
    expect(queuedSets()[0].exercise_id).toBe("bench-press");
    expect(queuedSets()[0].set_type).toBe("working");
  });
});

describe("N2 a just-logged set is never 'Needs review' while the exact read is slow", () => {
  it("LAST SET says On this phone immediately, with a hanging exact-id read", async () => {
    await seed([rx("bench", "bench-press", "Bench Press", 60, 3)]);
    const data = await import("../lib/data");
    vi.mocked(data.getExactSetReceiptIds).mockImplementation(
      () => new Promise(() => undefined) as never,
    );
    let notify: (() => void) | null = null;
    vi.mocked(outbox.subscribe).mockImplementation((f: () => void) => {
      notify = f;
      return () => undefined;
    });
    const entries: unknown[] = [];
    vi.mocked(outbox.inspect).mockImplementation(async () => entries as never);
    vi.mocked(outbox.enqueue).mockImplementation(async (op) => {
      entries.push({
        key: entries.length + 1,
        op,
        table: op.table,
        created_at: null,
        retries: 0,
        last_error: null,
        user_id: "aaaaaaaa-1111-4111-8111-111111111111",
      });
      notify?.();
    });
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    fireEvent.click(screen.getByRole("button", { name: "LOG SET" }));
    await screen.findByText("LAST SET");
    await pause(400);
    const receipts = [...document.querySelectorAll(".set-receipt")].map((e) => e.textContent ?? "");
    expect(receipts.length).toBeGreaterThan(0);
    for (const text of receipts) {
      expect(text).not.toMatch(/review/i);
      expect(text).toMatch(/On this phone|Sending/);
    }
  });
});

const cardLabels = () => [...document.querySelectorAll(".ss-card")].map((e) => e.getAttribute("aria-label") ?? "");
const pickFly = async () => {
  const options = await screen.findAllByText("Dumbbell Fly");
  fireEvent.click(options[options.length - 1]);
  await pause(100);
};

describe("N4 swap in a superset targets the member the key names", () => {
  it("after jumping to A2 the key still says Swap A1 and swaps A1 (the NOW member)", async () => {
    exList();
    await seed(pair(2));
    renderSession();
    await screen.findByText("round 1 of 2");
    await pause(80);
    today();
    fireEvent.click(await screen.findByRole("button", { name: /^A2 · Barbell Row/ }));
    await pause(80);
    fireEvent.click(screen.getByRole("button", { name: "Swap A1" }));
    await pickFly();
    const labels = cardLabels();
    expect(labels.find((l) => l.startsWith("A1 "))).toMatch(/Dumbbell Fly/);
    expect(labels.find((l) => l.startsWith("A2 "))).toMatch(/Barbell Row/);
  });

  it("with A1 skipped the key says Swap A2 and swaps A2", async () => {
    exList();
    await seed(pair(2));
    await cacheSet(cacheKeys.sessionSkips(active.id), ["bench"]);
    renderSession();
    await screen.findByText("round 1 of 2");
    await pause(80);
    fireEvent.click(screen.getByRole("button", { name: "Swap A2" }));
    await pickFly();
    const labels = cardLabels();
    expect(labels.find((l) => l.startsWith("A2 "))).toMatch(/Dumbbell Fly/);
    expect(labels.find((l) => l.startsWith("A1 "))).toMatch(/Bench Press/);
  });

  it("the More sheet's A2 button swaps A2 even while A1 is open", async () => {
    exList();
    await seed(pair(2));
    renderSession();
    await screen.findByText("round 1 of 2");
    await pause(80);
    fireEvent.click(screen.getByRole("button", { name: /^more options for/ }));
    const a2More = await screen.findByRole("group", { name: "A2 Barbell Row · more" });
    fireEvent.click(within(a2More).getByRole("button", { name: "SWAP EXERCISE" }));
    await pickFly();
    const labels = cardLabels();
    expect(labels.find((l) => l.startsWith("A2 "))).toMatch(/Dumbbell Fly/);
    expect(labels.find((l) => l.startsWith("A1 "))).toMatch(/Bench Press/);
  });
});

describe("N3 Add exercise in Focus moves the dock to the new exercise", () => {
  it("keeps submitted admission but does not steal focus after its editor closes", async () => {
    exList();
    await seed([rx("bench", "bench-press", "Bench Press", 60, 3)]);
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    today();
    fireEvent.click(await screen.findByRole("button", { name: "+ Add exercise" }));
    const picker = await screen.findByRole("dialog", { name: /ADD EXERCISE/i });
    fireEvent.click(within(picker).getAllByText(/Dumbbell Fly/)[0]);
    const editor = await screen.findByRole("dialog", { name: "Dumbbell Fly" });
    let release!: () => void;
    extraCache.blocked = true;
    extraCache.write.mockImplementation(() => new Promise<void>((r) => { release = r; }));
    fireEvent.click(within(editor).getByRole("button", { name: /^Add \d+ sets?$/ }));
    fireEvent.click(within(editor).getByRole("button", { name: "CLOSE" }));
    today();
    fireEvent.click(await screen.findByRole("button", { name: "+ Add exercise" }));
    const nextPicker = await screen.findByRole("dialog", { name: /ADD EXERCISE/i });
    fireEvent.click(within(nextPicker).getAllByText(/Back Squat/)[0]);
    await screen.findByRole("dialog", { name: "Back Squat" });
    await act(async () => { release(); });
    expect(await cacheGet<unknown[]>(cacheKeys.sessionExtras(active.id))).toHaveLength(1);
    expect(screen.getByRole("heading", { name: "Bench Press" })).toBeTruthy();
    expect(screen.queryByRole("dialog", { name: "Dumbbell Fly" })).toBeNull();
    expect(screen.getByRole("dialog", { name: "Back Squat" })).toBeTruthy();
  });
  it("does not publish a declaration after its cache was invalidated while saving", async () => {
    exList();
    await seed([rx("bench", "bench-press", "Bench Press", 60, 3)]);
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    today();
    fireEvent.click(await screen.findByRole("button", { name: "+ Add exercise" }));
    const picker = await screen.findByRole("dialog", { name: /ADD EXERCISE/i });
    fireEvent.click(within(picker).getAllByText(/Dumbbell Fly/)[0]);
    let release!: () => void;
    extraCache.blocked = true;
    extraCache.write.mockImplementation(() => new Promise<void>((r) => { release = r; }));
    fireEvent.click(await screen.findByRole("button", { name: /^Add \d+ sets?$/ }));
    await cacheDelete(cacheKeys.sessionExtras(active.id));
    await act(async () => { release(); });
    expect(screen.getByRole("heading", { name: "Bench Press" })).toBeTruthy();
    expect(screen.getByRole("button", { name: /^Add \d+ sets?$/ })).toBeTruthy();
    expect(await cacheGet(cacheKeys.sessionExtras(active.id))).toBeUndefined();
  });
  it("keeps a failed declaration retryable and admits one entry across repeated taps", async () => {
    exList();
    await seed([rx("bench", "bench-press", "Bench Press", 60, 3)]);
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    today();
    fireEvent.click(await screen.findByRole("button", { name: "+ Add exercise" }));
    const picker = await screen.findByRole("dialog", { name: /ADD EXERCISE/i });
    fireEvent.click(within(picker).getAllByText(/Dumbbell Fly/)[0]);
    const save = await screen.findByRole("button", { name: /^Add \d+ sets?$/ });
    let reject!: (error: Error) => void;
    extraCache.blocked = true;
    extraCache.write.mockImplementation(() => new Promise<void>((_r, r) => { reject = r; }));
    act(() => { fireEvent.click(save); fireEvent.click(save); });
    fireEvent.click(save); // after the busy-state render as well
    expect(extraCache.write).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("heading", { name: "Bench Press" })).toBeTruthy();
    await act(async () => { reject(new Error("quota exceeded")); });
    expect(screen.getByRole("button", { name: /^Add \d+ sets?$/ })).toBeTruthy();
    expect(await cacheGet(cacheKeys.sessionExtras(active.id))).toBeUndefined();
    extraCache.write.mockResolvedValue(undefined);
    fireEvent.click(screen.getByRole("button", { name: /^Add \d+ sets?$/ }));
    expect(await screen.findByRole("heading", { name: "Dumbbell Fly" })).toBeTruthy();
    expect(await cacheGet<unknown[]>(cacheKeys.sessionExtras(active.id))).toHaveLength(1);
  });
  it("picking an exercise already in the day edits and logs THAT exercise", async () => {
    exList();
    await seed([
      rx("bench", "bench-press", "Bench Press", 60, 3),
      { ...rx("squat", "back-squat", "Back Squat", 100, 3), position: 1 },
    ]);
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    today();
    fireEvent.click(await screen.findByRole("button", { name: "+ Add exercise" }));
    const dialog = await screen.findByRole("dialog", { name: /ADD EXERCISE/i });
    fireEvent.click(within(dialog).getAllByText(/Back Squat/)[0]);
    await pause(120);
    expect(screen.getByRole("heading", { name: "Back Squat" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "increase load by 2.5 kg" }));
    await pause(50);
    fireEvent.click(screen.getByRole("button", { name: /^LOG SET/ }));
    await waitFor(() => expect(queuedSets()).toHaveLength(1));
    expect(queuedSets()[0]).toMatchObject({ exercise_id: "back-squat", load_kg: 102.5 });
  });

  it("declaring a brand-new extra moves the dock to it", async () => {
    exList();
    await seed([rx("bench", "bench-press", "Bench Press", 60, 3)]);
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    today();
    fireEvent.click(await screen.findByRole("button", { name: "+ Add exercise" }));
    const dialog = await screen.findByRole("dialog", { name: /ADD EXERCISE/i });
    fireEvent.click(within(dialog).getAllByText(/Dumbbell Fly/)[0]);
    fireEvent.click(await screen.findByRole("button", { name: /^Add \d+ sets?$/ }));
    expect(await screen.findByRole("heading", { name: "Dumbbell Fly" })).toBeTruthy();
    await pause(120);
    fireEvent.click(screen.getByRole("button", { name: /^LOG SET/ }));
    await waitFor(() => expect(queuedSets()).toHaveLength(1));
    expect(queuedSets()[0]).toMatchObject({ exercise_id: "fly" });
  });
});

describe("N5 RPE reaches the A1 set just logged, mid-round", () => {
  it("after Log A1 the RPE key rates A1's set, not A2's staged one", async () => {
    exList();
    await seed(pair(2));
    renderSession();
    await screen.findByText("round 1 of 2");
    await pause(80);
    await logMember("A1", 1);
    const originalId = queuedSets()[0]!.id;
    fireEvent.click(screen.getByRole("button", { name: "RPE" }));
    const dialog = await screen.findByRole("dialog", { name: /^Rate .*A1|^Rate .*set 1/ });
    fireEvent.click(within(dialog).getByRole("button", { name: "rpe 8" }));
    await waitFor(() => expect(vi.mocked(outbox.enqueueCorrection)).toHaveBeenCalledTimes(1));
    const [, replacement, original] = vi.mocked(outbox.enqueueCorrection).mock.calls[0]!;
    expect(original).toBe(originalId);
    expect(replacement).toMatchObject({ rpe: 8, exercise_id: "bench-press" });
  });
});

describe("M6 (superset) the skip prompt does not survive the A1 to A2 hand-over", () => {
  it("an open skip prompt on A1 is gone once A2 is NOW", async () => {
    exList();
    await seed(pair(2));
    renderSession();
    await screen.findByText("round 1 of 2");
    await pause(80);
    fireEvent.click(screen.getByRole("button", { name: "Skip" }));
    expect(screen.getByRole("group", { name: "Skip reason" })).toBeTruthy();
    await logMember("A1", 1);
    expect(screen.queryByRole("group", { name: "Skip reason" })).toBeNull();
  });
});

describe("N10 a swapped exercise does not show the planned exercise's coach cue", () => {
  it("shows the cue until swapped, then not", async () => {
    exList();
    await seed([{ ...rx("bench", "bench-press", "Bench Press", 60, 3), notes: "Pause on the chest" }]);
    renderSession();
    await screen.findByRole("heading", { name: "Bench Press" });
    await pause(80);
    expect(document.querySelector(".focus-cue")?.textContent).toMatch(/Pause on the chest/);
    fireEvent.click(screen.getByRole("button", { name: "Swap" }));
    await pickFly();
    expect(document.querySelector(".focus-cue")).toBeNull();
  });
});

describe("N6 bodyweight + Add load stays reachable during a rest", () => {
  it("is still offered, and works, while the rest panel is showing", async () => {
    equipment(["push-up", "Push Up", "body only"]);
    await seed([rx("pushup", "push-up", "Push Up", null, 3)]);
    renderSession();
    await screen.findByRole("heading", { name: "Push Up" });
    await pause(120);
    fireEvent.click(screen.getByRole("button", { name: /^LOG SET/ }));
    await waitFor(() => expect(queuedSets()).toHaveLength(1));
    expect(await screen.findByRole("timer", { name: /^rest timer/ })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "+ Add load (belt or vest)" }));
    fireEvent.click(screen.getByRole("button", { name: /^increase added load/ }));
    await pause(260);
    fireEvent.click(screen.getByRole("button", { name: /^LOG SET/ }));
    await waitFor(() => expect(queuedSets()).toHaveLength(2));
    expect(queuedSets()[1]!.load_kg).toBeGreaterThan(0);
  });
});

describe("N9 skipping the partner mid-round closes the round", () => {
  it("A1 logged, A2 skipped: a rest starts from A1's set and A1's next set records it", async () => {
    exList();
    await seed(pair(2));
    renderSession();
    await screen.findByText("round 1 of 2");
    await pause(80);
    await logMember("A1", 1);
    expect(screen.queryByRole("timer", { name: /^rest timer/ })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Skip" }));
    fireEvent.click(screen.getByRole("button", { name: "No reason" }));
    expect(await screen.findByRole("timer", { name: /^rest timer/ })).toBeTruthy();
    await logMember("A1", 2);
    expect(queuedSets()[1]!.rest_seconds_actual).not.toBeNull();
  });
});
