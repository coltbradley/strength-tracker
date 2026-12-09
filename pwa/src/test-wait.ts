// The suite's wait bound (#148, #174). One place to change it; the test and
// hook bound sits beside it in spirit, in vite.config.ts (`testTimeout`).
//
// A test's verdict must not depend on how fast the machine is. Under
// background QoS beside a CPU-heavy job, a first render (IndexedDB cache
// reads, mocked fetches, several effects) took over a second, and tests
// failed on the 1 s default of RTL's findBy* / waitFor and of vi.waitFor
// while every value they checked was right. The bound only catches a hang: a
// wait still fails when what it waits for never happens, and no test here
// waits for a bound to expire.
//
// WAIT_TIMEOUT_MS bounds every RTL findBy* / waitFor (test-setup.ts sets
// asyncUtilTimeout from it) and every viWaitFor below.
//
// A test that asserts on a real timer (a lock, a debounce, a race against a
// deadline) needs fake timers, not a bigger bound: no amount of waiting
// makes a race against the clock deterministic.

import { vi } from "vitest";

export const WAIT_TIMEOUT_MS = 10_000;

type WaitForOptions = Exclude<Parameters<typeof vi.waitFor>[1], number | undefined>;

/**
 * vi.waitFor with the suite's bound. vi.waitFor has no global default (it is
 * 1 s), so tests call this instead of vi.waitFor.
 */
export function viWaitFor<T>(
  check: () => T | Promise<T>,
  options: WaitForOptions = {},
): Promise<T> {
  return vi.waitFor(check, { timeout: WAIT_TIMEOUT_MS, ...options });
}
