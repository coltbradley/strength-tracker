// Per-side (unilateral) load convention. Port of pwa/src/lib/loadEntry.ts
// (the pure part: `getLoadEntryOverride` reads the per-exercise pref and
// arrives with the Swift `Settings` type).
//
// THE RULE: `sets.load_kg` is ALWAYS the TOTAL system load. `load_entry`
// records only how the lifter EXPRESSED it:
//   total     the typed number is the whole system (a barbell, a stack, or
//             ONE implement moved on its own: a single-arm row is total)
//   per_side  the typed number is one side and both sides move together
//             (a pair of dumbbells): load_kg = 2 x typed
//   nil       not asserted (historic rows). Never write nil for a new set,
//             and never READ nil as "total".

import Foundation

public enum LoadEntry {
    /// Equipment whose exercises MAY be loaded one implement per hand.
    static let perSideEquipment = ["dumbbell", "kettlebell"]

    /// `kettlebells` is the free-exercise-db spelling; `kettlebell` the curated one.
    static func isPerSideEquipment(_ equipment: String?) -> Bool {
        guard let equipment else { return false }
        let e = equipment.lowercased()
        return perSideEquipment.contains { jsStartsWith(e, $0) }
    }

    /// The free-exercise-db equipment string for "no implement at all".
    /// Exact match: nil (nothing asserted) is NOT "this movement has no load".
    public static func isBodyweightEquipment(_ equipment: String?) -> Bool {
        guard let equipment else { return false }
        return jsStringEquals(equipment.lowercased(), "body only")
    }

    /// Movement names that are explicitly ONE limb at a time. These are
    /// 'total': the load is honest, it is the REPS that are per side.
    ///
    /// The TypeScript is one case-insensitive regex:
    ///
    ///   \b(?:single|one|1)[- ]?(?:arm|armed|leg|legged|side|sided|hand|handed)\b
    ///   |\balternat(?:e|es|ed|ing)\b|\bunilateral\b|\bsplit squats?\b
    ///   |\blunges?\b|\bstep[- ]?ups?\b
    ///
    /// It is matched here by hand rather than with Swift `Regex`, for two
    /// reasons. JavaScript's `\b` and `/i` (without `/u`) are ASCII-only and
    /// work on UTF-16 code units, which Swift's defaults are not; and the
    /// Swift 6.0 options that should restore those semantics
    /// (`.matchingSemantics(.unicodeScalar)` with `.wordBoundaryKind(.simple)`)
    /// fail to see a word boundary at the start of the string, so
    /// "1-Arm Dumbbell Snatch" did not match (a shared vector caught it).
    /// Each alternative is a sequence of literal choices ("" makes a part
    /// optional), bounded by `\b` on both sides; every way through the
    /// choices is tried, which is all the backtracking the regex can do.
    static let unilateralAlternatives: [[[String]]] = [
        [["single", "one", "1"], ["-", " ", ""], ["arm", "armed", "leg", "legged", "side", "sided", "hand", "handed"]],
        [["alternat"], ["e", "es", "ed", "ing"]],
        [["unilateral"]],
        [["split squat"], ["s", ""]],
        [["lunge"], ["s", ""]],
        [["step"], ["-", " ", ""], ["up"], ["s", ""]],
    ]

    static func isUnilateralName(_ name: String) -> Bool {
        // /i on an ASCII pattern: only ASCII letters fold (JavaScript's
        // Canonicalize refuses to map a non-ASCII character to ASCII).
        let u: [UInt16] = name.utf16.map { ($0 >= 65 && $0 <= 90) ? $0 + 32 : $0 }
        func isWord(_ i: Int) -> Bool {
            guard i >= 0 && i < u.count else { return false }
            let c = u[i]
            return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95
        }
        func boundary(_ i: Int) -> Bool { isWord(i - 1) != isWord(i) }
        func literal(_ s: String, at i: Int) -> Int? {
            var j = i
            for c in s.utf16 {
                guard j < u.count, u[j] == c else { return nil }
                j += 1
            }
            return j
        }
        func ends(_ parts: ArraySlice<[String]>, from i: Int) -> [Int] {
            guard let first = parts.first else { return [i] }
            return first.flatMap { option in literal(option, at: i).map { ends(parts.dropFirst(), from: $0) } ?? [] }
        }
        for start in 0...u.count where boundary(start) {
            for alternative in unilateralAlternatives where ends(alternative[...], from: start).contains(where: boundary) {
                return true
            }
        }
        return false
    }

    /// The default when nobody has asserted anything: a dumbbell movement
    /// not named as one-limb work is a PAIR. Everything else is total.
    public static func defaultLoadEntry(equipment: String?, name: String) -> LoadEntryMode {
        guard let equipment, jsStringEquals(equipment.lowercased(), "dumbbell") else { return .total }
        return isUnilateralName(name) ? .total : .perSide
    }

    /// How this exercise's load is expressed, most specific first: the
    /// user's own override, then the prescription, then the guess.
    public static func resolveLoadEntry(_ input: LoadEntryInput) -> LoadEntryMode {
        input.override ?? input.prescribed ?? defaultLoadEntry(equipment: input.equipment, name: input.name)
    }

    /// Whether to offer the total/per-side control at all.
    public static func offersLoadEntry(_ input: LoadEntryInput) -> Bool {
        input.override != nil || input.prescribed == .perSide || isPerSideEquipment(input.equipment)
    }

    /// entered value -> the TOTAL that goes in `load_kg`.
    public static func totalKg(_ enteredKg: Double, _ entry: LoadEntryMode) -> Double {
        entry == .perSide ? enteredKg * 2 : enteredKg
    }

    /// stored total -> the value to show and type.
    public static func enteredKg(_ totalLoadKg: Double, _ entry: LoadEntryMode) -> Double {
        entry == .perSide ? totalLoadKg / 2 : totalLoadKg
    }
}

public struct LoadEntryInput: Equatable, Sendable {
    /// the user's own per-exercise choice (synced per-exercise pref)
    public var override: LoadEntryMode?
    /// what the coach's prescription asserts, when it asserts anything
    public var prescribed: LoadEntryMode?
    public var equipment: String?
    public var name: String

    public init(override: LoadEntryMode? = nil, prescribed: LoadEntryMode? = nil, equipment: String?, name: String) {
        self.override = override
        self.prescribed = prescribed
        self.equipment = equipment
        self.name = name
    }
}
