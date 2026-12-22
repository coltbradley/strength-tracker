// #99: the app no longer chooses a custom exercise's id. It asks the server
// (add_custom_exercise), which makes an unguessable id, creates and claims the
// row in one transaction, and returns the id the app must use from then on.
import "fake-indexeddb/auto";
import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }));
vi.mock("./supabase", () => ({
  supabase: {
    rpc: mocks.rpc,
    from: mocks.from,
    auth: {
      getSession: vi.fn().mockResolvedValue({ data: { session: null }, error: null }),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
    },
  },
}));

import { resetDbForTests } from "./db";
import { addCustomExercise, QueryError } from "./data";

const SERVER_ID = "Dumbbell_Lateral_Raise-3f9a1c2b4d5e6f70";
const input = {
  name: "  Dumbbell Lateral Raise ",
  primary_muscles: ["shoulders"],
  equipment: "dumbbell",
  mechanic: "isolation" as const,
  category: "strength",
};

describe("addCustomExercise (#99)", () => {
  beforeEach(() => {
    resetDbForTests();
    vi.clearAllMocks();
    mocks.rpc.mockResolvedValue({ data: SERVER_ID, error: null });
  });

  it("creates through add_custom_exercise with no id and no owner of its own", async () => {
    await addCustomExercise(input);
    expect(mocks.rpc).toHaveBeenCalledTimes(1);
    const [fn, args] = mocks.rpc.mock.calls[0];
    expect(fn).toBe("add_custom_exercise");
    expect(args).toEqual({
      p_owner_id: null,
      p_name: "Dumbbell Lateral Raise",
      p_primary_muscles: ["shoulders"],
      p_secondary_muscles: [],
      p_equipment: "dumbbell",
      p_mechanic: "isolation",
      p_force: null,
      p_category: "strength",
      p_level: "intermediate",
      p_instructions: [],
    });
    expect("p_id" in args).toBe(false);
  });

  it("never writes the exercises table directly", async () => {
    await addCustomExercise(input);
    expect(mocks.from).not.toHaveBeenCalled();
  });

  it("returns the server's id, not a slug of the name", async () => {
    const ex = await addCustomExercise(input);
    expect(ex).toEqual({ id: SERVER_ID, name: "Dumbbell Lateral Raise", equipment: "dumbbell" });
  });

  it("accepts a name with no Latin letters: the server makes its id", async () => {
    mocks.rpc.mockResolvedValue({ data: "Exercise-0123456789abcdef", error: null });
    const ex = await addCustomExercise({ ...input, name: "スクワット" });
    expect(ex.id).toBe("Exercise-0123456789abcdef");
    expect(mocks.rpc.mock.calls[0][1].p_name).toBe("スクワット");
  });

  it("refuses an empty name before any request", async () => {
    await expect(addCustomExercise({ ...input, name: "   " })).rejects.toThrow(/needs a name/);
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it("reports a refusal with its code instead of inventing an 'already exists' message", async () => {
    mocks.rpc.mockResolvedValue({ data: null, error: { message: "permission denied", code: "42501" } });
    const err = await addCustomExercise(input).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(QueryError);
    expect((err as QueryError).code).toBe("42501");
    expect((err as Error).message).not.toMatch(/already exists/);
  });

  it("a cache that cannot be cleared does not fail a created exercise: a retry would make a second one", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    const open = vi.spyOn(indexedDB, "open").mockImplementation(() => {
      throw new Error("indexeddb unavailable");
    });
    try {
      await expect(addCustomExercise(input)).resolves.toMatchObject({ id: SERVER_ID });
      expect(open).toHaveBeenCalled();
      expect(mocks.rpc).toHaveBeenCalledTimes(1);
    } finally {
      open.mockRestore();
    }
  });

  it("does not report success without an id", async () => {
    mocks.rpc.mockResolvedValue({ data: null, error: null });
    await expect(addCustomExercise(input)).rejects.toThrow(/without an id/);
  });
});
