// The INPUTS of the shared test vectors. Outputs are never written here: the
// recorder runs each input through the TypeScript implementation and stores
// what came back (record.ts). Deterministic by construction: fixed seeds, no
// clock, no settings.
//
// Three sources, tagged on each vector:
//   "test"           every input the module's own *.test.ts exercises by name
//   "decimals-sweep" the stored rows the screen decimals sweeps render
//                    (Session.focus.test.tsx, History.decimals.test.tsx),
//                    through the pure formatters those screens call
//   "property"       seeded generated cases: kg and lb, per side, bars and
//                    machine bases, quarter-kg steps, nulls and undefined
//
// Changing an input here changes the vector files: run `npm run vectors`
// (pwa/) and commit both. Changing an OUTPUT needs a docs/decisions.md entry.

import { KG_PER_LB, buildSetLoad, type BuiltLoad } from "../setLoad";
import { planBlocks } from "../sections";
import { buildEntries, setsForEntry } from "../entries";
import { orderedEntryBlocks } from "../sessionOrder";

export type VectorTag = "test" | "decimals-sweep" | "property";

export interface VectorCase {
  module: string;
  fn: string;
  tag: VectorTag;
  input: unknown[];
}

// mulberry32, the generator scripts/load-integrity.test.mjs uses
function rng(seed: number) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function gen(seed: number) {
  const rand = rng(seed);
  const pick = <T>(xs: readonly T[]): T => xs[Math.floor(rand() * xs.length)];
  const int = (lo: number, hi: number) => lo + Math.floor(rand() * (hi - lo + 1));
  return { rand, pick, int };
}

const dp = (x: number, p: number) => Math.round(x * 10 ** p) / 10 ** p;
const r2 = (n: number) => Math.round(n * 100) / 100;
const lbToKg = (lb: number) => lb * KG_PER_LB;
const UNITS = ["kg", "lb"] as const;
const ENTRIES = ["total", "per_side"] as const;
const KG_PLATES = [25, 20, 15, 10, 5, 2.5, 1.25];
const LB_PLATES = [45, 35, 25, 10, 5, 2.5];
const KG_PLATES_SMALL = [0.25, 0.5, 1.25, 2.5, 5, 10, 15, 20, 25];
const LB_PLATES_SMALL = [1.25, 2.5, 5, 10, 25, 35, 45];

function tryBuild(input: Parameters<typeof buildSetLoad>[0]): BuiltLoad | null {
  try {
    return buildSetLoad(input);
  } catch {
    return null;
  }
}

export function vectorCases(): VectorCase[] {
  const out: VectorCase[] = [];
  const add = (module: string, fn: string, tag: VectorTag, ...input: unknown[]) =>
    out.push({ module, fn, tag, input });

  setLoadCases(add);
  displayLoadCases(add);
  unitsCases(add);
  loadEntryCases(add);
  platesCases(add);
  correctionsCases(add);
  sessionFocusCases(add);
  rpeCases(add);
  e1rmCases(add);
  formatCases(add);
  sectionsCases(add);
  loadStyleCases(add);
  entriesCases(add);
  sessionOrderCases(add);
  setReceiptCases(add);
  settingsCases(add);
  fuzzyCases(add);
  return out;
}

type Add = (module: string, fn: string, tag: VectorTag, ...input: unknown[]) => void;

/** A typed number a lifter really produces, plus odd ones (load-integrity). */
function typedCase(g: ReturnType<typeof gen>) {
  const { rand, pick, int } = g;
  const unit = pick(UNITS);
  const loadEntry = pick(["total", "total", "per_side"] as const);
  const kind = int(0, 9);
  let value: number;
  if (kind <= 2) {
    const step = unit === "kg" ? pick([0.25, 0.5, 1.25, 2.5, 5]) : pick([0.5, 1, 2.5, 5, 10]);
    value = dp(int(0, 400) * step, 3);
  } else if (kind <= 4) {
    const plates = unit === "kg" ? KG_PLATES_SMALL : LB_PLATES_SMALL;
    let w = unit === "kg" ? pick([0, 10, 15, 20]) : pick([0, 35, 45]);
    for (let i = int(0, 6); i > 0; i--) w += 2 * pick(plates);
    value = dp(w, 3);
  } else if (kind === 5) {
    const kg = dp(rand() * 300, 2);
    value = unit === "lb" ? dp(kg / KG_PER_LB, 1) : dp(kg, 1);
  } else if (kind === 6) {
    value = dp(rand() * 500, int(1, 3));
  } else if (kind === 7) {
    value = rand() * 500;
  } else if (kind === 8) {
    value = int(1, 40000) / 1000 + (unit === "kg" ? 0.005 : 0);
  } else {
    value = pick([0, 0.001, 0.0004, 0.01, 0.1, 1, 999.999, 5000, 9999.99, 10000, 250000]);
  }
  return { typedValue: value, typedUnit: unit, loadEntry };
}

// ---- setLoad -----------------------------------------------------------------

