// @vitest-environment jsdom
//
// The sign-out warning said "Signing out discards them, this is the only
// copy", and it was false in both halves. Nothing in the sign-out path touches
// the outbox: `cacheClearAll` drops the read cache and leaves the queue alone
// on purpose, and every queued item carries its owner so the flusher replays
// it for the person who made it. The button directly beneath the warning
// already said "kept for you", so the sheet contradicted itself, and a warning
// that overstates is how a user learns to skip the ones that are real.
//
// What is pinned here: the copy appears when, and only when, there is
// something outstanding to say it about, and it never promises a deletion.

import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { SettingsSheet } from "./SettingsSheet";
import { getSetting, resetAllSettings } from "../lib/settings";

const h = vi.hoisted(() => ({
  status: {
    pending: 0,
    dead: 0,
    held: 0,
    state: "idle" as const,
    lastError: null as string | null,
  },
  testRestAlert: vi.fn(),
  signOut: vi.fn(async () => ({ error: null as Error | null })),
  reportError: vi.fn(),
}));

vi.mock("../lib/currentUser", () => ({
  getCurrentUserId: () => "settings-test-owner",
  onUserChange: () => () => undefined,
}));

vi.mock("../lib/sync", () => ({
  outbox: {
    getStatus: () => h.status,
    subscribe: () => () => {},
    flush: () => Promise.resolve(),
    inspect: () => Promise.resolve([]),
    retryDead: () => Promise.resolve({ requeued: 0, stuck: 0 }),
  },
}));

vi.mock("../lib/errors", async (original) => ({
  ...(await original<typeof import("../lib/errors")>()),
  reportError: h.reportError,
}));

const reconcile = vi.hoisted(() => vi.fn(() => Promise.resolve()));
vi.mock("../lib/exercisePrefsSyncApp", () => ({
  exercisePrefsSync: { reconcile },
}));

vi.mock("../lib/supabase", () => ({
  supabase: { auth: { signOut: h.signOut } },
  supabaseConfigured: true,
}));

vi.mock("../lib/push", () => ({
  pushState: () => Promise.resolve("on"),
  subscribeToRestAlerts: () => Promise.resolve("on"),
  unsubscribeFromRestAlerts: () => Promise.resolve("off"),
  sendRestAlertTest: h.testRestAlert,
}));

// Real module, minus the two reads this sheet fires on open — neither has
// anything to do with the queue, and both would go to the network.
vi.mock("../lib/data", async (orig) => ({
  ...(await orig<typeof import("../lib/data")>()),
  getExercises: () => Promise.resolve({ data: [], fromCache: false }),
  getTrainingMaxes: () => Promise.resolve({ data: [], fromCache: false }),
}));

afterEach(() => {
  cleanup();
  resetAllSettings();
});

/** Render with a given queue state and arm the sign-out button.
 *  <Sheet> portals to document.body, so every query below reads
 *  `baseElement` rather than the render container, which is empty. */
function arm(queue: { pending: number; dead: number; held?: number }) {
  h.status = { ...h.status, held: 0, ...queue };
  const view = render(<SettingsSheet open onClose={() => undefined} />);
  fireEvent.click(screen.getByRole("button", { name: "Sign out" }));
  return view;
}

