// The Strength card (training-picture spec 3.5): the lifts the server picked
// for the panel, and benchmarks at a fixed load. Every e1RM, median, band and
// status is `v_primary_lift_trend`'s; loads print through StrengthCore. Every
// other lift is on the Lift trends screen, which this card links to.

import Foundation
import StrengthCore
import StrengthReads

public struct PanelLift: Equatable, Sendable, Identifiable {
    public struct Week: Equatable, Sendable, Identifiable {
        public var monday: Int
        /// In the lifter's unit, the number the text prints.
        public var best: Double
        public var median: Double?
        public var low: Double?
        public var high: Double?
        public var repPr: Bool
        /// Weeks next to each other share a stretch; a week with no set breaks it.
        public var stretch: Int
        public var id: Int { monday }
    }
    public var id: String
    public var name: String
    public var pinned: Bool
    /// "Best 142 kg, week of Mon 30 Nov".
    public var headline: String
    public var detail: String?
    public var weeks: [Week]
    public var texts: [WeekText]
    /// Set for a lift charted at one load instead of by e1RM.
    public var series: BenchmarkSeries?
    public var spoken: String { "\(name). \(headline)\(detail.map { ". \($0)" } ?? "")" }
}

public struct BenchmarkSeries: Equatable, Sendable, Identifiable {
    public struct Point: Equatable, Sendable, Identifiable {
        public var id: String
        public var day: Int
        public var value: Double
    }
    public var id: String
    public var name: String
    /// "Longest hold, bodyweight".
    public var title: String
    public var points: [Point]
    /// "45 s, Sat 5 Dec · 4 sessions".
    public var headline: String
    public var texts: [WeekText]
}

public struct StrengthPanelModel: Equatable, Sendable {
    public var axis: WeekAxis
    public var lifts: [PanelLift]
    public var benchmarks: [BenchmarkSeries]
    /// The 12 weeks the benchmarks span.
    public var benchmarkAxis: WeekAxis
    public static let empty = "No panel lifts yet. They come from the primary lifts in your plan, or the lifts you train most in sets of 1 to 8."
    public static let bandNote = "The band is 5% either side of the middle of the last three weeks: how much a tested max varies by itself. Steady means inside it."

