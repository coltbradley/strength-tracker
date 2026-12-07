// TEMPORARY shim for pwa/src/lib/displayLoad.ts (formatLoad and friends) and
// loadEntry.ts (defaultLoadEntry), held to vectors/displayLoad.json and
// vectors/loadEntry.json. Replaced by StrengthCore when it lands.

import Foundation

func jsRound(_ n: Double, _ places: Int) -> Double {
    let f = pow(10.0, Double(places))
    let r = ((abs(n) + 1e-9) * f).rounded(.toNearestOrAwayFromZero) / f
    // Math.round rounds .5 up; abs() makes that away-from-zero, matching TS.
    return n < 0 ? -r : r
}

/// A number as JavaScript's String() prints it, for values already rounded
/// to at most three places: no trailing ".0", no "-0".
public func jsNumberText(_ n: Double) -> String {
    if n == 0 { return "0" }
    if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
    return "\(n)"
}

private func isQuarter(_ n: Double) -> Bool { abs(n * 4 - (n * 4).rounded()) < 1e-9 }

/// kg -> the number to quote in `unit` at human precision.
public func convertedLoadValue(_ kg: Double, _ unit: LoadUnit) -> Double {
    guard kg.isFinite else { return 0 }
    if unit == .kg {
        let two = jsRound(kg, 2)
        return isQuarter(two) ? two : jsRound(kg, 1)
    }
    return jsRound(kg / kgPerLb, 1)
}

public struct TypedValue: Equatable, Sendable {
    public var value: Double
    public var unit: LoadUnit
    public init(value: Double, unit: LoadUnit) {
        self.value = value
        self.unit = unit
    }
}

/// THE formatter: typed in the shown unit -> as typed; else converted.
public func formatLoad(_ kg: Double, _ unit: LoadUnit, typed: TypedValue? = nil) -> String {
    if let t = typed, t.unit == unit, t.value.isFinite { return jsNumberText(jsRound(t.value, 3)) }
    return jsNumberText(convertedLoadValue(kg, unit))
}

public func formatLoadWithUnit(_ kg: Double, _ unit: LoadUnit, typed: TypedValue? = nil) -> String {
    "\(formatLoad(kg, unit, typed: typed)) \(unit.rawValue)"
}

public func formatTyped(_ value: Double, _ unit: LoadUnit) -> String {
    "\(jsNumberText(jsRound(value, 3))) \(unit.rawValue)"
}

// MARK: loadEntry

public func isBodyweightEquipment(_ equipment: String?) -> Bool {
    equipment?.lowercased() == "body only"
}

private let unilateralName = try! NSRegularExpression(
    pattern: #"\b(?:single|one|1)[- ]?(?:arm|armed|leg|legged|side|sided|hand|handed)\b|\balternat(?:e|es|ed|ing)\b|\bunilateral\b|\bsplit squats?\b|\blunges?\b|\bstep[- ]?ups?\b"#,
    options: [.caseInsensitive]
)

/// A dumbbell movement not named as one-limb work is a pair; else total.
public func defaultLoadEntry(equipment: String?, name: String) -> LoadEntryMode {
    guard equipment?.lowercased() == "dumbbell" else { return .total }
    let range = NSRange(name.startIndex..., in: name)
    return unilateralName.firstMatch(in: name, range: range) != nil ? .total : .perSide
}

// MARK: units

/// JavaScript's Math.round: half rounds toward +infinity.
func jsMathRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

/// kg -> the number a stepper or a write-feeding field shows in `unit`: kg
/// keeps two decimals (numeric(6,2), the 1.25 kg step), lb one. For anything
/// that FEEDS A WRITE; `convertedLoadValue` is for read-only quotes.
public func toTypedDisplay(_ kg: Double, _ unit: LoadUnit) -> Double {
    unit == .kg ? jsMathRound(kg * 100) / 100 : jsMathRound(kg / kgPerLb * 10) / 10
}
