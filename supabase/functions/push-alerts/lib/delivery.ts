export type LimitedBatchResult<T, R> = {
  results: R[];
  remaining: number;
  lastCursor: T | null;
};

/** Run one stable prefix of a fanout with a per-invocation item and concurrency cap. */
export async function runLimitedBatch<T, R>(
  items: readonly T[],
  maxItems: number,
  concurrency: number,
  send: (item: T) => Promise<R>,
): Promise<LimitedBatchResult<T, R>> {
  const batch = items.slice(0, Math.max(0, Math.floor(maxItems)));
  const results = new Array<R>(batch.length);
  let nextIndex = 0;
  const workerCount = Math.min(
    batch.length,
    Math.max(1, Math.floor(concurrency)),
  );
  await Promise.all(Array.from({ length: workerCount }, async () => {
    while (true) {
      const index = nextIndex++;
      if (index >= batch.length) return;
      results[index] = await send(batch[index]);
    }
  }));
  return {
    results,
    remaining: Math.max(0, items.length - batch.length),
    lastCursor: batch.length ? batch[batch.length - 1] : null,
  };
}

export type RetryPlan = { retryAtMs: number | null; terminal: boolean };

export function parseRetryAfter(
  value: string | null,
  nowMs: number,
): number | null {
  if (value === null) return null;
  const trimmed = value.trim();
  if (/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(trimmed)) {
    const seconds = Number(trimmed);
    if (!Number.isFinite(seconds) || seconds < 0) return null;
    const delay = Math.ceil(seconds * 1000);
    return Number.isSafeInteger(delay) ? delay : Number.MAX_SAFE_INTEGER;
  }
  const dateMs = Date.parse(value);
  if (!Number.isFinite(dateMs)) return null;
  const delay = Math.max(0, dateMs - nowMs);
  return Number.isSafeInteger(delay) ? delay : Number.MAX_SAFE_INTEGER;
}

/** Retry only a known non-acceptance 429/5xx, at most three sends, before expiry. */
export function planRetry(input: {
  status: number;
  /** Number of sends already attempted for this subscription. */
  attempt: number;
  nowMs: number;
  deadlineMs: number;
  retryAfterMs?: number;
}): RetryPlan {
  const { status, attempt, nowMs, deadlineMs } = input;
  const retryableStatus = status === 429 || (status >= 500 && status <= 599);
  if (!retryableStatus || attempt >= 3 || nowMs >= deadlineMs) {
    return { retryAtMs: null, terminal: true };
  }
  const backoffMs = attempt === 1 ? 2_000 : 5_000;
  const delayMs = Math.max(backoffMs, Math.max(0, input.retryAfterMs ?? 0));
  const retryAtMs = nowMs + delayMs;
  if (retryAtMs >= deadlineMs) return { retryAtMs: null, terminal: true };
  return { retryAtMs, terminal: false };
}

/** Rest pushes expire at their original deadline, not a fresh minute per retry. */
export function remainingDeliveryTtl(
  kind: string,
  fireAtMs: number,
  nowMs: number,
  ttlSeconds = 60,
): number {
  if (kind !== "rest") return ttlSeconds;
  return Math.max(
    0,
    Math.min(
      ttlSeconds,
      Math.floor((fireAtMs + ttlSeconds * 1000 - nowMs) / 1000),
    ),
  );
}
