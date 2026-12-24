// ST-151: exercises added to a day go through add_prescriptions, whole.
import "fake-indexeddb/auto";
import { beforeEach, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ send: vi.fn(), insert: vi.fn() }));
vi.mock("./onlineMutation", () => ({ sendMutation: h.send }));
vi.mock("./supabase", () => ({
  supabase: {
    from: () => ({ insert: h.insert }),
    auth: {
      getSession: vi.fn().mockResolvedValue({ data: { session: null }, error: null }),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
    },
  },
}));

import { resetDbForTests } from "./db";
import { addPrescriptionGroups, addSupersetGroups, PlanEditRefused } from "./data";

const group = {
  sets: 3, reps_min: 5, reps_max: 5, load_kg: null, set_type: "working" as const, rest_seconds: 90,
  superset_group: 1, section: null, tracking: "reps" as const, load_entry: null, entered_load: null, entered_unit: null,
};
const add = () => addPrescriptionGroups("day", "Squat", [group], []);

beforeEach(() => {
  resetDbForTests();
  h.send.mockReset().mockResolvedValue({ status: "accepted", data: {} });
  h.insert.mockReset().mockResolvedValue({ error: null });
});

it("sends a superset pair as one mutation and writes nothing directly", async () => {
  const ids = await addSupersetGroups("day", [{ exerciseId: "Squat", groups: [group] }, { exerciseId: "Row", groups: [group] }], []);
  expect(h.send).toHaveBeenCalledTimes(1);
  const [name, args] = h.send.mock.calls[0]!;
  expect([name, args.planned_workout_id]).toEqual(["add_prescriptions", "day"]);
  expect(args.prescriptions.map((r: { id: string; position: number }) => [r.id, r.position])).toEqual([[ids[0], 0], [ids[1], 1]]);
  expect(h.insert).not.toHaveBeenCalled();
});

it("falls back to the one direct insert when the server cannot run it", async () => {
  h.send.mockResolvedValue({ status: "direct" });
  await add();
  expect(h.insert.mock.calls[0]![0]).toHaveLength(1);
});

it("a locked day is refused in words, and not written again", async () => {
  h.send.mockResolvedValue({ status: "refused", error: { code: "23001", message: "logged" } });
  await expect(add()).rejects.toBeInstanceOf(PlanEditRefused);
  expect(h.insert).not.toHaveBeenCalled();
});
