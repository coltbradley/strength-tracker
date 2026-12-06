// @vitest-environment jsdom
import "fake-indexeddb/auto";
import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  cacheFamilies,
  cacheDelete,
  cacheDeleteByPrefix,
  cacheGet,
  cacheKeys,
  cacheSet,
  resetDbForTests,
} from "./db";
import {
  coachWriteDomainsForTool,
  isCoachWriteTool,
  notifyCoachDataChanged,
  onCoachDataChanged,
} from "./coachChanges";
import { onPlanChanged } from "./planChanges";

beforeEach(async () => {
  resetDbForTests();
});

describe("coach write domains", () => {
  it("classifies only known writer tools into precise cache domains", () => {
    expect(coachWriteDomainsForTool("set_training_max")).toEqual(["trainingMaxes"]);
    expect(coachWriteDomainsForTool("set_goal")).toEqual(["goals"]);
    expect(coachWriteDomainsForTool("upsert_program")).toEqual(["program"]);
    expect(coachWriteDomainsForTool("delete_program")).toEqual(["program"]);
    expect(coachWriteDomainsForTool("get_program")).toEqual([]);
    expect(coachWriteDomainsForTool("confirm_training_plan")).toEqual([]);
    expect(isCoachWriteTool("get_goal_progress")).toBe(false);
  });

  it("invalidates goal and future-TM caches but preserves a live session snapshot", async () => {
    const liveSnapshot = cacheKeys.sessionRx("session-live");
    await Promise.all([
      cacheSet(cacheKeys.trainingMaxes, ["old max"]),
      cacheSet(cacheKeys.prescriptions("future-day"), ["old resolved rx"]),
      cacheSet(liveSnapshot, ["session-start rx"]),
      cacheSet(cacheKeys.goals, ["old goals"]),
      cacheSet(cacheKeys.goal("squat"), { goal_id: "old" }),
    ]);
    const domains: string[][] = [];
    const stopDomain = onCoachDataChanged((next) => domains.push([...next]));
    let planChanges = 0;
    const stopPlan = onPlanChanged(() => { planChanges += 1; });

    await notifyCoachDataChanged(["trainingMaxes", "goals"]);

    expect(await cacheGet(cacheKeys.trainingMaxes)).toBeUndefined();
    expect(await cacheGet(cacheKeys.prescriptions("future-day"))).toBeUndefined();
    expect(await cacheGet(cacheKeys.sessionRx("session-live"))).toEqual(["session-start rx"]);
    expect(await cacheGet(cacheKeys.goals)).toBeUndefined();
    expect(await cacheGet(cacheKeys.goal("squat"))).toBeUndefined();
    expect(domains).toEqual([["trainingMaxes", "goals"]]);
    expect(planChanges).toBe(1);
    stopDomain();
    stopPlan();
    expect(cacheFamilies.futurePlanPrescriptions).toContain("rx:");
  });

  it("program invalidation clears schedule and future prescriptions, not session Rx", async () => {
    await cacheSet(cacheKeys.plannedWorkouts, ["old schedule"]);
    await cacheSet(cacheKeys.prescriptions("future-day"), ["old rx"]);
    await cacheSet(cacheKeys.sessionRx("session-live"), ["snapshot"]);
    await notifyCoachDataChanged(["program"]);
    expect(await cacheGet(cacheKeys.plannedWorkouts)).toBeUndefined();
    expect(await cacheGet(cacheKeys.prescriptions("future-day"))).toBeUndefined();
    expect(await cacheGet(cacheKeys.sessionRx("session-live"))).toEqual(["snapshot"]);
  });

  it("does not publish a delayed result after its turn becomes stale", async () => {
    const changed = vi.fn();
    const stop = onCoachDataChanged(changed);
    await notifyCoachDataChanged(["goals"], window, () => false);
    expect(changed).not.toHaveBeenCalled();
    stop();
  });

  it("fences cache deletion if the caller changes identity while IndexedDB opens or reads keys", async () => {
    await cacheSet(cacheKeys.goals, ["belongs to the next account"]);
    let singleChecks = 0;
    await cacheDelete(cacheKeys.goals, () => ++singleChecks < 2);
    expect(await cacheGet(cacheKeys.goals)).toEqual(["belongs to the next account"]);

    await cacheSet(cacheKeys.prescriptions("future"), ["belongs to the next account"]);
    let prefixChecks = 0;
    await cacheDeleteByPrefix(["rx:"], () => ++prefixChecks < 3);
    expect(await cacheGet(cacheKeys.prescriptions("future"))).toEqual(["belongs to the next account"]);
  });
});
