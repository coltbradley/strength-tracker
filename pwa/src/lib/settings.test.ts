// The v0 -> v1 migration is the test that matters most here: an existing
// user's plate inventory, bar, rest and per-exercise bars must survive the
// upgrade to the envelope. Everything else is validator coverage.
//
// Runs on the node environment with an in-memory Storage stub rather than
// jsdom: node >=22 defines a global `localStorage` that shadows jsdom's, so a
// jsdom run would silently exercise the "storage unavailable" path instead of
// the real one.

import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  MAX_BAR_KG,
  addBar,
  addPlate,
  clearExercisePref,
  dismissFirstRun,
  getBarInventory,
  getFirstRunDismissed,
  getBarKg,
  getDefaultRestSeconds,
  getExerciseBarKg,
  hasExerciseBase,
  getExercisePref,
  getExerciseRestSeconds,
  getExerciseStepKg,
  getLoadStepKg,
  getExercisePrefsSyncState,
  getPlatesOnHand,
  getSetting,
  getUnit,
  getWeekStartsOn,
  pruneExercisePrefs,
  reloadSettings,
  removeBar,
  removePlate,
  resetAllSettings,
  resetSetting,
  setExerciseBarKg,
  setExercisePref,
  setLoadStepKg,
  setSetting,
  setUnit,
  subscribeExercisePrefWrites,
  subscribeSettings,
} from "./settings";
import { kgToLb, lbToKg } from "./units";

const ENVELOPE = "strength-log.settings";

class MemoryStorage implements Storage {
  private map = new Map<string, string>();
  get length(): number {
    return this.map.size;
  }
  clear(): void {
    this.map.clear();
  }
  getItem(key: string): string | null {
    return this.map.get(key) ?? null;
  }
  key(index: number): string | null {
    return [...this.map.keys()][index] ?? null;
  }
  removeItem(key: string): void {
    this.map.delete(key);
  }
  setItem(key: string, value: string): void {
    this.map.set(key, value);
  }
}

class FailingStorage extends MemoryStorage {
  failWrites = false;
  failReads = false;
  override setItem(key: string, value: string): void {
    if (this.failWrites) throw new Error("storage write failed");
    super.setItem(key, value);
  }
  override getItem(key: string): string | null {
    if (this.failReads) throw new Error("storage read failed");
    return super.getItem(key);
  }
}

class InterleavingStorage extends MemoryStorage {
  onWrite: (() => void) | null = null;
  override setItem(key: string, value: string): void {
    super.setItem(key, value);
    this.onWrite?.();
  }
}

function dispatchSettingsStorage(target: EventTarget, storage: Storage): void {
  const event = new Event("storage");
  Object.defineProperties(event, {
    key: { value: ENVELOPE },
    newValue: { value: storage.getItem(ENVELOPE) },
    oldValue: { value: null },
    storageArea: { value: storage },
  });
  target.dispatchEvent(event);
}

function envelope(): { v: number; values: Record<string, unknown> } {
  return JSON.parse(localStorage.getItem(ENVELOPE) ?? "null") as {
    v: number;
    values: Record<string, unknown>;
  };
}

beforeEach(() => {
  vi.stubGlobal("localStorage", new MemoryStorage());
  reloadSettings();
});

afterEach(() => {
  vi.unstubAllGlobals();
  reloadSettings();
});

describe("defaults", () => {
  it("reads defaults with empty storage", () => {
    expect(getUnit()).toBe("kg");
    expect(getDefaultRestSeconds()).toBe(120);
    expect(getSetting("autoStartRest")).toBe(true);
    expect(getWeekStartsOn()).toBe(1);
    expect(getPlatesOnHand("kg")).toEqual([25, 20, 15, 10, 5, 2.5, 1.25]);
    expect(getBarKg("kg")).toBe(20);
    expect(kgToLb(getBarKg("lb"))).toBeCloseTo(45, 10);
    expect(getLoadStepKg("kg", false)).toBe(2.5);
    expect(getLoadStepKg("kg", true)).toBe(0.5);
    expect(kgToLb(getLoadStepKg("lb", false))).toBeCloseTo(5, 10);
    expect(kgToLb(getLoadStepKg("lb", true))).toBeCloseTo(1, 10);
  });

  it("returns a stable snapshot identity for object settings", () => {
    // useSyncExternalStore compares with Object.is; a fresh array per read
    // would loop forever.
    expect(getPlatesOnHand("kg")).toBe(getPlatesOnHand("kg"));
    expect(getSetting("plates")).toBe(getSetting("plates"));
  });
});

