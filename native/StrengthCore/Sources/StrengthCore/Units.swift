// kg is the storage unit everywhere. lb exists only at the display edge.
// Port of pwa/src/lib/units.ts (the pure part: `stepKg` and `stepKgFor`
// read the settings registry and arrive with the Swift `Settings` type).

import Foundation

public enum Units {
    /// One definition: `SetLoad` owns the factor the database rule uses.
    public static let kgPerLb: Double = SetLoad.kgPerLb

    /// The highest bodyweight either capture path accepts, in kg: a bound on
    /// the numeric(5,2) column, not a property of a screen.
    public static let maxBodyweightKg: Double = 400

    public static func kgToLb(_ kg: Double) -> Double { kg / kgPerLb }

    public static func lbToKg(_ lb: Double) -> Double { lb * kgPerLb }

    /// kg -> value in the display unit, rounded to 1 decimal. For read-only
    /// quotes of a converted value.
    public static func toDisplay(_ kg: Double, _ unit: LoadUnit) -> Double {
        let v = unit == .kg ? kg : kgToLb(kg)
        return JSNumber.round(v * 10) / 10
    }

    /// kg -> the number a lifter READS AND KEEPS in a load field (stepper
    /// face, pad prefill, a draft's typed value). kg keeps two decimals
    /// (21.25 stays 21.25, the column is numeric(6,2)); lb reads at one.
    public static func toTypedDisplay(_ kg: Double, _ unit: LoadUnit) -> Double {
        unit == .kg
            ? JSNumber.round(kg * 100) / 100
            : JSNumber.round(kgToLb(kg) * 10) / 10
    }

    /// The number a staged draft shows in `unit`: what was typed when it was
    /// typed in this unit; a human-precision conversion when typed in the
    /// other; a stepper result at the unit's own precision when nothing was
    /// typed. nil means the draft does not carry that field.
    public static func stagedDisplayLoad(
        _ entryKg: Double,
        enteredLoad: Double?,
        enteredUnit: LoadUnit?,
        unit: LoadUnit
    ) -> Double {
        if let enteredLoad, enteredUnit == unit { return enteredLoad }
        if enteredLoad != nil, enteredUnit != nil { return DisplayLoad.convertedLoadValue(entryKg, unit) }
        return toTypedDisplay(entryKg, unit)
    }

    /// value entered/shown in the display unit -> kg (unrounded). For
    /// DISPLAY and steppers only: a stored load comes from `buildSetLoad`.
    public static func fromDisplay(_ value: Double, _ unit: LoadUnit) -> Double {
        unit == .kg ? value : lbToKg(value)
    }

    /// A bodyweight as `bodyweight_log.weight_kg` stores it: numeric(5,2).
    /// Two decimals so a weight typed in lb reads back as typed.
    public static func toStoredKg(_ kg: Double) -> Double {
        JSNumber.round(kg * 100) / 100
    }
}