describe("SettingsSheet sign-out", () => {
  it.each(["resolved", "thrown"])("keeps Settings open after a %s sign-out error and permits retry", async (kind) => {
    const error = new Error("Sign-out failed");
    h.reportError.mockClear();
    h.signOut.mockReset().mockResolvedValue({ error: null });
    if (kind === "resolved") h.signOut.mockResolvedValueOnce({ error });
    else h.signOut.mockRejectedValueOnce(error);
    const close = vi.fn();
    render(<SettingsSheet open onClose={close} />);
    fireEvent.click(screen.getByRole("button", { name: "Sign out" }));
    await act(async () => { fireEvent.click(screen.getByRole("button", { name: "Sign out?" })); });
    expect(close).not.toHaveBeenCalled();
    expect(h.reportError).toHaveBeenCalledWith(error, "sign out");
    await act(async () => { fireEvent.click(screen.getByRole("button", { name: "Sign out?" })); });
    expect(close).toHaveBeenCalledTimes(1);
  });

  it("says nothing about unsynced work when there is none", () => {
    const { baseElement } = arm({ pending: 0, dead: 0 });
    expect(baseElement.querySelector(".settings-warn")).toBeNull();
    expect(screen.getByRole("button", { name: "Sign out?" })).toBeTruthy();
  });

  it("states what actually happens to outstanding writes", () => {
    const { baseElement } = arm({ pending: 3, dead: 0 });
    const warn = baseElement.querySelector(".settings-warn");
    expect(warn).not.toBeNull();
    const copy = warn!.textContent ?? "";

    expect(copy).toContain("3 writes have not reached the server.");
    expect(copy).toContain("Signing out does not delete them");
    expect(copy).toContain("under the account that made each one");
    // The half that IS destructive, and was never mentioned before.
    expect(copy).toContain("The rest of your log is cleared from this device");
    // The old lie, in either spelling.
    expect(copy).not.toMatch(/discard/i);
    expect(copy).not.toMatch(/only copy/i);
  });

  it("names the failed ones, which do not go on their own", () => {
    const { baseElement } = arm({ pending: 2, dead: 1 });
    const copy = baseElement.querySelector(".settings-warn")?.textContent ?? "";
    expect(copy).toContain("3 writes have not reached the server.");
    expect(copy).toContain("One of them has failed");
    expect(copy).toContain("Unsynced writes");
    // "Sync now" is not the remedy for a dead item, so it is not offered.
    expect(copy).not.toContain("if you have signal");
  });

  it("keeps quiet until the button is armed", () => {
    h.status = { ...h.status, pending: 4, dead: 0, held: 0 };
    const { baseElement } = render(
      <SettingsSheet open onClose={() => undefined} />,
    );
    expect(baseElement.querySelector(".settings-warn")).toBeNull();
    // ...and the unarmed button does not shout either
    expect(screen.getByRole("button", { name: "Sign out" })).toBeTruthy();
  });

  it("counts held writes as outstanding, because they are", () => {
    // A held item is queued by another account on this phone. It is unsynced
    // training either way, and staying silent about it is the same omission
    // this copy exists to fix.
    const { baseElement } = arm({ pending: 2, dead: 0, held: 2 });
    const copy = baseElement.querySelector(".settings-warn")?.textContent ?? "";
    expect(copy).toContain("2 writes have not reached the server.");
  });
});

describe("SettingsSheet closed-app rest alerts", () => {
  it("offers an explicit test of the phone's system notification", async () => {
    h.testRestAlert.mockResolvedValue("sent");
    render(<SettingsSheet open onClose={() => undefined} />);

    const button = await screen.findByRole("button", {
      name: "Send a test rest alert",
    });
    fireEvent.click(button);

    expect(h.testRestAlert).toHaveBeenCalledTimes(1);
  });
});

