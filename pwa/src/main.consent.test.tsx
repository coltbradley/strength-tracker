// @vitest-environment jsdom

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  outboxStart: vi.fn(),
  prefsStart: vi.fn(),
}));

vi.mock("react-dom/client", () => ({
  createRoot: () => ({ render: vi.fn() }),
}));
vi.mock("virtual:pwa-register", () => ({ registerSW: () => vi.fn() }));
vi.mock("./App", () => ({ App: () => null }));
vi.mock("./lib/db", () => ({ cacheGet: vi.fn(async () => null), cacheKeys: { activeSession: "activeSession" } }));
vi.mock("./lib/errors", () => ({ installGlobalHandlers: vi.fn(), initSentry: vi.fn(async () => undefined) }));
vi.mock("./lib/sync", () => ({ outbox: { start: h.outboxStart } }));
vi.mock("./lib/exercisePrefsSyncApp", () => ({ exercisePrefsSync: { start: h.prefsStart } }));
vi.mock("./lib/theme", () => ({ startTheme: vi.fn() }));
vi.mock("./lib/swUpdate", () => ({ createUpdateGate: () => ({ onNeedRefresh: vi.fn() }) }));

afterEach(() => {
  document.body.innerHTML = "";
  vi.clearAllMocks();
});

beforeEach(() => {
  document.body.innerHTML = '<div id="root"></div>';
  window.history.replaceState({}, "", "/oauth/consent?authorization_id=auth-1");
});

describe("main entry on OAuth consent", () => {
  it("does not start global background services before consent", async () => {
    await import("./main");
    expect(h.outboxStart).not.toHaveBeenCalled();
    expect(h.prefsStart).not.toHaveBeenCalled();
  });
});
