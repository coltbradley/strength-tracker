import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  rpc: vi.fn(),
  from: vi.fn(),
  update: vi.fn(),
  eq: vi.fn(),
  select: vi.fn(),
  single: vi.fn(),
}));

vi.mock("./supabase", () => ({
  supabase: {
    rpc: mocks.rpc,
    from: mocks.from,
    auth: {
      getSession: vi.fn().mockResolvedValue({ data: { session: null }, error: null }),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
    },
  },
}));

import { transport } from "./sync";

describe("outbox transport session patch fence", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.rpc.mockResolvedValue({ data: true, error: null });
    mocks.from.mockReturnValue({ update: mocks.update });
    mocks.update.mockReturnValue({ eq: mocks.eq });
    mocks.eq.mockReturnValue({ select: mocks.select });
    mocks.select.mockReturnValue({ single: mocks.single });
    mocks.single.mockResolvedValue({ error: null, status: 200 });
  });

  it("sends immutable per-field stamps to the session RPC and fills legacy stamps from created_at", async () => {
    const createdAt = "2026-10-03T10:00:00.000Z";
    const rpeAt = "2026-10-03T10:00:00.001Z";
    expect(await transport.update("sessions", "session-1", {
      session_rpe: 8,
      notes: "Finish note",
    }, {
      createdAt,
      sessionPatchTimestamps: { session_rpe: rpeAt },
    })).toBeNull();
    expect(mocks.rpc).toHaveBeenCalledWith("apply_session_patch", {
      p_session_id: "session-1",
      p_patch: { session_rpe: 8, notes: "Finish note" },
      p_field_timestamps: { session_rpe: rpeAt, notes: createdAt },
      p_precondition: "none",
    });
    expect(mocks.from).not.toHaveBeenCalled();
  });

  it("keeps non-session updates on their existing conditional PostgREST path", async () => {
    expect(await transport.update("symptom_episodes", "episode-1", {
      closed_on: "2026-10-03",
    }, { createdAt: "2026-10-03T10:00:00.000Z" })).toBeNull();
    expect(mocks.rpc).not.toHaveBeenCalled();
    expect(mocks.from).toHaveBeenCalledWith("symptom_episodes");
    expect(mocks.update).toHaveBeenCalledWith({ closed_on: "2026-10-03" });
    expect(mocks.eq).toHaveBeenCalledWith("id", "episode-1");
    expect(mocks.select).toHaveBeenCalledWith("id");
    expect(mocks.single).toHaveBeenCalledOnce();
  });
});
