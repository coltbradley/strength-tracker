// THE ONLY derivation of a set's (or prescription's) load fields.
// Port of pwa/src/lib/setLoad.ts; read that file's header for the history.
//
//   load_kg      total system kg, numeric(6,2)
//   load_entry   'total' | 'per_side' (how the number was expressed)
//   entered_load exactly what the lifter typed, numeric(9,3)
//   entered_unit the unit it was typed in
//
// The database refuses any row where those four disagree
// (validate_entered_load_consistency):
//
//   round(entered_load * (lb ? 0.45359237 : 1) * (per_side ? 2 : 1), 2)
//     must equal load_kg
//
// Callers hand over what was TYPED and its unit; `buildSetLoad` derives
// load_kg with exact decimal arithmetic that is the database's own, so the
// four fields agree by construction. `isAcceptedAuthoredLoad` is the mirror
// of the database rule, used as an assertion before anything is queued.

import Foundation

/// The two units a load is typed or shown in. kg is the storage unit.
public enum LoadUnit: String, Sendable, Hashable, CaseIterable, Codable {
    case kg
    case lb
}

/// How the typed number relates to the total (`load_entry`).
public enum LoadEntryMode: String, Sendable, Hashable, CaseIterable, Codable {
    case total
    case perSide = "per_side"
}

/// A load that cannot be stored as typed, or a row the database would
/// refuse. `code` is the machine-readable reason (`not_finite`, `negative`,
/// `too_small`, `too_large`, `enum`, or a verdict code).
public struct LoadIntegrityError: Error, Equatable, Sendable, CustomStringConvertible {
    public let code: String
    public let message: String
    public var name: String { "LoadIntegrityError" }
    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
    public var description: String { "LoadIntegrityError(\(code)): \(message)" }
}

/// `localizedDescription` is what a screen shows: the message, not the type's name.
extension LoadIntegrityError: LocalizedError {
    public var errorDescription: String? { message }
}

public enum SetLoad {
    /// Exact: 1 lb = 0.45359237 kg by definition.
    public static let kgPerLb: Double = 0.45359237
    /// numeric(6,2): the largest total a column can hold.
    public static let maxLoadKgColumn: Double = 9999.99
    /// numeric(9,3) with the check `<= 999999.999`.
    public static let maxEnteredLoad: Double = 999999.999
    /// The database's own wording, so a client verdict and a server error match.
    public static let loadMismatchMessage = "load_kg must match entered_load, entered_unit, and load_entry"

    /// round(entered * unitFactor * sides, 2), the trigger's expected total.
    static func expectedTotal(_ entered: ExactDecimal, _ unit: LoadUnit, _ entry: LoadEntryMode) -> ExactDecimal {
        var v = entered
        if unit == .lb {
            v = v.multiplied(by: 45_359_237)
            v.scale += 8
        }
        if entry == .perSide { v = v.multiplied(by: 2) }
        return v.rounded(2)
    }

    // MARK: - the mirror of the database rule

    /// Which table's checks apply.
    public enum Table: String, Sendable {
        /// `sets`: load_kg required, >= 0, and > 0 when per side.
        case sets
        /// `prescriptions`: load_kg may be null (by feel / %TM), else > 0.
        case prescriptions
    }

    /// The verdict `isAcceptedAuthoredLoad` returns.
    public enum Verdict: Equatable, Sendable {
        case ok
        case rejected(code: String, message: String)

        public var isOK: Bool { self == .ok }
    }

