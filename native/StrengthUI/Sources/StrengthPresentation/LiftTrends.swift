// Lift trends: one series per exercise of the server's session-best e1RM
// (`v_session_best_e1rm`). Grouping and ordering only; every e1RM is the
// view's number, and every load string goes through StrengthCore's
// `DisplayLoad` (AGENTS.md, Loads: display precision).

import Foundation
import StrengthCore
import StrengthReads

public struct TrendPoint: Equatable, Sendable, Identifiable {
    public var id: String { sessionId }
    public var sessionId: String
    public var date: Date
    public var localDate: String
    public var e1rmKg: Double
}

public struct LiftTrend: Identifiable, Equatable, Sendable {
    public var id: String { exerciseId }
    public var exerciseId: String
    public var name: String
    /// Oldest first.
    public var points: [TrendPoint]

}

/// A lift in the lists of Trends: where it stands, and where it was. Two of
/// the server's values side by side; the difference is left to the reader.
public struct LiftRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var exerciseId: String
    public var name: String
    /// "147 kg".
    public var value: String
    /// "Steady", or what the value is of.
    public var status: String?
    /// "134 kg in mid-June".
    public var was: String?
    /// Empty where the values are not weights, so cannot share the height.
    public var line: [DrawnPoint] = []

    public var spoken: String { [name, value, status, was.map { "It was \($0)" }].compactMap { $0 }.joined(separator: ". ") }

    /// Every line gets the same height for the same percentage, so a flat lift
    /// looks flat beside one that moved. Under 5% either way none fills it.
    static func draw(_ series: [[(day: Int, value: Double)]], from: Int, to: Int, breakAfter: Int? = nil) -> [[DrawnPoint]] {
        func middle(_ s: [(day: Int, value: Double)]) -> Double { ((s.map(\.value).min() ?? 0) + (s.map(\.value).max() ?? 0)) / 2 }
        let reach = series.map { s -> Double in
            let m = middle(s)
            return m > 0 ? ((s.map(\.value).max() ?? 0) - m) / m : 0
        }.max() ?? 0
        let full = max(reach, 0.05), span = Double(max(1, to - from))
        return series.map { s in
            let m = middle(s)
            var stretch = 0
            return s.enumerated().map { i, p in
                if let breakAfter, i > 0, p.day - s[i - 1].day > breakAfter { stretch += 1 }
                return DrawnPoint(id: i, x: Double(p.day - from) / span, y: m > 0 ? 0.5 + (p.value / m - 1) / full / 2 : 0.5, stretch: stretch)
            }
        }
    }
}

public enum LiftTrends {
    /// Exercises with the most sessions first, then by name.
    public static func build(_ data: LiftTrendData, timeZone: TimeZone) -> [LiftTrend] {
        let names = Dictionary(data.exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var series: [String: [TrendPoint]] = [:]
        for p in data.points {
            guard let date = Dates.instant(p.performedAt), p.bestE1rmKg.isFinite else { continue }
            series[p.exerciseId, default: []].append(TrendPoint(
                sessionId: p.sessionId, date: date, localDate: Dates.localDate(date, timeZone), e1rmKg: p.bestE1rmKg
            ))
        }
        return series.map { id, points in
            LiftTrend(
                exerciseId: id,
                name: names[id] ?? "Unknown exercise",
                points: points.sorted { a, b in a.date != b.date ? a.date < b.date : a.sessionId < b.sessionId }
            )
        }
        .sorted { a, b in
            if a.points.count != b.points.count { return a.points.count > b.points.count }
            if a.name != b.name { return a.name < b.name }
            return a.exerciseId < b.exerciseId
        }
    }

    public static let empty = "No working sets of 1 to 8 reps with weight in this time."
    public static func about(weeks: Int) -> String {
        "From the best set of each session over \(weeks) weeks. The lift you train most is first."
    }

    /// Every lift of the window, drawn alike.
    public static func rows(_ data: LiftTrendData, timeZone: TimeZone, unit: LoadUnit, today: String) -> [LiftRow] {
        let trends = build(data, timeZone: timeZone)
        let series = trends.map { t in t.points.compactMap { p in Dates.dayNumber(p.localDate).map { (day: $0, value: p.e1rmKg) } } }
        let end = Dates.dayNumber(today) ?? 0
        let lines = LiftRow.draw(series, from: series.compactMap { $0.first?.day }.min() ?? end, to: end)
        return zip(trends, lines).compactMap { t, line in
            guard let first = t.points.first, let last = t.points.last, let day = Dates.dayNumber(last.localDate) else { return nil }
            return LiftRow(
                id: t.id, exerciseId: t.exerciseId, name: t.name, value: DisplayLoad.formatLoadWithUnit(last.e1rmKg, unit),
                status: end - day >= 28 ? "Last in \(TrendsText.partOfMonth(last.localDate, today: today))" : nil,
                was: first.localDate == last.localDate ? nil
                    : "\(DisplayLoad.formatLoadWithUnit(first.e1rmKg, unit)) in \(TrendsText.partOfMonth(first.localDate, today: today))",
                line: line
            )
        }
    }
}
