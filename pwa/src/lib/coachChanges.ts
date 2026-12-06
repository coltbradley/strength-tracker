import { cacheDelete, cacheDeleteByPrefix, cacheFamilies, cacheKeys } from "./db";
import { reportError } from "./errors";
import { notifyPlanChanged } from "./planChanges";

export type CoachWriteDomain = "program" | "trainingMaxes" | "goals";

const TOOL_DOMAINS: Readonly<Record<string, readonly CoachWriteDomain[]>> = {
  upsert_program: ["program"],
  delete_program: ["program"],
  confirm_program: ["program"],
  update_planned_workout: ["program"],
  repeat_planned_workout: ["program"],
  set_training_max: ["trainingMaxes"],
  set_goal: ["goals"],
};

const EVENT = "coach:data-changed";

export function coachWriteDomainsForTool(tool: string): readonly CoachWriteDomain[] {
  return TOOL_DOMAINS[tool] ?? [];
}

export function isCoachWriteTool(tool: string): boolean {
  return coachWriteDomainsForTool(tool).length > 0;
}

export function onCoachDataChanged(
  listener: (domains: readonly CoachWriteDomain[]) => void,
  target: Window = window,
): () => void {
  const receive = (event: Event) => {
    const detail = (event as CustomEvent<{ domains?: unknown }>).detail;
    if (!Array.isArray(detail?.domains)) return;
    const known = detail.domains.filter(
      (domain): domain is CoachWriteDomain =>
        domain === "program" || domain === "trainingMaxes" || domain === "goals",
    );
    if (known.length) listener(known);
  };
  target.addEventListener(EVENT, receive);
  return () => target.removeEventListener(EVENT, receive);
}

/** Invalidate first, then tell mounted consumers to read the changed domain. */
export async function notifyCoachDataChanged(
  domains: readonly CoachWriteDomain[],
  target: Window = window,
  isCurrent: () => boolean = () => true,
): Promise<void> {
  const unique = [...new Set(domains)];
  if (unique.length === 0) return;
  try {
    const work: Promise<unknown>[] = [];
    if (unique.includes("program")) {
      work.push(cacheDelete(cacheKeys.plannedWorkouts, isCurrent));
      work.push(...cacheFamilies.futurePlanPrescriptions.map((prefix) => cacheDeleteByPrefix([prefix], isCurrent)));
    }
    if (unique.includes("trainingMaxes")) {
      work.push(cacheDelete(cacheKeys.trainingMaxes, isCurrent));
      work.push(...cacheFamilies.futurePlanPrescriptions.map((prefix) => cacheDeleteByPrefix([prefix], isCurrent)));
    }
    if (unique.includes("goals")) {
      work.push(cacheDelete(cacheKeys.goals, isCurrent));
      work.push(cacheDeleteByPrefix(["goal:"], isCurrent));
    }
    await Promise.all(work);
  } catch (error) {
    reportError(error, "invalidate coach-written data");
  }

  if (!isCurrent()) return;
  target.dispatchEvent(new CustomEvent(EVENT, { detail: { domains: unique } }));
  // Today already owns generation-safe schedule/resolved-prescription reloads.
  // A TM change uses that same read path without touching Session's snapshot.
  if (unique.includes("program") || unique.includes("trainingMaxes")) {
    notifyPlanChanged(target);
  }
}
