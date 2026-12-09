import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  rpc: vi.fn(),
  from: vi.fn(),
  update: vi.fn(),
  eq: vi.fn(),
  select: vi.fn(),
  single: vi.fn(),
  getSession: vi.fn(),
  who: null as string | null,
}));

vi.mock("./supabase", () => ({
  supabase: {
    rpc: mocks.rpc,
    from: mocks.from,
    auth: {
      getSession: mocks.getSession,
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
    },
  },
}));

// The identity mirror the outbox checks; it can lag the session (A-7).
vi.mock("./currentUser", () => ({
  getCurrentUserId: () => mocks.who,
  onUserChange: () => () => {},
}));

import { mutationTransport, transport } from "./sync";
import { OTHER_ACCOUNT_CODE } from "./ownerToken";
import type { SetInsert } from "./types";

mocks.getSession.mockResolvedValue({ data: { session: null }, error: null });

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

describe("outbox transport sends a queued write only with its owner's token (A-7)", () => {
  const A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
  const b64url = (o: unknown) =>
    btoa(JSON.stringify(o)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const jwt = (sub: string) => `${b64url({ alg: "HS256" })}.${b64url({ sub, role: "authenticated" })}.sig`;
  const tokenIs = (token: string) =>
    mocks.getSession.mockResolvedValue({ data: { session: { access_token: token } }, error: null });
  const createdAt = "2026-12-08T10:00:00.000Z";
  const set = {
    id: "22222222-2222-4222-8222-222222222222",
    session_id: "11111111-1111-4111-8111-111111111111",
    exercise_id: "Barbell_Squat",
    prescription_id: null,
    set_index: 0,
    set_type: "working",
    load_kg: 100,
    reps: 5,
    performed_at: createdAt,
    rest_seconds_actual: null,
  } as SetInsert;

  /** A postgrest-js builder: chainable, per-request headers, then the answer. */
  function builder(answer: unknown) {
    const b: Record<string, unknown> = {};
    for (const m of ["upsert", "update", "eq", "select", "single"]) b[m] = vi.fn(() => b);
    b.setHeader = vi.fn(() => b);
    b.then = (ok: (v: unknown) => unknown, ko: (e: unknown) => unknown) => Promise.resolve(answer).then(ok, ko);
    return b as Record<string, ReturnType<typeof vi.fn>> & PromiseLike<unknown>;
  }

  beforeEach(() => {
    vi.clearAllMocks();
    mocks.who = A;
  });

  it("sends nothing on the direct path when the live token is another account's", async () => {
    tokenIs(jwt(B));
    const ctx = { createdAt, ownerId: A };
    for (const err of [
      await transport.insert("sets", set, ctx),
      await transport.update("sessions", set.session_id, { ended_at: createdAt }, ctx),
      await transport.update("symptom_episodes", "episode-1", { closed_on: "2026-12-08" }, ctx),
    ]) {
      expect(err).toMatchObject({ code: OTHER_ACCOUNT_CODE, status: null });
    }
    expect(mocks.from).not.toHaveBeenCalled();
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it("attaches exactly the owner's token that was checked", async () => {
    const token = jwt(A);
    tokenIs(token);
    const ctx = { createdAt, ownerId: A };
    const upsert = builder({ error: null, status: 201 });
    mocks.from.mockReturnValueOnce(upsert);
    expect(await transport.insert("sets", set, ctx)).toBeNull();
    expect(upsert.setHeader).toHaveBeenCalledWith("Authorization", `Bearer ${token}`);

    const patch = builder({ data: true, error: null });
    mocks.rpc.mockReturnValueOnce(patch);
    expect(await transport.update("sessions", set.session_id, { ended_at: createdAt }, ctx)).toBeNull();
    expect(mocks.rpc).toHaveBeenCalledWith("apply_session_patch", expect.any(Object));
    expect(patch.setHeader).toHaveBeenCalledWith("Authorization", `Bearer ${token}`);

    const close = builder({ error: null, status: 200 });
    mocks.from.mockReturnValueOnce(close);
    expect(await transport.update("symptom_episodes", "episode-1", { closed_on: "2026-12-08" }, ctx)).toBeNull();
    expect(close.setHeader).toHaveBeenCalledWith("Authorization", `Bearer ${token}`);
  });

  it("does not call apply_mutation with another account's token", async () => {
    tokenIs(jwt(B));
    const err = await mutationTransport.insert("sets", set, {
      createdAt,
      mutationId: "00000000-0000-4000-8000-0000000d0001",
      ownerId: A,
    });
    expect(err).toMatchObject({ code: OTHER_ACCOUNT_CODE, status: null });
    expect(mocks.rpc).not.toHaveBeenCalled();
    expect(mocks.from).not.toHaveBeenCalled();
  });

  it("re-checks the token on the direct fallback when the session flips during the round trip", async () => {
    // apply_mutation goes with A's token and answers unsupported; meanwhile B
    // signs in. The mirror still says A, so the fallback's own identity check
    // passes: the direct write's token check is what stops it.
    const mutationId = "00000000-0000-4000-8000-0000000d0002";
    const tokenA = jwt(A);
    tokenIs(tokenA);
    const call = builder({ data: { status: "unsupported", code: "unknown_mutation", mutation_id: mutationId }, error: null });
    mocks.rpc.mockImplementationOnce(() => {
      tokenIs(jwt(B));
      return call;
    });
    const err = await mutationTransport.insert("sets", set, { createdAt, mutationId, ownerId: A });
    expect(call.setHeader).toHaveBeenCalledWith("Authorization", `Bearer ${tokenA}`);
    expect(err).toMatchObject({ code: OTHER_ACCOUNT_CODE, status: null });
    expect(mocks.from).not.toHaveBeenCalled();
  });
});
