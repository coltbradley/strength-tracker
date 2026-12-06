import { beforeEach, describe, expect, it, vi } from "vitest";

// A tiny in-memory PostgREST plus atomic RPC model for plan-copy paths.
type Row = Record<string, unknown>;
const state = vi.hoisted(() => ({
  tables: {} as Record<string, Row[]>,
  from: vi.fn(),
  rpc: vi.fn(),
  owner: "owner-a" as string | null,
  operations: new Map<string, { ownerId: string; action: string; intent: string; operationId: string; payload: unknown }>(),
  nextOperation: 1,
}));
const { tables, from, rpc } = state;

vi.mock("./supabase", () => ({ supabase: { from: state.from, auth: {
  getSession: vi.fn(async () => ({ data: { session: null }, error: null })),
  onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
}, rpc: state.rpc } }));
vi.mock("./currentUser", () => ({ getCurrentUserId: () => state.owner, onUserChange: () => () => undefined }));
vi.mock("./sessionCleanup", () => ({
  captureSessionCleanupFence: (ownerId: string | null) => ({
    isCurrent: () => ownerId !== null && ownerId === state.owner,
    release: () => undefined,
  }),
  cleanupClosedSessionCaches: vi.fn(),
}));
vi.mock("./planCreateOperation", () => ({
  getPendingPlanCreate: async (action: string, intent: string) => {
    const ownerId = state.owner;
    if (!ownerId) throw new Error("no owner");
    return state.operations.get(`${ownerId}:${action}:${intent}`);
  },
  listPendingPlanCreates: async () => [...state.operations.values()].filter((o) => o.ownerId === state.owner),
  getOrCreatePlanCreate: async (action: string, intent: string, build: (operationId: string) => unknown) => {
    const ownerId = state.owner;
    if (!ownerId) throw new Error("no owner");
    const key = `${ownerId}:${action}:${intent}`;
    const existing = state.operations.get(key);
    if (existing) return existing;
    const operationId = `00000000-0000-4000-8000-${String(state.nextOperation++).padStart(12, "0")}`;
    const value = { ownerId, action, intent, operationId, payload: await build(operationId) };
    state.operations.set(key, value);
    return value;
  },
  clearPlanCreate: async (action: string, intent: string, operationId?: string) => {
    const ownerId = state.owner;
    if (!ownerId) return false;
    const key = `${ownerId}:${action}:${intent}`;
    const value = state.operations.get(key);
    if (!value || (operationId && value.operationId !== operationId)) return false;
    state.operations.delete(key);
    return true;
  },
}));
vi.mock("./sync", () => ({ outbox: {} }));
vi.mock("./db", async (orig) => ({
  ...(await orig<typeof import("./db")>()),
  cacheDelete: async () => {},
  cacheDeleteByPrefix: async () => {},
}));

function atomicCreate(_name: string, args: Record<string, unknown>) {
  const operationId = args.p_operation_id as string;
  const old = (tables.planned_workouts ?? []).find((row) => row.id === operationId);
  if (old) return { data: { planned_workout_id: old.id, program_id: old.program_id, day_index: old.day_index, replayed: true }, error: null };
  let programId = args.p_program_id as string | null;
  if (!programId) {
    programId = "created-program";
    tables.programs = [...(tables.programs ?? []), { id: programId, confirmed_at: "now" }];
  }
  const siblings = (tables.planned_workouts ?? []).filter((row) => row.program_id === programId);
  const dayIndex = Math.max(-1, ...siblings.map((row) => row.day_index as number)) + 1;
  const workout = args.p_workout as Row;
  tables.planned_workouts = [...(tables.planned_workouts ?? []), {
    ...workout, id: operationId, user_id: args.p_user_id, program_id: programId, day_index: dayIndex,
  }];
  const prescriptions = args.p_prescriptions as Row[];
  tables.prescriptions = [...(tables.prescriptions ?? []), ...prescriptions];
  return { data: { planned_workout_id: operationId, program_id: programId, day_index: dayIndex, replayed: false }, error: null };
}

