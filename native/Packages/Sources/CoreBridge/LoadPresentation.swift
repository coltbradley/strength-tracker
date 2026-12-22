// How one exercise's load is presented on the session screen: the port of
// the PWA's `viewFor` (pwa/src/screens/Session.tsx) and the words of
// pwa/src/lib/loadPicture.ts (`plateText`, `dumbbellText`). Pure: every rule
// it applies is StrengthCore's (LoadEntry, LoadStyle, Plates, DisplayLoad),
// fed the lifter's per-exercise overrides and this phone's gym inventory.
//
// Presentation only (docs/rules/loads.md, "Load presentation modes"): the
// mode changes how a number is entered and what the plate calculator shows,
// never `load_kg`, which stays the total system load and is derived only by
// `buildSetLoad`. The base weight is a pref, never a column.

import Foundation
import StrengthCore

/// This phone's gym for one display unit (device-local, never synced).
public struct GymInventory: Equatable, Sendable {
    /// Plates on hand, kg.
    public var platesKg: [Double]
    /// The selected bar, kg.
    public var barKg: Double
    /// The coarse load step, kg.
    public var stepKg: Double

    public init(platesKg: [Double], barKg: Double, stepKg: Double) {
        self.platesKg = platesKg
        self.barKg = barKg
        self.stepKg = stepKg
    }

    /// The PWA's device defaults (settings.ts `defaultPlates`, `defaultBar`, `defaultStepCoarse`).
    public static func defaults(_ unit: LoadUnit) -> GymInventory {
        switch unit {
        case .kg: GymInventory(platesKg: [25, 20, 15, 10, 5, 2.5, 1.25], barKg: 20, stepKg: 2.5)
        case .lb: GymInventory(platesKg: [45, 35, 25, 10, 5, 2.5].map { $0 * SetLoad.kgPerLb },
                               barKg: 45 * SetLoad.kgPerLb, stepKg: 5 * SetLoad.kgPerLb)
        }
    }
}

/// The lifter's own choices for one exercise (their synced ExercisePref).
public struct LoadOverrides: Equatable, Sendable {
    public var loadEntry: LoadEntryMode?
    public var loadStyle: LoadStyleMode?
    public var barKg: Double?
    public var stepKg: Double?

    public init(loadEntry: LoadEntryMode? = nil, loadStyle: LoadStyleMode? = nil, barKg: Double? = nil,
                stepKg: Double? = nil) {
        self.loadEntry = loadEntry
        self.loadStyle = loadStyle
        self.barKg = barKg
        self.stepKg = stepKg
    }
}

public struct LoadPresentation: Equatable, Sendable {
    /// What the load picture draws: the closed set of modes.
    public enum Picture: Equatable, Sendable {
        /// A bar (or a plate-loaded machine's sled) with plates per side.
        case plates
        /// A pin stack: the number on the pin is the load; nothing to compute.
        case stack
        /// A pair of implements, typed per hand (×2).
        case pair
        /// One implement, typed as the whole system (×1).
        case single
        /// No implement: reps are the number, a load is optional extra weight.
        case bodyweight
        /// Anything else (bands, an unknown or missing equipment string).
        case plain
    }

    public enum BaseName: String, Sendable { case bar = "Bar", sled = "Sled" }

    public var mode: LoadEntryMode
    public var canToggleEntry: Bool
    /// nil when the exercise has no bar-or-stack concept.
    public var style: LoadStyleMode?
    public var canSwitchStyle: Bool
    /// kg; 0 = no base.
    public var baseKg: Double
    /// False while a machine's sled weight has never been set: the picture
    /// asks for it rather than drawing an empty sled as truth.
    public var baseKnown: Bool
    public var baseName: BaseName
    public var bodyweight: Bool
    /// "dumbbell" or "kettlebell" for a hand-held implement.
    public var bellWord: String?
    /// The ± step and the staging grid, kg.
    public var stepKg: Double

    public var perSide: Bool { mode == .perSide }

    public var picture: Picture {
        if let style { return style == .plates ? .plates : .stack }
        if bellWord != nil { return perSide ? .pair : .single }
        if perSide { return .pair }
        if bodyweight { return .bodyweight }
        return .plain
    }

    /// The per-hand grid when no step is set for the exercise: 1 kg / 2.5 lb
    /// (the iPhone's default since build 1; the PWA steps per hand by its
    /// global coarse step and offers a fine step beside it).
    public static func perHandStepKg(_ unit: LoadUnit) -> Double {
        unit == .kg ? 1 : 2.5 * SetLoad.kgPerLb
    }