    /// Would the database accept this row's load fields?
    ///
    /// Mirrors, in the order Postgres applies them: column coercion
    /// (load_kg numeric(6,2), entered_load numeric(9,3), so the trigger sees
    /// the ROUNDED values), enum input, the BEFORE trigger, then the table
    /// checks. The row's enum fields are raw strings because this is the
    /// gate untrusted rows pass through.
    public static func isAcceptedAuthoredLoad(_ row: AuthoredLoadFields, table: Table = .sets) -> Verdict {
        func reject(_ code: String, _ message: String) -> Verdict { .rejected(code: code, message: message) }
        let entry = row.loadEntry
        let unit = row.enteredUnit
        if let entry, !jsStringEquals(entry, "total") && !jsStringEquals(entry, "per_side") {
            return reject("enum", "invalid load_entry \(jsonStringify(entry))")
        }
        if let unit, !jsStringEquals(unit, "kg") && !jsStringEquals(unit, "lb") {
            return reject("enum", "invalid entered_unit \(jsonStringify(unit))")
        }

        var load: ExactDecimal? = nil
        if let loadKg = row.loadKg {
            let raw: ExactDecimal
            do { raw = try ExactDecimal.of(loadKg) } catch { return reject("not_finite", error.message) }
            let rounded = raw.rounded(2)
            if rounded.magnitudeAtLeast(1_000_000) { return reject("overflow", "load_kg exceeds numeric(6,2)") }
            load = rounded
        } else if table == .sets {
            return reject("load_null", "sets.load_kg is required")
        }

        var entered: ExactDecimal? = nil
        if let enteredLoad = row.enteredLoad {
            let raw: ExactDecimal
            do { raw = try ExactDecimal.of(enteredLoad) } catch { return reject("not_finite", error.message) }
            let rounded = raw.rounded(3)
            if rounded.magnitudeAtLeast(1_000_000_000) { return reject("overflow", "entered_load exceeds numeric(9,3)") }
            entered = rounded
        }

        // BEFORE trigger
        if entered != nil || unit != nil {
            guard let entered, let unit else {
                return reject("pair", "entered_load and entered_unit must be supplied together")
            }
            guard let entry else { return reject("entry_required", "authored loads require load_entry") }
            if row.loadPctTm != nil {
                return reject("pct", "percentage prescriptions cannot carry an authored direct load")
            }
            let expected = expectedTotal(entered, LoadUnit(rawValue: unit)!, LoadEntryMode(rawValue: entry)!)
            guard let load, expected.sameValueAtScale(load) else {
                return reject("mismatch", loadMismatchMessage)
            }
        }

        // table checks
        if let entered, entered.isZero || entered.negative || entered.magnitudeAtLeast(1_000_000_000) {
            return reject("entered_range", "entered_load must be > 0 and <= 999999.999")
        }
        let perSide = entry.map { jsStringEquals($0, "per_side") } ?? false
        if let load {
            if table == .sets && load.negative { return reject("load_range", "load_kg must be >= 0") }
            if table == .prescriptions && (load.negative || load.isZero) {
                return reject("load_range", "prescription load_kg must be > 0")
            }
            if perSide && table == .sets && (load.negative || load.isZero) {
                return reject("per_side_zero", "per_side needs a load above zero")
            }
        } else if perSide && row.loadPctTm == nil {
            return reject("per_side_zero", "per_side needs a load")
        }
        return .ok
    }

    /// Throw before a violating row can reach the outbox or the network.
    public static func assertAcceptedAuthoredLoad(
        _ row: AuthoredLoadFields,
        table: Table = .sets,
        what: String = "set"
    ) throws(LoadIntegrityError) {
        if case let .rejected(code, message) = isAcceptedAuthoredLoad(row, table: table) {
            throw LoadIntegrityError(
                code: code,
                message: "This \(what)'s load is inconsistent (\(message)) and was not saved. Re-enter the weight."
            )
        }
    }

    // MARK: - the one derivation

    /// typed value + unit -> the four load fields, exactly as the database
    /// will recompute them. A typed zero is a bodyweight set: load 0,
    /// 'total', no authored pair. Throws for a value that cannot be stored as
    /// typed (negative, not a number, rounds to nothing, beyond the column).
    ///
    /// - Parameter typedValue: what the lifter typed (one side when per side).
    /// - Parameter maxTotalKg: the largest total to accept; defaults to what
    ///   the column holds.
    public static func buildSetLoad(
        typedValue: Double,
        typedUnit: LoadUnit,
        loadEntry: LoadEntryMode,
        maxTotalKg: Double? = nil
    ) throws(LoadIntegrityError) -> BuiltLoad {
        let raw = try ExactDecimal.of(typedValue)
        if raw.negative { throw LoadIntegrityError(code: "negative", message: "A load cannot be negative.") }
        let entered = raw.rounded(3)
        if entered.isZero {
            if !raw.isZero {
                throw LoadIntegrityError(code: "too_small", message: "\(JSNumber.string(typedValue)) \(typedUnit.rawValue) is too small to store.")
            }
            return BuiltLoad(loadKg: 0, loadEntry: .total, enteredLoad: nil, enteredUnit: nil)
        }
        let total = expectedTotal(entered, typedUnit, loadEntry)
        if total.isZero {
            throw LoadIntegrityError(code: "too_small", message: "\(JSNumber.string(typedValue)) \(typedUnit.rawValue) is too small to store.")
        }
        let limit = JSNumber.min(maxTotalKg ?? maxLoadKgColumn, maxLoadKgColumn)
        let totalKg = total.doubleValue
        if totalKg > limit || entered.magnitudeAtLeast(1_000_000_000) {
            throw LoadIntegrityError(code: "too_large", message: "\(JSNumber.string(typedValue)) \(typedUnit.rawValue) is more than a load can hold.")
        }
        let built = BuiltLoad(loadKg: totalKg, loadEntry: loadEntry, enteredLoad: entered.doubleValue, enteredUnit: typedUnit)
        // Belt and braces: the construction above IS the rule; this proves it.
        try assertAcceptedAuthoredLoad(built.authoredFields, table: .sets, what: "load")
        return built
    }

