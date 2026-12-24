import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ rpc: vi.fn(), enabled: true, report: vi.fn() }));
vi.mock("./supabase", () => ({ supabase: { rpc: h.rpc } }));
vi.mock("./errors", () => ({ reportError: h.report }));
vi.mock("./mutations", async (original) => ({
  ...(await original<typeof import("./mutations")>()),
  mutationsEnabled: () => h.enabled,
}));

import { sendMutation } from "./onlineMutation";

const send = () => sendMutation("discard_program_draft", { program_id: "p1" });
const answers = (r: unknown) => h.rpc.mockResolvedValue(r);

beforeEach(() => {
  h.rpc.mockReset();
  h.report.mockReset();
  h.enabled = true;
});

describe("sendMutation", () => {
  it("sends one envelope, a fresh id each time, and returns what the server said", async () => {
    answers({ data: { status: "accepted", data: { discarded: true } }, error: null });
    expect(await send()).toEqual({ status: "accepted", data: { discarded: true } });
    await send();
    const envelopes = h.rpc.mock.calls.map((c) => c[1].p_envelope);
    expect(envelopes[0]).toMatchObject({ name: "discard_program_draft", version: 1, args: { program_id: "p1" } });
    expect(envelopes[0].mutation_id).not.toBe(envelopes[1].mutation_id);
  });

  it("keeps a refusal's SQLSTATE, so callers read it as they read a direct write's", async () => {
    answers({ data: { status: "rejected", code: "23001", message: "locked" }, error: null });
    expect(await send()).toEqual({ status: "refused", error: { code: "23001", message: "locked" } });
  });

  it("goes direct only when the server says it cannot run it, or mutations are off", async () => {
    answers({ data: { status: "unsupported", code: "unknown_mutation" }, error: null });
    expect(await send()).toEqual({ status: "direct" });
    expect(h.report).toHaveBeenCalledTimes(1);
    answers({ data: null, error: { code: "PGRST202", message: "no function" }, status: 404 });
    expect(await send()).toEqual({ status: "direct" });
    h.enabled = false;
    h.rpc.mockReset();
    expect(await send()).toEqual({ status: "direct" });
    expect(h.rpc).not.toHaveBeenCalled();
  });

  it("no answer, or one it cannot trust, is a refusal and never a second write", async () => {
    for (const r of [
      { data: null, error: { code: "", message: "Failed to fetch" }, status: 0 },
      { data: null, error: { code: "42501", message: "denied" }, status: 403 },
      { data: { status: "retry", code: "40P01" }, error: null },
      { data: "nonsense", error: null },
      { data: { status: "accepted", mutation_id: "another" }, error: null },
    ]) {
      answers(r);
      expect((await send()).status).toBe("refused");
    }
  });
});