describe("v0 -> v1 migration off the pre-registry keys", () => {
  it("carries a configured plate inventory, bar, rest and unit across", () => {
    // exactly what the old build wrote
    localStorage.setItem("strength-log.unit", "lb");
    localStorage.setItem(
      "strength-log.plates",
      JSON.stringify({
        kg: [25, 20, 10],
        lb: [45, 25, 5].map(lbToKg),
      }),
    );
    localStorage.setItem(
      "strength-log.bar",
      JSON.stringify({ kg: 15, lb: lbToKg(35) }),
    );
    localStorage.setItem("strength-log.defaultRest", "210");
    localStorage.setItem(
      "strength-log.exerciseBar",
      JSON.stringify({ "leg-press": 0, squat: 20 }),
    );
    reloadSettings();

    expect(getUnit()).toBe("lb");
    expect(getDefaultRestSeconds()).toBe(210);
    expect(getPlatesOnHand("kg")).toEqual([25, 20, 10]);
    expect(getPlatesOnHand("lb").map(kgToLb).map(Math.round)).toEqual([
      45, 25, 5,
    ]);
    expect(getBarKg("kg")).toBe(15);
    expect(kgToLb(getBarKg("lb"))).toBeCloseTo(35, 10);
    expect(getExercisePref("squat").barKg).toBe(20);
    expect(getExercisePref("leg-press").barKg).toBe(0);
  });

  it("does not delete the legacy keys (rollback still reads them)", () => {
    localStorage.setItem("strength-log.unit", "lb");
    localStorage.setItem("strength-log.defaultRest", "90");
    reloadSettings();
    getUnit();
    setSetting("defaultRest", 150);
    expect(localStorage.getItem("strength-log.unit")).toBe("lb");
    expect(localStorage.getItem("strength-log.defaultRest")).toBe("90");
  });

  it("persists the migrated values into a current envelope on first write", () => {
    localStorage.setItem("strength-log.defaultRest", "240");
    reloadSettings();
    setSetting("weekStartsOn", 0);
    const env = envelope();
    // Whatever the current envelope version is: the v0 keys must survive every
    // migration that has been added since, not just the first one.
    expect(env.v).toBe(2);
    expect(env.values.defaultRest).toBe(240);
    expect(env.values.weekStartsOn).toBe(0);
  });

  it("does not run again once an envelope exists", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 1, values: { defaultRest: 60 } }),
    );
    localStorage.setItem("strength-log.defaultRest", "240");
    reloadSettings();
    expect(getDefaultRestSeconds()).toBe(60);
  });

  it("keeps envelope values when a legacy key also exists", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 0, values: { unit: "kg" } }),
    );
    localStorage.setItem("strength-log.unit", "lb");
    reloadSettings();
    expect(getUnit()).toBe("kg");
  });

  it("survives a corrupt envelope without losing the legacy config", () => {
    localStorage.setItem(ENVELOPE, "{not json");
    localStorage.setItem("strength-log.defaultRest", "300");
    reloadSettings();
    expect(getDefaultRestSeconds()).toBe(300);
  });

  it("leaves a newer envelope alone instead of downgrading it", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 99, values: { defaultRest: 45, futureThing: 1 } }),
    );
    reloadSettings();
    expect(getDefaultRestSeconds()).toBe(45);
  });
});

describe("validators", () => {
  it("falls back to the default for junk", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({
        v: 1,
        values: {
          unit: "stone",
          defaultRest: -5,
          autoStartRest: "yes",
          weekStartsOn: 12,
          plates: "nope",
        },
      }),
    );
    reloadSettings();
    expect(getUnit()).toBe("kg");
    expect(getDefaultRestSeconds()).toBe(120);
    expect(getSetting("autoStartRest")).toBe(true);
    expect(getWeekStartsOn()).toBe(1);
    expect(getPlatesOnHand("kg")).toEqual([25, 20, 15, 10, 5, 2.5, 1.25]);
  });

  it("repairs one corrupt half of a per-unit pair without losing the other", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({
        v: 1,
        values: { plates: { kg: [30, 20], lb: "junk" } },
      }),
    );
    reloadSettings();
    expect(getPlatesOnHand("kg")).toEqual([30, 20]);
    expect(getPlatesOnHand("lb").length).toBeGreaterThan(0);
  });

  it("drops out-of-range and duplicate plate values, sorts heaviest first", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({
        v: 1,
        values: {
          plates: { kg: [5, 1e9, -2, 20, 20, "x", null, 2.5], lb: [] },
        },
      }),
    );
    reloadSettings();
    expect(getPlatesOnHand("kg")).toEqual([20, 5, 2.5]);
    // an empty inventory is legitimate ("bar only") and is preserved
    expect(getPlatesOnHand("lb")).toEqual([]);
  });

  it("rejects an invalid write and keeps the old value", () => {
    expect(setSetting("defaultRest", 99999).accepted).toBe(false);
    expect(getDefaultRestSeconds()).toBe(120);
    expect(setSetting("unit", "stone" as never).accepted).toBe(false);
    expect(getUnit()).toBe("kg");
  });

  it("never accepts an empty bar inventory", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 1, values: { bars: { kg: [], lb: [] } } }),
    );
    reloadSettings();
    expect(getBarInventory("kg")).toEqual([20, 15, 10]);
  });
});

describe("inventories", () => {
  it("adds and removes plates with validation", () => {
    expect(addPlate("kg", 0.5)).toBe(true);
    expect(getPlatesOnHand("kg")[0]).toBe(25);
    expect(getPlatesOnHand("kg")).toContain(0.5);
    expect(addPlate("kg", 0.5)).toBe(false); // duplicate
    expect(addPlate("kg", 0)).toBe(false); // zero
    expect(addPlate("kg", 5000)).toBe(false); // absurd
    removePlate("kg", 25);
    expect(getPlatesOnHand("kg")).not.toContain(25);
  });

  it("adds a custom bar and selects it", () => {
    expect(addBar("kg", 25)).toBe(true); // trap bar
    expect(getBarInventory("kg")).toEqual([25, 20, 15, 10]);
    expect(getBarKg("kg")).toBe(25);
    expect(addBar("kg", 25)).toBe(false);
    expect(addBar("kg", MAX_BAR_KG + 1)).toBe(false);
  });

  it("refuses to remove the last bar and reselects when the chosen one goes", () => {
    setSetting("bars", { kg: [20], lb: [lbToKg(45)] });
    expect(removeBar("kg", 20)).toBe(false);
    setSetting("bars", { kg: [20, 15], lb: [lbToKg(45)] });
    setBar(20);
    expect(removeBar("kg", 20)).toBe(true);
    expect(getBarKg("kg")).toBe(15);
  });

  function setBar(kg: number): void {
    setSetting("bar", { ...getSetting("bar"), kg });
  }

  it("falls back to the nearest bar when the selection is not in stock", () => {
    setSetting("bars", { kg: [20, 15], lb: [lbToKg(45)] });
    setSetting("bar", { kg: 14.5, lb: lbToKg(45) });
    expect(getBarKg("kg")).toBe(15);
  });
});

