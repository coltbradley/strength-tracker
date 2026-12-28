// "Are you getting stronger?" (training-picture spec 3.5): the lifts the server
// picked for the panel, a row each. Every estimated max and status is
// `v_primary_lift_trend`'s; loads print through StrengthCore. Every other lift
// is on the All lifts page, with the ones that are done at a fixed weight.

import Foundation
import StrengthCore
import StrengthReads

public struct StrengthPanelModel: Equatable, Sendable {
    public var lifts: [LiftRow]
    /// Holds, one-side reps and hops at one weight.
    public var benchmarks: [LiftRow]

    public static let empty = "No main lifts yet. They come from the main lifts in your plan, or the ones you train most in sets of 1 to 8."
    public static let aboutBenchmarks = "Holds, one side and hops, last 12 weeks. Each at the weight you use most."
    public static let noBenchmarks = "No holds, one-side sets or hops done twice at one weight in the last 12 weeks."
    public static func about(weeks: Int) -> String {
        "Your estimated max over \(weeks) weeks. Up, steady or down is against 4 or more weeks ago."
    }

    public static func build(_ d: StrengthPanelData, unit: LoadUnit) -> StrengthPanelModel {
        let axis = WeekAxis(d.window), today = d.window.today
        let byLift = Dictionary(grouping: d.weeks, by: \.exerciseId)
        let weeks = d.lifts.map { lift -> [(day: Int, row: PrimaryLiftWeek, kg: Double)] in
            guard lift.chart == "e1rm" else { return [] }
            return (byLift[lift.exerciseId] ?? []).compactMap { r in
                guard let monday = Dates.dayNumber(r.weekStart), axis.mondays.contains(monday), let kg = r.bestE1rmKg else { return nil }
                return (monday, r, kg)
            }.sorted { $0.day < $1.day }
        }
        let lines = LiftRow.draw(weeks.map { $0.map { ($0.day, $0.kg) } }, from: axis.mondays.first!, to: axis.mondays.last!, breakAfter: 7)
        let lifts = zip(d.lifts, zip(weeks, lines)).map { lift, drawn -> LiftRow in
            lift.chart == "e1rm" ? row(lift, drawn.0, drawn.1, axis, today, unit) : fixed(lift, d.fixed, today, unit)
        }
        let names = Dictionary(d.names.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let shown = Set(d.lifts.filter { $0.chart == "fixed_load" }.map(\.exerciseId))
        // One row per exercise and kind, at the load it was done at most, and
        // only once there are two sessions to compare (spec 3.5).
        let kinds = Dictionary(grouping: d.benchmarks.filter { !shown.contains($0.exerciseId) }) { $0.exerciseId + "\u{1F}" + $0.kind }
        let benchmarks = kinds.compactMap { _, points -> LiftRow? in
            let loads = Dictionary(grouping: points) { $0.loadKg ?? 0 }.values.filter { $0.count >= 2 }
            guard let most = loads.max(by: { ($0.count, $0.last!.localDate, $0[0].loadKg ?? 0) < ($1.count, $1.last!.localDate, $1[0].loadKg ?? 0) })
            else { return nil }
            return series(most, name: names[most[0].exerciseId] ?? "Unknown exercise", today, unit)
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        return StrengthPanelModel(lifts: lifts, benchmarks: benchmarks)
    }

    static func row(_ lift: PrimaryLift, _ weeks: [(day: Int, row: PrimaryLiftWeek, kg: Double)], _ line: [DrawnPoint], _ axis: WeekAxis, _ today: String,
                    _ unit: LoadUnit) -> LiftRow {
        guard let first = weeks.first, let last = weeks.last else {
            return LiftRow(id: lift.exerciseId, exerciseId: lift.exerciseId, name: lift.exerciseName, value: "No estimate",
                           status: "No sets of 1 to 8 reps with weight in this time")
        }
        // A lift left alone for four weeks is not steady: it is from then.
        let old = axis.mondays.last! - last.day >= 28
        return LiftRow(
            id: lift.exerciseId, exerciseId: lift.exerciseId, name: lift.exerciseName, value: DisplayLoad.formatLoadWithUnit(last.kg, unit),
            status: old ? "Last in \(TrendsText.partOfMonth(last.row.weekStart, today: today))" : status(last.row.status),
            was: first.day == last.day ? nil
                : "\(DisplayLoad.formatLoadWithUnit(first.kg, unit)) in \(TrendsText.partOfMonth(first.row.weekStart, today: today))",
            line: line
        )
    }

    static func status(_ s: String) -> String {
        switch s {
        case "steady": "Steady"
        case "up": "Up"
        case "down": "Down"
        default: "Too few weeks to say"
        }
    }

    static func fixed(_ lift: PrimaryLift, _ all: [BenchmarkPoint], _ today: String, _ unit: LoadUnit) -> LiftRow {
        let points = all.filter { $0.exerciseId == lift.exerciseId && $0.kind == lift.fixedKind && $0.loadKg == lift.fixedLoadKg }
        if var row = series(points, name: lift.exerciseName, today, unit) {
            row.id = lift.exerciseId
            return row
        }
        return LiftRow(id: lift.exerciseId, exerciseId: lift.exerciseId, name: lift.exerciseName, value: "No sets",
                       status: lift.chart == "no_data" ? "Nothing logged yet" : "Not at its usual weight in this time")
    }

    /// Points of one exercise, kind and load. No line: reps and seconds move by
    /// other percentages than a max does.
    static func series(_ points: [BenchmarkPoint], name: String, _ today: String, _ unit: LoadUnit) -> LiftRow? {
        let known = points.compactMap { p in
            Dates.dayNumber(p.localDate).flatMap { day in p.bestValue.map { (day: day, value: $0, row: p) } }
        }.sorted { ($0.day, $0.row.sessionId) < ($1.day, $1.row.sessionId) }
        guard let first = known.first, let last = known.last else { return nil }
        let load = last.row.loadKg.map { $0 == 0 ? "no added weight" : "\(DisplayLoad.formatLoadWithUnit($0, unit)) total" } ?? "weight unknown"
        let what = switch last.row.kind {
        case "hold_time": "Longest hold"
        case "unilateral": "One side"
        case "hop_test": "Most hops"
        default: "Most reps"
        }
        func said(_ v: Double) -> String {
            last.row.measure == "seconds" ? "\(TrendsText.short(v)) s" : "\(TrendsText.short(v)) \(last.row.kind == "hop_test" ? "hops" : "reps")"
        }
        return LiftRow(
            id: "\(last.row.exerciseId):\(last.row.kind)", exerciseId: last.row.exerciseId, name: name, value: said(last.value), status: "\(what), \(load)",
            was: first.row.sessionId == last.row.sessionId ? nil : "\(said(first.value)) in \(TrendsText.partOfMonth(first.row.localDate, today: today))"
        )
    }
}
