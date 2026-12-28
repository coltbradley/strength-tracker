// A past session as the Record's list needs it, and the weeks that list is cut into.

import Foundation

public struct PastSession: Equatable, Sendable, Identifiable {
    public var id: String
    public var started: Date
    public var ended: Date?
    /// The planned day's name; nil for a session with no plan.
    public var label: String?
    /// The names of its lifts, in the order they were finished.
    public var lifts: [String]
    /// The sets of each lift, by its id.
    public var liftSets: [String: Int]
    /// Every set logged in it; nil when that is not known.
    public var sets: Int?
    /// Something of it is only on this phone.
    public var isUnsent: Bool
    /// The one lift the list is about, and its sets.
    var only: Only?

    struct Only: Equatable, Sendable {
        var name: String
        var sets: Int
    }

    public init(id: String, started: Date, ended: Date?, label: String?, lifts: [String], liftSets: [String: Int] = [:], sets: Int?, isUnsent: Bool = false) {
        self.id = id
        self.started = started
        self.ended = ended
        self.label = label
        self.lifts = lifts
        self.liftSets = liftSets
        self.sets = sets
        self.isUnsent = isUnsent
    }
}

enum PastWeek {
    /// The first day of the week `day` is in, in days since 1970, which began on a Thursday. `startsOn`: 0 is Sunday.
    static func start(_ day: Int, _ startsOn: Int) -> Int { day - ((day + 4 - startsOn) % 7 + 7) % 7 }
    /// For what the server counts by week, which is always from Monday.
    static func monday(_ day: Int) -> Int { start(day, 1) }

    static func title(_ week: Int, _ now: Int?, _ today: String) -> String {
        if week == now { return "This week" }
        if week + 7 == now { return "Last week" }
        return "Week of \(Dates.day(Dates.day(fromNumber: week), today: today))"
    }
}