describe("unit switch repairs bar selections", () => {
  it("remaps the global bar and every per-exercise override", () => {
    setExerciseBarKg("squat", 20); // kg catalogue
    setExerciseBarKg("leg-press", 0); // no bar, unit independent
    setUnit("lb");

    // 20 kg is not an lb-catalogue bar; the nearest is the 45 lb bar
    expect(kgToLb(getBarKg("lb"))).toBeCloseTo(45, 6);
    expect(kgToLb(getExercisePref("squat").barKg as number)).toBeCloseTo(45, 6);
    // "no bar" is never remapped
    expect(getExercisePref("leg-press").barKg).toBe(0);
  });

  // A sled is a machine fact, not a bar: it was snapped to the nearest bar of
  // the other catalogue (34 kg sled -> 45 lb bar) on every unit switch.
  it("leaves a custom sled weight alone across kg -> lb -> kg", () => {
    setExerciseBarKg("sled-kg", 34);
    setExerciseBarKg("sled-lb", Math.round(lbToKg(75) * 100) / 100);
    setUnit("lb");
    expect(getExercisePref("sled-kg").barKg).toBe(34);
    expect(getExercisePref("sled-lb").barKg).toBe(34.02);
    setUnit("kg");
    expect(getExercisePref("sled-kg").barKg).toBe(34);
    expect(getExercisePref("sled-lb").barKg).toBe(34.02);
  });

  it("still follows a catalogue bar, including one stored rounded", () => {
    setUnit("lb");
    setExerciseBarKg("squat", Math.round(lbToKg(45) * 100) / 100); // typed 45 lb
    setUnit("kg");
    expect(getExercisePref("squat").barKg).toBe(20);
    setUnit("lb");
    expect(kgToLb(getExercisePref("squat").barKg as number)).toBeCloseTo(45, 6);
  });
});

describe("unit switch and synced per-exercise bars", () => {
  it("leaves a base weight no bar list contains (a sled's 34 kg) alone", () => {
    setExerciseBarKg("sled", 34);
    const before = getExercisePrefsSyncState().stamps.sled;
    setUnit("lb");
    setUnit("kg");
    expect(getExercisePref("sled").barKg).toBe(34);
    expect(getExercisePrefsSyncState().stamps.sled).toBe(before);
  });

  it("stamps and announces a catalogue bar it does remap, so it syncs", () => {
    const seen: Array<[string, unknown, string]> = [];
    const off = subscribeExercisePrefWrites((id, pref, at) => seen.push([id, pref, at]));
    setExerciseBarKg("squat", 20);
    seen.length = 0;
    setUnit("lb");
    off();
    expect(kgToLb(getExercisePref("squat").barKg as number)).toBeCloseTo(45, 6);
    expect(seen).toHaveLength(1);
    expect(seen[0][0]).toBe("squat");
    expect(getExercisePrefsSyncState().stamps.squat).toBe(seen[0][2]);
  });
});

describe("per-exercise preferences", () => {
  it("merges patches and drops an emptied record", () => {
    setExercisePref("squat", { restSeconds: 240, loadStepKg: 5 });
    expect(getExercisePref("squat")).toEqual({
      restSeconds: 240,
      loadStepKg: 5,
    });
    setExercisePref("squat", { restSeconds: undefined });
    expect(getExercisePref("squat")).toEqual({ loadStepKg: 5 });
    setExercisePref("squat", { loadStepKg: undefined });
    expect(getExercisePref("squat")).toEqual({});
    expect(getSetting("exercisePrefs")).toEqual({});
  });

  it("sanitises stored junk on read", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({
        v: 1,
        values: {
          exercisePrefs: {
            squat: { barKg: 20, restSeconds: 240 },
            bench: { barKg: "heavy", restSeconds: 99999, loadStepKg: -1 },
            press: "not an object",
            "": { barKg: 20 },
            row: { barKg: 20, junkField: true },
            "leg-press": { barKg: 0, loadStyle: "plates" },
            deadlift: { barKg: 20, loadStyle: "pins" },
          },
        },
      }),
    );
    reloadSettings();
    const prefs = getSetting("exercisePrefs");
    expect(prefs.squat).toEqual({ barKg: 20, restSeconds: 240 });
    // every field invalid -> the whole entry goes
    expect(prefs.bench).toBeUndefined();
    expect(prefs.press).toBeUndefined();
    expect(prefs[""]).toBeUndefined();
    // unknown fields are stripped, valid ones survive
    expect(prefs.row).toEqual({ barKg: 20 });
    expect(prefs["leg-press"]).toEqual({ barKg: 0, loadStyle: "plates" });
    // an invalid loadStyle value drops only that field, same as barKg above
    expect(prefs.deadlift).toEqual({ barKg: 20 });
  });

  it("resolves rest as bracket -> exercise -> global", () => {
    setSetting("defaultRest", 120);
    setExercisePref("squat", { restSeconds: 240 });
    expect(getExerciseRestSeconds("squat", 90)).toBe(90);
    expect(getExerciseRestSeconds("squat", null)).toBe(240);
    expect(getExerciseRestSeconds("curl", null)).toBe(120);
    expect(getExerciseRestSeconds(null, null)).toBe(120);
  });

  it("overrides the coarse step only, never the fine one", () => {
    setExercisePref("db-press", { loadStepKg: lbToKg(5) });
    expect(kgToLb(getExerciseStepKg("db-press", "lb", false))).toBeCloseTo(
      5,
      10,
    );
    expect(kgToLb(getExerciseStepKg("db-press", "lb", true))).toBeCloseTo(
      1,
      10,
    );
    expect(getExerciseStepKg("squat", "kg", false)).toBe(2.5);
    expect(getExerciseStepKg(null, "kg", false)).toBe(2.5);
  });

  it("stores a per-exercise authored load unit preference", () => {
    setExercisePref("squat", { loadUnit: "lb" });
    expect(getExercisePref("squat").loadUnit).toBe("lb");
    reloadSettings();
    expect(getExercisePref("squat").loadUnit).toBe("lb");
  });

  it("falls back to the unit bar for barbell movements only", () => {
    expect(getExerciseBarKg("squat", "kg", "barbell")).toBe(20);
    expect(getExerciseBarKg("leg-press", "kg", "machine")).toBe(0);
    setExerciseBarKg("leg-press", 25);
    expect(getExerciseBarKg("leg-press", "kg", "machine")).toBe(25);
    setExerciseBarKg("leg-press", null);
    expect(getExerciseBarKg("leg-press", "kg", "machine")).toBe(0);
  });

  it("prunes overrides for exercises that no longer exist", () => {
    setExercisePref("squat", { restSeconds: 240 });
    setExercisePref("ghost", { restSeconds: 60 });
    expect(pruneExercisePrefs(["squat", "bench"])).toBe(1);
    expect(getExercisePref("ghost")).toEqual({});
    expect(getExercisePref("squat")).toEqual({ restSeconds: 240 });
    expect(pruneExercisePrefs(["squat", "bench"])).toBe(0);
  });

  it("clears one override outright", () => {
    setExercisePref("squat", { restSeconds: 240 });
    clearExercisePref("squat");
    expect(getExercisePref("squat")).toEqual({});
  });
});

