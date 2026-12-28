// The Legs card (training-picture spec 3.3): running volume, the longest run
// beside the spike cap of its day, climbing and descending beside the
// athlete's usual range, and lower-body sets. One small chart each, from
// `v_legs_weekly`. A sum that skipped an unknown says so and is a floor.

import Foundation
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
    /// One line across every week (the minimum dose).
    public var rule: Double?
    /// Weeks that had runs but no value at all. Marked, never a zero bar.
    public var unknown: [Int]
    public var partial: Int?
    /// The newest week.
    public var headline: String
    public var caption: String?
    /// Newest first.
    public var weeks: [WeekText]
    public var spoken: String { "\(title), by week. \(headline)" }
}

public struct LegsTrendModel: Equatable, Sendable {
    public var running: [WeeklyChart]
    public var sets: [WeeklyChart]
    /// Said in place of the running charts when there were no runs.
    public var noRuns: String?
    public var noSets: String?
    public static let setsNote = "Working sets count for each muscle by how much the exercise works it. The line is the minimum worth doing, 4 a week."

    public static func build(_ d: LegsTrendData) -> LegsTrendModel {
        let axis = WeekAxis(d.window)
        let rows = Dictionary(d.weeks.compactMap { w in Dates.dayNumber(w.weekStart).map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        // A week with neither a run nor a lower-body set has no row: nothing
        // was logged, from the first week that has one.
        let first = axis.mondays.first { rows[$0] != nil } ?? axis.mondays.last! + 7
        let current = Dates.weekStart(d.window.today).flatMap(Dates.dayNumber)

        func chart(_ id: String, _ title: String, value: (LegsWeek) -> Double?, floor: (LegsWeek) -> Bool = { _ in false },
                   applies: (LegsWeek) -> Bool, text: (LegsWeek) -> String, nothing: String,
                   mark: (LegsWeek) -> Double? = { _ in nil }, band: (LegsWeek) -> (Double, Double)? = { _ in nil },
                   rule: Double? = nil, caption: String? = nil) -> WeeklyChart {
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
                id: id, title: title, axis: axis, bars: bars, marks: marks, bands: bands, rule: rule, unknown: unknown,
                partial: current.flatMap { axis.mondays.contains($0) ? $0 : nil },
                headline: weeks.last.map { "\($0.title): \($0.text)" } ?? "Nothing logged in this window.",
                caption: caption, weeks: weeks.reversed()
            )
        }

        let ran: (LegsWeek) -> Bool = { $0.runs > 0 }
        let running = [
            chart("longest", "Longest run, minutes", value: \.longRunMin, applies: ran, text: longest, nothing: "no runs",
                  mark: \.longRunMinCap,
                  caption: "The dashed tick is the longest the spike cap allowed on the day of that run. Races are left out of both."),
            chart("volume", "Running time, minutes", value: \.runMovingMin, applies: ran, text: volume, nothing: "no runs"),
            chart("distance", "Distance, km", value: \.runKm, floor: { $0.runsWithoutDistance > 0 }, applies: ran,
                  text: { total($0.runKm.map { TrendsText.short($0) + " km" }, $0.runsWithoutDistance, $0.runs) }, nothing: "no runs"),
            chart("descent", "Descent, metres", value: \.descentM, floor: { $0.runsWithoutDescent > 0 }, applies: ran,
                  text: { climb("↓", $0.descentM, $0.runsWithoutDescent, $0.runs, $0.descentUsualMin, $0.descentUsualMax, $0.descentUsualWeeks) },
                  nothing: "no runs", band: { w in w.descentUsualMin.flatMap { l in w.descentUsualMax.map { (l, $0) } } },
                  caption: "Raw metres, standing in for how hard descending was on the legs."),
            chart("ascent", "Ascent, metres", value: \.ascentM, floor: { $0.runsWithoutAscent > 0 }, applies: ran,
                  text: { climb("↑", $0.ascentM, $0.runsWithoutAscent, $0.runs, $0.ascentUsualMin, $0.ascentUsualMax, $0.ascentUsualWeeks) },
                  nothing: "no runs", band: { w in w.ascentUsualMin.flatMap { l in w.ascentUsualMax.map { (l, $0) } } }),
        ]
        let muscles: [(String, (LegsWeek) -> Double?)] = [
            ("Quads", \.quadricepsSets), ("Glutes", \.glutesSets), ("Hamstrings", \.hamstringsSets),
            ("Calves", \.calvesSets), ("Adductors", \.adductorsSets),
        ]
        let dose = d.weeks.compactMap(\.minDoseSets).last
        let sets = muscles.map { name, value in
            chart("sets-\(name)", name, value: value, applies: { _ in true },
                  text: { w in
                      let sets = value(w).map { "\(TrendsText.short($0)) working sets" } ?? "sets unknown"
                      return w.minDoseSets.map { "\(sets) · at least \(TrendsText.short($0))" } ?? sets
                  },
                  nothing: "no sets", rule: dose)
        }
        let anySets = sets.contains { $0.bars.contains { $0.value > 0 } }
        return LegsTrendModel(
            running: rows.values.contains(where: ran) ? running : [], sets: anySets ? sets : [],
            noRuns: rows.values.contains(where: ran) ? nil : "No runs in this window.",
            noSets: anySets ? nil : "No lower-body sets in this window."
        )
    }

    static func longest(_ w: LegsWeek) -> String {
        guard let min = w.longRunMin else { return w.eventRuns == w.runs ? "only races, which this leaves out" : "length unknown" }
        let cap = w.longRunMinCap.map { "cap that day \(EnduranceText.whole($0)) min" } ?? "no cap known for that day"
        return "\(EnduranceText.whole(min)) min · \(cap)"
    }

    static func volume(_ w: LegsWeek) -> String {
        "\(TrendsText.count(w.runs, "run")) · \(w.runMovingMin.map { "\(EnduranceText.whole($0)) min" } ?? "time unknown")"
    }

    static func total(_ value: String?, _ missing: Int, _ runs: Int) -> String {
        guard let value else { return "unknown for \(runs == 1 ? "the run" : "all \(runs) runs")" }
        return missing == 0 ? value : "\(value) + \(TrendsText.count(missing, "run")) unknown, so there was more than this"
    }

    static func climb(_ arrow: String, _ value: Double?, _ missing: Int, _ runs: Int, _ low: Double?, _ high: Double?, _ n: Int) -> String {
        let usual = if let low, let high { "usual week \(TrendsText.range(low, high)) m, from \(TrendsText.count(n, "week"))" } else { "no usual range yet, only \(TrendsText.count(n, "week"))" }
        return "\(total(value.map { "\(arrow)\(EnduranceText.whole($0)) m" }, missing, runs)) · \(usual)"
    }
}
