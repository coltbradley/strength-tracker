// The training history list: sessions grouped into Monday-start weeks of the
// user's calendar, newest first.

import Foundation
import StrengthReads

public struct HistoryRow: Identifiable, Equatable, Sendable {
    public var id: String
    /// The session's calendar day in the user's zone.
    public var localDate: String
    public var title: String
    public var durationMinutes: Int?
    public var workingSets: Int
    public var totalSets: Int
    /// Optional and never filled in: nil is shown as nothing (AGENTS.md, RPE).
    public var sessionRpe: Double?
    /// Started and not finished.
    public var isOpen: Bool
}

public struct HistoryWeek: Identifiable, Equatable, Sendable {
    /// The Monday that starts the week ("YYYY-MM-DD").
    public var id: String
    public var rows: [HistoryRow]
}

public enum HistoryModel {
    public static func weeks(_ page: HistoryPage, timeZone: TimeZone) -> [HistoryWeek] {
        let counts = Dictionary(page.setCounts.map { ($0.sessionId, $0) }, uniquingKeysWith: { a, _ in a })
        let labels = Dictionary(page.days.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })

        let rows: [(started: Date, row: HistoryRow)] = page.sessions.compactMap { s in
            guard let started = Dates.instant(s.startedAt) else { return nil }
            let ended = s.endedAt.flatMap(Dates.instant)
            let minutes = ended.map { max(0, Int(($0.timeIntervalSince(started) / 60).rounded(.down))) }
            let label = s.plannedWorkoutId.flatMap { labels[$0] ?? nil }
            // A session with no live sets has no row in v_session_set_counts:
            // the server answered, so that is a real zero.
            let c = counts[s.id]
            return (started, HistoryRow(
                id: s.id,
                localDate: Dates.localDate(started, timeZone),
                title: label.flatMap { $0.isEmpty ? nil : $0 } ?? (s.plannedWorkoutId == nil ? "Unplanned session" : "Planned session"),
                durationMinutes: minutes,
                workingSets: c?.workingSets ?? 0,
                totalSets: c?.totalSets ?? 0,
                sessionRpe: s.sessionRpe,
                isOpen: s.endedAt == nil
            ))
        }

        var byWeek: [String: [(Date, HistoryRow)]] = [:]
        for (started, row) in rows {
            guard let week = Dates.weekStart(row.localDate) else { continue }
            byWeek[week, default: []].append((started, row))
        }
        return byWeek.keys.sorted(by: >).map { week in
            let sorted = byWeek[week]!.sorted { a, b in a.0 != b.0 ? a.0 > b.0 : a.1.id > b.1.id }
            return HistoryWeek(id: week, rows: sorted.map(\.1))
        }
    }
}