function builder(table: string) {
  let rows = tables[table] ?? (tables[table] = []);
  let cols: string[] | null = null;
  let single = false;
  const b = {
    select(c: string) {
      cols = c.split(",");
      return b;
    },
    eq(col: string, v: unknown) {
      rows = rows.filter((r) => r[col] === v);
      return b;
    },
    not() {
      return b;
    },
    is() {
      return b;
    },
    order(col: string, o?: { ascending?: boolean }) {
      const dir = o?.ascending === false ? -1 : 1;
      rows = [...rows].sort((x, y) =>
        (x[col] as number) < (y[col] as number) ? -dir : dir,
      );
      return b;
    },
    limit(n: number) {
      rows = rows.slice(0, n);
      return b;
    },
    single() {
      single = true;
      return b;
    },
    insert(payload: Row | Row[]) {
      const list = Array.isArray(payload) ? payload : [payload];
      calls.push({ table, rows: list });
      (tables[table] ?? (tables[table] = [])).push(...list);
      return Promise.resolve({ data: null, error: null });
    },
    then(resolve: (v: unknown) => unknown, reject?: (r: unknown) => unknown) {
      // Only the columns asked for come back, like PostgREST: a column the
      // select list forgets is a column the copy silently loses.
      const out = rows.map((r) =>
        cols ? Object.fromEntries(cols.map((c) => [c, r[c]])) : r,
      );
      return Promise.resolve({
        data: single ? (out[0] ?? null) : out,
        error: null,
      }).then(resolve, reject);
    },
  };
  return b;
}
const calls: { table: string; rows: Row[] }[] = [];
from.mockImplementation((t: string) => builder(t));
rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => atomicCreate(name, args));

import {
  applyTemplate,
  duplicatePlannedWorkout,
  createPlannedWorkout,
  saveWorkoutAsTemplate,
  cancelPendingPlannedWorkoutCreation,
  retryPendingPlannedWorkoutCreation,
} from "./data";
import type { PlannedWorkoutRow, ResolvedPrescriptionRow } from "./types";

const base = {
  sets: 3,
  reps_min: 5,
  reps_max: 5,
  load_kg: null,
  load_pct_tm: null,
  rest_seconds: null,
  notes: null,
  set_type: "working",
  section: null,
  tracking: "reps",
  superset_group: null,
  load_entry: null,
  entered_load: null,
  entered_unit: null,
};

/** A day with a warmup ramp, a superset, a sectioned row and a timed carry. */
const dayRows = (workoutId: string): Row[] => [
  {
    ...base,
    planned_workout_id: workoutId,
    exercise_id: "squat",
    position: 0,
    set_type: "warmup",
    load_kg: 60,
  },
  {
    ...base,
    planned_workout_id: workoutId,
    exercise_id: "squat",
    position: 1,
    load_kg: 100,
  },
  {
    ...base,
    planned_workout_id: workoutId,
    exercise_id: "row",
    position: 2,
    superset_group: 1,
  },
  {
    ...base,
    planned_workout_id: workoutId,
    exercise_id: "curl",
    position: 3,
    superset_group: 1,
  },
  {
    ...base,
    planned_workout_id: workoutId,
    exercise_id: "dead-bug",
    position: 4,
    section: "Activations",
    tracking: "done",
  },
  {
    ...base,
    planned_workout_id: workoutId,
    exercise_id: "carry",
    position: 5,
    tracking: "time",
    load_kg: 40,
    load_entry: "per_side",
    entered_load: 20,
    entered_unit: "kg",
  },
];

const STRUCTURE = [
  "position",
  "exercise_id",
  "set_type",
  "section",
  "tracking",
  "superset_group",
  "load_entry",
] as const;
const shape = (r: Row) => STRUCTURE.map((k) => r[k]);

const workout = {
  id: "w1",
  program_id: "p1",
  day_index: 0,
  label: "Lower",
  notes: null,
  plan_note: null,
  scheduled_date: "2026-10-05",
} as unknown as PlannedWorkoutRow;

beforeEach(() => {
  calls.length = 0;
  rpc.mockClear();
  state.operations.clear();
  state.nextOperation = 1;
  state.owner = "owner-a";
  for (const k of Object.keys(tables)) delete tables[k];
  tables.planned_workouts = [
    { id: "w1", program_id: "p1", day_index: 0, label: "Lower" },
  ];
  tables.prescriptions = dayRows("w1");
});

