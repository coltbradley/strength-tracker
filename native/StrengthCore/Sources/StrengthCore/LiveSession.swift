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
