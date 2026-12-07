// TEMPORARY shim for the load rules (pwa/src/lib/setLoad.ts), until
// native/StrengthCore lands. Held to vectors/setLoad.json by
// StrengthCoreShimTests; delete this file when the app imports StrengthCore.
//
// load_kg = round(entered_load * (lb ? 0.45359237 : 1) * (per_side ? 2 : 1), 2)
// with Postgres numeric semantics (exact decimals, half away from zero). A
// Double is read as its shortest round-trip decimal text, which is the text
// PostgREST sends and therefore the exact value the trigger sees.

import Foundation

public enum LoadUnit: String, Codable, Sendable, CaseIterable {
    case kg, lb
}

public enum LoadEntryMode: String, Codable, Sendable {
    case total
    case perSide = "per_side"
}

public let kgPerLb = 0.45359237
public let maxLoadKgColumn = 9999.99
public let loadMismatchMessage = "load_kg must match entered_load, entered_unit, and load_entry"

public struct LoadIntegrityError: Error, Equatable, LocalizedError {
    public let code: String
    public let message: String
    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
    public var errorDescription: String? { message }
}

public struct BuiltLoad: Equatable, Sendable, Codable {
    public var loadKg: Double
    public var loadEntry: LoadEntryMode
    public var enteredLoad: Double?
    public var enteredUnit: LoadUnit?
    public init(loadKg: Double, loadEntry: LoadEntryMode, enteredLoad: Double?, enteredUnit: LoadUnit?) {
        self.loadKg = loadKg
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
    }
}

// MARK: exact decimals

func toDec(_ x: Double) throws -> Decimal {
    guard x.isFinite else { throw LoadIntegrityError("not_finite", "load value \(x) is not a number") }
    if x == 0 { return 0 }
    // Swift's description is the shortest round-trip text, as JavaScript's is.
    let text = "\(x)"
    let pattern = #"^(-?)(\d+)(?:\.(\d+))?(?:e([+-]?\d+))?$"#
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { throw LoadIntegrityError("not_finite", "cannot read load value \(text)") }
    func group(_ i: Int) -> String {
        guard let r = Range(m.range(at: i), in: text) else { return "" }
        return String(text[r])
    }
    let negative = group(1) == "-"
    let int = group(2), frac = group(3)
    let exp = Int(group(4).isEmpty ? "0" : group(4).replacingOccurrences(of: "+", with: "")) ?? 0
    guard let significand = Decimal(string: int + frac) else {
        throw LoadIntegrityError("not_finite", "cannot read load value \(text)")
    }
    let d = Decimal(sign: negative ? .minus : .plus, exponent: exp - frac.count, significand: significand)
    return d
}

func roundDec(_ d: Decimal, _ places: Int) -> Decimal {
    var input = d
    var out = Decimal()
    NSDecimalRound(&out, &input, places, .plain) // .plain: ties away from zero
    return out
}

func decToDouble(_ d: Decimal) -> Double {
    Double("\(d)") ?? NSDecimalNumber(decimal: d).doubleValue
}

private let lbFactor = Decimal(string: "0.45359237")!

func expectedTotal(_ entered: Decimal, _ unit: LoadUnit, _ entry: LoadEntryMode) -> Decimal {
    var v = entered
    if unit == .lb { v *= lbFactor }
    if entry == .perSide { v *= 2 }
    return roundDec(v, 2)
}

// MARK: the mirror of the database rule

public enum LoadVerdict: Equatable, Sendable {
    case ok
    case rejected(code: String, message: String)
    public var isOK: Bool { self == .ok }
}

public enum AuthoredLoadTable: String, Sendable { case sets, prescriptions }