    /// Resolve the presentation, most specific first: the lifter's own
    /// override, then the prescription (load entry only), then the guess from
    /// equipment and name.
    public static func resolve(equipment: String?, name: String, prescribed: LoadEntryMode?,
                               overrides: LoadOverrides, unit: LoadUnit, gym: GymInventory) -> LoadPresentation {
        let input = LoadEntryInput(override: overrides.loadEntry, prescribed: prescribed, equipment: equipment, name: name)
        let mode = LoadEntry.resolveLoadEntry(input)
        let lower = equipment?.lowercased() ?? ""
        let barbell = lower == "barbell"
        let styleEligible = barbell || LoadStyle.offersLoadStyle(equipment: equipment, name: name)
        let style = styleEligible
            ? LoadStyle.resolveLoadStyle(override: overrides.loadStyle, equipment: equipment, name: name) : nil
        let bell: String? = lower == "dumbbell" ? "dumbbell" : lower.hasPrefix("kettlebell") ? "kettlebell" : nil
        return LoadPresentation(
            mode: mode,
            canToggleEntry: LoadEntry.offersLoadEntry(input),
            style: style,
            canSwitchStyle: LoadStyle.offersLoadStyleSwitch(equipment: equipment, name: name, override: overrides.loadStyle),
            baseKg: overrides.barKg ?? (barbell ? gym.barKg : 0),
            baseKnown: barbell || overrides.barKg != nil,
            baseName: barbell ? .bar : .sled,
            bodyweight: LoadEntry.isBodyweightEquipment(equipment),
            bellWord: bell,
            stepKg: overrides.stepKg ?? (mode == .perSide ? perHandStepKg(unit) : gym.stepKg))
    }

    /// The plates per side for a staged TOTAL, or nil when this is not a
    /// plates picture or the base is not known yet.
    public func plateSplit(totalKg: Double, inventoryKg: [Double], unit: LoadUnit) -> PlateSplit? {
        guard picture == .plates, baseKnown else { return nil }
        return Plates.split(totalKg, barKg: baseKg, inventoryKg: inventoryKg, unit: unit)
    }
}

/// The words the load picture says (pwa/src/lib/loadPicture.ts).
public enum LoadPictureText {
    /// One side's plate labels, heaviest first (innermost).
    public static func sideLabels(_ split: PlateSplit, unit: LoadUnit) -> [String] {
        split.plates.flatMap { Array(repeating: Format.formatPlate($0.plate, unit), count: $0.count) }
    }

    /// "20 + 5 per side", "Bar only" / "Sled only", or the honest closest build.
    public static func plateText(_ split: PlateSplit, baseKg: Double, unit: LoadUnit,
                                 baseName: LoadPresentation.BaseName = .bar) -> String {
        let side = sideLabels(split, unit: unit)
        let words = !side.isEmpty ? "\(side.joined(separator: " + ")) per side"
            : baseKg > 0 ? "\(baseName.rawValue) only" : "No plates"
        return split.exact ? words : "\(words) · closest is \(DisplayLoad.formatLoad(split.achievedKg, unit)) \(unit.rawValue)"
    }

    /// "Bar 20 kg" / "Sled 45 lb", or the ask when a sled was never set.
    public static func baseText(_ p: LoadPresentation, unit: LoadUnit) -> String {
        p.baseKnown ? "\(p.baseName.rawValue) \(Format.formatPlate(p.baseKg, unit)) \(unit.rawValue)"
            : "\(p.baseName.rawValue) weight not set"
    }

    /// "Pin at 40 lb".
    public static func stackText(totalKg: Double, unit: LoadUnit) -> String {
        "Pin at \(DisplayLoad.formatLoad(totalKg, unit)) \(unit.rawValue)"
    }

    /// "50 + 50 = 100 lb total" for a pair; "50 lb · one dumbbell is the
    /// total". `shown` is the number as typed in `unit`, when there is one.
    public static func bellText(implementKg: Double, pair: Bool, unit: LoadUnit, word: String = "dumbbell",
                                shown: Double? = nil) -> String {
        let one = DisplayLoad.formatLoad(implementKg, unit, typed: shown.map { TypedLoad(value: $0, unit: unit) })
        let both = DisplayLoad.formatLoad(implementKg * 2, unit,
                                          typed: shown.map { TypedLoad(value: JSNumber.round($0 * 2 * 100) / 100, unit: unit) })
        return pair ? "\(one) + \(one) = \(both) \(unit.rawValue) total"
            : "\(one) \(unit.rawValue) · one \(word) is the total"
    }
}
