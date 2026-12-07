// THE one formatter for every load, total, e1RM, volume, goal and bodyweight a
// screen prints. Port of pwa/src/lib/displayLoad.ts. Display only: nothing
// here feeds `load_kg`, which only `SetLoad.buildSetLoad` derives.
//
// The product rules (docs/decisions.md, 2026-10-01 "Human-precision loads"):
//   1. What the lifter typed is shown exactly as typed, in the unit typed.
//   2. Anything CONVERTED is shown at human precision: at most one decimal,
//      a trailing ".0" dropped, no float artefacts. Same rule in both units.
//   3. A staged number that crosses units defaults to the nearest LOADABLE
//      value on the exercise's step grid, with the source quoted beside it.
// The one exception to "one decimal" is kg read in kg with nothing typed:
// quarter-kg multiples (21.25, the 1.25 kg plate) keep their second decimal.

import Foundation

public typealias DisplayUnit = LoadUnit

public enum DisplayLoad {
    static func round(_ n: Double, _ places: Int) -> Double {
        let f: Double = places == 1 ? 10 : places == 2 ? 100 : places == 3 ? 1000 : Foundation.pow(10, Double(places))
        // the epsilon keeps 1.005-style ties from sliding down on a binary float
        let r = JSNumber.round((Swift.abs(n) + 1e-9) * f) / f
        return n < 0 ? -r : r
    }

    /// A number as text with no trailing zeros and no "-0".
    static func text(_ n: Double) -> String { JSNumber.string(n) }

    static func isQuarter(_ n: Double) -> Bool {
        Swift.abs(n * 4 - JSNumber.round(n * 4)) < 1e-9
    }

    /// kg -> the number to quote in `unit` at human precision (rule 2).
    public static func convertedLoadValue(_ kg: Double, _ unit: LoadUnit) -> Double {
        if !kg.isFinite { return 0 }
        if unit == .kg {
            let two = round(kg, 2)
            return isQuarter(two) ? two : round(kg, 1)
        }
        return round(kg / SetLoad.kgPerLb, 1)
    }

    /// Format a load for display, without the unit. `typed` is what the
    /// lifter typed for THIS number: quoted exactly when typed in the unit
    /// being shown (rule 1), otherwise `kg` is converted (rule 2).
    public static func formatLoad(_ kg: Double, _ unit: LoadUnit, typed: TypedLoad? = nil) -> String {
        if let t = typed, t.unit == unit, t.value.isFinite { return text(round(t.value, 3)) }
        return text(convertedLoadValue(kg, unit))
    }

    /// `formatLoad` with the unit: "102.1 kg".
    public static func formatLoadWithUnit(_ kg: Double, _ unit: LoadUnit, typed: TypedLoad? = nil) -> String {
        "\(formatLoad(kg, unit, typed: typed)) \(unit.rawValue)"
    }

    /// A typed number in its own unit: "145 lb".
    public static func formatTyped(_ value: Double, _ unit: LoadUnit) -> String {
        "\(text(round(value, 3))) \(unit.rawValue)"
    }

    /// The same quantity, numerically at display precision.
    public static func displayLoadNumber(_ kg: Double, _ unit: LoadUnit, typed: TypedLoad? = nil) -> Double {
        JSNumber.parse(formatLoad(kg, unit, typed: typed))
    }

    /// Rule 3: the nearest loadable value in `unit` on the step grid
    /// (`stepKg` is the grid step in kg). Never below one step for a positive
    /// load, never negative. `kg` is one side for a per-hand movement.
    public static func loadableDefault(_ kg: Double, _ unit: LoadUnit, stepKg: Double) -> Double {
        if !kg.isFinite || kg <= 0 { return 0 }
        let step = unit == .kg ? round(stepKg, 3) : round(stepKg / SetLoad.kgPerLb, 2)
        if !(step > 0) { return convertedLoadValue(kg, unit) }
        let v = unit == .kg ? kg : kg / SetLoad.kgPerLb
        let n = JSNumber.max(1, JSNumber.floor(v / step + 0.5 + 1e-9))
        return round(n * step, 3)
    }

