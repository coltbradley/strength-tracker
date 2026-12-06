// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import {
  act,
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
const h = vi.hoisted(() => ({ owner: "alice", read: vi.fn(), retry: vi.fn() }));
vi.mock("../lib/currentUser", () => ({ getCurrentUserId: () => h.owner }));
vi.mock(
  "../lib/checkinMemory",
  () => ({ getCheckinMemoryRetryStatus: h.read, retryCheckinMemory: h.retry }),
);
vi.mock("../lib/errors", () => ({ reportError: vi.fn() }));
import { CheckinMemoryStatus } from "./CheckinMemoryStatus";
beforeEach(() => {
  h.owner = "alice";
  h.read.mockReset();
  h.retry.mockReset().mockResolvedValue(undefined);
});
afterEach(cleanup);
it("shows a saved check-in separately from a blocked extraction and lets its owner retry", async () => {
  h.read.mockResolvedValue({ state: "blocked", reason: "prompt_too_large" });
  render(<CheckinMemoryStatus ownerId="alice" />);
  expect((await screen.findByRole("status")).textContent).toContain(
    "Your check-in is saved.",
  );
  expect(screen.getByRole("status").textContent).toContain(
    "A note is too long",
  );
  fireEvent.click(screen.getByRole("button", { name: "Retry memory update" }));
  await waitFor(() => expect(h.retry).toHaveBeenCalledWith("alice"));
});
it("never shows an old owner's delayed retry state after account change", async () => {
  let finish!: (value: unknown) => void;
  h.read.mockImplementation((owner: string) => owner === "alice"
    ? new Promise((resolve) => { finish = resolve; })
    : Promise.resolve(undefined));
  const view = render(<CheckinMemoryStatus ownerId="alice" />);
  h.owner = "bob";
  view.rerender(<CheckinMemoryStatus ownerId="bob" />);
  await act(async () => {
    finish({ state: "blocked", reason: "prompt_too_large" });
  });
  expect(screen.queryByRole("status")).toBeNull();
});
it("hides a confirmed completed extraction", async () => {
  h.read.mockResolvedValue({ state: "complete" });
  render(<CheckinMemoryStatus ownerId="alice" />);
  await waitFor(() => expect(h.read).toHaveBeenCalledWith("alice"));
  expect(screen.queryByRole("status")).toBeNull();
});