    /// `buildSetLoad` from raw strings (a decoded draft, an import): an
    /// unknown unit or load entry throws `enum`, as the TypeScript does for a
    /// value outside its union.
    public static func buildSetLoad(
        typedValue: Double,
        rawTypedUnit: String,
        rawLoadEntry: String,
        maxTotalKg: Double? = nil
    ) throws(LoadIntegrityError) -> BuiltLoad {
        guard let unit = LoadUnit(rawValue: rawTypedUnit) else {
            throw LoadIntegrityError(code: "enum", message: "unknown unit \(rawTypedUnit)")
        }
        guard let entry = LoadEntryMode(rawValue: rawLoadEntry) else {
            throw LoadIntegrityError(code: "enum", message: "unknown load entry \(rawLoadEntry)")
        }
        return try buildSetLoad(typedValue: typedValue, typedUnit: unit, loadEntry: entry, maxTotalKg: maxTotalKg)
    }

    /// A kg TOTAL that already exists (a refreshed template, a copied day) ->
    /// its authored pair in `unit`, or nil provenance when no honest typed
    /// number reproduces the total. Honest means at most 3 decimals in kg, 1
    /// in lb: the precision a lifter could have typed and read back.
    public static func provenanceForTotal(
        _ totalKg: Double,
        unit: LoadUnit,
        loadEntry: LoadEntryMode
    ) throws(LoadIntegrityError) -> Provenance {
        let total = try ExactDecimal.of(totalKg).rounded(2)
        if total.isZero || total.negative { return Provenance(enteredLoad: nil, enteredUnit: nil) }
        let places = unit == .lb ? [1] : [0, 1, 2, 3]
        let totalNumber = total.doubleValue
        let side = loadEntry == .perSide ? totalNumber / 2 : totalNumber
        let typed = unit == .lb ? side / kgPerLb : side
        for p in places {
            let candidate = try ExactDecimal.of(typed).rounded(p).doubleValue
            if candidate <= 0 { continue }
            let back = expectedTotal(try ExactDecimal.of(candidate), unit, loadEntry)
            if back.sameValueAtScale(total) { return Provenance(enteredLoad: candidate, enteredUnit: unit) }
        }
        return Provenance(enteredLoad: nil, enteredUnit: nil)
    }

    // MARK: - drafts

    /// The typed number a draft stands for. A draft that carries an authored
    /// pair is that pair, whatever unit the screen shows now; a draft that
    /// does not is the kg value read in the screen's unit at the one decimal
    /// (lb) or two (kg) the steppers display.
    public static func typedFromDraft(
        entryKg: Double,
        enteredLoad: Double? = nil,
        enteredUnit: LoadUnit? = nil,
        displayUnit: LoadUnit
    ) -> TypedLoad {
        if let enteredLoad, let enteredUnit { return TypedLoad(value: enteredLoad, unit: enteredUnit) }
        let value = displayUnit == .kg
            ? JSNumber.round(entryKg * 100) / 100
            : JSNumber.round((entryKg / kgPerLb) * 10) / 10
        return TypedLoad(value: value, unit: displayUnit)
    }

    // MARK: - display