describe("reset and subscription", () => {
  it("resets one setting and all settings", () => {
    setSetting("defaultRest", 300);
    setSetting("weekStartsOn", 0);
    resetSetting("defaultRest");
    expect(getDefaultRestSeconds()).toBe(120);
    expect(getWeekStartsOn()).toBe(0);
    resetAllSettings();
    expect(getWeekStartsOn()).toBe(1);
  });

  it("notifies subscribers on every write", () => {
    let n = 0;
    const off = subscribeSettings(() => (n += 1));
    setSetting("defaultRest", 150);
    setLoadStepKg("kg", false, 1);
    resetSetting("defaultRest");
    off();
    setSetting("defaultRest", 200);
    expect(n).toBe(3);
  });

  it("reset does not touch the legacy keys or logged data", () => {
    localStorage.setItem("strength-log.plates", JSON.stringify({ kg: [20] }));
    reloadSettings();
    resetAllSettings();
    expect(localStorage.getItem("strength-log.plates")).not.toBeNull();
  });
});

describe("cross-tab settings and persistence outcomes", () => {
  it("publishes a first pref and its owner in one write before another account can claim it", async () => {
    const storage = new InterleavingStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.getExercisePrefsSyncState();
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");

    vi.resetModules();
    const tabB = await import("./settings");
    tabB.getExercisePrefsSyncState();

    let claimed = false;
    const observed: Array<Record<string, unknown>> = [];
    storage.onWrite = () => {
      observed.push(JSON.parse(storage.getItem(ENVELOPE) ?? "null") as Record<string, unknown>);
      if (claimed) return;
      claimed = true;
      // Mirror claimFor(BOB)'s synchronous ownership transition at the exact
      // point another context can observe a just-written envelope.
      tabB.reloadSettings();
      const sync = tabB.getExercisePrefsSyncState();
      if (sync.owner === null) {
        tabB.replaceExercisePrefsState(tabB.getSetting("exercisePrefs"), {
          owner: "bob",
          stamps: sync.stamps,
        });
      } else {
        tabB.replaceExercisePrefsState({}, { owner: "bob", stamps: {} });
      }
    };

    tabA.setExercisePref("squat", { restSeconds: 90 });

    expect(claimed).toBe(true);
    expect(tabB.getExercisePrefsSyncState().owner).toBe("bob");
    expect(tabB.getExercisePref("squat")).toEqual({});
    expect((observed[0].values as Record<string, unknown>)).toMatchObject({
      exercisePrefs: { squat: { restSeconds: 90 } },
      exercisePrefsSync: {
        owner: "alice",
        stamps: { squat: expect.any(String) },
      },
    });
    expect(envelope().values).toMatchObject({
      exercisePrefs: {},
      exercisePrefsSync: { owner: "bob", stamps: {} },
    });
  });

  it("holds Alice's failed preference retry and reset after Bob claims the envelope", async () => {
    const storage = new FailingStorage();
    const tabAWindow = new EventTarget();
    const tabBWindow = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", tabAWindow);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");
    tabA.replaceExercisePrefsState(
      { squat: { restSeconds: 60 } },
      { owner: "alice", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
    );

    storage.failWrites = true;
    const localWrites: unknown[] = [];
    tabA.subscribeExercisePrefWrites((...args) => localWrites.push(args));
    tabA.setExercisePref("squat", { restSeconds: 90 });
    expect(localWrites).toHaveLength(1); // original local write is stamped for Alice
    expect(tabA.getSettingsPersistenceState()).toBe("temporary");
    expect(envelope().values.exercisePrefs).toEqual({ squat: { restSeconds: 60 } });

    storage.failWrites = false;
    vi.stubGlobal("window", tabBWindow);
    vi.resetModules();
    const tabB = await import("./settings");
    tabB.replaceExercisePrefsState(
      { bench: { restSeconds: 120 } },
      { owner: "bob", stamps: { bench: "2026-10-02T00:00:00.000Z" } },
    );

    dispatchSettingsStorage(tabAWindow, storage);
    expect(tabA.getExercisePrefsSyncState().owner).toBe("bob");
    expect(tabA.getSetting("exercisePrefs")).toEqual({ bench: { restSeconds: 120 } });
    expect(tabA.retrySettingsPersistence()).toEqual({ persistence: "held" });
    expect(tabA.getSettingsPersistenceState()).toBe("held");
    expect(envelope().values).toMatchObject({
      exercisePrefs: { bench: { restSeconds: 120 } },
      exercisePrefsSync: {
        owner: "bob",
        stamps: { bench: "2026-10-02T00:00:00.000Z" },
      },
    });
    expect(localWrites).toHaveLength(1); // storage events and retry are not local writes
    expect(tabA.resetAllSettings()).toEqual({ persistence: "held" });
    expect(envelope().values).toMatchObject({
      exercisePrefs: { bench: { restSeconds: 120 } },
      exercisePrefsSync: { owner: "bob", stamps: { bench: expect.any(String) } },
    });

    // Even if Alice explicitly claims again later, the old write was based on
    // an envelope whose owner changed to Bob, so it must stay held rather
    // than revive when the owner string cycles back.
    tabA.replaceExercisePrefsState({}, { owner: "alice", stamps: {} });
    tabA.reloadSettings();
    expect(tabA.getExercisePrefsSyncState().owner).toBe("alice");
    expect(tabA.getSetting("exercisePrefs")).toEqual({});
    expect(tabA.getSettingsPersistenceState()).toBe("held");
  });

  it("retries a failed preference pair when its owner and durable base are unchanged", async () => {
    const storage = new FailingStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const settings = await import("./settings");
    settings.setExercisePrefWriteIdentityProvider(() => "alice");
    settings.replaceExercisePrefsState(
      { squat: { restSeconds: 60 } },
      { owner: "alice", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
    );

    storage.failWrites = true;
    settings.setExercisePref("squat", { restSeconds: 90 });
    storage.failWrites = false;
    settings.setExercisePrefWriteIdentityProvider(() => null);
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "held" });
    expect(envelope().values.exercisePrefs).toEqual({ squat: { restSeconds: 60 } });
    settings.setExercisePrefWriteIdentityProvider(() => "alice");
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).toMatchObject({
      exercisePrefs: { squat: { restSeconds: 90 } },
      exercisePrefsSync: { owner: "alice", stamps: { squat: expect.any(String) } },
    });
  });

  it("retries a failed account claim when its original owner base is unchanged", async () => {
    const storage = new FailingStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const settings = await import("./settings");
    settings.setExercisePrefWriteIdentityProvider(() => "bob");
    settings.replaceExercisePrefsState(
      { squat: { restSeconds: 60 } },
      { owner: "alice", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
    );

    storage.failWrites = true;
    settings.replaceExercisePrefsState({}, { owner: "bob", stamps: {} });
    expect(settings.getSettingsPersistenceState()).toBe("temporary");
    storage.failWrites = false;
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).toMatchObject({
      exercisePrefs: {},
      exercisePrefsSync: { owner: "bob", stamps: {} },
    });
  });

  it("consumes a failed unowned preference intent when its first account claim adopts it", async () => {
    const storage = new FailingStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const settings = await import("./settings");
    settings.setExercisePrefWriteIdentityProvider(() => null);
    storage.failWrites = true;
    settings.setExercisePref("squat", { restSeconds: 90 });
    expect(settings.getSettingsPersistenceState()).toBe("temporary");
    expect(localStorage.getItem(ENVELOPE)).toBeNull();

    const adoptedPrefs = settings.getSetting("exercisePrefs");
    const adoptedStamps = settings.getExercisePrefsSyncState().stamps;
    storage.failWrites = false;
    settings.setExercisePrefWriteIdentityProvider(() => "alice");
    settings.replaceExercisePrefsState(adoptedPrefs, {
      owner: "alice",
      stamps: adoptedStamps,
    });

    expect(envelope().values).toMatchObject({
      exercisePrefs: { squat: { restSeconds: 90 } },
      exercisePrefsSync: { owner: "alice", stamps: { squat: expect.any(String) } },
    });
    expect(settings.getSettingsPersistenceState()).toBe("saved");
  });

  it("saves unrelated device settings while retaining another owner's held pref intent", async () => {
    const storage = new FailingStorage();
    const tabAWindow = new EventTarget();
    const tabBWindow = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", tabAWindow);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");
    tabA.replaceExercisePrefsState(
      { squat: { restSeconds: 60 } },
      { owner: "alice", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
    );
    storage.failWrites = true;
    tabA.setExercisePref("squat", { restSeconds: 90 });

    storage.failWrites = false;
    vi.stubGlobal("window", tabBWindow);
    vi.resetModules();
    const tabB = await import("./settings");
    tabB.replaceExercisePrefsState(
      { bench: { restSeconds: 120 } },
      { owner: "bob", stamps: { bench: "2026-10-02T00:00:00.000Z" } },
    );
    dispatchSettingsStorage(tabAWindow, storage);

    expect(tabA.setSetting("defaultRest", 240)).toEqual({
      accepted: true,
      persistence: "held",
    });
    expect(envelope().values).toMatchObject({
      defaultRest: 240,
      exercisePrefs: { bench: { restSeconds: 120 } },
      exercisePrefsSync: { owner: "bob", stamps: { bench: expect.any(String) } },
    });
  });

  it("does not let an Alice tab write into a Bob-owned prefs envelope", async () => {
    const storage = new MemoryStorage();
    const tabAWindow = new EventTarget();
    const tabBWindow = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", tabAWindow);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");
    tabA.getExercisePrefsSyncState();

    vi.stubGlobal("window", tabBWindow);
    vi.resetModules();
    const tabB = await import("./settings");
    tabB.setExercisePrefWriteIdentityProvider(() => "bob");
    tabB.replaceExercisePrefsState({}, { owner: "bob", stamps: {} });
    dispatchSettingsStorage(tabAWindow, storage);

    tabA.setExercisePref("squat", { restSeconds: 90 });
    dispatchSettingsStorage(tabBWindow, storage);
    expect(tabB.getExercisePref("squat")).toEqual({});
    expect(envelope().values.exercisePrefsSync).toMatchObject({ owner: "bob", stamps: {} });
  });

  it("merges whole-state reconciliation with a pref already durable in another tab", async () => {
    const storage = new MemoryStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");
    tabA.replaceExercisePrefsState(
      { squat: { restSeconds: 90 } },
      { owner: "alice", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
    );
    const stalePrefs = tabA.getSetting("exercisePrefs");
    const staleSync = tabA.getExercisePrefsSyncState();

    vi.resetModules();
    const tabB = await import("./settings");
    tabB.setExercisePrefWriteIdentityProvider(() => "alice");
    tabB.setExercisePref("bench", { restSeconds: 120 });

    tabA.replaceExercisePrefsState(stalePrefs, staleSync);
    expect(envelope().values.exercisePrefs).toMatchObject({
      squat: { restSeconds: 90 },
      bench: { restSeconds: 120 },
    });
    expect((envelope().values.exercisePrefsSync as { stamps: Record<string, string> }).stamps).toHaveProperty("bench");
  });

  it("refreshes cleanup and refusal snapshots before removing one exercise", async () => {
    const storage = new MemoryStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");
    tabA.replaceExercisePrefsState(
      { gone: { restSeconds: 60 } },
      { owner: "alice", stamps: { gone: "2026-10-01T00:00:00.000Z" } },
    );
    tabA.getSetting("exercisePrefs");
    tabA.getExercisePrefsSyncState();

    vi.resetModules();
    const tabB = await import("./settings");
    tabB.setExercisePrefWriteIdentityProvider(() => "alice");
    tabB.setExercisePref("bench", { restSeconds: 120 });

    expect(tabA.dropRefusedExercisePref("gone", "2026-10-01T00:00:00.000Z")).toBe(true);
    expect(envelope().values.exercisePrefs).toEqual({ bench: { restSeconds: 120 } });
    expect((envelope().values.exercisePrefsSync as { stamps: Record<string, string> }).stamps).toHaveProperty("bench");
  });

  it("prunes stale exercise snapshots without deleting a newer tab's pref", async () => {
    const storage = new MemoryStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "alice");
    tabA.replaceExercisePrefsState(
      { removed: { restSeconds: 60 } },
      { owner: "alice", stamps: { removed: "2026-10-01T00:00:00.000Z" } },
    );
    tabA.getSetting("exercisePrefs");

    vi.resetModules();
    const tabB = await import("./settings");
    tabB.setExercisePrefWriteIdentityProvider(() => "alice");
    tabB.setExercisePref("bench", { restSeconds: 120 });

    expect(tabA.pruneExercisePrefs(["bench"])).toBe(1);
    expect(envelope().values.exercisePrefs).toEqual({ bench: { restSeconds: 120 } });
    expect((envelope().values.exercisePrefsSync as { stamps: Record<string, string> }).stamps).toHaveProperty("bench");
  });

  it.each(["unit then rest", "rest then unit"]) (
    "merges stale independent fields and refreshes both tabs (%s)",
    async (order) => {
      const storage = new MemoryStorage();
      const tabAWindow = new EventTarget();
      const tabBWindow = new EventTarget();
      vi.stubGlobal("localStorage", storage);
      vi.stubGlobal("window", tabAWindow);
      vi.resetModules();
      const tabA = await import("./settings");
      expect(tabA.getUnit()).toBe("kg");

      vi.stubGlobal("window", tabBWindow);
      vi.resetModules();
      const tabB = await import("./settings");
      expect(tabB.getDefaultRestSeconds()).toBe(120);

      if (order === "unit then rest") {
        tabA.setSetting("unit", "lb");
        tabB.setSetting("defaultRest", 180);
      } else {
        tabB.setSetting("defaultRest", 180);
        tabA.setSetting("unit", "lb");
      }

      dispatchSettingsStorage(tabAWindow, storage);
      dispatchSettingsStorage(tabBWindow, storage);
      expect(tabA.getUnit()).toBe("lb");
      expect(tabA.getDefaultRestSeconds()).toBe(180);
      expect(tabB.getUnit()).toBe("lb");
      expect(tabB.getDefaultRestSeconds()).toBe(180);
    },
  );

  it("merges stale per-unit inventory edits inside a shared setting key", async () => {
    const storage = new MemoryStorage();
    const tabAWindow = new EventTarget();
    const tabBWindow = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", tabAWindow);
    vi.resetModules();
    const tabA = await import("./settings");
    vi.stubGlobal("window", tabBWindow);
    vi.resetModules();
    const tabB = await import("./settings");

    expect(tabA.addPlate("kg", 1.75)).toBe(true);
    expect(tabB.addPlate("lb", lbToKg(3.5))).toBe(true);
    expect(tabA.addBar("kg", 2.5)).toBe(true);
    expect(tabB.addBar("lb", lbToKg(5))).toBe(true);

    const saved = envelope().values;
    expect((saved.plates as { kg: number[] }).kg).toContain(1.75);
    expect((saved.plates as { lb: number[] }).lb).toContain(lbToKg(3.5));
    expect((saved.bars as { kg: number[] }).kg).toContain(2.5);
    expect((saved.bars as { lb: number[] }).lb).toContain(lbToKg(5));
  });

  it("keeps exercise owner and per-exercise stamps when a stale tab changes one pref", async () => {
    const storage = new MemoryStorage();
    storage.setItem(ENVELOPE, JSON.stringify({
      v: 2,
      values: {
        exercisePrefs: { squat: { restSeconds: 90 } },
        exercisePrefsSync: { owner: "user-1", stamps: { squat: "2026-10-01T00:00:00.000Z" } },
      },
    }));
    const tabAWindow = new EventTarget();
    const tabBWindow = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", tabAWindow);
    vi.resetModules();
    const tabA = await import("./settings");
    tabA.setExercisePrefWriteIdentityProvider(() => "user-1");
    tabA.getExercisePrefsSyncState();
    vi.stubGlobal("window", tabBWindow);
    vi.resetModules();
    const tabB = await import("./settings");
    tabB.setExercisePrefWriteIdentityProvider(() => "user-1");
    tabB.getExercisePrefsSyncState();

    const localWrites: string[] = [];
    const off = tabB.subscribeExercisePrefWrites((id) => localWrites.push(id));
    tabA.setExercisePref("squat", { restSeconds: 120 });
    dispatchSettingsStorage(tabBWindow, storage);
    expect(localWrites).toEqual([]);
    tabB.setExercisePref("bench", { restSeconds: 180 });

    const saved = envelope().values;
    expect(saved.exercisePrefs).toEqual({
      squat: { restSeconds: 120 },
      bench: { restSeconds: 180 },
    });
    expect(saved.exercisePrefsSync).toMatchObject({
      owner: "user-1",
      stamps: {
        squat: expect.any(String),
        bench: expect.any(String),
      },
    });
    expect(localWrites).toEqual(["bench"]);
    off();
  });

  it("reports temporary set, reset, and reset-all writes and retries them", async () => {
    const storage = new FailingStorage();
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const settings = await import("./settings");

    settings.setSetting("defaultRest", 210);
    storage.failWrites = true;
    const setResult = settings.setSetting("defaultRest", 240);
    expect(setResult).toEqual({ accepted: true, persistence: "temporary" });
    expect(settings.getDefaultRestSeconds()).toBe(240);
    expect(envelope().values.defaultRest).toBe(210);
    storage.failWrites = false;
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values.defaultRest).toBe(240);

    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { defaultRest: 300 } }));
    settings.reloadSettings();
    storage.failWrites = true;
    expect(settings.resetSetting("defaultRest")).toEqual({ persistence: "temporary" });
    expect(settings.getDefaultRestSeconds()).toBe(120);
    expect(envelope().values.defaultRest).toBe(300);
    storage.failWrites = false;
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).not.toHaveProperty("defaultRest");

    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "lb", defaultRest: 300 } }));
    settings.reloadSettings();
    storage.failWrites = true;
    expect(settings.resetAllSettings()).toEqual({ persistence: "temporary" });
    expect(settings.getUnit()).toBe("kg");
    expect(envelope().values.unit).toBe("lb");
    storage.failWrites = false;
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).toEqual({});
  });

  it("keeps failed fields through a storage event while applying unrelated changes", async () => {
    const storage = new FailingStorage();
    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "kg", defaultRest: 120 } }));
    const eventTarget = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", eventTarget);
    vi.resetModules();
    const settings = await import("./settings");
    settings.getUnit();
    storage.failWrites = true;
    settings.setSetting("defaultRest", 240);

    storage.failWrites = false;
    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "lb", defaultRest: 120 } }));
    dispatchSettingsStorage(eventTarget, storage);
    expect(settings.getUnit()).toBe("lb");
    expect(settings.getDefaultRestSeconds()).toBe(240);

    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).toMatchObject({ unit: "lb", defaultRest: 240 });
  });

  it("keeps reset-all intent through a failed field edit, storage event, and retry", async () => {
    const storage = new FailingStorage();
    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "lb", defaultRest: 300 } }));
    const eventTarget = new EventTarget();
    vi.stubGlobal("localStorage", storage);
    vi.stubGlobal("window", eventTarget);
    vi.resetModules();
    const settings = await import("./settings");
    storage.failWrites = true;
    expect(settings.resetAllSettings()).toEqual({ persistence: "temporary" });

    expect(settings.setSetting("defaultRest", 240)).toEqual({ accepted: true, persistence: "temporary" });
    storage.failWrites = false;
    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "lb", defaultRest: 300, weekStartsOn: 0 } }));
    dispatchSettingsStorage(eventTarget, storage);
    expect(settings.getUnit()).toBe("kg");
    expect(settings.getDefaultRestSeconds()).toBe(240);

    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).toMatchObject({ defaultRest: 240 });
    expect(envelope().values).not.toHaveProperty("weekStartsOn");
    expect(envelope().values).not.toHaveProperty("unit");
  });

  it("does not overwrite an unreadable envelope and merges its later retry", async () => {
    const storage = new FailingStorage();
    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "kg", defaultRest: 120 } }));
    vi.stubGlobal("localStorage", storage);
    vi.resetModules();
    const settings = await import("./settings");
    settings.getUnit();
    storage.setItem(ENVELOPE, JSON.stringify({ v: 2, values: { unit: "lb", defaultRest: 180, weekStartsOn: 0 } }));
    storage.failReads = true;

    expect(settings.setSetting("defaultRest", 240)).toEqual({ accepted: true, persistence: "temporary" });
    expect(settings.getUnit()).toBe("kg");
    storage.failReads = false;
    expect(settings.retrySettingsPersistence()).toEqual({ persistence: "saved" });
    expect(envelope().values).toMatchObject({ unit: "lb", defaultRest: 240, weekStartsOn: 0 });
  });
});

