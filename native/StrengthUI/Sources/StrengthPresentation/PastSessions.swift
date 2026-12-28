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
        public var title: String { SessionPage.title(session: session.id, label: session.label, lifts: session.lifts) }
        /// "Tue 22 Dec · 70 min · 18 sets". Asked for by the rows on screen only.
        public func line(today: String) -> String {
            SessionPage.line(day: Dates.day(fromNumber: day), started: session.started, ended: session.ended, sets: session.sets, rpe: nil, today: today)
        }
    }

    /// Its first day, in days since 1970.
    public var id: Int
    public var title: String
    public var rows: [Row]

    /// `sessions` newest first, and they stay in that order. `startsOn`: 0 is Sunday.
    public static func list(_ sessions: [PastSession], today: String, timeZone: TimeZone, startsOn: Int = 1) -> [PastWeek] {
        let now = Dates.dayNumber(today).map { start($0, startsOn) }
        var weeks: [PastWeek] = []
        for s in sessions {
            // Arithmetic, not a calendar: a long history is grouped on every redraw.
            let day = Int(((s.started.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: s.started))) / 86_400).rounded(.down))
            let week = start(day, startsOn)
            if weeks.last?.id != week { weeks.append(PastWeek(id: week, title: title(week, now, today), rows: [])) }
            weeks[weeks.count - 1].rows.append(Row(session: s, day: day))
        }
        return weeks
    }

    /// The first day of the week `day` is in. 1970-01-01 was a Thursday.
    static func start(_ day: Int, _ startsOn: Int) -> Int { day - ((day + 4 - startsOn) % 7 + 7) % 7 }
    /// For what the server counts by week, which is always from Monday.
    static func monday(_ day: Int) -> Int { start(day, 1) }

    static func title(_ week: Int, _ now: Int?, _ today: String) -> String {
        if week == now { return "This week" }
        if week + 7 == now { return "Last week" }
        return "Week of \(Dates.day(Dates.day(fromNumber: week), today: today))"
    }
}

/// A week of what a search found: past sessions beside runs, ski days and the rest, newest first.
public struct FoundWeek: Equatable, Sendable, Identifiable {
    public enum Row: Equatable, Sendable, Identifiable {
        case session(PastWeek.Row)
        case activity(RecordTimeline.Row)
        public var id: String {
            switch self {
            case .session(let s): "session:\(s.id)"
            case .activity(let a): a.id
            }
        }
        var at: Date {
            switch self {
            case .session(let s): s.session.started
            case .activity(let a): a.at
            }
        }
    }

    /// Its first day, in days since 1970.
    public var id: Int
    public var title: String
    public var rows: [Row]

    /// Both by weeks that start on the same day.
    public static func list(_ sessions: [PastWeek], _ activities: [RecordTimeline.Week]) -> [FoundWeek] {
        var by: [Int: FoundWeek] = [:]
        for w in sessions { by[w.id] = FoundWeek(id: w.id, title: w.title, rows: w.rows.map(Row.session)) }
        for w in activities { by[w.id, default: FoundWeek(id: w.id, title: w.title, rows: [])].rows += w.rows.map(Row.activity) }
        return by.values.sorted { $0.id > $1.id }.map { week in
            var week = week
            week.rows.sort { $0.at != $1.at ? $0.at > $1.at : $0.id > $1.id }
            return week
        }
    }
}
