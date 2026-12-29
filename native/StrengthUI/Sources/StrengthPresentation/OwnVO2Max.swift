// Our own estimate of VO2 max, from the raw runs: the speed held at one heart
// rate on level ground with a chest strap, the oxygen that speed usually costs,
// carried up to the highest heart rate. Nothing the watch's maker worked out goes
// in: no VO2 max, threshold, zone or training effect of theirs.
//
// It is the page's own answer (pace at the same heart rate) in other units, so
// it moves as that does and can never be a second verdict. Its level is a range,
// for no run says how much oxygen this athlete needs. Why this way, why not from
// best efforts, and how far off it is: docs/decisions.md, 2026-12-28, "Our own
// VO2 max"; scripts/vo2max-noise.mjs.

import Foundation
import StrengthReads

struct OwnVO2Max: Equatable, Sendable {
    /// Speed at one heart rate, run by run: what the page's own answer is made of.
    struct Steady: Equatable, Sendable {
        struct Run: Equatable, Sendable {
            var day: Int
            /// Metres a second.
            var speed: Double
        }
        var bpm: Double
        /// Each run, warm air evened out.
        var runs: [Run]
        /// The level those runs lie on (HeldTrend), a stretch each; what the page's own answer reads.
        var lines: [[Run]] = []
    }

    /// Where it most likely lies: right for 8 in 10 made-up athletes.
    var low: Int
    var high: Int
    var runs: Int
    var dots: [MonthsChange.Point]
    var lines: [[MonthsChange.Point]]

    /// The range, as shares of the estimate. Wider upwards, because the highest heart rate seen is seldom the highest there is.
    static let least = 0.93, most = 1.2
    /// Nights for a resting heart rate, and strap runs for a highest one.
    static let nights = 14, peaks = 2
    /// Runs for a line worth drawing.
    static let enough = 8

    /// Oxygen for a speed on level ground, ml/kg/min (Léger and Mercier 1984, ten studies, 130 runners, with air resistance).
    /// Printed for km/h, 2.209 + 3.163 k + 0.000525542 k^3; here in metres a second.
    static func cost(_ speed: Double) -> Double { 2.209 + 11.3868 * speed + 0.0245197 * speed * speed * speed }

    /// Share of VO2 max at a share of heart rate reserve, running on a treadmill (PMC9779181, Table 3, mean of men and women).
    static func share(ofReserve r: Double) -> Double { (100 * r - 10.43) / 90.95 }

    /// The highest heart rate two runs with a chest strap reached; one alone may be a bad reading.
    static func highest(_ heart: FitnessHeart) -> Double? {
        let all = heart.peaks.filter { HeartSource.of($0).isStrap }.compactMap(\.maxHr).filter { (120...230).contains($0) }.sorted(by: >)
        return all.count >= peaks ? all[peaks - 1] : nil
    }

    static func resting(_ heart: FitnessHeart) -> Double? {
        let n = heart.resting.sorted()
        return n.count >= nights ? n[n.count / 2] : nil
    }

    /// nil where the two heart rates are not known, or do not fit the runs. Never guessed from age.
    init?(_ steady: Steady, _ heart: FitnessHeart) {
        guard let rest = Self.resting(heart), let top = Self.highest(heart), rest < steady.bpm, top >= steady.bpm + 10, !steady.runs.isEmpty else { return nil }
        let share = Self.share(ofReserve: (steady.bpm - rest) / (top - rest))
        // Under about half of it the two no longer go together.
        guard (0.45...1).contains(share) else { return nil }
        func oxygen(_ r: Steady.Run) -> MonthsChange.Point { .init(day: r.day, value: Self.cost(r.speed) / share) }
        dots = steady.runs.map(oxygen).sorted { $0.day < $1.day }
        lines = dots.count < Self.enough ? [] : steady.lines.map { $0.map(oxygen) }.filter { $0.count > 1 }
        let newest = dots[dots.count - 1].day, lately = dots.filter { $0.day > newest - 42 }, now = lately.count >= 3 ? lately : dots
        let mean = lines.last?.last?.value ?? now.reduce(0) { $0 + $1.value } / Double(now.count)
        low = Int((mean * Self.least).rounded())
        high = Int((mean * Self.most).rounded())
        runs = dots.count
    }
}
