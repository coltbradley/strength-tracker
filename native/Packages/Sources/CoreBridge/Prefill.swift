// The load a set opens with when the plan names none (pwa/src/lib/prefill.ts
// and the staging in Session.tsx): the exercise's last set, else the lifter's
// fallback. The staging itself is DisplayLoad.stageLoad.

import StrengthCore

public struct PrefillField: Equatable, Sendable {
    /// What the load field shows, in the unit on screen. Empty for no load.
    public var text: String
    /// "last 145 lb" when the number crossed units.
    public var source: String?

    public init(text: String, source: String?) {
        self.text = text
        self.source = source
    }
}

public enum Prefill {
    /// - Parameter last: an earlier set's TOTAL load, how it was entered, and
    ///   what was typed when that is known.
    /// - Parameter fallbackKg: a total; ignored for a bodyweight movement.
    public static func field(last: (loadKg: Double, entry: LoadEntryMode?, typed: TypedLoad?)?, fallbackKg: Double,
                             equipment: String?, mode: LoadEntryMode, unit: LoadUnit, stepKg: Double) -> PrefillField {
        let totalKg = last?.loadKg ?? (LoadEntry.isBodyweightEquipment(equipment) ? 0 : fallbackKg)
        let staged = DisplayLoad.stageLoad(
            unit: unit, stepKg: stepKg,
            sourceEntryKg: JSNumber.round(LoadEntry.enteredKg(totalKg, mode) * 100) / 100,
            origin: last?.entry == mode ? last?.typed : nil,
            label: last == nil ? nil : .last)
        let shown = staged.enteredLoad ?? Units.toTypedDisplay(staged.entryKg, unit)
        return PrefillField(text: shown > 0 ? JSNumber.string(shown) : "",
                            source: DisplayLoad.formatPlanRef(staged.planRef, unit))
    }
}

extension GymInventory {
    /// This device's gym for one display unit.
    public init(_ settings: DeviceSettings, _ unit: LoadUnit) {
        self.init(platesKg: settings.plates(unit), barKg: settings.barKg(unit), stepKg: settings.stepKg(unit))
    }
}
