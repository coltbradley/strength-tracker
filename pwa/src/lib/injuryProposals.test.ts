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
  confirmInjuryProposal,
  dismissInjuryProposal,
  getInjuryProposals,
} from "./injuryProposals";

describe("injury proposals", () => {
  beforeEach(() => {
    log.length = 0;
    state.result = { data: [], error: null };
  });

  it("reads this owner's pending proposals from their own view", async () => {
    state.result = { data: [{ episode_id: "p1", status: "resolved" }], error: null };
    const rows = await getInjuryProposals("u1");
    expect(rows).toHaveLength(1);
    expect(log[0]).toEqual(["from", "v_injury_proposals"]);
    expect(log).toContainEqual(["eq", "user_id", "u1"]);
  });

  it("confirms only a still-pending row", async () => {
    state.result = { data: [{ id: "p1" }], error: null };
    await confirmInjuryProposal("p1");
    expect(log[0]).toEqual(["from", "symptom_episodes"]);
    const update = log.find((l) => l[0] === "update")!;
    expect(Object.keys(update[1] as object)).toEqual(["confirmed_at"]);
    expect(log).toContainEqual(["eq", "id", "p1"]);
    expect(log).toContainEqual(["is", "confirmed_at", null]);
    expect(log).toContainEqual(["is", "dismissed_at", null]);
  });

  it("dismisses with dismissed_at, never a delete", async () => {
    state.result = { data: [{ id: "p1" }], error: null };
    await dismissInjuryProposal("p1");
    const update = log.find((l) => l[0] === "update")!;
    expect(Object.keys(update[1] as object)).toEqual(["dismissed_at"]);
  });

  it("says so when nothing was pending rather than claiming success", async () => {
    state.result = { data: [], error: null };
    await expect(confirmInjuryProposal("gone")).rejects.toThrow(/no longer waiting/);
  });

  it("surfaces a server refusal", async () => {
    state.result = { data: null, error: { message: "denied", code: "42501" } };
    await expect(confirmInjuryProposal("p1")).rejects.toThrow("denied");
  });
});
