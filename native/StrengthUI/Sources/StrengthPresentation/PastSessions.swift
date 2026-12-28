// The Record tab's list of sessions, by week, newest first.

import Foundation

public struct PastSession: Equatable, Sendable, Identifiable {
    public var id: String
    public var started: Date
    public var ended: Date?
    /// The planned day's name; nil for a session with no plan.
    public var label: String?
    /// The names of its lifts, in the order they were finished.
    public var lifts: [String]
    /// Every set logged in it; nil when that is not known.
    public var sets: Int?

    public init(id: String, started: Date, ended: Date?, label: String?, lifts: [String], sets: Int?) {
        self.id = id
        self.started = started
        self.ended = ended
        self.label = label
        self.lifts = lifts
        self.sets = sets
    }
}

public struct PastWeek: Equatable, Sendable, Identifiable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var session: PastSession
        /// Days since 1970, on the lifter's calendar.
        var day: Int
        public var id: String { session.id }
        public var title: String { SessionPage.title(label: session.label, lifts: session.lifts) }
        /// "Tue 22 Dec · 70 min · 18 sets". Asked for by the rows on screen only.
        public func line(today: String) -> String {
            SessionPage.line(day: Dates.day(fromNumber: day), started: session.started, ended: session.ended, sets: session.sets, rpe: nil, today: today)
        }
    }

    /// Its Monday, in days since 1970.
    public var id: Int
    public var title: String
    public var rows: [Row]

    /// `sessions` newest first, and they stay in that order.
    public static func list(_ sessions: [PastSession], today: String, timeZone: TimeZone) -> [PastWeek] {
        let now = Dates.dayNumber(today).map(monday)
        var weeks: [PastWeek] = []
        for s in sessions {
            // Arithmetic, not a calendar: a long history is grouped on every redraw.
            let day = Int(((s.started.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: s.started))) / 86_400).rounded(.down))
            let week = monday(day)
            if weeks.last?.id != week { weeks.append(PastWeek(id: week, title: title(week, now, today), rows: [])) }
            weeks[weeks.count - 1].rows.append(Row(session: s, day: day))
        }
        return weeks
    }

    /// 1970-01-01 was a Thursday.
    static func monday(_ day: Int) -> Int { day - ((day + 3) % 7 + 7) % 7 }

    static func title(_ week: Int, _ now: Int?, _ today: String) -> String {
        if week == now { return "This week" }
        if week + 7 == now { return "Last week" }
        return "Week of \(Dates.day(Dates.day(fromNumber: week), today: today))"
    }
}
