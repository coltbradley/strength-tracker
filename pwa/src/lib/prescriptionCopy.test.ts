import { describe, expect, it } from "vitest";
import { copyPrescriptionRow, PRESCRIPTION_COPY_COLUMNS } from "./prescriptionCopy";

const src = {
  exercise_id: "Barbell_Squat",
  position: 0,
  sets: 3,
  reps_min: 5,
  reps_max: 5,
  load_kg: 100,
  load_pct_tm: null,
  rest_seconds: null,
  notes: null,
};
const ids = { id: "rx-1", planned_workout_id: "pw-1" };

describe("copyPrescriptionRow", () => {
  it("reads role with every other copied column", () => {
    expect(PRESCRIPTION_COPY_COLUMNS.split(",")).toContain("role");
  });

  it("carries role across a copy, and writes null (unspecified) when absent", () => {
    expect(copyPrescriptionRow({ ...src, role: "prehab" }, ids).role).toBe("prehab");
    expect(copyPrescriptionRow(src, ids).role).toBeNull();
  });

  it("carries the coach's target_rpe across a copy, and a null stays null (#143)", () => {
    expect(PRESCRIPTION_COPY_COLUMNS.split(",")).toContain("target_rpe");
    expect(copyPrescriptionRow({ ...src, target_rpe: 8 }, ids).target_rpe).toBe(8);
    expect(copyPrescriptionRow({ ...src, target_rpe: null }, ids).target_rpe).toBeNull();
    expect(copyPrescriptionRow(src, ids).target_rpe).toBeNull();
  });

  it("emits the same keys on every row, so a bulk insert never NULLs a column", () => {
    const rows = [
      copyPrescriptionRow({ ...src, role: "primary", set_type: "warmup", target_rpe: 7.5 }, ids),
      copyPrescriptionRow(src, ids),
    ];
    expect(Object.keys(rows[0]!).sort()).toEqual(Object.keys(rows[1]!).sort());
    expect(Object.values(rows[1]!).includes(undefined)).toBe(false);
  });
});
