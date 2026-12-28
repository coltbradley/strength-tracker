// What the live workout and its finish say, and the small decisions behind
// them. Every load goes through SetWords, so a set reads the same here as on
// a past session's page.

import Foundation

public enum SessionWords {
    /// "12 sets + 1 warm-up": warm-ups are never part of the sets.
    public static func counts(sets: Int, warmups: Int) -> String {
        let work = sets == 1 ? "1 set" : "\(sets) sets"
        let warm = warmups == 1 ? "1 warm-up" : "\(warmups) warm-ups"
        if warmups == 0 { return work }
        return sets == 0 ? warm : "\(work) + \(warm)"
    }

    /// "52 min", "1 h 12 min".
    public static func duration(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds / 60))
        if m < 1 { return "Under a minute" }
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// The finish's first line: "52 min · 12 sets + 1 warm-up".
    public static func lead(seconds: TimeInterval, sets: Int, warmups: Int) -> String {
        duration(seconds) + " · " + (sets + warmups == 0 ? "nothing logged" : counts(sets: sets, warmups: warmups))
    }

    /// Where an exercise is: "Warm-up 1 of 2", "Set 2 of 3", "All 3 sets done", "Set 4" with no plan.
    public static func step(isWarmup: Bool, done: Int, of total: Int) -> String {
        if isWarmup { return "Warm-up \(min(done + 1, max(total, 1))) of \(max(total, 1))" }
        if total == 0 { return "Set \(done + 1)" }
        if done < total { return "Set \(done + 1) of \(total)" }
        return total == 1 ? "Set done" : "All \(total) sets done"
    }

    /// A logged set's place, for the sheets about it: "Set 2", "Warm-up 1".
    public static func place(isWarmup: Bool, number: Int) -> String { "\(isWarmup ? "Warm-up" : "Set") \(number)" }

    /// What follows the load and reps: "RPE 8", "warm-up".
    public static func tail(rpe: Double?, type: SetType?) -> String {
        var parts: [String] = []
        if let rpe { parts.append("RPE \(JSNumber.string(rpe))") }
        switch type {
        case .warmup: parts.append("warm-up")
        case .backoff: parts.append("back-off")
        case .working, nil: break
        }
        return parts.map { " · \($0)" }.joined()
    }

    /// A set still to do: "65 lb each × 10-12". `load` nil: the plan names no weight.
    public static func planned(load: WrittenSet?, tracking: String?, repsMin: Int, repsMax: Int, _ unit: LoadUnit) -> String {
        let weight = load.map { SetWords.load($0, unit) }
        if tracking == "done" { return "Tick when done" }
        if tracking == "time" { return weight.map { "\($0) · timed" } ?? "Timed" }
        let reps = repsMin == repsMax ? "\(repsMin)" : "\(repsMin)-\(repsMax)"
        return weight.map { "\($0) × \(reps)" } ?? "× \(reps)"
    }

    /// The coach's notes on an exercise, whichever of its brackets carries
    /// them, each one once.
    public static func coachNotes(_ notes: [String?]) -> [String] {
        var out: [String] = []
        for n in notes {
            let t = (n ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !out.contains(t) { out.append(t) }
        }
        return out
    }

    /// Why a lift was skipped, as the coach reads it: what was done in its
    /// place, once something was, then the lifter's own words. The column
    /// holds 200 characters, and it is the lifter's words that give way.
    public static func skipReason(did instead: String?, _ reason: String?) -> String? {
        let words = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let all = [instead.map { "Did \($0) instead" }, words.isEmpty ? nil : words].compactMap { $0 }.joined(separator: ". ")
        return all.isEmpty ? nil : String(all.prefix(200))
    }

    /// Nothing left to do: every exercise is met or skipped. An exercise with
    /// no plan is "met" after one set, so while one is open only the lifter
    /// knows whether more is coming, and the editor stays.
    public static func nothingLeft(finished: [Bool], openIsPlanned: Bool) -> Bool {
        !finished.isEmpty && openIsPlanned && finished.allSatisfy { $0 }
    }
}

