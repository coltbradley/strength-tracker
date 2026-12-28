// The Running block: weekly minutes with the longest run in them, and one
// sentence. Distance, climbing, intensity and thresholds are on the detail
// page (LegsTrend, RunIntensityTrend).

import Foundation
import StrengthReads

public struct RunWeeksModel: Equatable, Sendable {
    public struct Bar: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var minutes: Double
        /// Races are left out, so a week of one race has none.
        public var longest: Double?
        public var soFar: Bool
        public var id: Int { monday }
    }

    public var axis: WeekAxis
    public var bars: [Bar]
    /// Weeks with runs of unknown length.
    public var unknown: [Int]
    /// Every week of the chart, for a finger on it.
    public var weeks: [WeekText]
    public var sentence: String
    public var spoken: String

    public static let span = 12
    public static let empty = "No runs in the last 12 weeks."

    /// nil when there were no runs.
    public static func build(_ d: LegsTrendData) -> RunWeeksModel? {
        let axis = WeekAxis(d.window)
        let current = Dates.weekStart(d.window.today).flatMap(Dates.dayNumber) ?? 0
        let ran = d.weeks.filter { $0.runs > 0 }.compactMap { w in Dates.dayNumber(w.weekStart).map { (monday: $0, row: w) } }
            .filter { axis.mondays.contains($0.monday) }
        guard !ran.isEmpty else { return nil }
        let said = sentence(ran.first { $0.monday == current - 7 }?.row)
        return RunWeeksModel(
            axis: axis,
            bars: ran.compactMap { monday, w in w.runMovingMin.map { Bar(monday: monday, minutes: $0, longest: w.longRunMin, soFar: monday == current) } },
            unknown: ran.filter { $0.row.runMovingMin == nil }.map(\.monday),
            weeks: axis.mondays.map { monday in
                WeekText(monday: monday, title: TrendsText.week(monday, partialTo: monday == current ? d.window.today : nil),
                         text: ran.first { $0.monday == monday }.map { words($0.row) } ?? "no runs")
            },
            sentence: said,
            spoken: "Minutes run in each of the last \(d.window.weeks) weeks, with the longest run. \(said)"
        )
    }

    static func sentence(_ week: LegsWeek?) -> String {
        week.map { "Last week: \(words($0))." } ?? "No runs last week."
    }

    /// "4 runs, 265 min, the longest 95 min".
    static func words(_ w: LegsWeek) -> String {
        let longest = w.longRunMin.flatMap { w.runs > 1 ? "the longest \(EnduranceText.whole($0)) min\(w.eventRuns > 0 ? " apart from the race" : "")" : nil }
        return [TrendsText.count(w.runs, "run"), w.runMovingMin.map { "\(EnduranceText.whole($0)) min" } ?? "time unknown", longest]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
