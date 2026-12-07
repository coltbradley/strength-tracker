// Epley e1RM, mirroring the SQL view v_e1rm exactly:
//   round(load_kg * (1 + reps / 30.0), 1)
// Only working sets with 1-8 reps and load > 0 qualify.
// Port of pwa/src/lib/e1rm.ts.

import Foundation

public enum E1rm {
    public static func epleyE1rm(loadKg: Double, reps: Int) -> Double {
        JSNumber.round(loadKg * (1 + Double(reps) / 30) * 10) / 10
    }

    public static func qualifiesForE1rm(setType: SetType, reps: Int, loadKg: Double) -> Bool {
        setType == .working && reps >= 1 && reps <= 8 && loadKg > 0
    }
}