/// One exercise on the finish.
public struct FinishedLift: Equatable, Sendable {
    public var exerciseId: String
    public var name: String
    public var sets: [WrittenSet]
    public var warmups: [WrittenSet]
    /// The session before this one.
    public var last: [WrittenSet]
    public var isSkipped: Bool
    public var reason: String?
    /// The reps this session has the lifter's heaviest set for (`Bests`).
    public var bests: [Int]

    public init(exerciseId: String, name: String, sets: [WrittenSet], warmups: [WrittenSet], last: [WrittenSet],
                isSkipped: Bool = false, reason: String? = nil, bests: [Int] = []) {
        self.exerciseId = exerciseId
        self.name = name
        self.sets = sets
        self.warmups = warmups
        self.last = last
        self.isSkipped = isSkipped
        self.reason = reason
        self.bests = bests
    }

    /// What was done: "112.5 kg × 5, 5, 4", "Warm-up only · 60 kg × 15",
    /// "Skipped · Grip gone". Planned and neither logged nor skipped is "Not
    /// logged": it may have been done (docs/rules/record.md).
    public func done(_ unit: LoadUnit) -> String {
        if !sets.isEmpty { return SetWords.many(sets, unit) }
        if !warmups.isEmpty { return "Warm-up only · \(SetWords.many(warmups, unit))" }
        return isSkipped ? "Skipped" + because : "Not logged"
    }

    /// Skipped after some of it was done.
    public var skippedRest: String? {
        isSkipped && !(sets.isEmpty && warmups.isEmpty) ? "Skipped the rest" + because : nil
    }

    /// "Last time 110 kg × 5, 5, 4", beside sets it can be read against.
    public func lastTime(_ unit: LoadUnit) -> String? { sets.isEmpty ? nil : Self.lastTime(last, unit) }

    public static func lastTime(_ sets: [WrittenSet], _ unit: LoadUnit) -> String? {
        sets.isEmpty ? nil : "Last time \(SetWords.many(sets, unit))"
    }

    private var because: String { reason.map { " · \($0)" } ?? "" }
}

/// The sets' receipts in one line. Only what a receipt proves counts as saved.
public enum ReceiptWords {
    public static func line(total: Int, saved: Int, needReview: Int) -> String? {
        guard total > 0 else { return nil }
        let waiting = total - saved - needReview
        var parts: [String] = []
        if needReview > 0 { parts.append(needReview == 1 ? "1 needs review" : "\(needReview) need review") }
        if waiting > 0 { parts.append("\(waiting) still on this phone") }
        if parts.isEmpty { return total == 1 ? "Saved" : "All \(total) saved" }
        return parts.joined(separator: " · ")
    }
}

public enum RestRules {
    /// A rest longer than this is not recorded (`rest_seconds_actual <= 3600`).
    public static let longest: TimeInterval = 3600

    /// Where −30 and +30 move the end: never before now. An end at `now` is
    /// the lifter's own, so nothing rings for it.
    public static func moved(_ endsAt: Date, by seconds: Int, now: Date) -> Date {
        max(now, endsAt.addingTimeInterval(TimeInterval(seconds)))
    }

    /// "2:07": whole seconds gone, never one ahead.
    public static func clock(elapsed: TimeInterval) -> String {
        let n = max(0, Int(elapsed))
        return "\(n / 60):\(n % 60 < 10 ? "0" : "")\(n % 60)"
    }

    /// "Rest over · 2:07", while the clock still counts towards the next set's rest.
    public static func overLine(elapsed: TimeInterval) -> String? {
        elapsed > longest ? nil : "Rest over · \(clock(elapsed: elapsed))"
    }
}

/// A second tap on Log set that lands with the first is not a second set
/// (Session.tsx LOG_LOCK_MS).
public struct TapLock: Equatable, Sendable {
    public static let seconds: TimeInterval = 0.2
    private var last: Date?

    public init() {}

    /// Whether this tap counts. Call `hold` once its set is written.
    public func allows(_ now: Date) -> Bool {
        guard let last else { return true }
        let gone = now.timeIntervalSince(last)
        // A clock set back must not lock the button.
        return gone < 0 || gone >= Self.seconds
    }

    public mutating func hold(_ now: Date) { last = now }
}
