// How a logged set is written, the same on every native screen: the plan's
// last time, the live list, the finish, a past session and a lift's page.
//
//   112.5 kg × 5            a barbell, total load
//   65 lb each × 12         one hand's dumbbell
//   Bodyweight × 8
//   60 kg · 45 s            held for a time
//   110 kg × 5, 5, 4        sets at one load, together
//
// Loads print through DisplayLoad, so a typed one shows as typed.

import Foundation

public struct WrittenSet: Equatable, Sendable {
    /// Always the whole load (AGENTS: load_kg).
    public var kg: Double
    /// `sets.load_entry`: "per_side" is one hand's; nil is unknown, never "total".
    public var entry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var reps: Int
    public var seconds: Int?

    public init(kg: Double, entry: String? = nil, enteredLoad: Double? = nil, enteredUnit: String? = nil, reps: Int, seconds: Int? = nil) {
        self.kg = kg
        self.entry = entry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.reps = reps
        self.seconds = seconds
    }
}

public enum SetWords {
    /// A done-only movement: nothing was lifted or counted.
    static func isTick(_ s: WrittenSet) -> Bool { s.kg == 0 && s.reps == 0 && s.seconds == nil }

    /// "112.5 kg", "65 lb each", "Bodyweight".
    public static func load(_ s: WrittenSet, _ unit: LoadUnit) -> String {
        guard s.kg != 0 else { return "Bodyweight" }
        let isEach = s.entry == "per_side"
        // What was typed is one hand's where the entry says so, and so is the number shown.
        // With no entry recorded nobody knows which it was: the stored total speaks.
        let typed = s.entry == nil ? nil : s.enteredLoad.flatMap { v in s.enteredUnit.flatMap(LoadUnit.init(rawValue:)).map { TypedLoad(value: v, unit: $0) } }
        return DisplayLoad.formatLoadWithUnit(isEach ? s.kg / 2 : s.kg, unit, typed: typed) + (isEach ? " each" : "")
    }

    /// One set: "112.5 kg × 5", "60 kg · 45 s", "Done".
    public static func one(_ s: WrittenSet, _ unit: LoadUnit) -> String { many([s], unit) }

    /// Sets in the order they were done, neighbours at one load together:
    /// "110 kg × 5, 5, 4 · 100 kg × 8".
    public static func many(_ sets: [WrittenSet], _ unit: LoadUnit) -> String {
        var groups: [(load: String, isTimed: Bool, counts: [String])] = []
        for s in sets where !isTick(s) {
            // A timed hold with no load is only its time.
            let load = s.kg == 0 && s.seconds != nil ? "" : load(s, unit), isTimed = s.seconds != nil
            let count = s.seconds.map { "\($0)" } ?? "\(s.reps)"
            if let last = groups.last, last.load == load, last.isTimed == isTimed {
                groups[groups.count - 1].counts.append(count)
            } else {
                groups.append((load, isTimed, [count]))
            }
        }
        if groups.isEmpty { return sets.isEmpty ? "" : "Done" }
        return groups.map { g in
            let counts = g.counts.joined(separator: ", ")
            guard g.isTimed else { return "\(g.load) × \(counts)" }
            return (g.load.isEmpty ? "" : "\(g.load) · ") + "\(counts) s"
        }.joined(separator: " · ")
    }
}
