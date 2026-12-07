import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  entryRole,
  entrySeconds,
  proposeTrim,
  TRIM_ESTIMATE,
  trimEntries,
  type TrimRow,
} from "./trimSession";

const row = (
  position: number,
  exercise_id: string,
  role: TrimRow["role"],
  extra: Partial<TrimRow> = {},
): TrimRow => ({
  exercise_id,
  exercise_name: exercise_id,
  position,
  sets: 3,
  rest_seconds: 120,
  set_type: "working",
  tracking: "reps",
  superset_group: null,
  section: null,
  role,
  ...extra,
});

// 3 x (40 work + 120 rest) + 60 setup = 540 s = 9 min per plain entry.
const DAY = [
  row(0, "Squat", "primary"),
  row(1, "RDL", "accessory"),
  row(2, "Copenhagen", "prehab"),
  row(3, "Curl", "optional"),
  row(4, "Calf", null),
];
const first = (xs: { exercise_ids: string[] }[]) => xs.map((x) => x.exercise_ids[0]);

describe("trimSession", () => {
  it("the MCP copy is byte-identical to this module", () => {
    const pwa = readFileSync(new URL("./trimSession.ts", import.meta.url), "utf8");
    const mcp = readFileSync(
      new URL("../../../supabase/functions/mcp-server/lib/trimSession.ts", import.meta.url),
      "utf8",
    );
    expect(mcp, "copy pwa/src/lib/trimSession.ts over the MCP lib copy").toBe(pwa);
  });

  it("drops nothing when the day already fits", () => {
    const p = proposeTrim(DAY, 60);
    expect([p.estimated_minutes, p.drop, p.fits]).toEqual([45, [], true]);
    expect(p.keep).toHaveLength(5);
  });

  it("drops optional, then prehab, then accessory, and stops as soon as it fits", () => {
    expect(first(proposeTrim(DAY, 40).drop)).toEqual(["Curl"]);
    expect(first(proposeTrim(DAY, 30).drop)).toEqual(["Curl", "Copenhagen"]);
    expect(first(proposeTrim(DAY, 20).drop)).toEqual(["Curl", "Copenhagen", "RDL"]);
  });

  it("never drops primary or unspecified work, and says when that still runs long", () => {
    const p = proposeTrim(DAY, 5);
    expect(first(p.keep)).toEqual(["Squat", "Calf"]);
    expect([p.fits, p.minutes_after_trim, p.shortfall_minutes, p.unspecified_kept]).toEqual([false, 18, 13, 1]);
  });

  it("within one role, the entry latest in the day goes first", () => {
    const rows = [row(0, "A", "accessory"), row(1, "B", "accessory"), row(2, "C", "accessory")];
    expect(first(proposeTrim(rows, 20).drop)).toEqual(["C"]);
  });

  it("keepPrehab skips prehab and moves on to accessory", () => {
    expect(first(proposeTrim(DAY, 30, { keepPrehab: true }).drop)).toEqual(["Curl", "RDL"]);
  });

  it("a ramp and a superset are each ONE entry and go or stay whole", () => {
    const rows = [
      row(0, "Fly", "optional", { set_type: "warmup", sets: 1, rest_seconds: null }),
      row(1, "Fly", "optional"),
      row(2, "Bench", "primary", { superset_group: 1 }),
      row(3, "Row", "optional", { superset_group: 1 }),
      row(4, "Dip", "optional", { superset_group: 2 }),
      row(5, "Pushdown", "optional", { superset_group: 2 }),
    ];
    expect(trimEntries(rows).map((e) => e.map((r) => r.exercise_id))).toEqual([
      ["Fly", "Fly"],
      ["Bench", "Row"],
      ["Dip", "Pushdown"],
    ]);
    const p = proposeTrim(rows, 1);
    expect(p.drop.map((d) => [d.exercise_ids, d.superset])).toEqual([
      [["Dip", "Pushdown"], true],
      [["Fly"], false],
    ]);
    expect(p.keep.map((d) => [d.exercise_ids, d.role])).toEqual([[["Bench", "Row"], "primary"]]);
  });

  it("an entry's role is its most protected row; one unspecified row protects it all", () => {
    expect(entryRole([row(0, "A", "optional"), row(1, "B", "accessory")])).toBe("accessory");
    expect(entryRole([row(0, "A", "optional"), row(1, "B", null)])).toBeNull();
    expect(entryRole([row(0, "A", "prehab"), row(1, "B", "primary")])).toBe("primary");
  });

  it("estimates: defaults when rest is unset, one rest per superset round, ticks and holds", () => {
    const E = TRIM_ESTIMATE;
    expect(entrySeconds([row(0, "A", null, { rest_seconds: null })])).toBe(
      E.setup_seconds_per_entry + 3 * (E.work_seconds_reps + E.default_rest_seconds_working),
    );
    expect(entrySeconds([row(0, "A", null, { tracking: "done", rest_seconds: 0 })])).toBe(
      E.setup_seconds_per_entry + 3 * E.work_seconds_done,
    );
    expect(entrySeconds([row(0, "A", null, { tracking: "time", rest_seconds: 30 })])).toBe(
      E.setup_seconds_per_entry + 3 * (E.work_seconds_time + 30),
    );
    // Superset: 6 sets of work, 3 rounds of the longest member rest.
    expect(
      entrySeconds([
        row(0, "A", null, { superset_group: 1, rest_seconds: 60 }),
        row(1, "B", null, { superset_group: 1, rest_seconds: 90 }),
      ]),
    ).toBe(E.setup_seconds_per_entry + 6 * E.work_seconds_reps + 3 * 90);
  });

  it("is pure: the input is not reordered or mutated", () => {
    const rows = [row(1, "B", "optional"), row(0, "A", "primary")];
    const before = JSON.stringify(rows);
    proposeTrim(rows, 1);
    expect(JSON.stringify(rows)).toBe(before);
  });
});
