// Everything done, in one list by week, as the Mac shows it (the iPhone's is
// RecordList.swift): past sessions beside runs, ski days, walks and hikes. Counts and days only; nothing here is a score.

import Foundation
import StrengthReads

/// Lowercase words without accents or punctuation, to find by.
public enum SearchWords {
    public static func key(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: " ")
    }

    /// The words asked for, ready to look for: made once a search, not once a row.
    static func asked(_ search: String) -> [Substring] { key(search).split(separator: " ") }

    /// "tuesday december", so a day is found by its whole name as well as "Tue 22 Dec".
    static func names(ofDay day: String) -> String {
        guard let n = Dates.dayNumber(day), let month = Int(day.dropFirst(5).prefix(2)), (1...12).contains(month) else { return "" }
        return FindSessions.weekdays[((n + 3) % 7 + 7) % 7] + " " + FindSessions.months[month - 1]
    }
}

public enum RecordFilter: String, CaseIterable, Identifiable, Sendable {
    case all, lifting, running, skiing
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .all: "All"
        case .lifting: "Lifting"
        case .running: "Running"
        case .skiing: "Skiing"
        }
    }
    public var nothing: String {
        switch self {
        case .all: "Nothing recorded yet."
        case .lifting: "No sessions yet. The ones you log on the iPhone appear here."
        case .running: "No runs yet. They appear here after a sync."
        case .skiing: "No ski days yet. They appear here after a sync."
        }
    }
}

public struct RecordTimeline: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case lifting, running, skiing
        /// A walk or a hike, or what the watch calls something else.
        case other
    }

    public struct Row: Equatable, Sendable, Identifiable {
        /// Its page's key, "session:…" or "activity:…": the two never share one.
        public var id: String
        /// The session's or the activity's own id.
        public var source: String
        public var kind: Kind
        public var title: String
        /// "Tue 22 Dec · 70 min · 18 sets".
        public var line: String
        /// The lifts of a session, on a second line; nil when the title already names them.
        public var detail: String?
        public var symbol: String
        /// What the search looks in.
        var key: String
        var at: Date
        var day: Int
        /// The page it opens; `id` is that page's key.
        public var page: DeskPage { kind == .lifting ? .session(source) : .activity(source) }
    }

    public struct Week: Equatable, Sendable, Identifiable {
        /// Its first day, in days since 1970.
        public var id: Int
        public var title: String
        public var rows: [Row]
    }

    /// Newest first.
    var rows: [Row]
    /// Older runs exist than the ones read: the list of everything stops at the oldest read.
    public var hasOlderActivities: Bool
    var oldestActivity: Date?
    var today: String

    /// A read that gave no answer is nil, and what it holds is simply not in the list.
    public static func build(history: HistoryPage?, activities: ActivityPage?, lifts: SessionLifts?, today: String, timeZone: TimeZone) -> RecordTimeline {
        let done = (history.map { sessions($0, lifts, today, timeZone) } ?? []) + (activities.map { efforts($0, today, timeZone) } ?? [])
        return RecordTimeline(
            rows: done.sorted { $0.at != $1.at ? $0.at > $1.at : $0.id > $1.id },
            hasOlderActivities: activities?.hasOlder == true,
            oldestActivity: activities?.activities.compactMap { Dates.instant($0.startedAt) }.min(), today: today)
    }

    /// The weeks that match, newest first. `startsOn`: 0 is Sunday.
    public func weeks(_ filter: RecordFilter, search: String = "", startsOn: Int = 1) -> [Week] {
        let now = Dates.dayNumber(today).map { PastWeek.start($0, startsOn) }
        let asked = SearchWords.asked(search)
        var out: [Week] = []
        for row in rows where holds(row, filter) && asked.allSatisfy({ row.key.contains($0) }) {
            let week = PastWeek.start(row.day, startsOn)
            if out.last?.id != week { out.append(Week(id: week, title: PastWeek.title(week, now, today), rows: [])) }
            out[out.count - 1].rows.append(row)
        }
        return out
    }

    public func row(_ id: String) -> Row? { rows.first { $0.id == id } }

    /// Whether older rows of this filter are still on the server.
    public func hasOlder(_ filter: RecordFilter) -> Bool { hasOlderActivities && filter != .lifting }

    private func holds(_ row: Row, _ filter: RecordFilter) -> Bool {
        switch filter {
        // Below the oldest activity read, sessions alone would look like weeks without a run.
        case .all: !hasOlderActivities || oldestActivity.map { row.at >= $0 } ?? true
        case .lifting: row.kind == .lifting
        case .running: row.kind == .running
        case .skiing: row.kind == .skiing
        }
    }

    // MARK: Rows

    static func sessions(_ page: HistoryPage, _ lifts: SessionLifts?, _ today: String, _ timeZone: TimeZone) -> [Row] {
        let counts = Dictionary(page.setCounts.map { ($0.sessionId, $0.totalSets) }, uniquingKeysWith: { a, _ in a })
        let days = Dictionary(page.days.map { ($0.id, DayTitle.of($0.label, index: $0.dayIndex)) }, uniquingKeysWith: { a, _ in a })
        let names = Dictionary((lifts?.exercises ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return page.sessions.compactMap { s in
            guard let started = Dates.instant(s.startedAt) else { return nil }
            let day = Dates.localDate(started, timeZone)
            let label = s.plannedWorkoutId.flatMap { days[$0] }, done = (lifts?.lifts[s.id] ?? []).compactMap { names[$0] }
            let title = SessionPage.title(session: s.id, label: label, lifts: done)
            // The server answered, so a session with no row in the counts has no sets.
            let line = SessionPage.line(day: day, started: started, ended: s.endedAt.flatMap(Dates.instant), sets: counts[s.id] ?? 0, rpe: s.sessionRpe, today: today)
            return Row(id: "session:\(s.id)", source: s.id, kind: .lifting, title: title, line: line,
                       detail: done.isEmpty || (label == nil && done.count <= 2) ? nil : done.joined(separator: ", "),
                       symbol: Sport.symbol("strength"), key: SearchWords.key(([title, line, SearchWords.names(ofDay: day)] + done).joined(separator: " ")), at: started,
                       day: Dates.dayNumber(day) ?? 0)
        }
    }

    static func efforts(_ page: ActivityPage, _ today: String, _ timeZone: TimeZone) -> [Row] {
        // The watch's own copy of a lifting session is that session again.
        page.activities.filter { $0.sport != "strength" }.compactMap { a in
            guard let started = Dates.instant(a.startedAt) else { return nil }
            let day = Dates.localDate(started, timeZone), row = ActivityListModel.row(a, day, [])
            let line = [Dates.day(day, today: today), row.facts, a.perceivedRpe.map { "RPE \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return Row(id: "activity:\(a.id)", source: a.id, kind: a.sport == "ski" ? .skiing : Sport.isRun(a.sport) ? .running : .other,
                       title: row.title, line: line, detail: nil, symbol: row.symbol,
                       key: SearchWords.key("\(row.title) \(Sport.label(a.sport)) \(line) \(SearchWords.names(ofDay: day))"), at: started, day: Dates.dayNumber(day) ?? 0)
        }
    }
}
