import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ enqueue: vi.fn(), cacheGet: vi.fn(), cacheSet: vi.fn(), report: vi.fn(), epoch: 0 }));
vi.mock("./sync", () => ({ outbox: { enqueue: h.enqueue } }));
vi.mock("./db", async (original) => ({
  ...(await original<typeof import("./db")>()), cacheGet: h.cacheGet, cacheSet: h.cacheSet, cacheEpochFor: () => h.epoch,
}));
vi.mock("./errors", () => ({ reportError: h.report }));
import { recordBodyweight } from "./data";

beforeEach(() => {
  vi.resetAllMocks();
  h.epoch = 0;
  h.enqueue.mockResolvedValue(undefined);
  h.cacheGet.mockResolvedValue([]);
  h.cacheSet.mockResolvedValue(undefined);
});

describe("bodyweight admission", () => {
  it.each(["read", "write"])("returns the committed UUID after a cache %s failure", async (phase) => {
    const error = new Error("cache unavailable");
    h[phase === "read" ? "cacheGet" : "cacheSet"].mockRejectedValue(error);
    const point = await recordBodyweight(77.1, "2026-10-03T10:00:00.000Z");
    expect(point).toMatchObject({ operationId: h.enqueue.mock.calls[0]![0].payload.id, weight_kg: 77.1, source: "log" });
    expect(h.enqueue).toHaveBeenCalledTimes(1);
    expect(h.report).toHaveBeenCalledWith(error, "cache bodyweight");
  });

  it("propagates failed admission without touching the cache", async () => {
    h.enqueue.mockRejectedValue(new Error("outbox unavailable"));
    await expect(recordBodyweight(77.1)).rejects.toThrow("outbox unavailable");
    expect(h.cacheGet).not.toHaveBeenCalled();
    expect(h.cacheSet).not.toHaveBeenCalled();
    expect(h.report).not.toHaveBeenCalled();
  });

  it.each(["admission", "read", "write"])("does not cache an earlier owner's point across the %s boundary", async (phase) => {
    const writes: unknown[] = [];
    h.enqueue.mockImplementation(async () => { if (phase === "admission") h.epoch++; });
    h.cacheGet.mockImplementation(async () => { if (phase === "read") h.epoch++; return []; });
    h.cacheSet.mockImplementation(async (_key, value, shouldWrite?: () => boolean) => {
      if (phase === "write") h.epoch++;
      if (!shouldWrite || shouldWrite()) writes.push(value);
    });
    const point = await recordBodyweight(77.1);
    expect(point.operationId).toBe(h.enqueue.mock.calls[0]![0].payload.id);
    expect(writes).toEqual([]);
    expect(h.enqueue).toHaveBeenCalledTimes(1);
  });
});
