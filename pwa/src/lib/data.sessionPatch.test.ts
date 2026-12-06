import "fake-indexeddb/auto";
import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock("./supabase", () => ({
  supabase: {
    rpc: mocks.rpc,
    auth: {
      getSession: vi.fn().mockResolvedValue({ data: { session: null }, error: null }),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
    },
  },
}));

import { resetDbForTests } from "./db";
import { supabaseOpenSessions } from "./data";

describe("session reconciliation patch transport", () => {
  beforeEach(() => {
    resetDbForTests();
    vi.clearAllMocks();
    mocks.rpc.mockResolvedValue({ data: true, error: null });
  });

  it("completes only a still-open session through the fenced RPC", async () => {
    await supabaseOpenSessions.complete("session-1", "2026-10-03T10:00:00.000Z");
    const [functionName, args] = mocks.rpc.mock.calls[0];
    expect(functionName).toBe("apply_session_patch");
    expect(args.p_session_id).toBe("session-1");
    expect(args.p_patch).toEqual({ ended_at: "2026-10-03T10:00:00.000Z" });
    expect(args.p_field_timestamps.ended_at).toBeTruthy();
    expect(args.p_precondition).toBe("ended_at_null");
  });

  it("discards only a still-open session and reports the RPC result", async () => {
    mocks.rpc.mockResolvedValue({ data: false, error: null });
    const discarded = await supabaseOpenSessions.discard("session-2", "2026-10-03T10:00:00.000Z");
    const [functionName, args] = mocks.rpc.mock.calls[0];
    expect(functionName).toBe("apply_session_patch");
    expect(args.p_session_id).toBe("session-2");
    expect(args.p_patch).toEqual({ discarded_at: "2026-10-03T10:00:00.000Z" });
    expect(args.p_field_timestamps.discarded_at).toBeTruthy();
    expect(args.p_precondition).toBe("open");
    expect(discarded).toBe(false);
  });
});
