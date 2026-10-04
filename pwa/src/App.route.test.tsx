// @vitest-environment jsdom

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  cleanup,
  fireEvent,
  render,
  screen,
  waitFor,
  within,
} from "@testing-library/react";
import { StrictMode } from "react";
import { App } from "./App";

const h = vi.hoisted(() => ({
  auth: { loading: false, session: null as null | { user: { id: string } } },
  getCoachAccess: vi.fn(async () => ({ enabled: true, reason: null })),
  outboxStart: vi.fn(),
  prefsStart: vi.fn(),
}));

vi.mock("./hooks/useAuth", () => ({ useAuth: () => h.auth }));
vi.mock("./hooks/useOutboxStatus", () => ({
  useOutboxStatus: () => ({
    pending: 0,
    dead: 0,
    held: 0,
    state: "idle",
    lastError: null,
  }),
  useOutboxKnown: () => true,
}));
vi.mock("./hooks/useFabDrag", () => ({ useOnline: () => true }));
vi.mock("./lib/coachAccess", () => ({ getCoachAccess: h.getCoachAccess }));
vi.mock(
  "./lib/errors",
  () => ({ reportError: vi.fn(), setSentryUser: vi.fn(), toast: vi.fn() }),
);
vi.mock(
  "./lib/sync",
  () => ({ outbox: { flush: vi.fn(), start: h.outboxStart } }),
);
vi.mock(
  "./lib/exercisePrefsSyncApp",
  () => ({ exercisePrefsSync: { start: h.prefsStart } }),
);
vi.mock("./lib/checkinMemory", () => ({ startCheckinMemoryRetry: vi.fn() }));
vi.mock(
  "./components/CheckInSheet",
  () => ({
    CheckInSheet: ({ onClose }: { onClose: () => void }) => (
      <div role="dialog" aria-label="Check in">
        <button onClick={onClose}>Close check-in</button>
      </div>
    ),
  }),
);
vi.mock("./screens/Login", () => ({ Login: () => <div>Login</div> }));
vi.mock("./screens/Today", async () => {
  const { useNavigate } = await import("react-router-dom");
  return {
    Today: ({ presentation }: { presentation: string }) => {
      const navigate = useNavigate();
      return (
        <>
          <h1>{presentation === "train" ? "Train" : "Program"}</h1>
          <button onClick={() => navigate("/history")}>
            Open Record from content
          </button>
          <input aria-label="Live session draft" />
        </>
      );
    },
  };
});
vi.mock("./screens/Session", () => ({
  Session: () => (
    <>
      <h1>Session</h1>
      <input aria-label="Live session draft" />
    </>
  ),
}));
vi.mock("./screens/History", () => ({ History: () => <h1>Record</h1> }));
vi.mock("./screens/End", () => ({ End: () => <h1>Workout complete</h1> }));
vi.mock("./screens/Plan", () => ({ Plan: () => <h1>Plan</h1> }));
vi.mock("./screens/OAuthConsent", () => ({ OAuthConsent: () => null }));
vi.mock("./components/SettingsSheet", () => ({
  SettingsSheet: ({ open, onClose }: { open: boolean; onClose: () => void }) =>
    open
      ? (
        <div role="dialog" aria-label="Settings">
          <button onClick={onClose}>Close settings</button>
        </div>
      )
      : null,
}));
vi.mock("./components/Toasts", () => ({ Toasts: () => null }));
vi.mock("./components/SyncStatus", () => ({ SyncStatus: () => null }));
vi.mock("./components/FabDock", () => ({ FabDock: () => null }));

afterEach(() => cleanup());
beforeEach(() => {
  window.history.replaceState({}, "", "/");
  document.title = "Strength Log";
  h.auth = { loading: false, session: { user: { id: "member-1" } } };
  h.outboxStart.mockClear();
  h.prefsStart.mockClear();
});