    /// A stored row's load as the lifter reads it in `unit`: exactly as typed
    /// when typed in this unit (one side for a per-side row), otherwise the
    /// human-precision conversion.
    public static func formatSetLoad(_ row: DisplayableLoad, _ unit: LoadUnit) -> String {
        var typed: TypedLoad? = nil
        if let entered = row.enteredLoad, let enteredUnit = row.enteredUnit, row.loadEntry != nil {
            typed = TypedLoad(value: entered, unit: enteredUnit)
        }
        let side = row.loadEntry == .perSide ? row.loadKg / 2 : row.loadKg
        return formatLoad(side, unit, typed: typed)
    }

    static func kgOf(_ value: Double, _ unit: LoadUnit) -> Double {
        JSNumber.round((unit == .kg ? value : value * SetLoad.kgPerLb) * 100) / 100
    }

    /// What to stage for the next set when a prescription or an earlier set
    /// supplies the starting number (rule 1 when the units agree, rule 3
    /// when they do not, with the source quoted as `planRef`).
    ///
    /// - Parameter stepKg: the grid step in kg.
    /// - Parameter sourceEntryKg: kg of one entry, two decimals.
    /// - Parameter origin: the source's typed number, or nil when only a
    ///   stored kg total is known.
    public static func stageLoad(
        unit: LoadUnit,
        stepKg: Double,
        sourceEntryKg: Double,
        origin: TypedLoad?,
        label: PlanRef.Label?
    ) -> StagedLoad {
        if let origin, origin.unit == unit {
            return StagedLoad(entryKg: kgOf(origin.value, unit), enteredLoad: origin.value, enteredUnit: unit)
        }
        if !(sourceEntryKg > 0) { return StagedLoad(entryKg: 0) }
        if origin == nil && unit == .kg && convertedLoadValue(sourceEntryKg, .kg) == sourceEntryKg {
            return StagedLoad(entryKg: sourceEntryKg)
        }
        let typed = loadableDefault(sourceEntryKg, unit, stepKg: stepKg)
        var staged = StagedLoad(entryKg: kgOf(typed, unit), enteredLoad: typed, enteredUnit: unit)
        if let label, let origin {
            staged.planRef = PlanRef(label: label, value: origin.value, unit: origin.unit)
        } else if label == .plan && origin == nil {
            staged.planRef = PlanRef(label: .plan, value: convertedLoadValue(sourceEntryKg, .kg), unit: .kg)
        }
        return staged
    }

    /// "plan 100 kg" when the staged number is quoting a source from the
    /// other unit; nil when the units agree (nothing to explain).
    public static func formatPlanRef(_ ref: PlanRef?, _ unit: LoadUnit) -> String? {
        guard let ref, ref.unit != unit else { return nil }
        return "\(ref.label.rawValue) \(formatTyped(ref.value, ref.unit))"
    }
}

/// The source's own number, quoted beside a staged one that crossed units:
/// "plan 100 kg", "last 145 lb".
public struct PlanRef: Equatable, Sendable {
    public enum Label: String, Sendable { case plan, last }
    public var label: Label
    public var value: Double
    public var unit: LoadUnit
    public init(label: Label, value: Double, unit: LoadUnit) {
        self.label = label
        self.value = value
        self.unit = unit
    }
}

/// What `stageLoad` returns. nil fields are absent, not null.
public struct StagedLoad: Equatable, Sendable {
    /// kg of ONE entry (one side when per-hand), two decimals.
    public var entryKg: Double
    /// The typed number the lifter will see and log (buildSetLoad input).
    public var enteredLoad: Double?
    public var enteredUnit: LoadUnit?
    public var planRef: PlanRef?

    public init(entryKg: Double, enteredLoad: Double? = nil, enteredUnit: LoadUnit? = nil, planRef: PlanRef? = nil) {
        self.entryKg = entryKg
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.planRef = planRef
    }
}