function setLoadCases(add: Add) {
  const M = "setLoad";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const P = (fn: string, ...a: unknown[]) => add(M, fn, "property", ...a);

  T("constants");

  // buildSetLoad (setLoad.test.ts, load-integrity regressions)
  for (const input of [
    { typedValue: 225, typedUnit: "lb", loadEntry: "total" },
    { typedValue: 30, typedUnit: "lb", loadEntry: "per_side" },
    { typedValue: 11.25, typedUnit: "kg", loadEntry: "per_side" },
    { typedValue: 1.005, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 0, typedUnit: "lb", loadEntry: "per_side" },
    { typedValue: -1, typedUnit: "kg", loadEntry: "total" },
    { typedValue: NaN, typedUnit: "kg", loadEntry: "total" },
    { typedValue: Infinity, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 0.0004, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 10000, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 600, typedUnit: "kg", loadEntry: "total", maxTotalKg: 500 },
    { typedValue: 5, typedUnit: "stone", loadEntry: "total" },
    { typedValue: 5, typedUnit: "kg", loadEntry: "both" },
    { typedValue: 220.5, typedUnit: "lb", loadEntry: "total" },
    { typedValue: 21.25, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 22.25, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 62.25, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 225.25, typedUnit: "lb", loadEntry: "total" },
    { typedValue: 102.5, typedUnit: "lb", loadEntry: "total" },
    { typedValue: 20, typedUnit: "kg", loadEntry: "total" },
    { typedValue: 110, typedUnit: "lb", loadEntry: "per_side" },
    { typedValue: 50, typedUnit: "kg", loadEntry: "per_side" },
  ]) T("buildSetLoad", input);
  // F-2: the stepped 1.25 kg and 2.5 lb grids
  for (let n = 1; n <= 240; n++) {
    add(M, "buildSetLoad", "test", { typedValue: dp(n * 1.25, 2), typedUnit: "kg", loadEntry: "total" });
    add(M, "buildSetLoad", "test", { typedValue: n * 2.5, typedUnit: "lb", loadEntry: "total" });
  }
  {
    const g = gen(20261206);
    for (let i = 0; i < 1500; i++) {
      const input: Record<string, unknown> = typedCase(g);
      if (g.rand() < 0.05) input.maxTotalKg = g.pick([100, 250, 500, 9999.99, 20000]);
      P("buildSetLoad", input);
    }
    // setLoad.test.ts's own property shape: 0-3 decimals up to 600
    for (let i = 0; i < 500; i++) {
      P("buildSetLoad", {
        typedValue: dp(g.rand() * 600, Math.floor(g.rand() * 4)),
        typedUnit: g.pick(UNITS),
        loadEntry: g.pick(ENTRIES),
      });
    }
  }

  // isAcceptedAuthoredLoad
  const ok = { load_kg: 102.06, load_entry: "total", entered_load: 225, entered_unit: "lb" };
  for (const [row, table] of [
    [ok, "sets"],
    [{ load_kg: 61.2345 }, "sets"],
    [{ load_kg: 0 }, "sets"],
    [{ load_kg: null, load_entry: null }, "prescriptions"],
    [{ ...ok, load_kg: 100 }, "sets"],
    [{ ...ok, entered_load: 220.5, load_kg: 100 }, "sets"],
    [{ ...ok, load_entry: "per_side" }, "sets"],
    [{ ...ok, entered_unit: "kg" }, "sets"],
    [{ ...ok, entered_unit: null }, "sets"],
    [{ ...ok, entered_load: null }, "sets"],
    [{ ...ok, load_entry: null }, "sets"],
    [{ load_kg: 0, load_entry: "per_side" }, "sets"],
    [{ load_kg: 0 }, "prescriptions"],
    [{ ...ok, load_pct_tm: 80 }, "prescriptions"],
    [{ load_kg: 10000 }, "sets"],
    [{ load_kg: 100, load_entry: "total", entered_load: 220.5, entered_unit: "lb" }, "sets"],
    [{ load_kg: 102.27, load_entry: "total", entered_load: 225, entered_unit: "lb" }, "sets"],
    [{ load_kg: 22.5, load_entry: "per_side", entered_load: 11.3, entered_unit: "kg" }, "sets"],
    [{ load_kg: 1, load_entry: "total", entered_load: 1.005, entered_unit: "kg" }, "sets"],
    [{ load_kg: 1.01, load_entry: "total", entered_load: 1.005, entered_unit: "kg" }, "sets"],
    [{ load_kg: null }, "sets"],
    [{ load_kg: -1 }, "sets"],
    [{ load_kg: 80, load_entry: "per_side", load_pct_tm: null }, "prescriptions"],
    [{ load_kg: null, load_entry: "per_side", load_pct_tm: 80 }, "prescriptions"],
    [{ load_kg: null, load_entry: "per_side" }, "prescriptions"],
  ] as const) T("isAcceptedAuthoredLoad", row, table);
  T("isAcceptedAuthoredLoad", ok); // table omitted: defaults to sets
  {
    // the corrupted-row shape of load-integrity's mirror test
    const g = gen(20261207);
    const { rand, pick, int } = g;
    const maybe = <T>(p: number, v: T): T | null => (rand() < p ? null : v);
    for (let i = 0; i < 1500; i++) {
      let base: Record<string, unknown> | null = tryBuild(typedCase(g)) as Record<string, unknown> | null;
      if (base === null) base = { load_kg: dp(rand() * 300, 2), load_entry: "total", entered_load: null, entered_unit: null };
      let row: Record<string, unknown> = { ...base };
      switch (int(0, 11)) {
        case 0: row.load_kg = dp((row.load_kg as number) + pick([0.01, -0.01, 0.05, 2.27, -2.5]), 2); break;
        case 1: row.entered_load = dp(((row.entered_load as number | null) ?? 100) + pick([0.1, -0.1, 5, 0.001]), 3); break;
        case 2: row.entered_unit = row.entered_unit === "lb" ? "kg" : "lb"; break;
        case 3: row.load_entry = row.load_entry === "per_side" ? "total" : "per_side"; break;
        case 4: row.entered_load = null; break;
        case 5: row.entered_unit = null; break;
        case 6: row.load_entry = null; break;
        case 7: row.load_kg = pick([0, -1, 9999.99, 10000, 99999, null]); break;
        case 8: row.entered_load = pick([0, -5, 0.0004, 999999.999, 1000000, 5e9]); break;
        case 9: row = {
          load_kg: maybe(0.2, dp(rand() * 400, 2)),
          load_entry: maybe(0.3, pick(["total", "per_side"])),
          entered_load: maybe(0.4, dp(rand() * 800, int(0, 4))),
          entered_unit: maybe(0.4, pick(["kg", "lb"])),
        }; break;
        default: break;
      }
      const table = rand() < 0.5 ? "sets" : "prescriptions";
      if (table === "prescriptions" && rand() < 0.1) row = { ...row, load_pct_tm: 80, load_kg: null };
      P("isAcceptedAuthoredLoad", row, table);
    }
  }

  // provenanceForTotal
  T("provenanceForTotal", 102.06, "lb", "total");
  T("provenanceForTotal", 100, "lb", "total");
  T("provenanceForTotal", 22.5, "kg", "per_side");
  T("provenanceForTotal", 0, "kg", "total");
  {
    const g = gen(20261208);
    for (let i = 0; i < 500; i++)
      P("provenanceForTotal", dp(0.01 + g.rand() * 400, 2), g.pick(UNITS), g.pick(ENTRIES));
  }

  // typedFromDraft
  T("typedFromDraft", { entryKg: 21.25 }, "kg");
  T("typedFromDraft", { entryKg: 64.75 }, "kg");
  {
    const g = gen(20261209);
    for (let i = 0; i < 400; i++) P("typedFromDraft", { entryKg: dp(g.rand() * 300, 2) }, g.pick(UNITS));
    for (let i = 0; i < 200; i++) {
      const authored = g.pick(UNITS);
      const value = dp(g.rand() * 400 + 1, Math.floor(g.rand() * 3));
      const draft = {
        entryKg: dp(authored === "kg" ? value : value * KG_PER_LB, 2),
        enteredLoad: value,
        enteredUnit: authored,
      };
      P("typedFromDraft", draft, g.pick(UNITS));
    }
  }

  // shownLoadValue
  T("shownLoadValue", { load_kg: 102.06, load_entry: "total", entered_load: 225, entered_unit: "lb" }, "lb");
  T("shownLoadValue", { load_kg: 102.06, load_entry: "total", entered_load: 225, entered_unit: "lb" }, "kg");
  T("shownLoadValue", { load_kg: 20, load_entry: "total", entered_load: 20, entered_unit: "kg" }, "kg");
  T("shownLoadValue", { load_kg: 20, load_entry: "total", entered_load: 20, entered_unit: "kg" }, "lb");
  T("shownLoadValue", { load_kg: 102.06 }, "lb");
  T("shownLoadValue", { load_kg: 60, load_entry: "per_side" }, "kg");
  {
    const g = gen(20261210);
    for (let i = 0; i < 400; i++) {
      const built = tryBuild({
        typedValue: dp(g.rand() * 500 + 0.5, int3(g)),
        typedUnit: g.pick(UNITS),
        loadEntry: g.pick(ENTRIES),
      });
      if (built) P("shownLoadValue", built, g.pick(UNITS));
    }
    // legacy rows: no provenance, or an entry with no typed pair
    for (let i = 0; i < 100; i++)
      P("shownLoadValue", { load_kg: dp(g.rand() * 300, 2), load_entry: g.pick([null, "total", "per_side", undefined]) }, g.pick(UNITS));
  }

  // solveTypedLoad / typedLoadCandidates / repairAuthoredLoad
  const dead = (load_kg: number, entered_load: number, load_entry: "total" | "per_side" = "total") =>
    ({ load_kg, load_entry, entered_load, entered_unit: "kg" });
  const named = [
    dead(65.77, 65.8), dead(34.02, 34), dead(45.36, 45.4), dead(52.16, 52.2),
    dead(65.77, 65.8, "per_side"), dead(100, 99.9), dead(42.5, 21.3, "per_side"),
    dead(60.01, 60), dead(0, 1),
    { load_kg: 100, load_entry: null, entered_load: 1, entered_unit: "kg" },
  ];
  // the tie found the way setLoad.test.ts finds it
  for (let lb = 1; lb <= 400; lb += 0.5) {
    const total = buildSetLoad({ typedValue: lb, typedUnit: "lb", loadEntry: "total" }).load_kg;
    const kg = Math.round(total / 0.25) * 0.25;
    if (Math.abs(kg - total) < 1e-9) {
      const base = { load_kg: total, load_entry: "total" };
      named.push({ ...base, entered_load: lb, entered_unit: "lb" } as never);
      named.push({ ...base, entered_load: kg, entered_unit: "kg" } as never);
      named.push({ ...base, entered_load: 3, entered_unit: "kg" } as never);
      break;
    }
  }
  for (const row of named) {
    T("solveTypedLoad", row);
    T("typedLoadCandidates", row);
  }
  const repairRow = { id: "x", reps: 5, rpe: 8, load_kg: 65.77, load_entry: "total", entered_load: 65.8, entered_unit: "kg" };
  T("repairAuthoredLoad", repairRow);
  T("repairAuthoredLoad", { ...repairRow, load_kg: 60.01 });
  for (const row of named) T("repairAuthoredLoad", row);
  // the solve sweep (every 2.5 lb / 1.25 kg of setLoad.test.ts's 0.5 / 0.25 sweep)
  for (let lb = 5; lb <= 700; lb += 2.5) {
    for (const entry of ENTRIES) {
      const built = buildSetLoad({ typedValue: lb, typedUnit: "lb", loadEntry: entry });
      add(M, "solveTypedLoad", "test", { ...built, entered_load: lb, entered_unit: "lb" });
    }
  }
  for (let kg = 1; kg <= 300; kg += 1.25) {
    const built = buildSetLoad({ typedValue: kg, typedUnit: "kg", loadEntry: "total" });
    add(M, "solveTypedLoad", "test", { ...built, entered_load: kg, entered_unit: "kg" });
  }
  {
    // dead rows as the 2026-09-30 incident made them: a rounded kg number tagged kg
    const g = gen(20261211);
    for (let i = 0; i < 300; i++) {
      const unit = g.pick(UNITS);
      const entry = g.pick(ENTRIES);
      const typed = unit === "lb" ? g.int(10, 1400) * 0.5 : g.int(4, 1200) * 0.25;
      const built = tryBuild({ typedValue: typed, typedUnit: unit, loadEntry: entry });
      if (!built) continue;
      const jitter = g.rand() < 0.3 ? g.pick([0.01, -0.01, 0.02]) : 0;
      const row = {
        load_kg: r2(built.load_kg + jitter),
        load_entry: g.rand() < 0.05 ? null : entry,
        entered_load: g.rand() < 0.1 ? null : dp(built.load_kg / (entry === "per_side" ? 2 : 1), 1),
        entered_unit: g.pick(["kg", "lb", null]),
      };
      P("solveTypedLoad", row);
      P("typedLoadCandidates", row);
      P("repairAuthoredLoad", row);
    }
  }
}

const int3 = (g: ReturnType<typeof gen>) => g.int(0, 3);

// ---- displayLoad -------------------------------------------------------------

/** The stored rows the screen decimals sweeps render. */
const SWEEP_ROWS = [
  { load_kg: 102.06, load_entry: "total", entered_load: 225, entered_unit: "lb" },
  { load_kg: 100, load_entry: "total", entered_load: 100, entered_unit: "kg" },
  { load_kg: 100, load_entry: "per_side", entered_load: 50, entered_unit: "kg" },
  { load_kg: 21.25, load_entry: "total", entered_load: 21.25, entered_unit: "kg" },
  { load_kg: 102.06 },
  { load_kg: 102.17, load_entry: "total", entered_load: 225.25, entered_unit: "lb" },
  { load_kg: 99.79, load_entry: "per_side", entered_load: 49.9, entered_unit: "kg" },
  { load_kg: 99.79, load_entry: "per_side", entered_load: 110, entered_unit: "lb" },
  { load_kg: 20 },
];
/** Bare kg figures the Record sweep prints: e1RM, goals, tonnage, bodyweight. */
const SWEEP_KG = [102.06, 100, 21.25, 102.17, 20, 99.79, 138.46, 183.7, 44.09, 124.74, 82.2, 99.4, 3061.37, 81.87, 49.895];

