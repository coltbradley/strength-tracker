import {
  cacheCommitSessionClose,
  cacheFamilies,
  cacheKeys,
} from "./db";
import { getCurrentUserId, onUserChange } from "./currentUser";
import { readPersistedUserId } from "./persistedSession";

export interface SessionCleanupFence {
  ownerId: string | null;
  isCurrent(): boolean;
  release(): void;
}

/** Capture owner identity and observe every intervening account transition. */
export function captureSessionCleanupFence(ownerId: string | null): SessionCleanupFence {
  // Persisted identity selects this phone's local cache only. It does not
  // authorize a request or manufacture a server receipt.
  const currentOwner = () => getCurrentUserId() ?? readPersistedUserId();
  let valid = ownerId !== null && ownerId !== "unknown" && currentOwner() === ownerId;
  const unsubscribe = onUserChange((nextId) => {
    if (nextId !== ownerId) valid = false;
  });
  let released = false;
  return {
    ownerId,
    isCurrent: () =>
      !released && valid && ownerId !== null && currentOwner() === ownerId,
    release: () => {
      if (released) return;
      released = true;
      unsubscribe();
    },
  };
}

export type SessionCloseDisposition =
  | "finished"
  | "discarded"
  | "auto-completed"
  | "auto-discarded";

export interface CleanupClosedSessionOptions {
  fence: SessionCleanupFence;
  sessionId: string;
  /** Exact active pointer observed before the asynchronous close flow began. */
  expectedActiveSessionId: string | null;
  disposition: SessionCloseDisposition;
  clearActivePointer?: boolean;
  plannedWorkoutId?: string | null;
  lastBodyweightKg?: number;
  doneSummary?: { setCount: number; durationSeconds: number };
}

/**
 * Remove session-only drafts after closure while retaining the local set
 * receipt archive, correction links, rating decline, finish recovery operation
 * and outbox. The DB transaction rechecks the pointer and owner fence before
 * any cleanup or related cache updates become visible.
 */
export async function cleanupClosedSessionCaches(
  options: CleanupClosedSessionOptions,
): Promise<boolean> {
  const ownerId = options.fence.ownerId;
  if (!options.fence.isCurrent() || !ownerId) return false;

  const deleteKeys = [
    cacheKeys.sessionRx(options.sessionId),
    cacheKeys.sessionExtras(options.sessionId),
    cacheKeys.sessionVoids(options.sessionId),
    cacheKeys.sessionSkips(options.sessionId),
    cacheKeys.sessionSwaps(options.sessionId),
    cacheKeys.sessionRest(options.sessionId),
    cacheKeys.sessionSetNotes(options.sessionId),
    cacheKeys.sessionEndDraft(options.sessionId),
    cacheKeys.sessionPrefs(ownerId, options.sessionId),
  ];
  const discarded = options.disposition === "discarded" ||
    options.disposition === "auto-discarded";
  const finished = options.disposition === "finished" ||
    options.disposition === "auto-completed";
  const writes: { key: string; value: unknown }[] = [];
  if (options.lastBodyweightKg !== undefined)
    writes.push({ key: "lastBodyweightKg", value: options.lastBodyweightKg });
  if (options.doneSummary && options.plannedWorkoutId)
    writes.push({
      key: `doneSummary:${options.plannedWorkoutId}`,
      value: options.doneSummary,
    });

  return await cacheCommitSessionClose({
    sessionId: options.sessionId,
    expectedActiveSessionId: options.expectedActiveSessionId,
    shouldCommit: options.fence.isCurrent,
    deleteKeys,
    deletePrefixes: discarded
      ? [...cacheFamilies.sessionDerived, ...cacheFamilies.sessionClosed]
      : [...cacheFamilies.sessionDerived],
    writes,
    ...(finished && options.plannedWorkoutId
      ? {
        appendUniqueToPrefix: {
          prefix: cacheKeys.doneWorkouts(""),
          value: options.plannedWorkoutId,
        },
      }
      : {}),
    clearActivePointer: options.clearActivePointer,
  });
}
