// @vitest-environment jsdom
//
// CORE-1 / NEW-CORE-1 against the REAL supabase-js client (auth-js), because
// the bug lives in what auth-js does, not in what a mock says it does: with an
// expired stored session and no network, auth-js retries the refresh for about
// 25 s and then emits INITIAL_SESSION(null) to listeners even though nobody
// signed out. Fetch always rejects here; time is faked so 25 s costs nothing.

import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, renderHook } from "@testing-library/react";

/** Node 26 defines its own `localStorage` global that shadows jsdom's and is
 *  unusable without --localstorage-file; an in-memory one works on every Node. */
function stubMemoryStorage(): void {
  const m = new Map<string, string>();
  vi.stubGlobal("localStorage", {
    get length() {
      return m.size;
    },
    key: (i: number) => [...m.keys()][i] ?? null,
    getItem: (k: string) => m.get(k) ?? null,
    setItem: (k: string, v: string) => void m.set(k, String(v)),
    removeItem: (k: string) => void m.delete(k),
    clear: () => m.clear(),
  });
}

const OWNER = "strengthLogCacheOwner";

function storageKey(): string {
  const url: string =
    import.meta.env.VITE_SUPABASE_URL ?? "https://placeholder.supabase.co";
  return `sb-${new URL(url).hostname.split(".")[0]}-auth-token`;
}

beforeEach(() => {
  // This fixture needs a real project-shaped storage boundary, independent
  // of a developer's untracked .env file or an archived verification checkout.
  vi.stubEnv("VITE_SUPABASE_URL", "https://abcdefghijklmnopqrst.supabase.co");
  // setImmediate stays real for fake-indexeddb
  vi.useFakeTimers({
    toFake: [
      "setTimeout",
      "clearTimeout",
      "setInterval",
      "clearInterval",
      "Date",
    ],
  });
  vi.setSystemTime(new Date("2026-10-01T12:00:00Z"));
  vi.resetModules();
  // auth-js logs every failed refresh attempt
  vi.spyOn(console, "error").mockImplementation(() => {});
  vi.spyOn(console, "warn").mockImplementation(() => {});
  stubMemoryStorage();
  globalThis.indexedDB = new IDBFactory();
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => {
      throw new TypeError("Failed to fetch");
    }),
  );
  Object.defineProperty(navigator, "onLine", {
    value: false,
    configurable: true,
  });
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
  Object.defineProperty(navigator, "onLine", {
    value: true,
    configurable: true,
  });
});

describe("CORE-1 / NEW-CORE-1: real auth-js, expired token, no network", () => {
  it("shows the stored session promptly, keeps the cache, and never claims null", async () => {
    const past = Math.floor(Date.now() / 1000) - 3600;
    localStorage.setItem(
      storageKey(),
      JSON.stringify({
        access_token: "a",
        refresh_token: "r",
        expires_at: past,
        expires_in: 3600,
        token_type: "bearer",
        user: {
          id: "user-A",
          aud: "authenticated",
          app_metadata: {},
          user_metadata: {},
          created_at: "x",
        },
      }),
    );
    localStorage.setItem(OWNER, "user-A");

    const db = await import("../lib/db");
    db.resetDbForTests();
    await db.cacheSet("plan", { x: 1 });
    const cu = await import("../lib/currentUser"); // boots on import
    const claimCacheFor = db.claimCacheFor.bind(db);
    const claim = vi.spyOn(db, "claimCacheFor");
    let finishClaim!: () => void;
    const cacheClaimSettled = new Promise<void>((resolve) => {
      finishClaim = resolve;
    });
    claim.mockImplementation((userId) => {
      const settled = claimCacheFor(userId);
      void settled.then(finishClaim, finishClaim);
      return settled;
    });
    let finishInitialNull!: () => void;
    const initialNullObserved = new Promise<void>((resolve) => {
      finishInitialNull = resolve;
    });
    const { data: observer } = (await import("../lib/supabase")).supabase.auth
      .onAuthStateChange((event, session) => {
        if (event === "INITIAL_SESSION" && session === null) finishInitialNull();
      });
    const { useAuth } = await import("./useAuth");

    const { result } = renderHook(() => useAuth());
    // Well inside auth-js's ~25 s of refresh retries: the shell is up.
    await act(async () => {
      await vi.advanceTimersByTimeAsync(1000);
      await cacheClaimSettled;
    });
    expect(result.current.loading).toBe(false);
    expect(result.current.session?.user.id).toBe("user-A");
    expect(cu.getCurrentUserId()).toBe("user-A");

    // Now let auth-js finish failing and emit its INITIAL_SESSION(null).
    await act(async () => {
      await vi.advanceTimersByTimeAsync(40_000);
      await initialNullObserved;
    });
    expect(result.current.session?.user.id).toBe("user-A");
    expect(cu.getCurrentUserId()).toBe("user-A");
    expect(claim).not.toHaveBeenCalledWith(null);
    expect(await db.cacheGet("plan")).toEqual({ x: 1 });
    expect(localStorage.getItem(OWNER)).toBe("user-A");
    expect(localStorage.getItem(storageKey())).not.toBeNull();
    observer.subscription.unsubscribe();
  }, 30_000);
});