const inserted = (table: string) =>
  table === "prescriptions"
    ? tables.prescriptions!.filter((r) => r.planned_workout_id !== "w1")
    : calls.filter((c) => c.table === table).flatMap((c) => c.rows);

describe("PLAN-1: duplicating a day keeps its structure", () => {
  it("copies set_type, section, tracking and superset_group", async () => {
    const newId = await duplicatePlannedWorkout(workout, "2026-10-12");
    const copied = inserted("prescriptions");
    expect(copied.map(shape)).toEqual(dayRows("w1").map(shape));
    expect(copied.every((r) => r.planned_workout_id === newId)).toBe(true);
  });

  it("writes every defaulted column on every row (bulk-insert NULL union)", async () => {
    // a source row cached without the optional columns must not leave a key out
    tables.prescriptions = [
      {
        planned_workout_id: "w1",
        exercise_id: "squat",
        position: 0,
        sets: 3,
        reps_min: 5,
        reps_max: 5,
        load_kg: 100,
        load_pct_tm: null,
        rest_seconds: null,
        notes: null,
      },
      ...dayRows("w1")
        .slice(0, 1)
        .map((r) => ({ ...r, position: 1 })),
    ];
    await duplicatePlannedWorkout(workout, null);
    const copied = inserted("prescriptions");
    expect(copied[0]).toMatchObject({
      set_type: "working",
      tracking: "reps",
      section: null,
      superset_group: null,
    });
    expect(
      new Set(copied.map((r) => Object.keys(r).sort().join())),
    ).toHaveProperty("size", 1);
  });
});

describe("PLAN-2: template round trip keeps its structure", () => {
  it("save then apply reproduces superset, section, set_type and tracking", async () => {
    const rx = dayRows("w1").map((r, i) => ({
      ...r,
      id: `r${i}`,
      exercise_name: "x",
    })) as unknown as ResolvedPrescriptionRow[];
    const tplId = await saveWorkoutAsTemplate(workout, "Lower A", rx);

    const saved = tables.prescriptions!.filter(
      (r) => r.planned_workout_id === tplId,
    );
    expect(saved.map(shape)).toEqual(dayRows("w1").map(shape));

    const res = await applyTemplate(tplId, "p1", "2026-10-19", {});
    const applied = tables.prescriptions!.filter(
      (r) => r.planned_workout_id === res.workoutId,
    );
    expect(applied.map(shape)).toEqual(dayRows("w1").map(shape));
    expect(
      new Set(applied.map((r) => Object.keys(r).sort().join())),
    ).toHaveProperty("size", 1);
  });

  it("replays default-plan template creation after reload reveals the new program", async () => {
    tables.planned_workouts = [
      ...tables.planned_workouts!,
      { id: "tpl-a", program_id: "p1", day_index: 1, label: "Template", is_template: true },
    ];
    tables.prescriptions = [...tables.prescriptions!, ...dayRows("tpl-a")];
    const realRpc = rpc.getMockImplementation()!;
    let first = true;
    rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => {
      const result = await realRpc(name, args);
      if (first) {
        first = false;
        return { data: null, error: { message: "response lost", code: null } };
      }
      return result;
    });

    await expect(applyTemplate("tpl-a", null, "2026-10-19", {})).rejects.toThrow("response lost");
    const firstArgs = rpc.mock.calls[0]![1] as Record<string, unknown>;
    const operationId = firstArgs.p_operation_id;
    // Today now sees the parent created by the first transaction, but that
    // must not turn the retry into a new operation.
    await applyTemplate("tpl-a", "created-program", "2026-10-19", {});
    const retryArgs = rpc.mock.calls[1]![1] as Record<string, unknown>;
    expect(retryArgs.p_operation_id).toBe(operationId);
    expect(retryArgs.p_program_id).toBeNull();
    expect(tables.planned_workouts!.filter((r) => r.id === operationId)).toHaveLength(1);
  });

  it("retries the saved template copy after the template and prescriptions were deleted", async () => {
    tables.planned_workouts = [
      ...tables.planned_workouts!,
      { id: "tpl-gone", program_id: "p1", day_index: 1, label: "Saved Pull", is_template: true },
    ];
    tables.prescriptions = [...tables.prescriptions!, ...dayRows("tpl-gone")];
    const realRpc = rpc.getMockImplementation()!;
    let first = true;
    rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => {
      const result = await realRpc(name, args);
      if (first) {
        first = false;
        return { data: null, error: { message: "response lost", code: null } };
      }
      return result;
    });

    await expect(applyTemplate("tpl-gone", "p1", "2026-10-19", {})).rejects.toThrow("response lost");
    const firstArgs = rpc.mock.calls[0]![1] as Record<string, unknown>;
    const operationId = firstArgs.p_operation_id;
    const queriesBeforeRetry = from.mock.calls.length;
    tables.planned_workouts = tables.planned_workouts!.filter((r) => r.id !== "tpl-gone");
    tables.prescriptions = tables.prescriptions!.filter((r) => r.planned_workout_id !== "tpl-gone");

    const intent = "tpl-gone:2026-10-19";
    const retried = await retryPendingPlannedWorkoutCreation("apply-template", intent);
    expect(retried.plannedWorkoutId).toBe(operationId);
    expect(from.mock.calls.length).toBe(queriesBeforeRetry);
    expect(rpc).toHaveBeenCalledTimes(2);
    expect((rpc.mock.calls[1]![1] as Record<string, unknown>).p_operation_id).toBe(operationId);
    expect(tables.planned_workouts!.filter((r) => r.id === operationId)).toHaveLength(1);
  });
});