describe("firstRunDismissed", () => {
  it("defaults to false, so a fresh install is offered the card", () => {
    expect(getFirstRunDismissed()).toBe(false);
  });

  it("stays dismissed across a reload of the envelope", () => {
    dismissFirstRun();
    expect(getFirstRunDismissed()).toBe(true);
    reloadSettings();
    expect(getFirstRunDismissed()).toBe(true);
  });

  it("needs no migration: an existing v2 envelope reads the default", () => {
    // The key is ADDITIVE. Someone mid-upgrade has an envelope written before
    // it existed, and it must parse as "not dismissed" rather than resetting
    // anything around it — which is the whole reason ENVELOPE_VERSION did not
    // move for this.
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 2, values: { defaultRest: 90 } }),
    );
    reloadSettings();
    expect(getFirstRunDismissed()).toBe(false);
    expect(getDefaultRestSeconds()).toBe(90);
  });

  it("falls back to the default for a non-boolean", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 2, values: { firstRunDismissed: "yes" } }),
    );
    reloadSettings();
    expect(getFirstRunDismissed()).toBe(false);
  });

  it("comes back after a full settings reset", () => {
    dismissFirstRun();
    resetAllSettings();
    expect(getFirstRunDismissed()).toBe(false);
  });
});

describe("v1 -> v2: fallbackLoadKg becomes per-unit fallbackLoad", () => {
  beforeEach(() => {
    localStorage.clear();
    reloadSettings();
  });

  it("carries a customised kg value onto the kg slot", () => {
    localStorage.setItem(
      "strength-log.settings",
      JSON.stringify({ v: 1, values: { fallbackLoadKg: 60 } }),
    );
    reloadSettings();
    expect(getSetting("fallbackLoad").kg).toBe(60);
  });

  it("gives lb mode a round bar instead of a converted one", () => {
    localStorage.setItem(
      "strength-log.settings",
      JSON.stringify({ v: 1, values: { fallbackLoadKg: 60 } }),
    );
    reloadSettings();
    // 45 lb, not 60 kg converted (132.3 lb) and not 20 kg converted (44.1 lb).
    const lbKg = getSetting("fallbackLoad").lb;
    expect(Math.round(lbKg / 0.45359237)).toBe(45);
  });

  it("an untouched v1 envelope lands on both defaults", () => {
    localStorage.setItem(
      "strength-log.settings",
      JSON.stringify({ v: 1, values: {} }),
    );
    reloadSettings();
    expect(getSetting("fallbackLoad").kg).toBe(20);
    expect(Math.round(getSetting("fallbackLoad").lb / 0.45359237)).toBe(45);
  });

  it("does not delete the old key, so a rollback still finds it", () => {
    localStorage.setItem(
      "strength-log.settings",
      JSON.stringify({ v: 1, values: { fallbackLoadKg: 60 } }),
    );
    reloadSettings();
    setSetting("fallbackReps", 5); // force a persist
    const env = JSON.parse(
      localStorage.getItem("strength-log.settings") ?? "{}",
    ) as { v: number; values: Record<string, unknown> };
    expect(env.v).toBe(2);
    expect(env.values.fallbackLoadKg).toBe(60);
  });
});