/// Would the database accept these load fields? Mirrors
/// `isAcceptedAuthoredLoad` (column coercion, enums, the BEFORE trigger, then
/// the table checks, in that order).
public func isAcceptedAuthoredLoad(
    loadKg: Double?,
    loadEntry: String?,
    enteredLoad: Double?,
    enteredUnit: String?,
    loadPctTm: Double? = nil,
    table: AuthoredLoadTable = .sets
) -> LoadVerdict {
    func reject(_ c: String, _ m: String) -> LoadVerdict { .rejected(code: c, message: m) }
    if let e = loadEntry, e != "total", e != "per_side" { return reject("enum", "invalid load_entry \"\(e)\"") }
    if let u = enteredUnit, u != "kg", u != "lb" { return reject("enum", "invalid entered_unit \"\(u)\"") }

    var load: Decimal?
    if let lk = loadKg {
        let raw: Decimal
        do { raw = try toDec(lk) } catch { return reject("not_finite", (error as! LoadIntegrityError).message) }
        let l = roundDec(raw, 2)
        if l >= 10000 || l <= -10000 { return reject("overflow", "load_kg exceeds numeric(6,2)") }
        load = l
    } else if table == .sets {
        return reject("load_null", "sets.load_kg is required")
    }

    var entered: Decimal?
    if let el = enteredLoad {
        let raw: Decimal
        do { raw = try toDec(el) } catch { return reject("not_finite", (error as! LoadIntegrityError).message) }
        let e = roundDec(raw, 3)
        if e >= 1_000_000 || e <= -1_000_000 { return reject("overflow", "entered_load exceeds numeric(9,3)") }
        entered = e
    }

    if entered != nil || enteredUnit != nil {
        guard let entered, let enteredUnit else {
            return reject("pair", "entered_load and entered_unit must be supplied together")
        }
        guard let entry = loadEntry else { return reject("entry_required", "authored loads require load_entry") }
        if loadPctTm != nil { return reject("pct", "percentage prescriptions cannot carry an authored direct load") }
        let expected = expectedTotal(entered, LoadUnit(rawValue: enteredUnit)!, LoadEntryMode(rawValue: entry)!)
        if load == nil || expected != load! { return reject("mismatch", loadMismatchMessage) }
    }

    if let entered, entered <= 0 || entered > Decimal(string: "999999.999")! {
        return reject("entered_range", "entered_load must be > 0 and <= 999999.999")
    }
    if let load {
        if table == .sets && load < 0 { return reject("load_range", "load_kg must be >= 0") }
        if table == .prescriptions && load <= 0 { return reject("load_range", "prescription load_kg must be > 0") }
        if loadEntry == "per_side" && table == .sets && load <= 0 {
            return reject("per_side_zero", "per_side needs a load above zero")
        }
    } else if loadEntry == "per_side" && loadPctTm == nil {
        return reject("per_side_zero", "per_side needs a load")
    }
    return .ok
}

public func isAcceptedAuthoredLoad(_ built: BuiltLoad) -> LoadVerdict {
    isAcceptedAuthoredLoad(
        loadKg: built.loadKg,
        loadEntry: built.loadEntry.rawValue,
        enteredLoad: built.enteredLoad,
        enteredUnit: built.enteredUnit?.rawValue
    )
}

/// typed value + unit -> the four load fields, exactly as the database will
/// recompute them. A typed zero is a bodyweight set (0, total, no pair).
public func buildSetLoad(
    typedValue: Double,
    typedUnit: LoadUnit,
    loadEntry: LoadEntryMode,
    maxTotalKg: Double? = nil
) throws -> BuiltLoad {
    let raw = try toDec(typedValue)
    if raw < 0 { throw LoadIntegrityError("negative", "A load cannot be negative.") }
    let entered = roundDec(raw, 3)
    if entered == 0 {
        if raw > 0 { throw LoadIntegrityError("too_small", "\(typedValue) \(typedUnit.rawValue) is too small to store.") }
        return BuiltLoad(loadKg: 0, loadEntry: .total, enteredLoad: nil, enteredUnit: nil)
    }
    let total = expectedTotal(entered, typedUnit, loadEntry)
    if total == 0 { throw LoadIntegrityError("too_small", "\(typedValue) \(typedUnit.rawValue) is too small to store.") }
    let limit = min(maxTotalKg ?? maxLoadKgColumn, maxLoadKgColumn)
    let totalKg = decToDouble(total)
    if totalKg > limit || entered > Decimal(string: "999999.999")! {
        throw LoadIntegrityError("too_large", "\(typedValue) \(typedUnit.rawValue) is more than a load can hold.")
    }
    let built = BuiltLoad(loadKg: totalKg, loadEntry: loadEntry, enteredLoad: decToDouble(entered), enteredUnit: typedUnit)
    if case let .rejected(code, message) = isAcceptedAuthoredLoad(built) {
        throw LoadIntegrityError(code, "This load is inconsistent (\(message)) and was not saved. Re-enter the weight.")
    }
    return built
}
