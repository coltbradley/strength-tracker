// The day's rows as a table to type in: what each cell shows, the text it opens
// with, and what typed text writes. A load goes through `SetLoad.buildSetLoad`
// and is never rounded; a cell left as it was writes nothing.

import Foundation
import StrengthCore
import StrengthReads

public enum PlanField: String, CaseIterable, Sendable, Hashable {
    case sets, reps, load, rest, rpe, notes

    public var title: String {
        switch self {
        case .sets: "Sets"
        case .reps: "Reps"
        case .load: "Load"
        case .rest: "Rest"
        case .rpe: "RPE"
        case .notes: "Note"
        }
    }
}

public struct PlanCell: Hashable, Sendable {
    public var row: String
    public var field: PlanField
    public init(row: String, field: PlanField) {
        self.row = row
        self.field = field
    }
}

public enum PlanCells {
    /// What the cell shows when nobody types in it.
    public static func shown(_ r: PlanBoardRow, _ field: PlanField, unit: LoadUnit) -> String {
        switch field {
        case .sets: "\(r.sets)"
        case .reps: reps(r)
        case .load:
            if let kg = r.loadKg, kg != 0 { load(kg, r, unit) }
            else if let pct = r.loadPctTm {
                PlanWords.percent(pct) + " TM" + (r.resolvedLoadKg.map { " (\(load($0, r, unit)))" } ?? " (no TM set)")
            } else { "" }
        case .rest: r.restSeconds.map(clock) ?? ""
        case .rpe: r.targetRpe.map(JSNumber.string) ?? ""
        case .notes: r.notes ?? ""
        }
    }

    /// The text a cell opens with: a load as it was typed, in the unit it was typed in.
    public static func editing(_ r: PlanBoardRow, _ field: PlanField, unit: LoadUnit) -> String {
        guard field == .load else { return shown(r, field, unit: unit) }
        let each = r.loadEntry == "per_side" ? " each" : ""
        if let typed = r.enteredLoad, r.loadEntry != nil, let own = r.enteredUnit.flatMap(LoadUnit.init(rawValue:)) {
            return JSNumber.string(typed) + (own == unit ? "" : " \(own.rawValue)") + each
        }
        if let kg = r.loadKg, kg != 0 { return JSNumber.string(Units.toTypedDisplay(each.isEmpty ? kg : kg / 2, unit)) + each }
        return r.loadPctTm.map(PlanWords.percent) ?? ""
    }

    /// Reps are typed only where the plan counts reps.
    public static func canType(_ r: PlanBoardRow, _ field: PlanField) -> Bool {
        field != .reps || r.tracking == nil || r.tracking == "reps"
    }

    /// The empty cell's hint.
    public static func prompt(_ field: PlanField) -> String {
        switch field {
        case .load: "By feel"
        case .rest, .rpe: "None"
        case .notes: "Add a note"
        case .sets, .reps: ""
        }
    }

    /// The patch for typed text; empty when it says what the row already says.
    /// Throws `PlanEditError.refused` with the reason, before anything is sent.
    public static func patch(_ r: PlanBoardRow, _ field: PlanField, typed: String, unit: LoadUnit, equipment: String?) throws -> [String: PlanValue] {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != editing(r, field, unit: unit) else { return [:] }
        switch field {
        case .sets:
            guard let n = Int(text), (1...20).contains(n) else { throw no("Sets are a whole number from 1 to 20.") }
            return n == r.sets ? [:] : ["sets": .int(n)]
        case .reps:
            let (low, high) = try repRange(text)
            var p: [String: PlanValue] = [:]
            if low != r.repsMin { p["reps_min"] = .int(low) }
            if high != r.repsMax { p["reps_max"] = .int(high) }
            return p
        case .load: return try load(r, text, unit: unit, equipment: equipment)
        case .rest:
            let next = try rest(text)
            return next == r.restSeconds ? [:] : ["rest_seconds": PlanValue(next)]
        case .rpe:
            guard !text.isEmpty else { return r.targetRpe == nil ? [:] : ["target_rpe": .null] }
            guard let v = number(text), (5...10).contains(v), (v * 2).rounded() == v * 2 else { throw no("A target RPE is 5 to 10, in halves.") }
            return v == r.targetRpe ? [:] : ["target_rpe": .number(v)]
        case .notes:
            let next = text.isEmpty ? nil : text
            return next == r.notes ? [:] : ["notes": PlanValue(next)]
        }
    }

    // MARK: Reading what was typed

    static func no(_ why: String) -> PlanEditError { .refused(why) }

    /// A comma is a decimal point, and nothing else is guessed.
    static func number(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let v = Double(t), v.isFinite else { return nil }
        return v
    }

    static func repRange(_ text: String) throws -> (Int, Int) {
        let parts = text.split(omittingEmptySubsequences: false) { "-\u{2013}".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), let low = Int(parts[0]), let high = Int(parts[parts.count - 1]), (1...100).contains(low), (1...100).contains(high),
              low <= high else { throw no("Reps are a number from 1 to 100, or a range such as 8-10.") }
        return (low, high)
    }

    /// "2:00", "90", "90 s", "2 min". A small bare number could be either, so it is asked for again.
    static func rest(_ text: String) throws -> Int? {
        guard !text.isEmpty else { return nil }
        let ask = no("Write a rest as 2:00, 90 s or 2 min.")
        let t = text.lowercased()
        var seconds: Double?
        if t.contains(":") {
            let p = t.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2, p[1].count == 2, let m = Int(p[0]), let s = Int(p[1]), m >= 0, (0..<60).contains(s) else { throw ask }
            seconds = Double(m * 60 + s)
        } else if t.hasSuffix("min") {
            seconds = number(t.dropLast(3).trimmingCharacters(in: .whitespaces)).map { $0 * 60 }
        } else if t.hasSuffix("s") {
            seconds = number(t.dropLast().trimmingCharacters(in: .whitespaces))
        } else if let n = number(t), n >= 15 {
            seconds = n
        }
        guard let seconds, seconds == seconds.rounded() else { throw ask }
        guard (0...3600).contains(seconds) else { throw no("A rest is at most 60 minutes.") }
        return Int(seconds)
    }