function displayLoadCases(add: Add) {
  const M = "displayLoad";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const S = (fn: string, ...a: unknown[]) => add(M, fn, "decimals-sweep", ...a);
  const P = (fn: string, ...a: unknown[]) => add(M, fn, "property", ...a);

  const KG_GRID: number[] = [];
  for (let v = 0; v <= 600; v += 1.25) KG_GRID.push(r2(v));
  const LB_GRID: number[] = [];
  for (let v = 0; v <= 1320; v += 2.5) LB_GRID.push(v);

  // formatLoad: the named offenders and typed values
  T("formatLoad", 102.06, "kg");
  T("formatLoad", 20, "lb");
  T("formatLoad", 102.5, "lb");
  T("formatLoad", 61.2, "kg");
  T("formatLoad", 100, "kg");
  T("formatLoad", 21.25, "kg");
  T("formatLoad", 0.1 + 0.2, "kg");
  T("formatLoad", 102.06, "kg", { typed: { value: 225, unit: "lb" } });
  T("formatLoad", 100, "lb", { typed: { value: 100, unit: "kg" } });
  T("formatLoad", 100, "lb", { typed: null });
  T("formatLoad", 100, "lb", {});
  T("formatLoad", NaN, "kg");
  T("formatLoad", Infinity, "lb");
  T("formatLoad", -0, "kg");
  T("formatLoad", -2.5, "kg");
  T("formatLoad", 100, "kg", { typed: { value: NaN, unit: "kg" } });
  // the grids, converted and typed
  for (const kg of KG_GRID) {
    add(M, "formatLoad", "test", kg, "lb");
    add(M, "formatLoad", "test", kg, "kg", { typed: { value: kg, unit: "kg" } });
  }
  for (const lb of LB_GRID) {
    add(M, "formatLoad", "test", r2(lbToKg(lb)), "kg");
    add(M, "formatLoad", "test", r2(lbToKg(lb)), "lb", { typed: { value: lb, unit: "lb" } });
  }
  // arbitrary stored totals (every 97th centi-kg of the test's 1..60000 sweep)
  for (let c = 1; c <= 60000; c += 97) for (const u of UNITS) add(M, "formatLoad", "test", c / 100, u);
  {
    const g = gen(20261212);
    for (let i = 0; i < 400; i++) {
      const unit = g.pick(UNITS);
      const typedUnit = g.pick(UNITS);
      const typed = g.rand() < 0.5 ? null : { value: dp(g.rand() * 500, g.int(0, 4)), unit: typedUnit };
      P("formatLoad", g.rand() < 0.2 ? g.rand() * 400 : dp(g.rand() * 400, 2), unit, { typed });
    }
  }

  // convertedLoadValue
  T("convertedLoadValue", 45.36, "lb");
  T("convertedLoadValue", 102.06, "kg");
  T("convertedLoadValue", NaN, "kg");
  for (const kg of KG_GRID) add(M, "convertedLoadValue", "test", kg, "lb");
  for (const lb of LB_GRID) add(M, "convertedLoadValue", "test", r2(lbToKg(lb)), "kg");
  {
    const g = gen(20261213);
    for (let i = 0; i < 400; i++) P("convertedLoadValue", g.rand() < 0.3 ? g.rand() * 600 : dp(g.rand() * 600, 2), g.pick(UNITS));
  }

  // formatLoadWithUnit / formatTyped / displayLoadNumber
  {
    const g = gen(20261214);
    T("formatTyped", 145, "lb");
    T("formatTyped", 100, "kg");
    T("formatTyped", 21.25, "kg");
    for (let i = 0; i < 150; i++) {
      const kg = dp(g.rand() * 400, 2);
      const unit = g.pick(UNITS);
      const typed = g.rand() < 0.5 ? null : { value: dp(g.rand() * 500, g.int(0, 3)), unit: g.pick(UNITS) };
      P("formatLoadWithUnit", kg, unit, { typed });
      P("displayLoadNumber", kg, unit, { typed });
      P("formatTyped", dp(g.rand() * 500, g.int(0, 4)), unit);
    }
  }

  // loadableDefault
  const lbStep = 5 * KG_PER_LB;
  T("loadableDefault", 100, "lb", lbStep);
  T("loadableDefault", r2(145 * KG_PER_LB), "kg", 2.5);
  T("loadableDefault", 22.5, "lb", lbStep);
  T("loadableDefault", 22.5, "lb", 2.5 * KG_PER_LB);
  T("loadableDefault", 27.2, "kg", 1.25);
  T("loadableDefault", 0.4, "kg", 2.5);
  T("loadableDefault", 0, "kg", 2.5);
  T("loadableDefault", -5, "kg", 2.5);
  T("loadableDefault", NaN, "lb", lbStep);
  T("loadableDefault", 50, "kg", 0);
  T("loadableDefault", 50, "lb", -1);
  for (const kg of KG_GRID) {
    if (kg === 0) continue;
    add(M, "loadableDefault", "test", kg, "lb", lbStep);
    add(M, "loadableDefault", "test", kg, "kg", 2.5);
  }
  for (const lb of LB_GRID) if (lb !== 0) add(M, "loadableDefault", "test", r2(lb * KG_PER_LB), "kg", 2.5);
  for (let lb = 5; lb <= 1000; lb += 5) add(M, "loadableDefault", "test", r2(lb * KG_PER_LB), "lb", lbStep);
  {
    const g = gen(20261215);
    const steps = [0.5, 1, 1.25, 2.5, 5, 1 * KG_PER_LB, 2.5 * KG_PER_LB, 5 * KG_PER_LB, 10 * KG_PER_LB, 2.27, 4.5];
    for (let i = 0; i < 500; i++)
      P("loadableDefault", g.rand() < 0.2 ? g.rand() * 300 : dp(g.rand() * 300, 2), g.pick(UNITS), g.pick(steps));
  }

  // formatSetLoad
  for (const row of SWEEP_ROWS) for (const u of UNITS) S("formatSetLoad", row, u);
  {
    const g = gen(20261216);
    for (let i = 0; i < 400; i++) {
      const built = tryBuild(typedCase(g));
      if (built) P("formatSetLoad", built, g.pick(UNITS));
    }
  }

  // stageLoad and formatPlanRef
  const stageNamed = [
    { unit: "lb", stepKg: lbStep, sourceEntryKg: 100, origin: { value: 100, unit: "kg" }, label: "plan" },
    { unit: "lb", stepKg: lbStep, sourceEntryKg: 102.17, origin: { value: 225.25, unit: "lb" }, label: "plan" },
    { unit: "kg", stepKg: 2.5, sourceEntryKg: 65.77, origin: { value: 145, unit: "lb" }, label: "last" },
    { unit: "kg", stepKg: 2.5, sourceEntryKg: 21.25, origin: null, label: "last" },
    { unit: "lb", stepKg: lbStep, sourceEntryKg: 102.5, origin: null, label: "plan" },
    { unit: "kg", stepKg: 2.5, sourceEntryKg: 0, origin: null, label: "plan" },
    { unit: "kg", stepKg: 2.5, sourceEntryKg: 45.36, origin: null, label: null },
    { unit: "lb", stepKg: lbStep, sourceEntryKg: 45.36, origin: { value: 100, unit: "lb" }, label: null },
  ];
  for (const a of stageNamed) T("stageLoad", a);
  T("formatPlanRef", { label: "plan", value: 100, unit: "kg" }, "lb");
  T("formatPlanRef", { label: "plan", value: 100, unit: "kg" }, "kg");
  T("formatPlanRef", { label: "last", value: 145, unit: "lb" }, "kg");
  T("formatPlanRef", { label: "plan", value: 102.5, unit: "kg" }, "lb");
  T("formatPlanRef", undefined, "kg");
  {
    const g = gen(20261217);
    for (let i = 0; i < 500; i++) {
      const unit = g.pick(UNITS);
      const originUnit = g.pick(UNITS);
      const value = originUnit === "kg" ? g.int(1, 240) * g.pick([1.25, 2.5]) : g.int(1, 140) * g.pick([2.5, 5]);
      const hasOrigin = g.rand() < 0.7;
      const sourceEntryKg = hasOrigin
        ? r2(originUnit === "kg" ? value : value * KG_PER_LB)
        : g.rand() < 0.1 ? 0 : dp(g.rand() * 200, g.int(1, 2));
      const a = {
        unit,
        stepKg: unit === "kg" ? g.pick([1.25, 2.5, 2, 5]) : g.pick([2.5, 5, 10]) * KG_PER_LB,
        sourceEntryKg,
        origin: hasOrigin ? { value, unit: originUnit } : null,
        label: g.pick(["plan", "last", null]),
      };
      P("stageLoad", a);
      P("formatPlanRef", hasOrigin && a.label ? { label: a.label, value, unit: originUnit } : undefined, unit);
    }
  }
}

// ---- units -------------------------------------------------------------------

function unitsCases(add: Add) {
  const M = "units";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const S = (fn: string, ...a: unknown[]) => add(M, fn, "decimals-sweep", ...a);
  const P = (fn: string, ...a: unknown[]) => add(M, fn, "property", ...a);

  T("constants");
  for (const kg of [0, 1, 2.5, 20, 61.7, 100, 142.5, 300]) T("kgToLb", kg);
  for (const lb of [1, 45, 135, 225, 315]) T("lbToKg", lb);
  T("toDisplay", 100, "kg");
  T("toDisplay", 100, "lb");
  T("fromDisplay", 225, "lb");
  T("fromDisplay", 102.5, "kg");
  T("toStoredKg", lbToKg(180.5));
  T("stagedDisplayLoad", 102.06, 225, "lb", "kg");
  T("stagedDisplayLoad", 102.06, 225, "lb", "lb");
  T("stagedDisplayLoad", 102.5, 225, "lb", "lb");
  T("stagedDisplayLoad", 102.5, 102.5, "kg", "lb");
  T("stagedDisplayLoad", 72.5, 72.5, "kg", "lb");
  T("stagedDisplayLoad", 25, 55.1, "lb", "kg");
  T("stagedDisplayLoad", 27.22, 60, "lb", "kg");
  T("stagedDisplayLoad", 21.25, 21.25, "kg", "kg");
  T("stagedDisplayLoad", 21.25, undefined, undefined, "kg");
  T("stagedDisplayLoad", 21.25, undefined, undefined, "lb");
  T("stagedDisplayLoad", 21.25, 21.25, undefined, "lb");
  for (const row of SWEEP_ROWS) {
    for (const u of UNITS) {
      const entryKg = row.load_entry === "per_side" ? row.load_kg / 2 : row.load_kg;
      S("stagedDisplayLoad", entryKg, row.entered_load, row.entered_unit, u);
      S("toTypedDisplay", entryKg, u);
      S("toDisplay", row.load_kg, u);
    }
  }
  for (const kg of SWEEP_KG) for (const u of UNITS) S("toDisplay", kg, u);
  // bodyweight typed in lb reads back as typed (every 13th 0.1 lb of 80..600)
  for (let t = 800; t <= 6000; t += 13) {
    const stored = Math.round(lbToKg(t / 10) * 100) / 100;
    add(M, "toStoredKg", "test", lbToKg(t / 10));
    add(M, "toDisplay", "test", stored, "lb");
  }
  // F-2: the stepper faces on the 1.25 kg and 2.5 lb grids
  for (let n = 0; n <= 240; n++) {
    add(M, "toTypedDisplay", "test", r2(n * 1.25), "kg");
    add(M, "toTypedDisplay", "test", r2(n * 2.5 * KG_PER_LB), "lb");
  }
  const g = gen(20261218);
  for (let i = 0; i < 300; i++) {
    const kg = g.rand() < 0.3 ? g.rand() * 300 : dp(g.rand() * 300, 2);
    const u = g.pick(UNITS);
    P("kgToLb", kg);
    P("lbToKg", dp(g.rand() * 700, g.int(0, 2)));
    P("toDisplay", kg, u);
    P("toTypedDisplay", kg, u);
    P("fromDisplay", dp(g.rand() * 600, g.int(0, 2)), u);
    P("toStoredKg", g.rand() * 200);
    const typed = g.rand() < 0.4 ? undefined : dp(g.rand() * 500, g.int(0, 2));
    const typedUnit = typed === undefined && g.rand() < 0.8 ? undefined : g.pick(UNITS);
    P("stagedDisplayLoad", kg, typed, typedUnit, u);
  }
}

