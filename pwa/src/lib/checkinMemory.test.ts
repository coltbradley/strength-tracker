// Fire-and-forget: ask the coach function to read this caller's own
// unprocessed check-in notes. Nothing here may ever surface to the lifter —
// no toast, and no rejected promise a caller has to handle — because a
// check-in already saved successfully; this is bookkeeping that happens to
// ride along afterwards, not something the person did wrong.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import "fake-indexeddb/auto";
vi.mock(
  "./currentUser",
  () => ({ getCurrentUserId: () => "owner-a", onUserChange: () => () => {} }),
);

const { getSession } = vi.hoisted(() => ({ getSession: vi.fn() }));
vi.mock("./supabase", () => ({ supabase: { auth: { getSession } } }));
vi.mock("./errors", () => ({ reportError: vi.fn(), toast: vi.fn() }));

import { getDb, resetDbForTests } from "./db";
import { reportError } from "./errors";
import {
  getCheckinMemoryRetryStatus,
  notifyCheckinMemory,
} from "./checkinMemory";
import { viWaitFor } from "../test-wait";

beforeEach(() => {
  resetDbForTests();
  getSession.mockReset();
  getSession.mockResolvedValue({
    data: { session: { access_token: "test-jwt", user: { id: "owner-a" } } },
  });
  vi.stubGlobal(
    "fetch",
    vi.fn().mockResolvedValue(
      new Response('{"complete":true}', { status: 200 }),
    ),
  );
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.mocked(reportError).mockReset();
});

/** notifyCheckinMemory is synchronous and fire-and-forget; give its internal
 *  promise a turn to run before asserting on it. */
async function settle() {
  await Promise.resolve();
  await Promise.resolve();
  await Promise.resolve();
}

describe("notifyCheckinMemory", () => {
  it("posts to the coach function's checkin-memory route with a bearer token", async () => {
    notifyCheckinMemory();
    await viWaitFor(() => expect(fetch).toHaveBeenCalledTimes(1));
    const [url, init] = vi.mocked(fetch).mock.calls[0];
    expect(String(url)).toContain("/functions/v1/coach/checkin-memory");
    expect(init?.method).toBe("POST");
    expect((init?.headers as Record<string, string>).authorization).toBe(
      "Bearer test-jwt",
    );
  });

  it("does nothing when signed out", async () => {
    getSession.mockResolvedValue({ data: { session: null } });
    notifyCheckinMemory();
    await settle();
    expect(fetch).not.toHaveBeenCalled();
  });

  it("never throws and reports without a toast when the request fails", async () => {
    vi.mocked(fetch).mockRejectedValue(new TypeError("Failed to fetch"));
    expect(() => notifyCheckinMemory()).not.toThrow();
    await viWaitFor(() => expect(reportError).toHaveBeenCalled());
    expect(reportError).toHaveBeenCalledWith(
      expect.anything(),
      expect.stringContaining("checkin"),
      { toast: false },
    );
  });

  it("never throws and stays quiet on a non-2xx response", async () => {
    vi.mocked(fetch).mockResolvedValue(new Response("{}", { status: 500 }));
    expect(() => notifyCheckinMemory()).not.toThrow();
    await settle();
    // A failed extraction is not the lifter's problem and not an error
    // worth an operator alert on its own — the route already reports to
    // Sentry server-side. Nothing to assert beyond "did not throw".
  });

  it("runs one request at a time and preserves overlapping calls for a later pass", async () => {
    let release!: () => void;
    vi.mocked(fetch).mockImplementationOnce(
      () =>
        new Promise<Response>((resolve) => {
          release = () =>
            resolve(new Response('{"complete":true}', { status: 200 }));
        }),
    );
    notifyCheckinMemory();
    await viWaitFor(() => expect(fetch).toHaveBeenCalledTimes(1));
    notifyCheckinMemory();
    notifyCheckinMemory();
    notifyCheckinMemory();
    await viWaitFor(() => expect(fetch).toHaveBeenCalledTimes(1));
    release();
    await viWaitFor(async () =>
      expect((await getCheckinMemoryRetryStatus("owner-a"))?.state).toBe(
        "retry",
      )
    );
    expect(fetch).toHaveBeenCalledTimes(1);
  });
});

it("persists transient HTTP failure for recovery without another check-in", async () => {
  vi.mocked(fetch).mockResolvedValue(new Response("{}", { status: 503 }));
  notifyCheckinMemory();
  await viWaitFor(() => expect(fetch).toHaveBeenCalledTimes(1));
  await viWaitFor(async () =>
    expect(
      (await (await getDb()).get("kv", "checkinMemoryRetry:owner-a") as {
        state?: string;
      })?.state,
    ).toBe("retry")
  );
});
