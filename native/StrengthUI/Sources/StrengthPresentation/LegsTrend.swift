// The running charts (training-picture spec 3.3): running volume, the longest
// run beside the spike cap of its day, climbing and descending beside the
// athlete's usual range. One small chart each, from
// `v_legs_weekly`. A sum that skipped an unknown says so and is a floor.

import Foundation
import StrengthCore
import StrengthReads

/// Weekly bars with an optional mark and range per week.
public struct WeeklyChart: Equatable, Sendable, Identifiable {
    public struct Bar: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var value: Double
        /// Something that week had no value: the bar is a floor.
        public var floor: Bool
        public var id: Int { monday }
    }
    public struct Mark: Equatable, Sendable, Identifiable {
        public var monday: Int
        public var value: Double
        public var id: Int { monday }
    }
    public var id: String
    public var title: String
    public var axis: WeekAxis
    public var bars: [Bar]
    /// The dashed tick per week (the spike cap).
    public var marks: [Mark]
    public var bands: [WeekBand]
    /// Weeks that had runs but no value at all. Marked, never a zero bar.
    public var unknown: [Int]
    public var partial: Int?
    /// The newest week.
    public var headline: String
    public var caption: String?
    /// Newest first.
    public var weeks: [WeekText]
    public var spoken: String { "\(title), by week. \(headline)" }
    public var isHills: Bool { id == "descent" || id == "ascent" }
}

public struct LegsTrendModel: Equatable, Sendable {
    public var running: [WeeklyChart]
    /// Said in place of the running charts when there were no runs.
    public var noRuns: String?

