// How you feel (training-picture spec 3.6): each signal on its own line with
// its count, against the athlete's own band. Nothing is combined. The watch's
// signals are worded by `WellnessModel`, the same as on the Body screen, which
// this card links to for the charts.

import Foundation
import StrengthReads

public enum FeelTrend {
    public static let empty = "No check-ins with energy and no nights from a watch yet."

    public static func facts(_ d: FeelData) -> [Fact] {
        let order = ["energy_morning": 0, "energy_midday": 1, "energy_evening": 2]
        let energy = d.energy.filter { order[$0.item] != nil }.sorted { order[$0.item]! < order[$1.item]! }.map { e -> Fact in
            let mean = e.recentMean.map { "\(TrendsText.short($0)) of 5" } ?? "No recent check-ins"
            let judged: String = switch e.lower {
            case true?: "lower than usual"
            case false?: "not lower than usual"
            case nil: "not enough check-ins to compare"
            }
            return Fact(label: "Energy, \(e.item.dropFirst("energy_".count))", value: mean,
                        detail: "7-day mean, n=\(e.recentN) · \(judged) (n=\(e.baselineN) before)")
        }
        let end = Dates.dayNumber(d.window.today) ?? 0
        let items = ["sleep_h", "resting_hr_bpm", "hrv_overnight_ms"]
        let watch = d.signals.filter { items.contains($0.item) }
            .sorted { (items.firstIndex(of: $0.item)!, $0.origin) < (items.firstIndex(of: $1.item)!, $1.origin) }
            .map { s -> Fact in
                let tile = WellnessModel.tile(s, [], (end - 27)...end)
                return Fact(label: "\(tile.title) (\(tile.attribution))", value: tile.value, detail: "\(tile.valueNote) · \(tile.bandText)")
            }
        return energy + watch
    }
}
