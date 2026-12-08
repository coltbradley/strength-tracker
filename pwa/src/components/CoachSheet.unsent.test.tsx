// @vitest-environment jsdom
// ST-184 (audit E-6): the coach's picture of today is built on the server
// from the database, so a set still in this phone's outbox is not in it. While
// the open session has unsent sets, the sheet says so in one line; when they
// land, the line goes.

import { act, cleanup, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  listeners: new Set<() => void>(),
  status: { pending: 0, dead: 0, held: 0, state: "idle", lastError: null } as Record<string, unknown>,
  active: null as { id: string } | null,
  pending: [] as unknown[],
}));

vi.mock("../lib/coach", async (orig) => ({
  ...(await orig<typeof import("../lib/coach")>()),
  askCoach: vi.fn(() => new Promise(() => {})),
  getCoachSpend: vi.fn(() => Promise.resolve(null)),
}));
vi.mock("../lib/errors", () => ({ reportError: vi.fn(), toast: vi.fn() }));
vi.mock("../lib/sync", () => ({
  outbox: {
    subscribe: (fn: () => void) => {
      h.listeners.add(fn);
      return () => h.listeners.delete(fn);
    },
    getStatus: () => h.status,
    isStatusKnown: () => true,
    pendingSets: vi.fn(async (sessionId: string) => (h.active?.id === sessionId ? h.pending : [])),
  },
}));
vi.mock("../lib/db", async (orig) => ({
  ...(await orig<typeof import("../lib/db")>()),
  cacheGet: vi.fn(async (key: string) => (key === "activeSession" ? h.active : undefined)),
}));

import { CoachSheet } from "./CoachSheet";
import { outbox } from "../lib/sync";

const LINE = /reached the server yet, so the coach can’t see/;

function show() {
  return render(
    <MemoryRouter>
      <CoachSheet onClose={() => {}} />
    </MemoryRouter>,
  );
}

/** The outbox moved: new counts, listeners told. */
async function queueMoved(pending: unknown[]) {
  h.pending = pending;
  h.status = { ...h.status, pending: pending.length };
  await act(async () => {
    for (const fn of h.listeners) fn();
  });
}

describe("CoachSheet: sets the coach cannot see yet", () => {
  afterEach(() => cleanup());
  beforeEach(() => {
    Element.prototype.scrollIntoView = vi.fn();
    localStorage.clear();
    h.active = null;
    h.pending = [];
    h.status = { pending: 0, dead: 0, held: 0, state: "idle", lastError: null };
  });

  it("says nothing with no open session", async () => {
    h.pending = [{ id: "s1" }];
    show();
    await act(async () => {});
    expect(screen.queryByText(LINE)).toBeNull();
  });

  it("names the open session's unsent sets, and drops the line once they land", async () => {
    h.active = { id: "sess-1" };
    h.pending = [{ id: "s1" }, { id: "s2" }];
    h.status = { ...h.status, pending: 2 };
    show();
    expect(
      await screen.findByText("2 sets from this session haven’t reached the server yet, so the coach can’t see them."),
    ).toBeTruthy();
    expect(outbox.pendingSets).toHaveBeenCalledWith("sess-1");

    await queueMoved([{ id: "s2" }]);
    expect(
      await screen.findByText("1 set from this session hasn’t reached the server yet, so the coach can’t see it."),
    ).toBeTruthy();

    await queueMoved([]);
    expect(screen.queryByText(LINE)).toBeNull();
  });
});
