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

    public var latest: TrendPoint? { points.last }
    public var bestKg: Double? { points.map(\.e1rmKg).reduce(nil) { m, x in m.map { Swift.max($0, x) } ?? x } }

    /// The number a chart plots for a point: the same converted value
    /// `formatLoad` prints, so a mark and its label never disagree.
    public static func plotValue(_ p: TrendPoint, _ unit: LoadUnit) -> Double {
        DisplayLoad.convertedLoadValue(p.e1rmKg, unit)
    }

    /// "142.5 kg" in the lifter's unit, converted at most one decimal.
    public func latestText(_ unit: LoadUnit) -> String? {
        latest.map { DisplayLoad.formatLoadWithUnit($0.e1rmKg, unit) }
    }

    public func bestText(_ unit: LoadUnit) -> String? {
        bestKg.map { DisplayLoad.formatLoadWithUnit($0, unit) }
    }

    /// "+12.5 kg since Mon 15 Sep" across the window; nil with fewer than two
    /// points. The difference is taken in kg and converted once.
    public func changeText(_ unit: LoadUnit) -> String? {
        guard points.count >= 2, let first = points.first, let last = points.last else { return nil }
        let diff = last.e1rmKg - first.e1rmKg
        let sign = diff > 0 ? "+" : (diff < 0 ? "−" : "±")
        return "\(sign)\(DisplayLoad.formatLoadWithUnit(Swift.abs(diff), unit)) since \(Dates.shortDay(first.localDate))"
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
}