// ---- loadEntry ---------------------------------------------------------------

function loadEntryCases(add: Add) {
  const M = "loadEntry";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const P = (fn: string, ...a: unknown[]) => add(M, fn, "property", ...a);
  const dumbbellNames = [
    "Seated Dumbbell Press", "Bulgarian Split Squat", "Split Squat with Dumbbells", "Dumbbell Lunges",
    "Dumbbell Rear Lunge", "Dumbbell Walking Lunge", "Dumbbell Step Ups", "Dumbbell Step-Up",
    "One-Arm Dumbbell Row", "Single Arm Overhead Press", "Single-Leg Romanian Deadlift", "1-Arm Dumbbell Snatch",
    "Alternating Dumbbell Curl", "Unilateral Farmer Carry", "Alternate Hammer Curl", "Alternate Incline Dumbbell Curl",
    "Dumbbell Alternate Bicep Curl", "Standing Alternating Dumbbell Press", "Alternative Grip Curl",
    "Dumbbell Bench Press", "One-Arm Row",
  ];
  for (const n of dumbbellNames) T("defaultLoadEntry", "dumbbell", n);
  for (const [eq, n] of [["barbell", "Back Squat"], ["machine", "Leg Press"], ["cable", "Triceps Pushdown"],
    ["kettlebells", "Kettlebell Swing"], [null, "Something Unknown"], ["Dumbbell", "Dumbbell Fly"]] as const)
    T("defaultLoadEntry", eq, n);
  const base = { equipment: "dumbbell", name: "Dumbbell Bench Press" };
  T("resolveLoadEntry", base);
  T("resolveLoadEntry", { ...base, prescribed: "total" });
  T("resolveLoadEntry", { equipment: "barbell", name: "Trap Bar Deadlift", prescribed: "per_side" });
  T("resolveLoadEntry", { ...base, prescribed: "per_side", override: "total" });
  T("resolveLoadEntry", { ...base, prescribed: null });
  T("offersLoadEntry", { equipment: "barbell", name: "Back Squat" });
  T("offersLoadEntry", { equipment: "machine", name: "Leg Press" });
  T("offersLoadEntry", { equipment: "dumbbell", name: "One-Arm Row" });
  T("offersLoadEntry", { equipment: "kettlebells", name: "Goblet Squat" });
  T("offersLoadEntry", { equipment: "barbell", name: "Landmine Press", prescribed: "per_side" });
  T("offersLoadEntry", { equipment: "barbell", name: "Landmine Press", override: "total" });
  T("totalKg", 30, "per_side");
  T("totalKg", 30, "total");
  T("enteredKg", 60, "per_side");
  T("enteredKg", 60, "total");
  for (const kg of [2.5, 22.5, 30, 47.5, 100]) for (const e of ENTRIES) {
    T("totalKg", kg, e);
    T("enteredKg", kg * (e === "per_side" ? 2 : 1), e);
  }
  for (const eq of ["body only", "Body Only", "body", "bodyweight", "dumbbell", "", null]) T("isBodyweightEquipment", eq);

  // the cross product
  const equipment = ["dumbbell", "Dumbbell", "kettlebells", "kettlebell", "barbell", "machine", "cable", "bands",
    "body only", "e-z curl bar", "other", null];
  const names = [...dumbbellNames.slice(0, 8), "Back Squat", "Goblet Squat", "Single Leg Press", "Alternation Drill",
    "One Handed Swing", "Lunge", "Step Up", "Sumo Deadlift"];
  const prescribed = [undefined, null, "total", "per_side"];
  const override = [undefined, "total", "per_side"];
  for (const eq of equipment) {
    for (const name of names) {
      add(M, "defaultLoadEntry", "property", eq, name);
      for (const p of prescribed) for (const o of override) {
        const input: Record<string, unknown> = { equipment: eq, name };
        if (p !== undefined) input.prescribed = p;
        if (o !== undefined) input.override = o;
        if (name === names[0] || name === "Back Squat") {
          P("resolveLoadEntry", input);
          P("offersLoadEntry", input);
        }
      }
    }
  }
  const g = gen(20261219);
  for (let i = 0; i < 100; i++) {
    P("totalKg", dp(g.rand() * 200, g.int(0, 3)), g.pick(ENTRIES));
    P("enteredKg", dp(g.rand() * 400, g.int(0, 3)), g.pick(ENTRIES));
  }
}

// ---- plates ------------------------------------------------------------------

function platesCases(add: Add) {
  const M = "plates";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const P = (fn: string, ...a: unknown[]) => add(M, fn, "property", ...a);
  const KG_INV = KG_PLATES;
  const LB_INV = LB_PLATES.map(lbToKg);
  const LB_BAR = lbToKg(45);
  const padKg = (lb: number) => Math.round(lbToKg(lb) * 100) / 100;

  T("split", 100, 20, KG_INV);
  T("split", 101, 20, KG_INV);
  T("split", 20, 20, KG_INV);
  T("split", 15, 20, KG_INV);
  T("split", 50, 0, KG_INV);
  T("split", 100, 20, []);
  T("split", lbToKg(225), lbToKg(45), LB_INV);
  T("split", Infinity, 20, KG_INV);
  T("split", 100, -Infinity, KG_INV);
  T("split", 1e15, 20, KG_INV);
  T("split", NaN, 20, KG_INV);
  T("split", 100, NaN, KG_INV);
  T("split", 200, 20, [0.000001]);
  T("split", 100, 20, [Infinity, NaN, 20]);
  for (const lb of [135, 145, 225, 315, 257, 347, 437, 65, 15]) T("split", padKg(lb), LB_BAR, LB_INV);
  // plates.property.test.ts named cases (sleds and machine bases)
  T("split", 34 + 2 * 25, 34, KG_PLATES, "kg");
  T("split", padKg(75 + 2 * 45), padKg(75), LB_INV, "lb");
  T("split", padKg(90), 0, LB_INV, "lb");
  T("split", padKg(75), padKg(75), LB_INV, "lb");
  T("split", padKg(45), LB_BAR, LB_INV, "lb");
  T("split", lbToKg(135), 20, LB_INV, "lb");
  for (let v = 45; v <= 1000; v += 25) T("split", padKg(v), LB_BAR, LB_INV, "lb");
  for (let v = 20; v <= 500; v += 12.5) T("split", v, 20, KG_PLATES, "kg");
  for (let target = 20; target <= 300; target += 3.25)
    for (const bar of [20, 15, 10, LB_BAR]) T("split", target, bar, KG_INV);

  for (const kg of [20, 1.25, 2.5 * KG_PER_LB, 20.41, lbToKg(45), 0, 25, 10.2, 15.88])
    for (const u of UNITS) T("plateDisplayValue", kg, u);

  const g = gen(20261220);
  const invs = [[25, 20, 15], [20, 15, 10, 5], [25, 10], [45, 25, 10, 5, 2.5], [1.25], [20, 15, 10, 2.5], KG_PLATES, LB_PLATES];
  for (let i = 0; i < 600; i++) {
    const unit = g.pick(UNITS);
    const list = g.pick(invs);
    const inv = unit === "lb" ? list.map(lbToKg) : list;
    const barTyped = unit === "lb" ? g.pick([45, 35, 15, 0, 75]) : g.pick([20, 15, 10, 0, 34]);
    const barKg = unit === "lb" ? lbToKg(barTyped) : barTyped;
    const target = g.rand() < 0.5
      ? (unit === "lb" ? padKg(g.int(0, 280) * 2.5) : g.int(0, 240) * 1.25)
      : dp(g.rand() * 300, 2);
    P("split", target, barKg, inv, g.rand() < 0.3 ? undefined : unit);
    P("plateDisplayValue", g.rand() < 0.5 ? dp(g.rand() * 50, 2) : lbToKg(g.int(1, 200) * 0.25), unit);
  }
}

// ---- corrections -------------------------------------------------------------