    /// "100", "102.5 kg", "65 lb each", "80%". A number with no unit is in the
    /// account's; one with no "each" or "total" keeps how the row was entered,
    /// or takes the exercise's own way.
    static func load(_ r: PlanBoardRow, _ text: String, unit: LoadUnit, equipment: String?) throws -> [String: PlanValue] {
        guard !text.isEmpty else {
            var p: [String: PlanValue] = [:]
            if r.loadKg != nil || r.loadEntry != nil || r.enteredLoad != nil {
                p = ["load_kg": .null, "load_entry": .null, "entered_load": .null, "entered_unit": .null]
            }
            if r.loadPctTm != nil { p["load_pct_tm"] = .null }
            return p
        }
        let ask = no("Write a load such as 100, 102.5 kg, 65 lb each or 80%. Leave it blank for by feel.")
        var t = text.lowercased()
        func take(_ ending: String) -> Bool {
            guard t.hasSuffix(ending) else { return false }
            t = String(t.dropLast(ending.count)).trimmingCharacters(in: .whitespaces)
            return true
        }
        if take("tm") || t.hasSuffix("%") {
            guard take("%"), let pct = number(t), pct > 0, pct <= 200, (pct * 100).rounded() == pct * 100 else {
                throw no("A share of the training max is above 0% and at most 200%.")
            }
            if pct == r.loadPctTm { return [:] }
            return ["load_kg": .null, "load_entry": .null, "entered_load": .null, "entered_unit": .null, "load_pct_tm": .number(pct)]
        }
        var said: LoadEntryMode?
        if take("each") { said = .perSide } else if take("total") { said = .total }
        let typedUnit: LoadUnit = take("kg") ? .kg : take("lbs") || take("lb") ? .lb : unit
        guard let value = number(t), value > 0 else { throw ask }
        // A row with a load and no entry on record holds a total: that is all anyone knows of it.
        let known = r.loadEntry.flatMap(LoadEntryMode.init(rawValue:)) ?? (r.loadKg == nil ? nil : .total)
        let entry = said ?? LoadEntry.resolveLoadEntry(LoadEntryInput(prescribed: known, equipment: equipment, name: r.exerciseName))
        let built = try build(value, typedUnit, entry)
        if built.enteredLoad == r.enteredLoad, built.enteredUnit?.rawValue == r.enteredUnit, built.loadEntry.rawValue == r.loadEntry { return [:] }
        return try PlanEditor.rowPatch(sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax, restSeconds: r.restSeconds, load: built)
            .filter { loadKeys.contains($0.key) }
    }

    /// Not a `catch let e as` in `load`: that crashed the compiler (Swift 6.3.3, 2026-12-28).
    private static func build(_ value: Double, _ unit: LoadUnit, _ entry: LoadEntryMode) throws -> BuiltLoad {
        let made = Result { try SetLoad.buildSetLoad(typedValue: value, typedUnit: unit, loadEntry: entry) }
        return try made.mapError { error -> any Error in
            guard let refused = error as? LoadIntegrityError else { return error }
            return no(refused.message)
        }.get()
    }

    /// "82.5" typed on a board in kg is "82.5 kg" on one in lb.
    static func inUnit(_ text: String, _ unit: LoadUnit) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = t.prefix { $0.isNumber || $0 == "." || $0 == "," }, rest = t.dropFirst(number.count).trimmingCharacters(in: .whitespaces)
        guard !number.isEmpty, ["", "each", "total"].contains(rest.lowercased()) else { return text }
        return "\(number) \(unit.rawValue)" + (rest.isEmpty ? "" : " \(rest)")
    }

    static let loadKeys: Set<String> = ["load_kg", "load_entry", "entered_load", "entered_unit", "load_pct_tm"]

    // MARK: Writing

    static func reps(_ r: PlanBoardRow) -> String {
        switch r.tracking {
        case "done": "Done"
        case "time": "Timed"
        default: r.repsMin == r.repsMax ? "\(r.repsMin)" : "\(r.repsMin)-\(r.repsMax)"
        }
    }

    static func load(_ kg: Double, _ r: PlanBoardRow, _ unit: LoadUnit) -> String {
        SetWords.load(WrittenSet(kg: kg, entry: r.loadEntry, enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, reps: 0), unit)
    }

    static func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
}

extension PlanBoardRow {
    /// What the row holds now for the keys of a patch.
    func values(for keys: some Sequence<String>) -> [String: PlanValue] {
        var out: [String: PlanValue] = [:]
        for key in keys { out[key] = value(key) }
        return out
    }

    private func value(_ key: String) -> PlanValue? {
        switch key {
        case "sets": .int(sets)
        case "reps_min": .int(repsMin)
        case "reps_max": .int(repsMax)
        case "rest_seconds": PlanValue(restSeconds)
        case "notes": PlanValue(notes)
        case "load_kg": PlanValue(loadKg)
        case "load_pct_tm": PlanValue(loadPctTm)
        case "load_entry": PlanValue(loadEntry)
        case "entered_load": PlanValue(enteredLoad)
        case "entered_unit": PlanValue(enteredUnit)
        case "target_rpe": PlanValue(targetRpe)
        case "set_type": PlanValue(setTypeName)
        case "superset_group": PlanValue(supersetGroup)
        default: nil
        }
    }
}
