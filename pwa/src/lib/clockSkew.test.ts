import { describe, expect, it, vi } from "vitest";
import {
  CLOCK_SKEW_RETRY_MS,
  createClockSkewRetryFetch,
  isClockSkewError,
} from "./clockSkew";
import { makeFetchWithCache, QueryError, staleReason, throwIf } from "./data";

// PostgREST 12's body for the ST-114 refusal.
const skewBody = JSON.stringify({
  code: "PGRST303",
  details: null,
  hint: null,
  message: "JWT issued at future",
});
const expiredBody = JSON.stringify({
  code: "PGRST303",
  details: null,
  hint: null,
  message: "JWT expired",
});
const json = (body: string, status: number) =>
  new Response(body, { status, headers: { "content-type": "application/json" } });

function scripted(...responses: Response[]) {
  const impl = vi.fn(async (_input: RequestInfo | URL, _init?: RequestInit) => {
    const next = responses.shift();
    if (!next) throw new Error("no more scripted responses");
    return next;
  });
  return impl;
}

const noWait = vi.fn(async () => {});

describe("clock skew (ST-114)", () => {
  it("recognises the skew refusal and nothing else", () => {
    expect(isClockSkewError({ message: "JWT issued at future", code: "PGRST303", status: 401 })).toBe(true);
    expect(isClockSkewError({ message: "JWT issued at future", code: "PGRST301" })).toBe(true);
    expect(isClockSkewError(new Error("trends: JWT issued at future"))).toBe(true);
    expect(isClockSkewError({ message: "JWT expired", code: "PGRST303", status: 401 })).toBe(false);
    expect(isClockSkewError({ message: "JWT issued at future", status: 500 })).toBe(false);
    expect(isClockSkewError(null)).toBe(false);
    expect(isClockSkewError("JWT issued at future")).toBe(false);
  });

  it("waits ~1.5 s and retries once, returning the second answer", async () => {
    const impl = scripted(json(skewBody, 401), json("[]", 200));
    const wait = vi.fn(async () => {});
    const f = createClockSkewRetryFetch(impl, { wait });
    const res = await f("https://x.supabase.co/rest/v1/v_trend_digest?select=*", {
      method: "GET",
    });
    expect(res.status).toBe(200);
    expect(impl).toHaveBeenCalledTimes(2);
    expect(wait).toHaveBeenCalledWith(CLOCK_SKEW_RETRY_MS, undefined);
    expect(CLOCK_SKEW_RETRY_MS).toBe(1500);
  });

  it("replays a POST body on the retry", async () => {
    const impl = scripted(json(skewBody, 401), json("{}", 201));
    const f = createClockSkewRetryFetch(impl, { wait: noWait });
    await f("https://x/rest/v1/sets", { method: "POST", body: '{"id":"a"}' });
    expect(impl.mock.calls[1][1]?.body).toBe('{"id":"a"}');
  });

  it("retries only once: a persistent skew comes back as the 401 it is", async () => {
    const impl = scripted(json(skewBody, 401), json(skewBody, 401));
    const f = createClockSkewRetryFetch(impl, { wait: noWait });
    const res = await f("https://x/rest/v1/v", {});
    expect(res.status).toBe(401);
    expect(await res.json()).toMatchObject({ message: "JWT issued at future" });
    expect(impl).toHaveBeenCalledTimes(2);
  });

  it("leaves 'JWT expired' and other answers alone for the refresh logic", async () => {
    const impl = scripted(json(expiredBody, 401), json('{"message":"x"}', 500));
    const wait = vi.fn(async () => {});
    const f = createClockSkewRetryFetch(impl, { wait });
    expect((await f("https://x/a", {})).status).toBe(401);
    expect((await f("https://x/b", {})).status).toBe(500);
    expect(impl).toHaveBeenCalledTimes(2);
    expect(wait).not.toHaveBeenCalled();
  });

  it("passes a thrown network error through untouched", async () => {
    const impl = vi.fn(async () => {
      throw new TypeError("Failed to fetch");
    });
    const f = createClockSkewRetryFetch(impl, { wait: noWait });
    await expect(f("https://x/a", {})).rejects.toThrow("Failed to fetch");
    expect(impl).toHaveBeenCalledTimes(1);
  });

  it("an abort during the wait rejects instead of retrying", async () => {
    vi.useFakeTimers();
    try {
      const impl = scripted(json(skewBody, 401), json("[]", 200));
      const f = createClockSkewRetryFetch(impl);
      const controller = new AbortController();
      const p = f("https://x/a", { signal: controller.signal });
      const settled = expect(p).rejects.toBe("gone");
      await vi.advanceTimersByTimeAsync(100);
      controller.abort("gone");
      await settled;
      expect(impl).toHaveBeenCalledTimes(1);
    } finally {
      vi.useRealTimers();
    }
  });

  it("a persistent skew on a cached read reads as 'couldn't refresh', not offline", async () => {
    // What postgrest-js hands back once the retry also failed.
    const err = new QueryError("JWT issued at future", "PGRST303");
    expect(staleReason(err)).toBe("error");
    expect(() => throwIf({ message: "JWT issued at future", code: "PGRST303" })).toThrow(QueryError);

    const report = vi.fn();
    const read = makeFetchWithCache({
      cacheGet: async <T,>() => ["cached"] as unknown as T,
      cacheSet: async () => {},
      report,
    });
    const out = await read("k", async () => {
      throw err;
    });
    expect(out).toEqual({ data: ["cached"], fromCache: true, stale: "error" });
    expect(report).toHaveBeenCalledWith(err, "couldn’t refresh, showing cached data");
  });
});