function correctionsCases(add: Add) {
  const M = "corrections";
  const old = {
    id: "00000000-0000-4000-8000-000000000001", session_id: "sess", exercise_id: "Barbell_Squat",
    prescription_id: "rx-1", set_index: 1, set_type: "working", load_kg: 100, reps: 5,
    performed_at: "2026-07-01T10:00:00.000Z", rest_seconds_actual: 120, load_entry: "total",
  };
  const next = (o: Record<string, unknown> = {}) =>
    ({ load_kg: 100, reps: 5, set_type: "working", load_entry: "total", rpe: null, ...o });
  const T = (...a: unknown[]) => add(M, "isNoopCorrection", "test", ...a);
  T(old, next({ load_entry: "per_side" }));
  T(old, next({ reps: 6 }));
  T(old, next({ set_type: "warmup" }));
  T(old, next({ load_kg: 97.5 }));
  T(old, next({ rpe: 8 }));
  T({ ...old, rpe: 8 }, next({ rpe: 8.5 }));
  T({ ...old, rpe: 8 }, next({ rpe: null }));
  T({ ...old, rpe: 8 }, next({ rpe: 8 }));
  T({ ...old, rpe: null }, next());
  T({ ...old, rpe: undefined }, next());
  T(old, next({ entered_load: 220.5, entered_unit: "lb" }));
  const g = gen(20261221);
  for (let i = 0; i < 400; i++) {
    const load = g.pick([0, 20, 60, 97.5, 100, 102.06]);
    const reps = g.int(0, 8);
    const type = g.pick(["working", "warmup", "backoff"]);
    const rpeOld = g.pick([undefined, null, 7, 8, 8.5]);
    const o: Record<string, unknown> = { ...old, load_kg: load, reps, set_type: type };
    if (rpeOld !== undefined || g.rand() < 0.5) o.rpe = rpeOld;
    else delete o.rpe;
    const n = next({
      load_kg: g.rand() < 0.7 ? load : g.pick([0, 20, 100, 102.06]),
      reps: g.rand() < 0.7 ? reps : g.int(0, 8),
      set_type: g.rand() < 0.8 ? type : g.pick(["working", "warmup"]),
      load_entry: g.pick(["total", "per_side", null]),
      rpe: g.rand() < 0.6 ? (rpeOld ?? null) : g.pick([null, 7, 8, 9]),
    });
    add(M, "isNoopCorrection", "property", o, n);
  }
}

// ---- sessionFocus ------------------------------------------------------------

function sessionFocusCases(add: Add) {
  const M = "sessionFocus";
  const m = (progress: number, target = 3, skipped = false) => ({ progress, target, skipped });
  const count = (progress: number, finished = false) => ({ progress, finished });
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);

  for (const [a, b, o] of [
    [m(0), m(0), undefined], [m(1), m(0), undefined], [m(1), m(1), undefined],
    [m(0, 3, true), m(0), undefined], [m(1), m(0, 3, true), undefined], [m(3), m(3), undefined],
    [m(0, 3, true), m(3), undefined], [m(0, 3, true), m(0, 3, true), undefined], [m(3, 3), m(3, 4), undefined],
    [m(2), m(3), undefined], [m(0), m(0), 1], [m(0), m(3), 1], [m(2, 0), m(2, 0), undefined],
  ] as const) {
    if (o === undefined) T("supersetRoundView", a, b);
    else T("supersetRoundView", a, b, o);
  }
  T("memberFinished", { progress: 9, target: 0, skipped: false });
  T("memberFinished", { progress: 0, target: 0, skipped: true });
  for (const [mine, partner] of [
    [{ progress: 0 }, count(0)], [{ progress: 0 }, count(1)], [{ progress: 1 }, count(1)],
    [{ progress: 2 }, count(3, true)], [{ progress: 0 }, null], [{ progress: 3 }, count(2, true)],
    [{ progress: 2 }, { progress: 3, finished: true, skipped: true }], [{ progress: 2 }, count(1)],
  ] as const) T("roundPlacement", mine, partner);
  T("circuitPlacement", { progress: 2 }, [count(3, true), count(2)]);
  T("circuitPlacement", { progress: 2 }, [count(3, true), count(1)]);
  T("circuitPlacement", { progress: 0 }, []);
  T("pinnedOverviewEntryKey", "a", null);
  T("pinnedOverviewEntryKey", "a", "b");
  T("pinnedOverviewEntryKey", null, null);
  for (const cur of ["focus", "overview"]) for (const nxt of ["focus", "overview"])
    for (const sel of [null, "x"]) for (const prior of [null, "y"]) T("transitionPresentation", cur, nxt, sel, prior);

  // exhaustive over a small grid: progress 0-4, target 0/3/4, skipped
  const members: { progress: number; target: number; skipped: boolean }[] = [];
  for (let p = 0; p <= 4; p++) for (const t of [0, 3, 4]) for (const s of [false, true]) members.push(m(p, t, s));
  for (const a of members) {
    add(M, "memberFinished", "property", a);
    for (const b of members) {
      add(M, "supersetRoundView", "property", a, b, null);
      add(M, "supersetRoundView", "property", a, b, 0);
      add(M, "supersetRoundView", "property", a, b, 1);
    }
  }
  const counts: Record<string, unknown>[] = [];
  for (let p = 0; p <= 4; p++) for (const f of [false, true]) for (const s of [undefined, false, true]) {
    const c: Record<string, unknown> = { progress: p, finished: f };
    if (s !== undefined) c.skipped = s;
    counts.push(c);
  }
  for (let mine = 0; mine <= 4; mine++) {
    add(M, "roundPlacement", "property", { progress: mine }, null);
    for (const c of counts) add(M, "roundPlacement", "property", { progress: mine }, c);
  }
  const g = gen(20261222);
  for (let i = 0; i < 400; i++) {
    const n = g.int(0, 4);
    const others = Array.from({ length: n }, () => g.pick(counts));
    add(M, "circuitPlacement", "property", { progress: g.int(0, 4) }, others);
  }
}

// ---- rpe, e1rm, format -------------------------------------------------------

function rpeCases(add: Add) {
  add("rpe", "constants", "test");
}

function e1rmCases(add: Add) {
  const M = "e1rm";
  for (const [l, r] of [[100, 5], [100, 1], [60, 8], [142.5, 3], [100, 30]]) add(M, "epleyE1rm", "test", l, r);
  for (const s of [
    { set_type: "working", reps: 5, load_kg: 100 }, { set_type: "working", reps: 1, load_kg: 100 },
    { set_type: "working", reps: 8, load_kg: 100 }, { set_type: "working", reps: 9, load_kg: 100 },
    { set_type: "working", reps: 0, load_kg: 100 }, { set_type: "warmup", reps: 5, load_kg: 100 },
    { set_type: "backoff", reps: 5, load_kg: 100 }, { set_type: "working", reps: 5, load_kg: 0 },
  ]) add(M, "qualifiesForE1rm", "test", s);
  for (const kg of SWEEP_KG) for (let reps = 1; reps <= 8; reps++) add(M, "epleyE1rm", "decimals-sweep", kg, reps);
  const g = gen(20261223);
  for (let i = 0; i < 400; i++) {
    add(M, "epleyE1rm", "property", dp(g.rand() * 300, 2), g.int(0, 12));
    add(M, "qualifiesForE1rm", "property", {
      set_type: g.pick(["working", "warmup", "backoff"]), reps: g.int(0, 12), load_kg: g.pick([0, 20, 102.06]),
    });
  }
}

function formatCases(add: Add) {
  const M = "format";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  T("formatAuthoredLoad", 99.79, "per_side", 110, "lb", "kg");
  T("formatAuthoredLoad", 99.79, "per_side", 110, "lb", "lb");
  T("formatAuthoredLoad", 102.06, "total", 225, "lb", "kg");
  T("formatAuthoredLoad", 102.06, "total", 225, "lb", "lb");
  T("formatAuthoredLoad", 60, null, null, null, "kg");
  T("formatAuthoredLoad", 60, undefined, undefined, undefined, "lb");
  T("formatStoredTwin", 102.06, "lb");
  T("formatStoredTwin", 100, "kg");
  T("formatPlate", 20, "lb");
  T("formatPlate", 1.25, "kg");
  T("formatPlate", 2.5 * KG_PER_LB, "lb");
  for (const row of SWEEP_ROWS) for (const u of UNITS)
    add(M, "formatAuthoredLoad", "decimals-sweep", row.load_kg, row.load_entry, row.entered_load, row.entered_unit, u);
  for (const kg of SWEEP_KG) for (const u of UNITS) add(M, "formatStoredTwin", "decimals-sweep", kg, u);
  for (const kg of [...KG_PLATES, 20, 15, 10, ...LB_PLATES.map(lbToKg), lbToKg(45), r2(lbToKg(45)), 34, r2(lbToKg(75))])
    for (const u of UNITS) add(M, "formatPlate", "decimals-sweep", kg, u);
  const g = gen(20261224);
  for (let i = 0; i < 300; i++) {
    const built = tryBuild(typedCase(g));
    if (built) add(M, "formatAuthoredLoad", "property", built.load_kg, built.load_entry, built.entered_load, built.entered_unit, g.pick(UNITS));
    add(M, "formatStoredTwin", "property", dp(g.rand() * 400, 2), g.pick(UNITS));
    add(M, "formatPlate", "property", g.rand() < 0.5 ? dp(g.rand() * 50, 2) : lbToKg(g.int(1, 200) * 0.25), g.pick(UNITS));
  }
}

// ---- sections ----------------------------------------------------------------
// A planned day's structure (ramp, superset, section). Rows carry only the
// fields the rules read, so a recorded entry or block is small.