describe("SettingsSheet reset", () => {
  it("asks for a prefs merge straight away and says exercise overrides are synced", () => {
    reconcile.mockClear();
    const { baseElement } = render(<SettingsSheet open onClose={() => undefined} />);
    fireEvent.click(screen.getByRole("button", { name: "Reset settings to defaults" }));
    fireEvent.click(screen.getByRole("button", { name: "Reset every setting?" }));
    expect(reconcile).toHaveBeenCalledTimes(1);
    expect(baseElement.textContent).toContain("exercise overrides are saved to your account");
  });

  it("keeps a failed reset temporary and offers a retry without claiming it was saved", () => {
    const realStorage = Object.getOwnPropertyDescriptor(globalThis, "localStorage");
    const backing = globalThis.localStorage;
    let failWrites = true;
    Object.defineProperty(globalThis, "localStorage", {
      configurable: true,
      value: {
        getItem: (key: string) => backing.getItem(key),
        setItem: (key: string, value: string) => {
          if (failWrites) throw new Error("storage unavailable");
          backing.setItem(key, value);
        },
        removeItem: (key: string) => backing.removeItem(key),
        clear: () => backing.clear(),
        key: (index: number) => backing.key(index),
        get length() { return backing.length; },
      },
    });
    try {
      render(<SettingsSheet open onClose={() => undefined} />);
      fireEvent.click(screen.getByRole("button", { name: "Reset settings to defaults" }));
      fireEvent.click(screen.getByRole("button", { name: "Reset every setting?" }));

      expect(screen.getByRole("status").textContent).toContain("temporary on this tab");
      expect(screen.getByRole("button", { name: "Retry save" })).toBeTruthy();
      expect(screen.queryByText("Settings back to defaults")).toBeNull();

      failWrites = false;
      fireEvent.click(screen.getByRole("button", { name: "Retry save" }));
      expect(screen.getByRole("status").textContent).toContain("Changes saved on this device");
      expect(screen.getByRole("status").textContent).not.toContain("temporary on this tab");
    } finally {
      if (realStorage) Object.defineProperty(globalThis, "localStorage", realStorage);
      else delete (globalThis as { localStorage?: Storage }).localStorage;
    }
  });

  it("says account-held preferences are held, not a storage failure", async () => {
    const realStorage = Object.getOwnPropertyDescriptor(globalThis, "localStorage");
    const backing = globalThis.localStorage;
    let failWrites = false;
    Object.defineProperty(globalThis, "localStorage", {
      configurable: true,
      value: {
        getItem: (key: string) => backing.getItem(key),
        setItem: (key: string, value: string) => {
          if (failWrites) throw new Error("storage unavailable");
          backing.setItem(key, value);
        },
        removeItem: (key: string) => backing.removeItem(key),
        clear: () => backing.clear(),
        key: (index: number) => backing.key(index),
        get length() { return backing.length; },
      },
    });
    vi.resetModules();
    try {
      const settings = await import("../lib/settings");
      settings.setExercisePrefWriteIdentityProvider(() => "alice");
      settings.replaceExercisePrefsState(
        { squat: { restSeconds: 60 } },
        { owner: "alice", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
      );
      failWrites = true;
      settings.setExercisePref("squat", { restSeconds: 90 });
      failWrites = false;
      backing.setItem("strength-log.settings", JSON.stringify({
        v: 2,
        values: {
          exercisePrefs: { bench: { restSeconds: 120 } },
          exercisePrefsSync: {
            owner: "bob",
            stamps: { bench: "2026-10-02T00:00:00.000Z" },
          },
        },
      }));
      window.dispatchEvent(new StorageEvent("storage", { key: "strength-log.settings" }));
      const { SettingsSheet: IsolatedSettingsSheet } = await import("./SettingsSheet");
      render(<IsolatedSettingsSheet open onClose={() => undefined} />);

      expect(screen.getByRole("status").textContent).toContain("held for their account");
      expect(screen.getByRole("status").textContent).not.toContain("device storage failed");
      expect(screen.getByRole("button", { name: "Retry save" })).toBeTruthy();
    } finally {
      if (realStorage) Object.defineProperty(globalThis, "localStorage", realStorage);
      else delete (globalThis as { localStorage?: Storage }).localStorage;
    }
  });
});

describe("SettingsSheet appearance", () => {
  it("offers Light | Dark | System, with Light selected by default", () => {
    h.status = { ...h.status, pending: 0, dead: 0, held: 0 };
    render(<SettingsSheet open onClose={() => undefined} />);
    const light = screen.getByRole("button", { name: "Light" });
    const dark = screen.getByRole("button", { name: "Dark" });
    const system = screen.getByRole("button", { name: "System" });
    expect(light.className).toContain("seg-on");
    expect(dark.className).not.toContain("seg-on");
    expect(system.className).not.toContain("seg-on");
  });

  it("writes the choice to the registry and reflects it", () => {
    h.status = { ...h.status, pending: 0, dead: 0, held: 0 };
    render(<SettingsSheet open onClose={() => undefined} />);
    fireEvent.click(screen.getByRole("button", { name: "Dark" }));
    expect(getSetting("appearance")).toBe("dark");
    expect(screen.getByRole("button", { name: "Dark" }).className).toContain(
      "seg-on",
    );
    fireEvent.click(screen.getByRole("button", { name: "System" }));
    expect(getSetting("appearance")).toBe("system");
  });
});