    /// The number to SHOW for a stored load in `unit`: exactly what was
    /// typed when it was typed in this unit, otherwise the conversion at one
    /// decimal. For a per-side set it is one side.
    public static func shownLoadValue(_ row: DisplayableLoad, unit: LoadUnit) -> Double {
        if let entered = row.enteredLoad, row.enteredUnit == unit, row.loadEntry != nil { return entered }
        let side = row.loadEntry == .perSide ? row.loadKg / 2 : row.loadKg
        let v = unit == .kg ? side : side / kgPerLb
        return JSNumber.round(v * 10) / 10
    }

    // MARK: - repair: restore what the lifter TYPED
    //
    // A dead set whose authored pair contradicts its total still carries the
    // one fact the database accepted as truth: load_kg. The typed number is
    // recovered by SOLVING the trigger for it on the stepper grid (0.5 lb
    // within +-1 lb, 0.25 kg within +-0.5 kg), never by guessing; see the
    // TypeScript for the tie rule.

    /// The step a typed number is assumed to sit on, per unit.
    public static let repairGrid: [LoadUnit: Double] = [.lb: 0.5, .kg: 0.25]
    static let repairWindow: [LoadUnit: Double] = [.lb: 1, .kg: 0.5]
    /// Tolerance for "the recorded number agrees with its candidate".
    static let recordedAgrees: Double = 0.1

    static func matchesInUnit(_ row: AuthoredLoadFields, _ unit: LoadUnit) -> Double? {
        guard let loadKg = row.loadKg else { return nil }
        guard let rawEntry = row.loadEntry, let entry = LoadEntryMode(rawValue: rawEntry),
              jsStringEquals(rawEntry, entry.rawValue) else { return nil }
        let kg = loadKg
        if !kg.isFinite || kg <= 0 { return nil }
        let centre = (unit == .lb ? kg / kgPerLb : kg) / (entry == .perSide ? 2 : 1)
        let step = repairGrid[unit]!
        let window = repairWindow[unit]!
        let lo = JSNumber.ceil((centre - window) / step)
        let hi = JSNumber.floor((centre + window) / step)
        var k = JSNumber.max(lo, 1)
        while k <= hi {
            let typed = k * step // exact: multiples of 0.5 / 0.25 are binary-exact
            let candidate = AuthoredLoadFields(
                loadKg: row.loadKg, loadEntry: rawEntry, enteredLoad: typed,
                enteredUnit: unit.rawValue, loadPctTm: row.loadPctTm
            )
            if isAcceptedAuthoredLoad(candidate, table: .sets).isOK { return typed }
            k += 1
        }
        return nil
    }

    /// Every on-grid typed value that reproduces the total, per unit.
    public static func typedLoadCandidates(_ row: AuthoredLoadFields) -> (lb: Double?, kg: Double?) {
        (matchesInUnit(row, .lb), matchesInUnit(row, .kg))
    }

    /// The typed value + unit whose trigger-exact total is this row's
    /// load_kg, or nil when none exists (or two units tie unresolvably).
    /// Pure; never throws.
    public static func solveTypedLoad(_ row: AuthoredLoadFields) -> TypedLoadSolution? {
        let (lb, kg) = typedLoadCandidates(row)
        if let lb, kg == nil { return TypedLoadSolution(enteredLoad: lb, enteredUnit: .lb) }
        if let kg, lb == nil { return TypedLoadSolution(enteredLoad: kg, enteredUnit: .kg) }
        guard let lb, let kg else { return nil }
        let recorded = row.enteredLoad ?? .nan
        if let raw = row.enteredUnit, let recordedUnit = LoadUnit(rawValue: raw), recorded.isFinite {
            let candidate = recordedUnit == .lb ? lb : kg
            if Swift.abs(candidate - recorded) <= recordedAgrees {
                return TypedLoadSolution(enteredLoad: candidate, enteredUnit: recordedUnit)
            }
        }
        return nil
    }