function sectionsCases(add: Add) {
  const M = "sections";
  type Row = { id: string; exercise_id: string; section: string | null; superset_group: number | null };
  const row = (id: string, exercise_id: string, section: string | null = null, superset_group: number | null = null): Row =>
    ({ id, exercise_id, section, superset_group });
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  for (const s of [null, undefined, "", "   ", " Abs ", "Activations"]) T("normalizeSection", s);
  for (const s of [null, "Activations", "Warm-up", "warmup", "Prep", "Mobility drills", "Cool-down", "Stretch", "Finisher", "Abs", "Grip"])
    T("sectionRank", s);

  // the shapes sections.test.ts names: ramp + superset, interrupted section,
  // scattered superset, ranked parts, a ramp inside a superset
  const days: Row[][] = [
    [row("a", "squat"), row("b", "squat"), row("c", "squat"), row("d", "bench", null, 1), row("e", "row", null, 1), row("f", "curl")],
    [row("a", "squat"), row("b", "bench"), row("c", "squat")],
    [row("a", "bench", null, 1), row("b", "curl"), row("c", "row", null, 1)],
    [row("a", "bench", null, 1), row("b", "bench", null, 1), row("c", "row", null, 1)],
    [row("a", "squat", null, 1), row("b", "squat")],
    [row("a", "plank", "Abs"), row("b", "squat"), row("c", "crunch", "Abs")],
    [row("a", "stretch", "Cooldown"), row("b", "squat"), row("c", "band", "Activations"), row("d", "bench"), row("e", "grip", "Grip")],
    [row("a", "band", "Activations"), row("b", "hip", "Activations"), row("c", "squat"), row("d", "squat"), row("e", "bench", "Activations", 1), row("f", "row", "Activations", 1)],
    [row("a", "bench", null, 1), row("b", "row", null, 2), row("c", "curl", null, 1)],
    [row("a", "bench", null, 1)],
    [],
  ];
  const g = gen(20261207);
  const EX = ["squat", "bench", "row", "curl", "plank"];
  const SEC = [null, null, null, null, "Activations", "Abs", "Cooldown", "Grip", "  "];
  for (let i = 0; i < 48; i++) {
    const n = g.int(1, 7);
    const rows: Row[] = [];
    for (let j = 0; j < n; j++) {
      const prev = rows[j - 1];
      const repeat = prev !== undefined && g.rand() < 0.3;
      rows.push(row(
        String.fromCharCode(97 + j),
        repeat ? prev.exercise_id : g.pick(EX),
        repeat && g.rand() < 0.8 ? prev.section : g.pick(SEC),
        repeat && g.rand() < 0.8 ? prev.superset_group : g.rand() < 0.25 ? g.int(1, 2) : null,
      ));
    }
    days.push(rows);
  }
  days.forEach((rows, i) => {
    const tag = i < 11 ? "test" : "property";
    add(M, "supersetRunIssues", tag, rows);
    add(M, "planEntries", tag, rows);
    add(M, "planBlocks", tag, rows);
    add(M, "canonicalRowIds", tag, rows);
    const blocks = planBlocks(rows as never);
    for (const r of rows) add(M, "sectionUnit", tag, rows, r.id);
    add(M, "sectionUnit", tag, rows, "nope");
    for (const b of blocks) {
      add(M, "blockBand", tag, blocks, b.key);
      for (const dir of [-1, 1]) add(M, "moveBlock", tag, blocks, b.key, dir);
      for (const e of b.entries) {
        add(M, "entryBand", tag, blocks, e.key);
        for (const dir of [-1, 1]) add(M, "moveEntry", tag, blocks, e.key, dir);
      }
    }
    add(M, "entryBand", tag, blocks, "nope");
    add(M, "blockBand", tag, blocks, "nope");
    add(M, "moveEntry", tag, blocks, "nope", 1);
  });
}

// ---- loadStyle ------------------------------------------------------------------
// Plates or pin stack (loadStyle.test.ts): equipment x name, the override.

function loadStyleCases(add: Add) {
  const M = "loadStyle";
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const named: [string | null, string][] = [
    ["barbell", "Back Squat"], ["barbell", "Barbell Hack Squat"], ["machine", "Leg Press"],
    ["machine", "Narrow Stance Leg Press"], ["machine", "Hack Squat"], ["machine", "Narrow Stance Hack Squats"],
    ["machine", "Smith Machine Bench Press"], ["machine", "Smith Machine Squat"], ["machine", "Leg Extensions"],
    ["machine", "Single-Leg Leg Extension"], ["cable", "Seated Cable Rows"], ["cable", "Wide-Grip Lat Pulldown"],
    ["dumbbell", "Dumbbell Bench Press"], ["kettlebells", "Kettlebell Swing"], ["body only", "Push-Up"],
    [null, "Something Custom"], ["cable", "Seated Cable Row"], ["dumbbell", "Dumbbell Row"],
    ["machine", "Chest Press Machine"], ["machine", "Seated Calf Raise"], ["machine", "Shoulder Press Machine"],
    ["machine", "Plate-Loaded Row"], ["machine", "Plate Loaded Chest Press"], ["cable", "Face Pull"],
    ["machine", "Lat Pulldown"], ["cables", "Cable Crossover"], ["Machine", "LEG PRESS"], ["MACHINE", "legpress"],
    ["machine", "Sissy-Hack Squat"], ["machine", "Leg_Press"], ["machine", "Leg Pressing"], ["machine", "Ä Leg Press"],
    ["machinery", "Leg Press"], ["  machine", "Leg Press"], ["", "Leg Press"], [undefined as never, "Leg Press"],
  ];
  for (const [eq, name] of named) {
    T("offersLoadStyle", eq, name);
    T("defaultLoadStyle", eq, name);
    for (const o of [undefined, "plates", "stack"]) {
      T("resolveLoadStyle", o, eq, name);
      T("offersLoadStyleSwitch", eq, name, o);
    }
  }
  const g = gen(20261208);
  const EQ = ["machine", "cable", "barbell", "dumbbell", "Machine", "cables", "body only", null, "machine-plate"];
  const WORDS = ["leg", "press", "hack", "squat", "smith", "machine", "chest", "shoulder", "calf", "raise",
    "plate", "loaded", "plate-loaded", "row", "pulldown", "Leg", "PRESS", "x", "1", "_"];
  for (let i = 0; i < 200; i++) {
    const n = g.int(1, 4);
    const sep = g.pick([" ", "-", "", "_"]);
    const name = Array.from({ length: n }, () => g.pick(WORDS)).join(sep);
    const eq = g.pick(EQ);
    const o = g.pick([undefined, "plates", "stack"]);
    add(M, "offersLoadStyle", "property", eq, name);
    add(M, "defaultLoadStyle", "property", eq, name);
    add(M, "resolveLoadStyle", "property", o, eq, name);
    add(M, "offersLoadStyleSwitch", "property", eq, name, o);
  }
}

// ---- entries --------------------------------------------------------------------
// A session's exercises and their sets (entries.test.ts). Prescription rows
// carry only what the rules read plus a marker field they never read, so a
// round-trip that drops or invents a key is caught; sets likewise.

