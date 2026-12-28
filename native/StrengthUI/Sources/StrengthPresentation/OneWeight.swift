// "At one weight": holds, one-side reps and hops, which have no estimated max.
// Each at the load it was done at most, on the page of every lift. Every value
// is `v_strength_benchmark_points`'; loads print through StrengthCore.

import Foundation
import StrengthCore
import StrengthReads

public enum OneWeight {
    public static let title = "At one weight"
    public static let about = "Holds, one side and hops, last 12 weeks. Each at the weight you use most."

    public static func rows(_ d: StrengthPanelData, unit: LoadUnit) -> [LiftRow] {
        let today = d.window.today
        let names = Dictionary(d.names.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let shown = Set(d.lifts.filter { $0.chart == "fixed_load" }.map(\.exerciseId))
        // One row per exercise and kind, at the load it was done at most, and
        // only once there are two sessions to compare (training-picture spec 3.5).
        let kinds = Dictionary(grouping: d.benchmarks.filter { !shown.contains($0.exerciseId) }) { $0.exerciseId + "\u{1F}" + $0.kind }
        return kinds.compactMap { _, points -> LiftRow? in
            let loads = Dictionary(grouping: points) { $0.loadKg ?? 0 }.values.filter { $0.count >= 2 }
            guard let most = loads.max(by: { ($0.count, $0.last!.localDate, $0[0].loadKg ?? 0) < ($1.count, $1.last!.localDate, $1[0].loadKg ?? 0) })
            else { return nil }
            return series(most, name: names[most[0].exerciseId] ?? "Unknown exercise", today, unit)
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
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
