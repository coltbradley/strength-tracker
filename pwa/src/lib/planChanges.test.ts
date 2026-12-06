import { describe, expect, it } from "vitest";
import {
  notifyPlanChanged,
  onPlanChanged,
} from "./planChanges";

describe("coach plan changes", () => {
  it("notifies an open Today screen after a workout-writing turn", () => {
    const target = new EventTarget();
    let calls = 0;
    const stop = onPlanChanged(() => (calls += 1), target);

    notifyPlanChanged(target);
    stop();
    notifyPlanChanged(target);

    expect(calls).toBe(1);
  });
});