    /// The row the repair writes: only entered_load and entered_unit change.
    /// The typed pair when it can be solved, otherwise nil/nil (provenance
    /// unknown, the total stays). Every other field is returned as is.
    public static func repairAuthoredLoad<Row: AuthoredLoadRow>(_ row: Row) -> RepairedLoad<Row> {
        let fields = row.authoredLoadFields
        let was = RepairedLoad<Row>.Was(enteredLoad: fields.enteredLoad, enteredUnit: fields.enteredUnit)
        let solved = solveTypedLoad(fields)
        let (lb, kg) = typedLoadCandidates(fields)
        var out = row
        guard let solved else {
            out.setEnteredPair(load: nil, unit: nil)
            return RepairedLoad(row: out, restored: false, was: was, alternative: nil)
        }
        var other: TypedLoadSolution? = nil
        if let lb, let kg {
            other = solved.enteredUnit == .lb
                ? TypedLoadSolution(enteredLoad: kg, enteredUnit: .kg)
                : TypedLoadSolution(enteredLoad: lb, enteredUnit: .lb)
        }
        out.setEnteredPair(load: solved.enteredLoad, unit: solved.enteredUnit)
        return RepairedLoad(row: out, restored: true, was: was, alternative: other)
    }
}

// MARK: - types

/// A row's load fields as the database sees them. The enum columns are raw
/// strings because rows from storage or the network are untrusted until
/// `isAcceptedAuthoredLoad` says otherwise; nil covers both SQL null and an
/// absent key.
public struct AuthoredLoadFields: Equatable, Sendable {
    public var loadKg: Double?
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var loadPctTm: Double?

    public init(
        loadKg: Double? = nil,
        loadEntry: String? = nil,
        enteredLoad: Double? = nil,
        enteredUnit: String? = nil,
        loadPctTm: Double? = nil
    ) {
        self.loadKg = loadKg
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.loadPctTm = loadPctTm
    }
}

/// A row type the repair can rewrite: it exposes its load fields and lets
/// the repair set the authored pair, leaving everything else untouched.
public protocol AuthoredLoadRow {
    var authoredLoadFields: AuthoredLoadFields { get }
    mutating func setEnteredPair(load: Double?, unit: LoadUnit?)
}

extension AuthoredLoadFields: AuthoredLoadRow {
    public var authoredLoadFields: AuthoredLoadFields { self }
    public mutating func setEnteredPair(load: Double?, unit: LoadUnit?) {
        enteredLoad = load
        enteredUnit = unit?.rawValue
    }
}

/// The four derived fields `buildSetLoad` returns.
public struct BuiltLoad: Equatable, Sendable {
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

    public var authoredFields: AuthoredLoadFields {
        AuthoredLoadFields(loadKg: loadKg, loadEntry: loadEntry.rawValue, enteredLoad: enteredLoad, enteredUnit: enteredUnit?.rawValue)
    }
}

/// An authored pair, or nil/nil for unknown provenance.
public struct Provenance: Equatable, Sendable {
    public var enteredLoad: Double?
    public var enteredUnit: LoadUnit?
}

/// A typed number and its unit.
public struct TypedLoad: Codable, Equatable, Sendable {
    public var value: Double
    public var unit: LoadUnit
    public init(value: Double, unit: LoadUnit) {
        self.value = value
        self.unit = unit
    }
}

/// A stored load as a reader sees it.
public struct DisplayableLoad: Equatable, Sendable {
    public var loadKg: Double
    public var loadEntry: LoadEntryMode?
    public var enteredLoad: Double?
    public var enteredUnit: LoadUnit?

    public init(loadKg: Double, loadEntry: LoadEntryMode? = nil, enteredLoad: Double? = nil, enteredUnit: LoadUnit? = nil) {
        self.loadKg = loadKg
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
    }
}

/// A solved typed pair.
public struct TypedLoadSolution: Equatable, Sendable {
    public var enteredLoad: Double
    public var enteredUnit: LoadUnit
    public init(enteredLoad: Double, enteredUnit: LoadUnit) {
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
    }
}

/// What `repairAuthoredLoad` returns.
public struct RepairedLoad<Row: AuthoredLoadRow> {
    public struct Was: Equatable, Sendable {
        public var enteredLoad: Double?
        /// As recorded, which may be a value outside the enum.
        public var enteredUnit: String?
    }
    public var row: Row
    /// true when the lifter's typed number was recovered; false = unknown.
    public var restored: Bool
    /// What the dead row said, for "145 lb (was saved as 65.8 kg)".
    public var was: Was
    /// The other unit's value when BOTH reproduce the total (a tie).
    public var alternative: TypedLoadSolution?
}