    public static func build(_ d: LegsTrendData) -> LegsTrendModel {
        // "All" begins with the first week there is, a half year ago or earlier.
        var window = d.window
        if window.weeks > LookBack.year.weeks {
            let end = Dates.weekStart(window.today).flatMap(Dates.dayNumber) ?? 0, start = d.weeks.compactMap { Dates.dayNumber($0.weekStart) }.min() ?? end
            window = .ending(window.today, weeks: min(window.weeks, max(26, (end - start) / 7 + 1)))
        }
        let axis = WeekAxis(window)
        let rows = Dictionary(d.weeks.compactMap { w in Dates.dayNumber(w.weekStart).map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        // A week with neither a run nor a lower-body set has no row: nothing
        // was logged, from the first week that has one.
        let first = axis.mondays.first { rows[$0] != nil } ?? axis.mondays.last! + 7
        let current = Dates.weekStart(d.window.today).flatMap(Dates.dayNumber)

        func chart(_ id: String, _ title: String, value: (LegsWeek) -> Double?, floor: (LegsWeek) -> Bool = { _ in false },
                   applies: (LegsWeek) -> Bool, text: (LegsWeek) -> String, nothing: String,
                   mark: (LegsWeek) -> Double? = { _ in nil }, band: (LegsWeek) -> (Double, Double)? = { _ in nil },
                   caption: String? = nil) -> WeeklyChart {
            var bars: [WeeklyChart.Bar] = [], marks: [WeeklyChart.Mark] = [], bands: [WeekBand] = [], unknown: [Int] = [], weeks: [WeekText] = []
            for monday in axis.mondays where monday >= first {
                let title = TrendsText.week(monday, partialTo: monday == current ? d.window.today : nil)
                guard let w = rows[monday], applies(w) else {
                    weeks.append(WeekText(monday: monday, title: title, text: nothing))
                    continue
                }
                if let v = value(w) {
                    bars.append(.init(monday: monday, value: v, floor: floor(w)))
                } else {
                    unknown.append(monday)
                }
                if let m = mark(w) { marks.append(.init(monday: monday, value: m)) }
                if let (low, high) = band(w) { bands.append(WeekBand(monday: monday, low: low, high: high)) }
                weeks.append(WeekText(monday: monday, title: title, text: text(w)))
            }
            return WeeklyChart(
                id: id, title: title, axis: axis, bars: bars, marks: marks, bands: bands, unknown: unknown,
                partial: current.flatMap { axis.mondays.contains($0) ? $0 : nil },
                headline: weeks.last.map { "\($0.title): \($0.text)" } ?? "Nothing logged in this window.",
                caption: caption, weeks: weeks.reversed()
            )
        }

        let unit = DistanceUnit.current
        let ran: (LegsWeek) -> Bool = { $0.runs > 0 }
        let running = [
            chart("longest", "Longest run, minutes", value: \.longRunMin, applies: ran, text: longest, nothing: "no runs",
                  mark: \.longRunMinCap,
                  caption: "The dashed tick is the longest the spike cap allowed on the day of that run. Races are left out of both."),
            chart("volume", "Running time, minutes", value: \.runMovingMin, applies: ran, text: volume, nothing: "no runs"),
            chart("distance", "Distance, \(unit.symbol)", value: { $0.runKm.map { unit.far($0 * 1000) } }, floor: { $0.runsWithoutDistance > 0 }, applies: ran,
                  text: { total(RunTotals($0).distance, $0.runsWithoutDistance, $0.runs) }, nothing: "no runs"),
            chart("descent", "Descent, \(unit.heightWord)", value: { $0.descentM.map(unit.high) }, floor: { $0.runsWithoutDescent > 0 }, applies: ran,
                  text: { climb("↓", $0.descentM, $0.runsWithoutDescent, $0.runs, $0.descentUsualMin, $0.descentUsualMax, $0.descentUsualWeeks) },
                  nothing: "no runs", band: { w in w.descentUsualMin.flatMap { l in w.descentUsualMax.map { (unit.high(l), unit.high($0)) } } },
                  caption: "Raw \(unit.heightWord), standing in for how hard descending was on the legs."),
            chart("ascent", "Ascent, \(unit.heightWord)", value: { $0.ascentM.map(unit.high) }, floor: { $0.runsWithoutAscent > 0 }, applies: ran,
                  text: { climb("↑", $0.ascentM, $0.runsWithoutAscent, $0.runs, $0.ascentUsualMin, $0.ascentUsualMax, $0.ascentUsualWeeks) },
                  nothing: "no runs", band: { w in w.ascentUsualMin.flatMap { l in w.ascentUsualMax.map { (unit.high(l), unit.high($0)) } } }),
        ]
        let anyRuns = rows.values.contains(where: ran)
        return LegsTrendModel(running: anyRuns ? running : [], noRuns: anyRuns ? nil : "No runs in this time.")
    }

    static func longest(_ w: LegsWeek) -> String {
        guard let min = w.longRunMin else { return w.eventRuns == w.runs ? "only races, which this leaves out" : "length unknown" }
        let cap = w.longRunMinCap.map { "cap that day \(EnduranceText.whole($0)) min" } ?? "no cap known for that day"
        return "\(EnduranceText.whole(min)) min · \(cap)"
    }

    static func volume(_ w: LegsWeek) -> String {
        "\(TrendsText.count(w.runs, "run")) · \(RunTotals(w).time ?? "time unknown")"
    }

    static func total(_ value: String?, _ missing: Int, _ runs: Int) -> String {
        guard let value else { return "unknown for \(runs == 1 ? "the run" : "all \(runs) runs")" }
        return missing == 0 ? value : "\(value) + \(TrendsText.count(missing, "run")) unknown, so there was more than this"
    }

    static func climb(_ arrow: String, _ value: Double?, _ missing: Int, _ runs: Int, _ low: Double?, _ high: Double?, _ n: Int) -> String {
        let usual = if let low, let high { "usual week \(DistanceUnit.current.heightNumber(low)) to \(EnduranceText.height(high)), from \(TrendsText.count(n, "week"))" } else { "no usual range yet, only \(TrendsText.count(n, "week"))" }
        return "\(total(value.map { "\(arrow)\(EnduranceText.height($0))" }, missing, runs)) · \(usual)"
    }
}