    public static func build(_ d: StrengthPanelData, unit: LoadUnit) -> StrengthPanelModel {
        let axis = WeekAxis(d.window)
        let byLift = Dictionary(grouping: d.weeks, by: \.exerciseId)
        let lifts = d.lifts.map { lift -> PanelLift in
            lift.chart == "e1rm" ? e1rm(lift, byLift[lift.exerciseId] ?? [], axis, d.window.today, unit) : fixed(lift, d.fixed, unit)
        }
        let names = Dictionary(d.names.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let shown = Set(d.lifts.filter { $0.chart == "fixed_load" }.map(\.exerciseId))
        // One series per exercise and kind, at the load it was done at most, and
        // only once there are two sessions to compare (spec 3.5).
        let kinds = Dictionary(grouping: d.benchmarks.filter { !shown.contains($0.exerciseId) }) { $0.exerciseId + "\u{1F}" + $0.kind }
        let benchmarks = kinds.compactMap { _, points -> BenchmarkSeries? in
            let loads = Dictionary(grouping: points) { $0.loadKg ?? 0 }.values.filter { $0.count >= 2 }
            guard let most = loads.max(by: { ($0.count, $0.last!.localDate, $0[0].loadKg ?? 0) < ($1.count, $1.last!.localDate, $1[0].loadKg ?? 0) })
            else { return nil }
            return series(most, name: names[most[0].exerciseId] ?? "Unknown exercise", unit)
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        return StrengthPanelModel(axis: axis, lifts: lifts, benchmarks: benchmarks, benchmarkAxis: WeekAxis(.ending(d.window.today, weeks: 12)))
    }

    static func e1rm(_ lift: PrimaryLift, _ rows: [PrimaryLiftWeek], _ axis: WeekAxis, _ today: String, _ unit: LoadUnit) -> PanelLift {
        let plot = { (kg: Double) in DisplayLoad.convertedLoadValue(kg, unit) }
        var weeks: [PanelLift.Week] = [], texts: [WeekText] = [], stretch = 0
        var last: (monday: Int, row: PrimaryLiftWeek)?
        let current = Dates.weekStart(today)
        for (monday, row) in rows.compactMap({ r in Dates.dayNumber(r.weekStart).map { ($0, r) } }).sorted(by: { $0.0 < $1.0 }) {
            guard axis.mondays.contains(monday), let best = row.bestE1rmKg else { continue }
            if let last, monday - last.monday > 7 { stretch += 1 }
            weeks.append(.init(monday: monday, best: plot(best), median: row.medianE1rmKg.map(plot),
                               low: row.bandLowKg.map(plot), high: row.bandHighKg.map(plot), repPr: row.repPrs > 0, stretch: stretch))
            texts.append(WeekText(
                monday: monday, title: TrendsText.week(monday, partialTo: row.weekStart == current ? today : nil),
                text: ["best \(DisplayLoad.formatLoadWithUnit(best, unit)) e1RM", basis(row), prs(row)].compactMap { $0 }.joined(separator: " · ")
            ))
            last = (monday, row)
        }
        guard let last, let best = last.row.bestE1rmKg else {
            return PanelLift(id: lift.exerciseId, name: lift.exerciseName, pinned: lift.pinned,
                             headline: "No working sets of 1 to 8 reps with load in this window", detail: nil, weeks: [], texts: [], series: nil)
        }
        let row = last.row
        let middle = row.medianE1rmKg.map { m in
            let band = if let low = row.bandLowKg, let high = row.bandHighKg {
                ", band \(DisplayLoad.formatLoad(low, unit)) to \(DisplayLoad.formatLoadWithUnit(high, unit))"
            } else { "" }
            return "middle of \(TrendsText.count(row.medianPoints, "week")) \(DisplayLoad.formatLoadWithUnit(m, unit))\(band)"
        }
        return PanelLift(
            id: lift.exerciseId, name: lift.exerciseName, pinned: lift.pinned,
            headline: "\(DisplayLoad.formatLoadWithUnit(best, unit)) e1RM, \(texts.last!.title.prefix(1).lowercased() + texts.last!.title.dropFirst())",
            detail: [status(row), middle, basis(row), prs(row)].compactMap { $0 }.joined(separator: " · "),
            weeks: weeks, texts: texts.reversed(), series: nil
        )
    }

    static func basis(_ r: PrimaryLiftWeek) -> String {
        "\(TrendsText.count(r.e1rmSets, "set")) in \(TrendsText.count(r.sessions, "session"))"
    }

    static func prs(_ r: PrimaryLiftWeek) -> String? { r.repPrs > 0 ? TrendsText.count(r.repPrs, "rep PR") : nil }

    static func status(_ r: PrimaryLiftWeek) -> String {
        let word: String
        switch r.status {
        case "steady": word = "steady"
        case "up": word = "up"
        case "down": word = "down"
        default: return "not enough weeks yet to say up, down or steady"
        }
        return r.compareWeekStart.map { "\(word) since the week of \(Dates.shortDay($0))" } ?? word
    }

    static func fixed(_ lift: PrimaryLift, _ all: [BenchmarkPoint], _ unit: LoadUnit) -> PanelLift {
        let points = all.filter { $0.exerciseId == lift.exerciseId && $0.kind == lift.fixedKind && $0.loadKg == lift.fixedLoadKg }
        let s = points.isEmpty ? nil : series(points, name: lift.exerciseName, unit)
        return PanelLift(
            id: lift.exerciseId, name: lift.exerciseName, pinned: lift.pinned,
            headline: s?.headline ?? (lift.chart == "no_data" ? "Nothing logged yet" : "Nothing logged at its usual load in this window"),
            detail: s?.title, weeks: [], texts: [], series: s
        )
    }

    /// Points of one exercise, kind and load.
    static func series(_ points: [BenchmarkPoint], name: String, _ unit: LoadUnit) -> BenchmarkSeries? {
        let known = points.compactMap { p in
            Dates.dayNumber(p.localDate).flatMap { day in p.bestValue.map { (day: day, value: $0, row: p) } }
        }.sorted { ($0.day, $0.row.sessionId) < ($1.day, $1.row.sessionId) }
        guard let last = known.last else { return nil }
        let load = last.row.loadKg.map { $0 == 0 ? "no added load" : "\(DisplayLoad.formatLoadWithUnit($0, unit)) total" } ?? "load unknown"
        let what = switch last.row.kind {
        case "hold_time": "Longest hold"
        case "unilateral": "Most reps, one side"
        case "hop_test": "Most hops in a set"
        default: "Most reps in a set"
        }
        func said(_ v: Double) -> String {
            last.row.measure == "seconds" ? "\(TrendsText.short(v)) s" : "\(TrendsText.short(v)) \(last.row.kind == "hop_test" ? "hops" : "reps")"
        }
        return BenchmarkSeries(
            id: "\(last.row.exerciseId):\(last.row.kind)", name: name, title: "\(what), \(load)",
            points: known.map { .init(id: $0.row.sessionId, day: $0.day, value: $0.value) },
            headline: "\(said(last.value)), \(Dates.shortDay(last.row.localDate)) · \(TrendsText.count(known.count, "session"))",
            texts: known.reversed().map { WeekText(monday: $0.day, title: Dates.shortDay($0.row.localDate), text: said($0.value)) }
        )
    }
}