describe("App route context", () => {
  it.each([
    [{ loading: true, session: null }, "STRENGTH LOG"],
    [{ loading: false, session: null }, "Login"],
  ])(
    "does not start background services before identity is available: %s",
    (auth, expected) => {
      h.auth = auth;
      render(<App />);
      expect(screen.getByText(expected)).toBeTruthy();
      expect(h.outboxStart).not.toHaveBeenCalled();
      expect(h.prefsStart).not.toHaveBeenCalled();
    },
  );

  it("keeps consent side-effect free, then starts services once on the authenticated app route", async () => {
    window.history.replaceState(
      {},
      "",
      "/oauth/consent?authorization_id=auth-1",
    );
    const view = render(
      <StrictMode>
        <App />
      </StrictMode>,
    );
    expect(h.outboxStart).not.toHaveBeenCalled();
    expect(h.prefsStart).not.toHaveBeenCalled();

    // OAuth approval returns through a full navigation in production. This
    // rerender models only the next app mount, not browser Back behavior.
    window.history.replaceState({}, "", "/");
    view.rerender(
      <StrictMode>
        <App />
      </StrictMode>,
    );
    await screen.findByRole("heading", { name: "Train" });
    expect(h.outboxStart).toHaveBeenCalledTimes(1);
    expect(h.prefsStart).toHaveBeenCalledTimes(1);
  });

  it("updates the page title while the persistent tab keeps focus", async () => {
    render(<App />);
    const program = screen.getByRole("link", { name: "Program" });
    program.focus();
    fireEvent.click(program);
    await waitFor(() => expect(document.title).toMatch(/program/i));
    expect(document.activeElement).toBe(program);
    expect(screen.getByRole("heading", { name: "Program" })).toBeTruthy();
  });

  it.each([
    ["/program/", /program/i],
    ["/plan/workout-1", /plan/i],
    ["/plan/workout-1/extra", /page not found/i],
  ])("uses the rendered route for the title at %s", async (path, title) => {
    window.history.replaceState({}, "", path);
    render(<App />);
    await waitFor(() => expect(document.title).toMatch(title));
  });

  it("moves focus to main when navigation removes the focused content control", async () => {
    render(<App />);
    const initiator = screen.getByRole("button", {
      name: "Open Record from content",
    });
    initiator.focus();
    fireEvent.click(initiator);
    await waitFor(() =>
      expect(screen.getByRole("heading", { name: "Record" })).toBeTruthy()
    );
    const main = document.querySelector("main") as HTMLElement;
    expect(document.activeElement).toBe(main);
    expect(document.activeElement).not.toBe(initiator);
  });

  it("closes a global sheet on browser Back and keeps its opener on the current shell", async () => {
    render(<App />);
    fireEvent.click(screen.getByRole("link", { name: "Program" }));
    await screen.findByRole("heading", { name: "Program" });
    const gear = screen.getByRole("button", { name: "settings" });
    fireEvent.click(gear);
    expect(screen.getByRole("dialog", { name: "Settings" })).toBeTruthy();
    await actBack();
    await waitFor(() => expect(window.location.pathname).toBe("/"));
    expect(screen.queryByRole("dialog", { name: "Settings" })).toBeNull();
    await actForward();
    await waitFor(() => expect(window.location.pathname).toBe("/program"));
    expect(screen.getByRole("heading", { name: "Program" })).toBeTruthy();
  });

  it("does not steal focus on a same-route rerender while a session field is active", () => {
    window.history.replaceState({}, "", "/session");
    const view = render(<App />);
    const input = screen.getByLabelText("Live session draft");
    input.focus();
    view.rerender(<App />);
    expect(document.activeElement).toBe(input);
  });

  it("renders an explicit unknown route and preserves its URL", () => {
    window.history.replaceState({}, "", "/missing/route?from=record");
    render(<App />);
    expect(screen.getByRole("heading", { name: /page not found/i }))
      .toBeTruthy();
    const nav = screen.getByRole("navigation", { name: "Primary navigation" });
    expect(within(nav).getByRole("link", { name: "Train" })).toBeTruthy();
    expect(within(nav).getByRole("link", { name: "Program" })).toBeTruthy();
    expect(within(nav).getByRole("link", { name: "Record" })).toBeTruthy();
    const recoveryNav = screen.getByRole("navigation", {
      name: "Not found navigation",
    });
    expect(within(recoveryNav).getByRole("link", { name: "Train" }))
      .toBeTruthy();
    expect(within(recoveryNav).getByRole("link", { name: "Program" }))
      .toBeTruthy();
    expect(within(recoveryNav).getByRole("link", { name: "Record" }))
      .toBeTruthy();
    expect(window.location.pathname).toBe("/missing/route");
    expect(window.location.search).toBe("?from=record");
  });
});

async function actBack() {
  window.history.back();
  await new Promise((resolve) => setTimeout(resolve, 10));
}

async function actForward() {
  window.history.forward();
  await new Promise((resolve) => setTimeout(resolve, 10));
}

describe("BE-122 health notification entry", () => {
  it("opens cold health destination and removes the one-shot query", async () => {
    window.history.replaceState({}, "", "/?checkin=ostrc_weekly");
    render(<App />);
    await screen.findByRole("dialog", { name: "Check in" });
    await waitFor(() => expect(window.location.search).toBe(""));
  });
  it("opens a health sheet over the active workout without losing its draft", async () => {
    const worker = new EventTarget();
    Object.defineProperty(worker, "controller", { value: {} });
    Object.defineProperty(navigator, "serviceWorker", {
      configurable: true,
      value: worker,
    });
    window.history.replaceState({}, "", "/session");
    render(<App />);
    fireEvent.change(screen.getByLabelText("Live session draft"), {
      target: { value: "21.25" },
    });
    worker.dispatchEvent(
      new MessageEvent("message", {
        source: (worker as any).controller,
        data: { type: "OPEN_HEALTH_CHECKIN", kind: "next_morning_pain" },
      }),
    );
    await screen.findByRole("dialog", { name: "Check in" });
    expect(window.location.pathname).toBe("/session");
    expect(
      (screen.getByLabelText("Live session draft") as HTMLInputElement).value,
    ).toBe("21.25");
    fireEvent.click(screen.getByText("Close check-in"));
    expect(
      (screen.getByLabelText("Live session draft") as HTMLInputElement).value,
    ).toBe("21.25");
  });
});
