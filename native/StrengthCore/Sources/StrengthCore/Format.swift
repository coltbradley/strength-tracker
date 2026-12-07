// Small shared display formatters. Port of the pure load formatters in
// pwa/src/lib/format.ts (the date and prescription-row formatters move with
// their screens).

import Foundation

public enum Format {
    /// Keep exact authorship in the chosen unit, otherwise display the
    /// converted value: "30 lb/side", "102.1 kg".
    public static func formatAuthoredLoad(
        _ loadKg: Double,
        loadEntry: LoadEntryMode?,
        enteredLoad: Double?,
        enteredUnit: LoadUnit?,
        displayUnit: LoadUnit
    ) -> String {
        let entry = loadEntry == .perSide ? loadKg / 2 : loadKg
        var typed: TypedLoad? = nil
        if let enteredLoad, let enteredUnit, loadEntry != nil {
            typed = TypedLoad(value: enteredLoad, unit: enteredUnit)
        }
        return "\(DisplayLoad.formatLoad(entry, displayUnit, typed: typed)) \(displayUnit.rawValue)\(loadEntry == .perSide ? "/side" : "")"
    }

    /// A plate or bar weight, as it is LABELLED on the iron: a plate in its
    /// own unit keeps its real label ("1.25", "45"); a plate from the other
    /// unit is a conversion at one decimal ("44.1").
    public static func formatPlate(_ kg: Double, _ unit: LoadUnit) -> String {
        let v = Plates.plateDisplayValue(kg, unit)
        if Swift.abs(v * 4 - JSNumber.round(v * 4)) < 1e-9 { return JSNumber.string(v) }
        return JSNumber.string(DisplayLoad.convertedLoadValue(kg, unit))
    }

    /// The subtext under a load field: the same number in the other
    /// convention. In lb it states the stored value ("102.1 kg stored").
    public static func formatStoredTwin(_ kg: Double, _ unit: LoadUnit) -> String {
        unit == .lb
            ? "\(DisplayLoad.formatLoad(kg, .kg)) kg stored"
            : "\(DisplayLoad.formatLoad(kg, .lb)) lb"
    }
}