describe("PLAN-4: confirmed parent and manual day are one operation", () => {
  it("creates the default confirmed program and dated day in one RPC", async () => {
    tables.programs = [];
    const id = await createPlannedWorkout("2026-10-26", "Arms");
    expect(rpc).toHaveBeenCalledTimes(1);
    const [name, args] = rpc.mock.calls[0] as [string, Record<string, unknown>];
    expect(name).toBe("create_planned_workout_atomic");
    expect(args).toMatchObject({
      p_user_id: "owner-a",
      p_program_id: null,
      p_create_confirmed_program: true,
      p_workout: { label: "Arms", scheduled_date: "2026-10-26" },
      p_prescriptions: [],
    });
    expect(tables.programs).toHaveLength(1);
    expect(tables.planned_workouts).toHaveLength(2);
    expect(tables.planned_workouts![1]).toMatchObject({ id, program_id: "created-program" });
  });

  it("reuses the exact durable operation after an ambiguous response", async () => {
    const realRpc = rpc.getMockImplementation()!;
    let first = true;
    rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => {
      const result = await realRpc(name, args);
      if (first) {
        first = false;
        return { data: null, error: { message: "response lost", code: null } };
      }
      return result;
    });
    await expect(createPlannedWorkout("2026-10-27", "Arms")).rejects.toThrow("response lost");
    const firstArgs = rpc.mock.calls[0]![1] as Record<string, unknown>;
    const committedId = firstArgs.p_operation_id;
    expect(tables.planned_workouts).toHaveLength(2);

    const resultId = await createPlannedWorkout("2026-10-27", "Arms");
    const secondArgs = rpc.mock.calls[1]![1] as Record<string, unknown>;
    expect(secondArgs.p_operation_id).toBe(committedId);
    expect(secondArgs.p_workout).toEqual(firstArgs.p_workout);
    expect(resultId).toBe(committedId);
    expect(tables.planned_workouts).toHaveLength(2);
  });

  it("only explicit cancellation clears an unresolved operation", async () => {
    rpc.mockImplementationOnce(async () => ({ data: null, error: { message: "offline", code: null } }));
    await expect(createPlannedWorkout("2026-10-28", "Arms")).rejects.toThrow("offline");
    expect(await cancelPendingPlannedWorkoutCreation("manual", "2026-10-28:Arms")).toBe(true);
    expect(await cancelPendingPlannedWorkoutCreation("manual", "2026-10-28:Arms")).toBe(false);
  });
});
