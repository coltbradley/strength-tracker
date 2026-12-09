import { beforeEach, describe, expect, it, vi } from "vitest";
import "fake-indexeddb/auto";
vi.mock("./supabase", () => ({ supabase: { auth: { getSession: vi.fn() } } }));
vi.mock(
  "./currentUser",
  () => ({ getCurrentUserId: () => "owner-a", onUserChange: () => () => {} }),
);
vi.mock("./errors", () => ({ reportError: vi.fn() }));
import { cacheClearAll, getDb, resetDbForTests } from "./db";
import * as memory from "./checkinMemory";
import { viWaitFor } from "../test-wait";

beforeEach(() => resetDbForTests());
function harness() {
  let owner: string | null = "owner-a", time = 1000;
  const fetcher = vi.fn().mockResolvedValue(
    new Response('{"complete":true}', { status: 200 }),
  );
  const make = () =>
    memory.createCheckinMemoryRetry({
      getDb,
      currentOwner: () => owner,
      session: async () =>
        owner ? { ownerId: owner, token: "token-" + owner } : null,
      fetcher,
      now: () => time,
      report: vi.fn(),
    });
  return {
    make,
    fetcher,
    owner: (id: string | null) => {
      owner = id;
    },
    advance: () => {
      time += 3600000;
    },
  };
}
describe("HEALTH-CHECKIN-MEMORY-RETRY durable recovery", () => {
  it("preserves owner-stamped retry metadata when another account claims the cache", async () => {
    const h = harness();
    h.fetcher.mockResolvedValueOnce(new Response("{}", { status: 503 }));
    const retry = h.make();
    await retry.notify("owner-a");
    await cacheClearAll();
    h.advance();
    await h.make().run();
    expect(h.fetcher).toHaveBeenCalledTimes(2);
  });
  it("recovers a 503 after process replacement without another check-in", async () => {
    const h = harness();
    h.fetcher.mockResolvedValueOnce(new Response("{}", { status: 503 }));
    const first = h.make();
    await first.notify("owner-a");
    expect((await first.status("owner-a"))?.state).toBe("retry");
    h.advance();
    const restarted = h.make();
    await restarted.run();
    expect(h.fetcher).toHaveBeenCalledTimes(2);
    expect((await restarted.status("owner-a"))?.state).toBe("complete");
  });
  it("respects 429 delay and preserves a terminal outcome without save failure", async () => {
    const h = harness();
    h.fetcher.mockResolvedValueOnce(
      new Response("{}", { status: 429, headers: { "Retry-After": "120" } }),
    );
    const retry = h.make();
    await retry.notify("owner-a");
    await retry.run();
    expect(h.fetcher).toHaveBeenCalledTimes(1);
    h.advance();
    h.fetcher.mockResolvedValueOnce(new Response("{}", { status: 403 }));
    await retry.run();
    expect((await retry.status("owner-a"))?.state).toBe("blocked");
    await retry.run();
    expect(h.fetcher).toHaveBeenCalledTimes(2);
  });
  it("never sends another owner's job and ignores an old successful response", async () => {
    const h = harness();
    let release!: (response: Response) => void;
    h.fetcher.mockImplementationOnce(() =>
      new Promise<Response>((r) => {
        release = r;
      })
    );
    const retry = h.make();
    const pending = retry.notify("owner-a");
    await viWaitFor(() => expect(h.fetcher).toHaveBeenCalledTimes(1));
    h.owner("owner-b");
    release(new Response('{"complete":true}', { status: 200 }));
    await pending;
    expect((await retry.status("owner-a"))?.state).toBe("retry");
    await retry.run();
    expect(h.fetcher).toHaveBeenCalledTimes(1);
    h.owner("owner-a");
    h.advance();
    await retry.run();
    expect(h.fetcher).toHaveBeenCalledTimes(2);
  });
  it("retains a new notification admitted during a request", async () => {
    const h = harness();
    let release!: (response: Response) => void;
    h.fetcher.mockImplementationOnce(() =>
      new Promise<Response>((r) => {
        release = r;
      })
    );
    const retry = h.make(), pending = retry.notify("owner-a");
    await viWaitFor(() => expect(h.fetcher).toHaveBeenCalledTimes(1));
    const next = retry.notify("owner-a");
    release(new Response('{"complete":true}', { status: 200 }));
    await Promise.all([pending, next]);
    await retry.run();
    expect(h.fetcher).toHaveBeenCalledTimes(2);
    expect((await retry.status("owner-a"))?.state).toBe("complete");
  });
  it("keeps partial results retryable and oversized inputs observably blocked", async () => {
    const h = harness();
    h.fetcher.mockResolvedValueOnce(
      new Response('{"complete":false,"retryable":true}', { status: 200 }),
    );
    const retry = h.make();
    await retry.notify("owner-a");
    expect((await retry.status("owner-a"))?.state).toBe("retry");
    h.advance();
    h.fetcher.mockResolvedValueOnce(
      new Response(
        '{"complete":false,"retryable":false,"reason":"prompt_too_large"}',
        { status: 413 },
      ),
    );
    await retry.run();
    expect((await retry.status("owner-a"))?.reason).toBe("prompt_too_large");
  });
  it("holds a job when identity changes away and back during token refresh", async () => {
    let epoch = 0;
    const fetcher = vi.fn();
    const retry = memory.createCheckinMemoryRetry({
      getDb,
      currentOwner: () => "owner-a",
      ownerEpoch: () => epoch,
      session: async () => {
        epoch += 2;
        return { ownerId: "owner-a", token: "stale" };
      },
      fetcher,
      now: () => 1000,
      report: vi.fn(),
    });
    await retry.notify("owner-a");
    expect(fetcher).not.toHaveBeenCalled();
    expect((await retry.status("owner-a"))?.state).toBe("retry");
  });
  it("keeps an explicitly retryable disabled-coach 403 recoverable", async () => {
    const h = harness();
    h.fetcher.mockResolvedValueOnce(
      new Response(
        '{"complete":false,"retryable":true,"reason":"coach_disabled"}',
        { status: 403 },
      ),
    );
    const retry = h.make();
    await retry.notify("owner-a");
    expect((await retry.status("owner-a"))?.state).toBe("retry");
    h.advance();
    await retry.run();
    expect((await retry.status("owner-a"))?.state).toBe("complete");
  });
});
