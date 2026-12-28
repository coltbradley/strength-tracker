// The small decisions of the live workout: what its keys mean and what they
// say. Pure, so each has a test; SessionModel and SessionView only ask.

import Foundation

public enum RpeKey {
    /// While a rest runs, or a superset's round waits for its next member, RPE
    /// is for the set just logged. Once the rest is over it is for the next one.
    public static func ratesLastSet(isResting: Bool, isMidRound: Bool, canRateLast: Bool) -> Bool {
        canRateLast && (isResting || isMidRound)
    }

    /// `last`: "Barbell Squat · Set 2 · 112.5 kg × 5", when that set is what is rated.
    public static func question(last: String?) -> String { last.map { "How hard was \($0)?" } ?? "How hard is the next set?" }
}

/// Which run a lift's next set belongs to (docs/decisions.md, "Live session
/// adaptation": the lifter decides what a set is, not the slot it filled).
public enum NextKind {
    /// The lifter's own choice, else the plan's warm-ups first. Once the work
    /// has begun, a warm-up still owed is not what comes next.
    public static func of(chosen: BracketKind?, warmupsPlanned: Int, warmupsDone: Int, workPlanned: Int, workDone: Int,
                          warmupsSkipped: Bool) -> BracketKind {
        if let chosen { return chosen }
        let hasBegun = workPlanned > 0 && workDone > 0
        return !warmupsSkipped && !hasBegun && warmupsDone < warmupsPlanned ? .warmup : .working
    }
}

extension SessionWords {
    /// The one big key.
    public static func logLabel(isTick: Bool, isWarmup: Bool) -> String { isTick ? "Done" : isWarmup ? "Log warm-up" : "Log set" }
}

/// Reps or seconds as they are typed.
public enum CountEntry {
    /// Digits only, and none that would take it past `most`: what the field
    /// shows is what is logged. `value` nil: nothing typed, so the number stays.
    public static func typed(_ text: String, least: Int = 0, most: Int) -> (text: String, value: Int?) {
        var digits = "", value: Int?
        for c in text {
            guard c.isASCII, let d = c.wholeNumberValue else { continue }
            let next = (value ?? 0) * 10 + d
            if next > most { break }
            digits.append(c)
            value = next
        }
        return (digits, value.map { max($0, least) })
    }
}

/// A timed hold, and the clock that fills its seconds in.
public enum Hold {
    /// What `sets.duration_seconds` is offered, as the PWA's.
    public static let least = 1, most = 7200

    /// Where the seconds start: the last hold here, then last session's, then a minute.
    public static func start(here: Int?, lastTime: Int?) -> Int { here ?? lastTime ?? 60 }

    /// Whole seconds held. From the wall clock, so a locked phone loses none.
    public static func seconds(from start: Date, to now: Date) -> Int {
        Int(min(Double(most), max(Double(least), now.timeIntervalSince(start).rounded(.down))))
    }
}

/// Pull-ups and dips lead with the reps. A load is a belt or a vest, asked for.
public enum AddedLoad {
    /// Whether the load is on screen. One that would be logged always is.
    public static func isShown(isBodyweight: Bool, isAsked: Bool, typed: Double?) -> Bool {
        !isBodyweight || isAsked || typed != 0
    }
}

extension SessionWords {
    /// One tap for the usual reasons, in the lifter's own voice; the field takes any other.
    public static let skipReasons = ["Equipment taken", "Out of time", "Didn’t feel right", "Too tired"]
}

extension SessionWords {
    /// "A1 · superset with Face Pull": what the lifter goes to next, and back from.
    public static func superset(_ tag: String, with partners: [String]) -> String {
        guard let last = partners.last else { return "\(tag) · superset" }
        let rest = partners.dropLast()
        return "\(tag) · superset with " + (rest.isEmpty ? last : rest.joined(separator: ", ") + " and " + last)
    }
}