function entriesCases(add: Add) {
  const M = "entries";
  type Row = {
    id: string; exercise_id: string; exercise_name: string; sets: number;
    superset_group: number | null; set_type?: string; section?: string | null; position: number;
  };
  type SetRow = { id: string; exercise_id: string; prescription_id: string | null; set_type: string };
  let rxSeq = 0;
  const rx = (over: Partial<Row>): Row => {
    rxSeq += 1;
    return { id: `rx${rxSeq}`, exercise_id: "squat", exercise_name: "Back Squat", sets: 3, superset_group: null,
      position: rxSeq, ...over };
  };
  let setSeq = 0;
  const set = (over: Partial<SetRow>): SetRow => {
    setSeq += 1;
    return { id: `s${setSeq}`, exercise_id: "squat", prescription_id: null, set_type: "working", ...over };
  };
  type Entry = { key: string; exercise_id: string; name: string; brackets: Row[]; substitutedFor?: { exercise_id: string; name: string } };
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);

  for (const id of [null, undefined, "", "local:", "local:curl:0", "rx1", "LOCAL:x", " local:x"]) T("isLocalBracket", id);
  for (const g of [1, 2, 3, 4, 26]) T("supersetLetter", g);

  // the days entries.test.ts names
  const days: { rx: Row[]; extras: unknown[]; sets: SetRow[]; exercises: { id: string; name: string }[]; subs: Record<string, unknown> }[] = [];
  const ramp = [rx({ sets: 1 }), rx({ sets: 1 }), rx({ sets: 3 })];
  days.push({ rx: ramp, extras: [], sets: [set({ prescription_id: ramp[0].id }), set({})], exercises: [], subs: {} });
  const ss = [rx({ exercise_id: "bench", exercise_name: "Bench", superset_group: 1 }), rx({ exercise_id: "row", exercise_name: "Row", superset_group: 1 }),
    rx({ exercise_id: "bench", exercise_name: "Bench", superset_group: 1 }), rx({ exercise_id: "bench", exercise_name: "Bench" })];
  days.push({ rx: ss, extras: [], sets: [set({ exercise_id: "bench", prescription_id: ss[0].id }), set({ exercise_id: "row", prescription_id: "gone" })], exercises: [{ id: "row", name: "Row" }], subs: {} });
  const mixed = [rx({ sets: 1, set_type: "warmup" }), rx({ sets: 3, set_type: "working" })];
  days.push({ rx: mixed, extras: [], sets: [set({ prescription_id: mixed[0].id, set_type: "warmup" }), set({ prescription_id: mixed[1].id })], exercises: [], subs: {} });
  const onlyWarm = [rx({ sets: 2, set_type: "warmup" })];
  days.push({ rx: onlyWarm, extras: [], sets: [set({ prescription_id: onlyWarm[0].id, set_type: "warmup" })], exercises: [], subs: {} });
  const repeat = [rx({}), rx({ exercise_id: "bench", exercise_name: "Bench" }), rx({})];
  days.push({ rx: repeat, extras: [], sets: [set({}), set({ prescription_id: repeat[2].id }), set({ exercise_id: "lost_exercise" })], exercises: [], subs: {} });
  days.push({ rx: [], extras: [{ exercise_id: "curl", name: "Hammer Curl" }], sets: [set({ exercise_id: "curl" })], exercises: [{ id: "curl", name: "Hammer Curl" }], subs: {} });
  days.push({
    rx: [],
    extras: [{ exercise_id: "curl", name: "Hammer Curl", scheme: [
      { sets: 1, reps_min: 12, reps_max: 12, load_kg: 10, set_type: "warmup", rest_seconds: 60 },
      { sets: 3, reps_min: 8, reps_max: 8, load_kg: 20, set_type: "working", rest_seconds: 90 },
    ] }, { exercise_id: "mob", name: "Hip Flow", scheme: [
      { sets: 2, reps_min: 10, reps_max: 10, load_kg: null, set_type: "working", rest_seconds: 30, superset_group: 2, section: "Activations", tracking: "done" },
      { sets: 1, reps_min: 1, reps_max: 1, load_kg: null, set_type: "working", rest_seconds: 0, superset_group: 0, section: null },
    ] }],
    sets: [set({ exercise_id: "curl", set_type: "warmup" }), set({ exercise_id: "curl" }), set({ exercise_id: "mob" })],
    exercises: [], subs: {},
  });
  const cable = rx({ exercise_id: "cable_tricep", exercise_name: "Cable Tricep Extension" });
  const swap = { exercise_id: "db_overhead", name: "DB Overhead Extension", planned_exercise_id: "cable_tricep", planned_name: "Cable Tricep Extension" };
  days.push({ rx: [cable], extras: [{ exercise_id: "db_overhead", name: "DB Overhead Extension" }],
    sets: [set({ exercise_id: "db_overhead", prescription_id: cable.id }), set({ exercise_id: "cable_tricep" }), set({ exercise_id: "db_overhead" })],
    exercises: [], subs: { [cable.id]: swap } });
  const stale = rx({ exercise_id: "bench", exercise_name: "Bench" });
  days.push({ rx: [stale], extras: [], sets: [], exercises: [], subs: { [stale.id]: swap, nope: swap } });
  const same = rx({ exercise_id: "cable_tricep", exercise_name: "Cable Tricep Extension" });
  days.push({ rx: [same], extras: [], sets: [], exercises: [], subs: { [same.id]: { ...swap, exercise_id: "cable_tricep" } } });
  days.push({ rx: [], extras: [], sets: [set({ exercise_id: "farmer_walk" }), set({ exercise_id: "farmer_walk" }), set({ exercise_id: "sled" })], exercises: [{ id: "sled", name: "Sled Push" }], subs: {} });
  days.push({ rx: [], extras: [], sets: [], exercises: [], subs: {} });

  const TESTS = days.length;
  const g = gen(20261209);
  const EX = ["squat", "bench", "row", "curl", "plank"];
  for (let i = 0; i < 40; i++) {
    const rows: Row[] = [];
    for (let j = 0, n = g.int(0, 6); j < n; j++) {
      const prev = rows[j - 1];
      const again = prev !== undefined && g.rand() < 0.35;
      rows.push(rx({
        exercise_id: again ? prev.exercise_id : g.pick(EX),
        exercise_name: "Name",
        sets: g.int(0, 4),
        superset_group: again && g.rand() < 0.8 ? prev.superset_group : g.rand() < 0.3 ? g.int(1, 2) : null,
        set_type: g.pick([undefined, "working", "warmup", "backoff"]) as string,
      }));
    }
    const extras = g.rand() < 0.4 ? [{ exercise_id: g.pick(EX), name: "Extra", scheme: g.rand() < 0.5 ? undefined
      : [{ sets: g.int(1, 3), reps_min: 5, reps_max: 8, load_kg: g.rand() < 0.5 ? null : 20, set_type: g.pick(["warmup", "working"]), rest_seconds: 60, superset_group: g.pick([undefined, 0, 1]) }] }] : [];
    const sets: SetRow[] = [];
    for (let j = 0, n = g.int(0, 6); j < n; j++) {
      const r = rows.length > 0 && g.rand() < 0.6 ? g.pick(rows) : null;
      sets.push(set({
        exercise_id: r ? (g.rand() < 0.9 ? r.exercise_id : g.pick(EX)) : g.pick(EX),
        prescription_id: r ? r.id : g.pick([null, "gone"]),
        set_type: g.pick(["working", "warmup"]),
      }));
    }
    const subs: Record<string, unknown> = {};
    if (rows.length > 0 && g.rand() < 0.3) {
      const r = g.pick(rows);
      subs[r.id] = { exercise_id: g.pick(EX), name: "Swapped", planned_exercise_id: g.rand() < 0.8 ? r.exercise_id : "other", planned_name: "Planned" };
    }
    days.push({ rx: rows, extras, sets, exercises: [{ id: "curl", name: "Curl" }], subs });
  }

  days.forEach((d, i) => {
    const tag = i < TESTS ? "test" : "property";
    add(M, "groupRamps", tag, d.rx);
    for (const r of d.rx) add(M, "bracketKind", tag, r);
    add(M, "buildEntries", tag, d.rx, d.extras, d.sets, d.exercises, d.subs);
    const entries = buildEntries(d.rx as never, d.extras as never, d.sets as never, d.exercises, d.subs as never) as unknown as Entry[];
    const known = d.rx.map((r) => r.id);
    for (const s of d.sets) add(M, "isOrphanSet", tag, s, known);
    const done: string[] = [];
    entries.forEach((e, k) => {
      add(M, "plannedExerciseId", tag, e);
      add(M, "workingSets", tag, e);
      add(M, "warmupSets", tag, e);
      add(M, "targetSets", tag, e);
      add(M, "setsForEntry", tag, e, d.sets, d.rx, known);
      const own = setsForEntry(e as never, d.sets as never, d.rx as never, new Set(known));
      add(M, "progressSets", tag, e, own);
      add(M, "entryMet", tag, e, own);
      add(M, "entryMet", tag, e, []);
      for (const n of [0, 1, 2, 3, 5]) {
        add(M, "bracketFor", tag, e, n);
        add(M, "bracketFor", tag, e, n, "warmup");
      }
      if (k % 2 === 1) done.push(e.key);
    });
    add(M, "supersetInfo", tag, entries);
    for (const e of entries) {
      add(M, "supersetPartner", tag, entries, e.key, []);
      add(M, "supersetPartner", tag, entries, e.key, done);
    }
    add(M, "supersetPartner", tag, entries, null, []);
    add(M, "supersetPartner", tag, entries, "nope", []);
  });
}

// ---- sessionOrder ---------------------------------------------------------------
// Today's order: whole blocks move, separate runs never join (sessionOrder.test.ts).

function sessionOrderCases(add: Add) {
  const M = "sessionOrder";
  type Entry = { key: string; exercise_id: string; name: string; brackets: Record<string, unknown>[] };
  const entry = (key: string, o: { section?: string | null; superset?: number; exercise?: string; ramp?: (string | null)[] } = {}): Entry => ({
    key,
    exercise_id: o.exercise ?? key,
    name: key,
    brackets: o.ramp ? o.ramp.map((section, i) => ({ id: `${key}-${i}`, section, superset_group: o.superset ?? null }))
      : o.section !== undefined || o.superset !== undefined ? [{ section: o.section ?? null, superset_group: o.superset ?? null }] : [],
  });
  const days: Entry[][] = [
    [entry("a"), entry("b"), entry("c")],
    [entry("ramp", { ramp: [null, null] }), entry("a1", { superset: 1 }), entry("a2", { superset: 1 }), entry("a3", { superset: 1 }), entry("solo")],
    [entry("warm-1", { section: "Warmup" }), entry("warm-2", { section: "Warmup", superset: 1 }), entry("warm-3", { section: "Warmup", superset: 1 }),
      entry("main"), entry("late-a1", { superset: 1 }), entry("late-a2", { superset: 1 }), entry("finish", { section: "Finisher" })],
    [entry("abs-1", { section: "Abs" }), entry("squat"), entry("abs-2", { section: "Abs" })],
    [entry("a1", { superset: 1 }), entry("a2", { superset: 1 }), entry("middle"), entry("a3", { superset: 1 }), entry("a4", { superset: 1 })],
    [entry("lead"), entry("pair-1", { superset: 1 }), entry("pair-2", { superset: 1 }), entry("section-1", { section: "Cooldown" }),
      entry("section-2", { section: "Cooldown" }), entry("tail")],
    [entry("warm-a", { section: "Warmup", superset: 1 }), entry("warm-b", { section: "Warmup", superset: 1 }), entry("warm-tail", { section: "Warmup" }),
      entry("main-a", { section: "Main", superset: 1 }), entry("main-b", { section: "Main", superset: 1 }), entry("main-tail", { section: "Main" }), entry("end")],
    [entry("x", { ramp: ["Abs", null] }), entry("y")],
    [entry("p", { section: "" }), entry("q", { section: "Grip" }), entry("r", { section: "Grip" }), entry("s")],
    [entry("only")],
    [],
  ];
  const TESTS = days.length;
  const g = gen(20261210);
  const SEC = [null, null, null, "Abs", "Warmup", "Grip", ""];
  for (let i = 0; i < 40; i++) {
    const out: Entry[] = [];
    for (let j = 0, n = g.int(1, 7); j < n; j++) {
      const prev = out[j - 1];
      const keep = prev !== undefined && g.rand() < 0.5;
      const prevB = prev?.brackets[0];
      out.push(entry(`e${j}`, {
        section: keep && prevB ? (prevB.section as string | null) : g.pick(SEC),
        superset: keep && prevB && typeof prevB.superset_group === "number" && g.rand() < 0.7 ? (prevB.superset_group as number)
          : g.rand() < 0.3 ? g.int(1, 2) : undefined,
      }));
    }
    days.push(out);
  }
  days.forEach((entries, i) => {
    const tag = i < TESTS ? "test" : "property";
    const keys = entries.map((e) => e.key);
    const rev = [...keys].reverse();
    const savedSets = [keys, rev, ["missing", ...rev.slice(0, 2), rev[0] ?? "x"], []];
    for (const saved of savedSets) add(M, "reconcileEntryOrder", tag, entries, saved);
    for (const current of [undefined, rev]) {
      add(M, "orderedEntryBlocks", tag, entries, current);
      for (const k of [...keys, "nope"]) {
        add(M, "sessionEntryMoveIndex", tag, entries, k, "up", current);
        add(M, "sessionEntryMoveIndex", tag, entries, k, "down", current);
        for (const to of [-1, 0, 1, 2, 3.7, keys.length, keys.length + 2]) add(M, "moveSessionEntry", tag, entries, k, to, current);
      }
    }
    const blocks = orderedEntryBlocks(entries as never);
    for (let from = -1; from <= blocks.length; from++)
      for (let to = -1; to <= blocks.length + 1; to++) add(M, "blockMoveIndex", tag, blocks, from, to);
  });
}

// ---- setReceipt -----------------------------------------------------------------
// What a set's receipt may claim (setReceipt.test.ts), over a pool of queued
// writes: set and void inserts, held, dead, other owners, correction links.

