// Whether one number of many runs has moved over some months, or only wanders as
// it always does. The first third of the days is set beside the last third.
// Something is said only when the difference is larger than
//   1. what is worth a word at all (`least`),
//   2. how much one run differs from the next (the usual scatter) and a quarter
//      more, for form also comes and goes over weeks, and
//   3. what chance gives that few runs, 1 time in 100.
// How often it is wrong all the same: docs/decisions.md, 2026-12-28, "Fitness".

import Foundation

struct MonthsChange: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        var day: Int
        var value: Double
    }
    /// The days each third covers, and its mean.
    struct Part: Equatable, Sendable {
        var days: ClosedRange<Int>
        var mean: Double
        var runs: Int
    }

    var early: Part
    var late: Part
    /// How much one run differs from the next, one standard deviation.
    var scatter: Double
    var isClear: Bool
    var by: Double { late.mean - early.mean }

    /// Runs in each third, and days from the first to the last.
    static let fewest = 4, days = 56

    /// nil with too few runs, or too few weeks between them.
    static func of(_ points: [Point], least: Double) -> MonthsChange? {
        guard let first = points.map(\.day).min(), let last = points.map(\.day).max(), last - first >= days else { return nil }
        let third = Double(last - first) / 3
        let a = points.filter { Double($0.day - first) <= third }, b = points.filter { Double(last - $0.day) <= third }
        guard a.count >= fewest, b.count >= fewest else { return nil }
        func mean(_ p: [Point]) -> Double { p.reduce(0) { $0 + $1.value } / Double(p.count) }
        let ma = mean(a), mb = mean(b), free = Double(a.count + b.count - 2)
        let off = a.reduce(0) { $0 + ($1.value - ma) * ($1.value - ma) } + b.reduce(0) { $0 + ($1.value - mb) * ($1.value - mb) }
        let s = (off / free).squareRoot(), error = s * (1 / Double(a.count) + 1 / Double(b.count)).squareRoot()
        func part(_ p: [Point], _ m: Double) -> Part { Part(days: p.map(\.day).min()!...p.map(\.day).max()!, mean: m, runs: p.count) }
        return MonthsChange(early: part(a, ma), late: part(b, mb), scatter: s,
                            isClear: abs(mb - ma) >= max(least, 1.25 * s, hundredth(free) * error))
    }

    /// Student's t that chance passes 1 time in 100, either way.
    static func hundredth(_ free: Double) -> Double {
        let z = 2.5758, z3 = z * z * z, z5 = z3 * z * z
        return z + (z3 + z) / (4 * free) + (5 * z5 + 16 * z3 + 3 * z) / (96 * free * free)
    }
}
