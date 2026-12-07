import { describe, it, expect, vi, beforeEach } from "vitest";

// One recording chain: every builder call is logged and returns the chain;
// awaiting it resolves with `state.result`.
const { chain, log, state } = vi.hoisted(() => {
  const log: unknown[][] = [];
  const state: { result: { data: unknown; error: unknown } } = {
    result: { data: [], error: null },
  };
  const chain: Record<string, unknown> = {};
  for (const m of ["from", "select", "eq", "is", "order", "update"]) {
    chain[m] = (...args: unknown[]) => {
      log.push([m, ...args]);
      return chain;
    };
  }
  chain.then = (resolve: (r: unknown) => unknown) =>
    Promise.resolve(state.result).then(resolve);
  return { chain, log, state };
});
vi.mock("./supabase", () => ({ supabase: chain }));
vi.mock("./data", () => ({
  throwIf: (e: { message: string } | null) => {
    if (e) throw new Error(e.message);
  },
}));

import {
  confirmAdaptationProposal,
  dismissAdaptationProposal,
  getAdaptationProposals,
} from "./adaptationProposals";

describe("adaptation proposals", () => {
  beforeEach(() => {
    log.length = 0;
    state.result = { data: [], error: null };
  });

  it("reads this owner's pending proposals from their own view", async () => {
    state.result = { data: [{ proposal_id: "p1", stale: false }], error: null };
    const rows = await getAdaptationProposals("u1");
    expect(rows).toHaveLength(1);
    expect(log[0]).toEqual(["from", "v_adaptation_proposals"]);
    expect(log).toContainEqual(["eq", "user_id", "u1"]);
  });

  it("confirms only a still-pending row", async () => {
    state.result = { data: [{ id: "p1" }], error: null };
    await confirmAdaptationProposal("p1");
    expect(log[0]).toEqual(["from", "adaptation_proposals"]);
    const update = log.find((l) => l[0] === "update")!;
    expect(Object.keys(update[1] as object)).toEqual(["confirmed_at"]);
    expect(log).toContainEqual(["eq", "id", "p1"]);
    expect(log).toContainEqual(["is", "confirmed_at", null]);
    expect(log).toContainEqual(["is", "dismissed_at", null]);
  });

  it("dismisses with dismissed_at, never a delete", async () => {
    state.result = { data: [{ id: "p1" }], error: null };
    await dismissAdaptationProposal("p1");
    const update = log.find((l) => l[0] === "update")!;
    expect(Object.keys(update[1] as object)).toEqual(["dismissed_at"]);
  });

  it("says so when nothing was pending rather than claiming success", async () => {
    state.result = { data: [], error: null };
    await expect(confirmAdaptationProposal("gone")).rejects.toThrow(/no longer waiting/);
  });

  it("surfaces a server refusal", async () => {
    state.result = { data: null, error: { message: "denied", code: "42501" } };
    await expect(confirmAdaptationProposal("p1")).rejects.toThrow("denied");
  });
});

describe("adaptation proposals: a window that has ended", () => {
  it("surfaces the server's refusal to confirm, so the card can offer dismiss", async () => {
    state.result = {
      data: null,
      error: { message: "this proposal's window ended on 2026-09-13; it can only be dismissed", code: "23514" },
    };
    await expect(confirmAdaptationProposal("p1")).rejects.toThrow(/can only be dismissed/);
  });
});
