// How a planned workout is written on Today, Program and in the plan editor:
//
//   3×3-5 @ 112.5 kg        a barbell, total load
//   3×10-12 @ 65 lb each    one hand's dumbbell, as SetWords writes a logged set
//   3×5 @ 80% TM (no TM set)
//   12 sets + 1 warm-up
//   Done · 52 min · 13 sets

import Foundation

/// One planned row, as the plan stores it.
public struct PlannedLine: Equatable, Sendable {
    public var sets: Int
    public var repsMin: Int
    public var repsMax: Int
    /// "reps", "done" or "time"; nil reads as reps.
    public var tracking: String?
    /// The whole load, a percentage already worked out; nil when there is none.
    public var kg: Double?
    /// Already a percent: 75 is 75%.
    public var pctTm: Double?
    public var entry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?

    public init(sets: Int, repsMin: Int, repsMax: Int, tracking: String? = nil, kg: Double? = nil, pctTm: Double? = nil,
                entry: String? = nil, enteredLoad: Double? = nil, enteredUnit: String? = nil) {
        self.sets = sets
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.tracking = tracking
        self.kg = kg
        self.pctTm = pctTm
        self.entry = entry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
    }
}

public enum PlanWords {
    public static func line(_ p: PlannedLine, _ unit: LoadUnit) -> String { written("\(p.sets)×\(reps(p))", p, unit) }

    /// The next one of its sets: "3-5 @ 112.5 kg", "10 reps". nil when the plan asks for neither.
    public static func oneSet(_ p: PlannedLine, _ unit: LoadUnit) -> String? {
        let count = reps(p), words = written(count, p, unit)
        guard words == count else { return p.tracking == "done" ? nil : words }
        return p.tracking == "done" || p.tracking == "time" ? nil : words == "1" ? "1 rep" : "\(words) reps"
    }

    /// "plan 100 kg", beside a number staged from it (docs/rules/loads.md): the
    /// coach's own number in the coach's own unit, a percentage's in `unit`,
    /// and kg where only the stored total is known. Beside one hand's number a
    /// whole load says "in all". nil when the staged number is the plan's own.
    public static func source(_ p: PlannedLine, beside staged: Double, _ mode: LoadEntryMode, _ unit: LoadUnit) -> String? {
        guard let kg = p.kg, kg > 0 else { return nil }
        // A percentage comes to a whole load, however the row says it is held.
        let entry = p.pctTm == nil ? p.entry : nil
        let typedIn = p.enteredLoad == nil ? nil : p.enteredUnit.flatMap(LoadUnit.init(rawValue:))
        let quoteUnit = p.pctTm == nil ? typedIn ?? .kg : unit
        let isEach = entry == LoadEntryMode.perSide.rawValue
        let words = SetWords.load(WrittenSet(kg: kg, entry: entry, enteredLoad: p.enteredLoad, enteredUnit: p.enteredUnit, reps: 0), quoteUnit)
        if isEach == (mode == .perSide), words == DisplayLoad.formatTyped(staged, unit) + (isEach ? " each" : "") { return nil }
        return "plan \(words)" + (mode == .perSide && !isEach ? " in all" : "")
    }

    private static func reps(_ p: PlannedLine) -> String {
        switch p.tracking {
        case "done": "done"
        case "time": "timed"
        default: p.repsMin == p.repsMax ? "\(p.repsMin)" : "\(p.repsMin)-\(p.repsMax)"
        }
    }

    private static func written(_ scheme: String, _ p: PlannedLine, _ unit: LoadUnit) -> String {
        if let kg = p.kg {
            // No load to add is no load to write.
            guard kg != 0 else { return scheme }
            return scheme + " @ " + SetWords.load(WrittenSet(kg: kg, entry: p.entry, enteredLoad: p.enteredLoad, enteredUnit: p.enteredUnit, reps: 0), unit)
        }
        if let pct = p.pctTm { return scheme + " @ \(percent(pct)) TM (no TM set)" }
        return scheme
    }

    /// `load_pct_tm` is stored as a percent, never a fraction.
    public static func percent(_ pct: Double) -> String { "\(DisplayLoad.text(pct))%" }

    /// "12 sets + 1 warm-up": warm-ups are never part of the target.
    public static func sets(working: Int, warmups: Int) -> String {
        if working == 0 { return warmups == 0 ? "" : count(warmups, "warm-up set") }
        return count(working, "set") + (warmups == 0 ? "" : " + " + count(warmups, "warm-up"))
    }

    /// "4 exercises · 12 sets + 1 warm-up", on every device. "" for a day with none.
    public static func day(exercises: Int, working: Int, warmups: Int) -> String {
        guard exercises > 0 else { return "" }
        return [count(exercises, "exercise"), sets(working: working, warmups: warmups)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    public static func count(_ n: Int, _ thing: String) -> String { "\(n) \(thing)\(n == 1 ? "" : "s")" }

    /// Each different note once, in the order the plan holds them.
    public static func notes(_ all: [String?]) -> [String] {
        var out: [String] = []
        for note in all {
            guard let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, !out.contains(n) else { continue }
            out.append(n)
        }
        return out
    }

    /// "2 done · 1 to go": counts, never a ratio, and nothing for a zero. "" is an empty week.
    public static func week(done: Int, toGo: Int, missed: Int, skipped: Int) -> String {
        [(done, "done"), (toGo, "to go"), (missed, "missed"), (skipped, "skipped")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
    }

    /// "This week", "Next week", "Week from Mon 11 Jan".
    public static func weekName(_ away: Int, from first: String) -> String {
        switch away {
        case 0: "This week"
        case 1: "Next week"
        case -1: "Last week"
        default: "Week from \(first)"
        }
    }

    /// "Done · 52 min · 13 sets". What is not known is left out, and a finish
    /// the server has not confirmed says where it is.
    public static func finished(minutes: Int?, sets: Int?, warmups: Int = 0, onPhone: Bool) -> String {
        [onPhone ? "Done on this phone" : "Done", minutes.flatMap(length), sets.map { SessionWords.counts(sets: $0 - warmups, warmups: warmups) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func length(_ minutes: Int) -> String? {
        guard minutes > 0 else { return nil }
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m) min" : m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