function setReceiptCases(add: Add) {
  const M = "setReceipt";
  const owner = "alice";
  const orig = "set-original";
  const repl = "set-replacement";
  type E = Record<string, unknown>;
  const entry = (table: "sets" | "set_voids", id: string, state = "waiting", user_id: string | null | undefined = owner,
    link?: { original_id: string; replacement_id: string }): E => {
    const e: E = {
      op: table === "sets" ? { kind: "insert", table, payload: { id } } : { kind: "insert", table, payload: { set_id: id } },
      state,
      last_error: state === "dead" ? "permission denied" : null,
    };
    if (user_id !== undefined) e.user_id = user_id;
    if (link) e.correction_link = link;
    return e;
  };
  const held = (link?: { original_id: string; replacement_id: string }): E =>
    link ? { op: null, state: "held", user_id: "bob", last_error: null, correction_link: link } : { op: null, state: "held", user_id: "bob", last_error: null };
  const link = { original_id: orig, replacement_id: repl };
  const pool: E[] = [
    entry("sets", repl), entry("sets", repl, "dead"), entry("sets", repl, "held"), entry("sets", repl, "waiting", null),
    entry("sets", repl, "waiting", undefined), entry("sets", repl, "waiting", "bob"),
    entry("set_voids", orig), entry("set_voids", orig, "dead"), entry("set_voids", orig, "waiting", "bob"),
    entry("set_voids", repl), entry("set_voids", repl, "dead"),
    entry("set_voids", orig, "waiting", owner, link), entry("set_voids", orig, "waiting", "bob", link),
    entry("set_voids", orig, "dead", owner, link), held(), held(link),
    { op: { kind: "update", table: "sessions", id: "x", patch: {} }, state: "waiting", user_id: owner, last_error: null },
    { ...entry("set_voids", orig, "dead"), last_error: "" },
    { ...entry("set_voids", orig, "dead"), last_error: null },
  ];
  const T = (fn: string, ...a: unknown[]) => add(M, fn, "test", ...a);
  const base = { setId: repl, ownerId: owner, serverSetIds: [] as string[], serverVoidIds: [] as string[], entries: [] as E[] };
  T("projectSetReceipt", { ...base, entries: [entry("sets", repl)] });
  T("projectSetReceipt", { ...base, serverSetIds: [repl] });
  T("projectSetReceipt", { ...base, serverSetIds: [orig] });
  T("projectSetReceipt", { ...base, entries: [entry("sets", repl, "waiting", null)] });
  T("projectSetReceipt", { ...base, correctionOf: orig, serverSetIds: [repl], serverVoidIds: [orig] });
  T("projectSetReceipt", { ...base, correctionOf: orig, serverSetIds: [repl], entries: [entry("set_voids", orig, "dead")] });
  T("projectSetReceipt", { ...base, correctionOf: orig, entries: [entry("sets", repl), entry("set_voids", orig)] });
  T("projectSetReceipt", { ...base, correctionOf: orig });
  T("projectSetReceipt", { ...base, entries: [entry("set_voids", orig, "waiting", owner, link)], serverSetIds: [repl] });
  T("projectSetReceipt", { ...base, entries: [entry("set_voids", orig, "waiting", "bob", link)] });
  T("projectSetReceipt", { ...base, setId: orig, serverVoidIds: [orig], serverSetIds: [orig] });
  T("projectSetReceipt", { ...base, setId: orig, serverVoidIds: [orig] });

  const g = gen(20261211);
  const IDS = [repl, orig, "other"];
  for (let i = 0; i < 400; i++) {
    const entries = Array.from({ length: g.int(0, 4) }, () => g.pick(pool));
    const input: Record<string, unknown> = {
      setId: g.rand() < 0.8 ? repl : orig,
      ownerId: g.rand() < 0.9 ? owner : "bob",
      serverSetIds: IDS.filter(() => g.rand() < 0.4),
      serverVoidIds: IDS.filter(() => g.rand() < 0.4),
      entries,
    };
    const c = g.rand();
    if (c < 0.4) input.correctionOf = orig;
    else if (c < 0.45) input.correctionOf = null;
    add(M, "projectSetReceipt", "property", input);
    add(M, "setQueueHeld", "property", entries, input.setId, input.correctionOf ?? undefined);
  }
  for (const entries of [[held(link)], [held()], [entry("sets", repl, "held")], [entry("set_voids", orig, "held")], []]) {
    for (const c of [undefined, orig]) T("setQueueHeld", entries, repl, c);
  }
  for (const state of ["local", "synced", "review"]) {
    const receipt = state === "review" ? { state, reason: "x" } : { state };
    T("correctionWaiting", receipt, { [repl]: orig }, repl);
    T("correctionWaiting", receipt, { [repl]: orig }, orig);
    T("correctionWaiting", receipt, {}, repl);
  }
}

// ---- settings ----------------------------------------------------------------

/** The keys both apps keep per device. Not here: the synced exercise prefs
 *  (`exercisePrefs`, `exercisePrefsSync`) and the PWA's own screen furniture
 *  (`bugButtonPos`, `firstRunDismissed`). */
function settingsCases(add: Add) {
  const M = "settings";
  const T = (key: string, ...stored: unknown[]) => add(M, "read", "test", key, ...stored);
  const LISTS = ["plates", "bars"];
  const LOADS = ["bar", "loadStepCoarse", "loadStepFine", "fallbackLoad"];
  const WHOLE = ["fallbackReps", "defaultRest", "weekStartsOn"];
  const FLAGS = ["autoStartRest", "restSound"];
  const CHOICES = ["unit", "appearance"];
  const ALL = [...LISTS, ...LOADS, ...WHOLE, ...FLAGS, ...CHOICES];

  const wrong = [null, true, false, 0, 1, "", "kg", "true", [], [1], {}, { kg: null, lb: null }, { kg: "20" }];
  for (const key of ALL) {
    T(key);
    for (const raw of wrong) T(key, raw);
  }
  for (const u of ["kg", "lb", "KG", "stone"]) T("unit", u);
  for (const a of ["light", "dark", "system", "Dark", "auto"]) T("appearance", a);

  const lists: unknown[] = [
    [], [20], [10, 20, 15], [20, 20, 20.0000001], [20, 20.00001], [-5, 0, 1e-7, 1e-6, 5], [100, 100.01, 500, 500.01],
    ["20", 10], [null, 2.5], [45 * KG_PER_LB, 20.41], "25", null, { 0: 25 },
  ];
  for (const key of LISTS) {
    for (const kg of lists) {
      T(key, { kg });
      T(key, { kg, lb: [35 * KG_PER_LB] });
      T(key, { kg: [25, 5], lb: kg });
    }
  }
  const loads: unknown[] = [0, 1e-7, 1e-6, 0.05, 2.5, 20, 45 * KG_PER_LB, 99.99, 100, 100.01, 500, 500.1, 999, 999.5, -1, "20", null];
  for (const key of LOADS) {
    for (const kg of loads) {
      T(key, { kg });
      T(key, { kg, lb: 10 * KG_PER_LB });
      T(key, { lb: kg });
    }
  }
  for (const key of WHOLE)
    for (const n of [-1, 0, 0.4, 0.6, 1, 1.5, 2.5, 3, 5.5, 6, 6.2, 7, 45, 99.5, 100, 100.4, 119.5, 3599.5, 3600, 3600.1, "90"])
      T(key, n);

  const g = gen(20261225);
  for (let i = 0; i < 300; i++) {
    const list = () => Array.from({ length: g.int(0, 8) }, () =>
      g.rand() < 0.5 ? g.pick(KG_PLATES_SMALL) : g.rand() < 0.7 ? lbToKg(g.pick(LB_PLATES_SMALL)) : dp(g.rand() * 600 - 20, g.int(0, 4)));
    add(M, "read", "property", g.pick(LISTS), { kg: list(), lb: list() });
    const load = () => (g.rand() < 0.1 ? null : dp(g.rand() * 1100 - 20, g.int(0, 4)));
    add(M, "read", "property", g.pick(LOADS), { kg: load(), lb: load() });
  }
}

// ---- fuzzy -------------------------------------------------------------------

function fuzzyCases(add: Add) {
  const M = "fuzzy";
  const names = [
    "Barbell Squat", "Romanian Deadlift", "Barbell Bulgarian Split Squat", "Barbell Bench Press - Medium Grip",
    "Press", "Leg Press", "Side Lateral Raise", "Dumbbell Lateral Raise", "Half-Kneeling Cable Row", "Curl", "Crunch",
    "Pull-Up", "Pullups", "90/90 Hamstring", "Clean and Jerk", "Farmer's Walk", "Élévation Latérale", "深蹲", "T-Bar Row", "Dips",
  ];
  const queries = [
    "", " ", "rdl", "RDL", "bulg split", "split bulg", "bench pres", "bech press", "benhc", "press", " press ", "curl", "crl",
    "pull up", "pullup", "pull-up", "pullups", "bbs", "bbss", "lat raise", "latral", "db row", "row", "90", "90/90", "farmers",
    "farmer's", "élév", "ELEV", "深蹲", "深", "🔥", "???", "-", "t-bar", "tbar", "squats", "squatt", "sqaut", "dip", "dips", "dipss",
    "clean jerk", "jerk and", "xyz", "a", "b", "medium grip bench", "\uFEFFcurl", "curl\n", "cu rl", "barbell squat",
    "barbell squat rack", "hamstrng", "deadlfit", "deadlifts",
  ];
  for (const q of queries) {
    for (const name of names) add(M, "score", "test", name, q);
    add(M, "rank", "test", names, q);
  }
  add(M, "rank", "test", [], "squat");
  add(M, "rank", "test", ["Row", "row", "ROW"], "row");

  // Real names with a letter dropped, doubled, swapped or changed, or cut short.
  const g = gen(20261226);
  for (let i = 0; i < 400; i++) {
    const words = g.pick(names).split(" ");
    const from = g.int(0, words.length - 1);
    let q = words.slice(from, from + g.int(1, 2)).join(" ");
    for (let edits = g.int(0, 2); edits > 0 && q.length > 1; edits--) {
      const at = g.int(0, q.length - 2);
      const c = q[at]!;
      q = g.pick([
        q.slice(0, at) + q.slice(at + 1),
        q.slice(0, at) + c + q.slice(at),
        q.slice(0, at) + q[at + 1]! + c + q.slice(at + 2),
        q.slice(0, at) + "e" + q.slice(at + 1),
        q.slice(0, at + 1),
      ]);
    }
    add(M, "score", "property", g.pick(names), q);
    add(M, "rank", "property", names, q);
  }
}