describe("hasExerciseBase — a sled weight is a fact only once somebody sets it", () => {
  it("is always known for a barbell and unknown for an unset machine", () => {
    expect(hasExerciseBase("squat", "barbell")).toBe(true);
    expect(hasExerciseBase("leg-press", "machine")).toBe(false);
  });

  it("an explicit zero counts as known; clearing makes it unknown again", () => {
    setExerciseBarKg("leg-press", 0);
    expect(hasExerciseBase("leg-press", "machine")).toBe(true);
    setExerciseBarKg("leg-press", null);
    expect(hasExerciseBase("leg-press", "machine")).toBe(false);
  });
});

describe("appearance", () => {
  it("defaults to light and accepts the three choices", () => {
    expect(getSetting("appearance")).toBe("light");
    for (const v of ["dark", "system", "light"] as const) {
      expect(setSetting("appearance", v).accepted).toBe(true);
      expect(getSetting("appearance")).toBe(v);
    }
  });

  it("rejects anything else without writing", () => {
    setSetting("appearance", "dark");
    expect(setSetting("appearance", "sepia" as never).accepted).toBe(false);
    expect(getSetting("appearance")).toBe("dark");
  });

  it("falls back to light on a corrupt stored value", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 2, values: { appearance: 7 } }),
    );
    reloadSettings();
    expect(getSetting("appearance")).toBe("light");
  });

  it("parses an envelope written before the key existed, without a version bump", () => {
    localStorage.setItem(
      ENVELOPE,
      JSON.stringify({ v: 2, values: { defaultRest: 90 } }),
    );
    reloadSettings();
    expect(getSetting("appearance")).toBe("light");
    expect(getSetting("defaultRest")).toBe(90);
    setSetting("appearance", "system");
    expect(envelope().v).toBe(2);
    expect(envelope().values.appearance).toBe("system");
  });
});

describe("ExercisePref.loadUnit is reserved (F-9)", () => {
  // The column and the parse/round-trip exist so a value written elsewhere is
  // never clobbered. Nothing may set or READ it for display or authoring: the
  // unit is the device default or the session's own choice. A new reader needs
  // a decision entry first, and this list updated with it.
  it("is touched only by the parser, the sync mapping and the select list", () => {
    const root = join(__dirname, "..");
    const walk = (dir: string): string[] =>
      readdirSync(dir).flatMap((name) => {
        const p = join(dir, name);
        if (statSync(p).isDirectory()) return name === "node_modules" ? [] : walk(p);
        return /\.(ts|tsx)$/.test(name) && !/\.test\./.test(name) ? [p] : [];
      });
    const users = walk(root)
      .filter((p) => /\bloadUnit\b|\bload_unit\b/.test(readFileSync(p, "utf8")))
      .map((p) => p.slice(root.length + 1))
      .sort();
    expect(users).toEqual([
      "lib/data.ts",
      "lib/exercisePrefsSync.ts",
      "lib/settings.ts",
      "lib/types.ts",
    ]);
  });
});
