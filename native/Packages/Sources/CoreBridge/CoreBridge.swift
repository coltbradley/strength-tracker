// The app's names for the StrengthCore rules it calls. Every function here
// FORWARDS to native/StrengthCore (held to the shared vectors there); nothing
// is re-implemented. It exists so call sites read as the PWA's do
// (`buildSetLoad`, `formatLoad`) and so the swap from the old temporary shim
// touched no screen.

@_exported import StrengthCore

public typealias TypedValue = TypedLoad
public typealias LoadVerdict = SetLoad.Verdict

public let kgPerLb = SetLoad.kgPerLb

public func buildSetLoad(typedValue: Double, typedUnit: LoadUnit, loadEntry: LoadEntryMode,
                         maxTotalKg: Double? = nil) throws -> BuiltLoad {
    try SetLoad.buildSetLoad(typedValue: typedValue, typedUnit: typedUnit, loadEntry: loadEntry, maxTotalKg: maxTotalKg)
}

public func isAcceptedAuthoredLoad(loadKg: Double?, loadEntry: String?, enteredLoad: Double?, enteredUnit: String?,
                                   loadPctTm: Double? = nil) -> LoadVerdict {
    SetLoad.isAcceptedAuthoredLoad(AuthoredLoadFields(loadKg: loadKg, loadEntry: loadEntry, enteredLoad: enteredLoad,
                                                      enteredUnit: enteredUnit, loadPctTm: loadPctTm), table: .sets)
}

public func convertedLoadValue(_ kg: Double, _ unit: LoadUnit) -> Double { DisplayLoad.convertedLoadValue(kg, unit) }

public func formatLoad(_ kg: Double, _ unit: LoadUnit, typed: TypedValue? = nil) -> String {
    DisplayLoad.formatLoad(kg, unit, typed: typed)
}

public func formatLoadWithUnit(_ kg: Double, _ unit: LoadUnit, typed: TypedValue? = nil) -> String {
    DisplayLoad.formatLoadWithUnit(kg, unit, typed: typed)
}

public func formatTyped(_ value: Double, _ unit: LoadUnit) -> String { DisplayLoad.formatTyped(value, unit) }

public func toTypedDisplay(_ kg: Double, _ unit: LoadUnit) -> Double { Units.toTypedDisplay(kg, unit) }

public func defaultLoadEntry(equipment: String?, name: String) -> LoadEntryMode {
    LoadEntry.defaultLoadEntry(equipment: equipment, name: name)
}

/// A number as JavaScript's String() prints it ("102.1", "225", never "225.0").
public func jsNumberText(_ n: Double) -> String { JSNumber.string(n) }
