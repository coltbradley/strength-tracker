// Clock skew between Supabase Auth and PostgREST (ST-114).
//
// BYTE-IDENTICAL COPY in supabase/functions/mcp-server/lib/clockSkew.ts; a test
// (pwa/src/lib/clockSkew.test.ts) fails if the two drift. No imports, so the
// same file type-checks under Vite and under Deno.
//
// The failure: a token minted a moment ago carries an `iat` a second or so in
// the future of PostgREST's clock, and PostgREST refuses it with HTTP 401
// "JWT issued at future" (code PGRST303 on PostgREST 12+, PGRST301 before).
// Seen on 2026-12-07 00:01 UTC as MCP `get_trends` failing one second after an
// OAuth client refreshed its token, and in the PWA on 2026-10-03 ("load
// exercise settings"). Waiting a moment fixes it, because the clocks agree once
// the token is a second older.
//
// Why a fetch wrapper rather than a per-call retry: every read and write goes
// through the client's `fetch`, so one wrapper covers every tool and every
// screen, and nothing upstream (must, throwIf, the outbox) has to remember it.
//
// Why NOT the auth path: this is not "the token is bad". Refreshing would mint
// a token with an even NEWER iat and make it worse, so a skew 401 must never be
// read as an auth failure by anything downstream. `isClockSkewError` exists so
// those classifiers can tell the two 401s apart.
//
// Scope is deliberately narrow: only a 401 whose body says the token was
// issued in the future. "JWT expired" is also PGRST303 and is a REAL answer
// that has to reach the refresh logic untouched.

/** How long to wait before the single retry. ~1 s of skew was observed. */
export const CLOCK_SKEW_RETRY_MS = 1500;

const SKEW_TEXT = /issued at future|used before issued|iat.*future/i;

/**
 * A PostgREST/Auth error that means "your clock and mine disagree about when
 * this token was issued". Accepts the error object supabase-js returns (code,
 * message, optional status) or a thrown Error.
 */
export function isClockSkewError(err: unknown): boolean {
  if (err === null || typeof err !== "object") return false;
  const e = err as { message?: unknown; status?: unknown };
  if (typeof e.message !== "string") return false;
  if (typeof e.status === "number" && e.status !== 401) return false;
  return SKEW_TEXT.test(e.message);
}

/** True when a 401 response body is the clock-skew refusal. Never throws. */
async function responseIsClockSkew(res: Response): Promise<boolean> {
  if (res.status !== 401) return false;
  try {
    const text = await res.clone().text();
    return SKEW_TEXT.test(text);
  } catch {
    return false;
  }
}

function sleep(ms: number, signal: AbortSignal | null | undefined): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) {
      reject(signal.reason);
      return;
    }
    const onAbort = () => {
      clearTimeout(timer);
      reject(signal?.reason);
    };
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

export interface ClockSkewRetryOptions {
  delayMs?: number;
  /** Test seam. */
  wait?: (ms: number, signal: AbortSignal | null | undefined) => Promise<void>;
  /** Told once per retry, so the caller can log it. Must not throw. */
  onRetry?: (url: string) => void;
}

/**
 * Wrap a `fetch` so a 401 "JWT issued at future" is retried ONCE after
 * `delayMs`. A second skew answer is returned as-is: the caller sees an
 * ordinary PostgREST error with its code, which reads as "couldn't refresh"
 * on a cached screen and stays retryable in the outbox. Any other response,
 * and any thrown error, passes through untouched.
 */
export function createClockSkewRetryFetch(
  impl: typeof fetch,
  opts: ClockSkewRetryOptions = {},
): typeof fetch {
  const delayMs = opts.delayMs ?? CLOCK_SKEW_RETRY_MS;
  const wait = opts.wait ?? sleep;
  return async (input, init) => {
    // A Request's body can be read once; keep a pristine copy for the retry.
    const retryInput = input instanceof Request ? input.clone() : input;
    const first = await impl(input, init);
    if (!(await responseIsClockSkew(first))) return first;
    const url = typeof retryInput === "string"
      ? retryInput
      : retryInput instanceof URL
      ? retryInput.href
      : retryInput.url;
    try {
      opts.onRetry?.(url.split("?")[0]);
    } catch {
      // logging must never become the failure
    }
    await wait(delayMs, init?.signal);
    return impl(retryInput, init);
  };
}
