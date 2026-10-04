// Extraction runs after a check-in's server receipt. Its failure never makes
// that saved check-in fail. The retry intent belongs to its owner on disk.
import { supabase } from "./supabase";
import { getDb } from "./db";
import { getCurrentUserId, onUserChange } from "./currentUser";
import { reportError } from "./errors";
export interface MemoryRetryStatus {
  version: 1;
  generation: number;
  state: "retry" | "blocked" | "complete";
  attempts: number;
  nextAttemptAt: number;
  leaseUntil: number;
  attemptId: string | null;
  httpStatus: number | null;
  reason: string | null;
}
type Dependencies = {
  getDb: typeof getDb;
  currentOwner: () => string | null;
  session: () => Promise<{ ownerId: string; token: string } | null>;
  fetcher: typeof fetch;
  now: () => number;
  ownerEpoch?: () => number;
  report: (error: unknown) => void;
};
const key = (owner: string) => `checkinMemoryRetry:${owner}`;
const backoff = (attempts: number) =>
  Math.min(6 * 3600000, 30000 * 2 ** Math.min(attempts, 10));
export function createCheckinMemoryRetry(deps: Dependencies) {
  let running: Promise<void> | null = null;
  async function status(owner: string): Promise<MemoryRetryStatus | undefined> {
    return (await deps.getDb()).get("kv", key(owner)) as Promise<
      MemoryRetryStatus | undefined
    >;
  }
  async function mutate(
    owner: string,
    fn: (old: MemoryRetryStatus | undefined) => MemoryRetryStatus | undefined,
  ) {
    const db = await deps.getDb(), tx = db.transaction("kv", "readwrite");
    const old = await tx.store.get(key(owner)) as MemoryRetryStatus | undefined;
    const next = fn(old);
    if (next) await tx.store.put(next, key(owner));
    await tx.done;
    return next;
  }
  async function perform() {
    const owner = deps.currentOwner();
    if (!owner) return;
    const now = deps.now(),
      attemptId = crypto.randomUUID(),
      epoch = deps.ownerEpoch?.() ?? 0;
    let admitted = false;
    const row = await mutate(owner, (old) => {
      if (
        !old || old.state !== "retry" || old.nextAttemptAt > now ||
        old.leaseUntil > now
      ) return old;
      admitted = true;
      return { ...old, attemptId, leaseUntil: now + 120000 };
    });
    if (!admitted || !row) return;
    let state: MemoryRetryStatus["state"] = "retry",
      httpStatus: number | null = null,
      reason: string | null = null,
      delay = backoff(row.attempts);
    try {
      const auth = await deps.session();
      if (
        !auth || auth.ownerId !== owner || deps.currentOwner() !== owner ||
        (deps.ownerEpoch?.() ?? 0) !== epoch
      ) reason = "identity_unavailable";
      else {
        const response = await deps.fetcher(
          `${
            import.meta.env.VITE_SUPABASE_URL ?? ""
          }/functions/v1/coach/checkin-memory`,
          {
            method: "POST",
            headers: { authorization: `Bearer ${auth.token}` },
            signal: AbortSignal.timeout(30000),
          },
        );
        httpStatus = response.status;
        if (response.ok) {
          const body = await response.json() as {
            complete?: boolean;
            retryable?: boolean;
            reason?: string;
          };
          // A legacy successful response cannot prove all source extraction finished.
          if (body.complete === true) state = "complete";
          else if (body.complete === false && body.retryable === false) {
            state = "blocked";
            reason = typeof body.reason === "string"
              ? body.reason.slice(0, 80)
              : "server_blocked";
          } else reason = "incomplete_response";
        } else {
          reason = "http_" + response.status;
          let retryableOutcome: boolean | undefined;
          // Keep only a bounded machine reason, never server diagnostics or source text.
          try {
            const body = await response.json() as {
              complete?: unknown;
              retryable?: unknown;
              reason?: unknown;
            };
            if (
              body.complete === false && typeof body.retryable === "boolean"
            ) {
              retryableOutcome = body.retryable;
            }
            if (
              typeof body.reason === "string" &&
              /^[a-z_]{1,80}$/.test(body.reason)
            ) {
              reason = body.reason;
            }
          } catch {
            /* HTTP classification remains authoritative for non-JSON failures. */
          }
          if (
            retryableOutcome === false ||
            (retryableOutcome !== true &&
              [400, 403, 404, 413, 422].includes(response.status))
          ) {
            state = "blocked";
          }
          const retryAfter = response.headers.get("Retry-After");
          const seconds = retryAfter === null ? NaN : Number(retryAfter);
          const parsed = retryAfter === null ? NaN : Date.parse(retryAfter);
          const wait = Number.isFinite(seconds)
            ? seconds * 1000
            : parsed - deps.now();
          if (Number.isFinite(wait)) {
            delay = Math.min(24 * 3600000, Math.max(delay, wait));
          }
        }
      }
    } catch (error) {
      reason = "request_failed";
      deps.report(error);
    }
    await mutate(owner, (old) => {
      if (!old || old.attemptId !== attemptId) return old;
      const same = old.generation === row.generation &&
        deps.currentOwner() === owner && (deps.ownerEpoch?.() ?? 0) === epoch;
      return {
        ...old,
        state: same ? state : "retry",
        attempts: old.attempts + 1,
        nextAttemptAt: state === "complete" && deps.currentOwner() === owner
          ? 0
          : deps.now() + delay,
        leaseUntil: 0,
        attemptId: null,
        httpStatus,
        reason: same ? reason : "superseded_response",
      };
    });
  }
  async function run() {
    if (running) return running;
    running = perform().catch(deps.report).finally(() => {
      running = null;
    });
    return running;
  }
  async function notify(owner = deps.currentOwner()) {
    if (!owner) return;
    try {
      await mutate(
        owner,
        (old) => ({
          version: 1,
          generation: (old?.generation ?? 0) + 1,
          state: "retry",
          attempts: 0,
          nextAttemptAt: 0,
          leaseUntil: old?.leaseUntil ?? 0,
          attemptId: old?.attemptId ?? null,
          httpStatus: null,
          reason: null,
        }),
      );
      await run();
    } catch (error) {
      deps.report(error);
    }
  }
  return { notify, run, status };
}
let ownerEpoch = 0;
onUserChange(() => {
  ownerEpoch++;
});
const retry = createCheckinMemoryRetry({
  getDb,
  currentOwner: getCurrentUserId,
  ownerEpoch: () => ownerEpoch,
  session: async () => {
    const { data, error } = await supabase.auth.getSession();
    const session = data.session;
    if (error || !session?.access_token || !session.user?.id) return null;
    return { ownerId: session.user.id, token: session.access_token };
  },
  fetcher: (...args) => fetch(...args),
  now: Date.now,
  report: (error) =>
    reportError(error, "checkin memory extraction", { toast: false }),
});
export function notifyCheckinMemory(owner = getCurrentUserId()): void {
  void retry.notify(owner);
}
export const getCheckinMemoryRetryStatus = retry.status;
export const retryCheckinMemory = (owner: string) => retry.notify(owner);
let started = false;
export function startCheckinMemoryRetry(): void {
  if (started) return;
  started = true;
  const wake = () => {
    void retry.run();
  };
  onUserChange(wake);
  if (typeof window !== "undefined") window.addEventListener("online", wake);
  if (typeof document !== "undefined") {
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible") {
        wake();
      }
    });
  }
  setInterval(wake, 30000);
  wake();
}
