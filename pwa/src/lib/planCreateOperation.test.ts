import "fake-indexeddb/auto";
import { beforeEach, describe, expect, it } from "vitest";
import { cacheClearAll, getDb, resetDbForTests } from "./db";
import { createPlanCreateOperationStore } from "./planCreateOperation";

describe("durable plan creation operation intent", () => {
  let owner: string | null;
  let epoch: number;
  const makeStore = () => createPlanCreateOperationStore({
    getDb,
    currentOwner: () => owner,
    currentEpoch: () => epoch,
  });

  beforeEach(async () => {
    await resetDbForTests();
    owner = "owner-a";
    epoch = 0;
  });

  it("persists the exact request and UUID through cache clear and store recreation", async () => {
    const first = makeStore();
    const request = { programId: "program-a", label: "Lower", prescriptions: [{ id: "rx-a", set_type: "working", tracking: "reps" }] };
    const saved = await first.getOrCreate("duplicate", "day-a:2026-10-12", async () => request);

    await cacheClearAll();
    const restarted = makeStore();
    const replay = await restarted.getOrCreate("duplicate", "day-a:2026-10-12", async () => {
      throw new Error("must use the persisted request");
    });

    expect(replay).toEqual(saved);
    expect(replay.payload).toEqual(request);
  });

  it("does not expose another owner's pending request and uses a distinct changed intent", async () => {
    const store = makeStore();
    const a = await store.getOrCreate("manual", "2026-10-12:Lower", async () => ({ label: "Lower" }));
    owner = "owner-b";
    const b = await store.getOrCreate("manual", "2026-10-12:Lower", async () => ({ label: "Lower" }));
    owner = "owner-a";
    const changed = await store.getOrCreate("manual", "2026-10-12:Upper", async () => ({ label: "Upper" }));

    expect(b.operationId).not.toBe(a.operationId);
    expect(changed.operationId).not.toBe(a.operationId);
    expect((await store.get("manual", "2026-10-12:Lower"))?.operationId).toBe(a.operationId);
  });

  it("holds the operation if the owner epoch changes while preparing it", async () => {
    const store = makeStore();
    await expect(store.getOrCreate("manual", "2026-10-12:Lower", async () => {
      epoch++;
      return { label: "Lower" };
    })).rejects.toThrow(/account changed/i);
    expect(await store.get("manual", "2026-10-12:Lower")).toBeUndefined();
  });

  it("clears only after confirmed success or explicit cancellation", async () => {
    const store = makeStore();
    const operation = await store.getOrCreate("apply-template", "tpl-a:program-a:2026-10-12", async () => ({ templateId: "tpl-a" }));
    expect(await store.get("apply-template", "tpl-a:program-a:2026-10-12")).toEqual(operation);
    await store.clear("apply-template", "tpl-a:program-a:2026-10-12", operation.operationId);
    expect(await store.get("apply-template", "tpl-a:program-a:2026-10-12")).toBeUndefined();
  });
});
