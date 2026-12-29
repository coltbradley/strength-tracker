// Speed held at one heart rate over the months: where it is, how sure that is,
// and whether it has changed. How it was chosen and how often it is wrong:
// docs/decisions.md, 2026-12-28, "Zones over time".
//
// Each run gives one speed at the heart rate. What a run was run in is taken off
// (heat, how far into the run, how far from the heart rate it was), and what
// is left is a level that drifts, a spell of good or bad form that passes, and
// the run's own scatter. Only the level is spoken of. How large the spells and
// the scatter are is the athlete's own: every size is tried on these runs, and
// each counts for as much as they bear it out, so someone whose form swings gets
// a wider band and a later sentence.

import Foundation

struct HeldTrend: Equatable, Sendable {
    /// One run at the heart rate.
    struct Point: Equatable, Sendable {
        var id: String
        var day: Int
        /// Metres a second at the heart rate.
        var speed: Double
        var seconds: Double
        /// Share of speed the heat costs a usual runner (`RunHeat`); nil where nothing says how warm it was.
        var heat: Double?
        /// Beats from the heart rate asked for.
        var off: Double
        /// How far into the run, in minutes.
        var minute: Double
    }

    /// The level on one day, and between what it lies nine times in ten.
    struct At: Equatable, Sendable {
        var day: Int
        var speed: Double
        var low: Double
        var high: Double
    }

    struct Change: Equatable, Sendable {
        /// Days before today.
        var ago: Int
        var then: At
        /// Share faster than then.
        var by: Double
        var isClear: Bool
        /// The smallest change that would be said.
        var least: Double
    }

    /// nil when the newest run is too long ago to say.
    var now: At?
    /// Unbroken stretches, a gap of two months between them.
    var lines: [[At]]
    /// Each run with the air and the minutes taken off.
    var dots: [(id: String, day: Int, speed: Double)]
    /// For each of `asked`, nil where too few runs lie near it.
    var changes: [Change?]

    /// How the athlete takes heat, as these runs bear it out.
    var ownHeat: OwnHeat

    static func == (a: HeldTrend, b: HeldTrend) -> Bool {
        a.now == b.now && a.lines == b.lines && a.changes == b.changes && a.dots.elementsEqual(b.dots) { $0 == $1 }
    }

    /// One, three, six and twelve months.
    static let asked = [30, 91, 182, 365]
    /// Runs within six weeks of both ends.
    static let near = 42, fewest = 3
    /// Nothing under this is said, however sure; and this many times the error at least.
    static let least = 0.015, sure = 2.3

    // What is known before any run, as shares of the speed.
    /// The level drifts this much in 91 days.
    private static let drift = 0.02
    /// Spells of form: how large they may be, what is likely before any run, and the days one lasts.
    private static let forms = [0.006, 0.012, 0.018, 0.025, 0.035], form = 0.015, spell = 21.0
    /// Times the usual cost of heat. Half more or half less is common; the athlete's own runs say which.
    static let heat = 1.0, heatSure = 0.5
    /// Each beat left over after `slope`, and each minute from the thirtieth.
    private static let offSure = 0.003, minute = -0.0006, minuteSure = 0.0004
    /// Summer against winter, where the air is not known.
    private static let season = 0.012
    private static let broad = 0.3
    private static let scatters = [0.015, 0.022, 0.03, 0.042, 0.06], scatter = 0.03

    /// A week of runs.
    private struct Week {
        var day = 0.0, y = 0.0, weight = 0.0
        /// heat, off, minute, and the two of the season.
        var x = [Double](repeating: 0, count: 5)
    }

    init?(_ points: [Point], today: Int) {
        let points = Self.inLine(points.filter { $0.speed > 0 && $0.seconds > 0 && $0.day <= today }).sorted { ($0.day, $0.id) < ($1.day, $1.id) }
        guard points.count >= Self.fewest, let first = points.first?.day, let last = points.last?.day else { return nil }

        func parts(_ p: Point) -> [Double] {
            let year = 2 * Double.pi * Double(p.day) / 365.25, blind = p.heat == nil ? 1.0 : 0
            return [p.heat ?? 0, p.off, p.minute - 30, blind * sin(year), blind * cos(year)]
        }
        let usual = [-Self.heat, 0, Self.minute, 0, 0], sure = [Self.heatSure, Self.offSure, Self.minuteSure, Self.season, Self.season]
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

        // By the week: the runs of one share their spell, and years stay small enough to work out at once.
        var weeks: [Week] = [], within = 0.0, spare = 0.0
        for (_, runs) in Dictionary(grouping: points, by: { ($0.day - first) / 7 }).sorted(by: { $0.key < $1.key }) {
            var w = Week()
            for p in runs {
                let k = p.seconds / (p.seconds + 600), x = parts(p)
                w.weight += k
                w.day += k * Double(p.day)
                w.y += k * (log(p.speed) - dot(x, usual))
                for i in x.indices { w.x[i] += k * x[i] }
            }
            w.day /= w.weight
            w.y /= w.weight
            w.x = w.x.map { $0 / w.weight }
            for p in runs {
                let k = p.seconds / (p.seconds + 600), e = log(p.speed) - dot(parts(p), usual) - w.y
                within += k * e * e
            }
            spare += Double(runs.count - 1)
            weeks.append(w)
        }
        let whole = weeks.reduce(0) { $0 + $1.weight }, middle = weeks.reduce(0) { $0 + $1.weight * $1.y } / whole
        let left = weeks.map { $0.y - middle }, base = Double(first) - 1, rate = Self.drift * Self.drift / 91
        func level(_ a: Double, _ b: Double) -> Double { Self.broad * Self.broad + rate * max(0, min(a, b) - base) }

        let n = weeks.count
        var shared = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for i in 0..<n {
            for j in 0...i {
                var v = level(weeks[i].day, weeks[j].day)
                for k in sure.indices { v += sure[k] * sure[k] * weeks[i].x[k] * weeks[j].x[k] }
                (shared[i][j], shared[j][i]) = (v, v)
            }
        }
        // How much form swings, and how much one run differs from the next, as these runs tell it.
        var tried: [(root: Root, pull: [Double], log: Double)] = []
        for f in Self.forms {
            for s in Self.scatters {
                var a = shared
                for i in 0..<n {
                    for j in 0..<n { a[i][j] += f * f * exp(-abs(weeks[i].day - weeks[j].day) / Self.spell) }
                    a[i][i] += s * s / weeks[i].weight
                }
                guard let r = Root(a) else { continue }
                let z = r.forward(left), leans = 2 * (Foundation.log(f / Self.form) * Foundation.log(f / Self.form) + Foundation.log(s / Self.scatter) * Foundation.log(s / Self.scatter))
                tried.append((r, r.back(z), -0.5 * dot(z, z) - r.logDiagonal - within / (2 * s * s) - spare * Foundation.log(s) - leans))
            }
        }
        guard let top = tried.map(\.log).max() else { return nil }
        let likely = tried.filter { $0.log > top - 7 }.map { (root: $0.root, pull: $0.pull, share: exp($0.log - top)) }, shares = likely.reduce(0) { $0 + $1.share }

        /// The mean and the variance of something that goes with the weeks as `k` and is `own` before any run.
        func told(_ k: [Double], own: Double) -> (mean: Double, spread: Double) {
            var mean = 0.0, square = 0.0
            for l in likely {
                let m = dot(k, l.pull), z = l.root.forward(k), w = l.share / shares
                mean += w * m
                square += w * (max(0, own - dot(z, z)) + m * m)
            }
            return (mean, max(1e-9, square - mean * mean))
        }
        func at(_ day: Double) -> At {
            let t = told(weeks.map { level(day, $0.day) }, own: level(day, day)), m = middle + t.mean, e = 1.645 * t.spread.squareRoot()
            return At(day: Int(day), speed: exp(m), low: exp(m - e), high: exp(m + e))
        }
        func runs(near day: Int) -> Int { points.reduce(0) { $0 + (abs($1.day - day) <= Self.near ? 1 : 0) } }

        let isNow = today - last <= Self.near && runs(near: last) >= Self.fewest
        now = isNow ? at(Double(last)) : nil
        changes = Self.asked.map { ago in
            let then = max(today - ago, first)
            guard isNow, today - ago >= first - 14, then < last, runs(near: today - ago) >= Self.fewest else { return nil }
            let a = weeks.map { level(Double(last), $0.day) - level(Double(then), $0.day) }
            let by = told(a, own: rate * Double(last - then)), needed = max(Self.least, Self.sure * by.spread.squareRoot())
            return Change(ago: ago, then: at(Double(then)), by: exp(by.mean) - 1, isClear: abs(by.mean) >= needed, least: needed)
        }
        // What of the air and the minutes these runs bear out.
        let borne = sure.indices.map { k in usual[k] + sure[k] * sure[k] * likely.reduce(0) { $0 + $1.share * dot(weeks.map { $0.x[k] }, $1.pull) } / shares }
        let heatWay = weeks.map { -sure[0] * sure[0] * $0.x[0] }, heatIs = told(heatWay, own: sure[0] * sure[0])
        ownHeat = OwnHeat(times: Self.heat + heatIs.mean, error: heatIs.spread.squareRoot())
        dots = points.map { ($0.id, $0.day, $0.speed * exp(-dot(parts($0), borne))) }
        var stretches: [ClosedRange<Int>] = []
        for d in points.map(\.day) {
            if let s = stretches.last, d - s.upperBound <= 61 { stretches[stretches.count - 1] = s.lowerBound...d } else { stretches.append(d...d) }
        }
        lines = stretches.filter { $0.count > 14 }.map { s in
            let step = max(7, s.count / 60)
            return (Array(stride(from: s.lowerBound, to: s.upperBound, by: step)) + [s.upperBound]).map { at(Double($0)) }
        }
    }

    /// Without the runs far from those of the same weeks: a strap that slipped, or a run pushed behind a pram.
    private static func inLine(_ points: [Point]) -> [Point] {
        points.filter { p in
            let beside = points.filter { abs($0.day - p.day) <= 45 }.map { log($0.speed) }.sorted()
            guard beside.count >= 5 else { return true }
            let middle = beside[beside.count / 2], off = beside.map { abs($0 - middle) }.sorted()[beside.count / 2] * 1.4826
            return abs(log(p.speed) - middle) <= max(0.08, 4 * off)
        }
    }

    /// The lower triangle whose square is the matrix.
    private struct Root {
        var l: [[Double]]
        init?(_ a: [[Double]]) {
            l = a
            for i in l.indices {
                for j in 0...i {
                    var v = a[i][j]
                    for k in 0..<j { v -= l[i][k] * l[j][k] }
                    if i == j {
                        guard v > 0 else { return nil }
                        l[i][i] = v.squareRoot()
                    } else {
                        l[i][j] = v / l[j][j]
                    }
                }
            }
        }
        var logDiagonal: Double { l.indices.reduce(0) { $0 + log(l[$1][$1]) } }
        func forward(_ b: [Double]) -> [Double] {
            var x = b
            for i in x.indices {
                for k in 0..<i { x[i] -= l[i][k] * x[k] }
                x[i] /= l[i][i]
            }
            return x
        }
        /// What is left to do after `forward`.
        func back(_ z: [Double]) -> [Double] {
            var x = z
            for i in x.indices.reversed() {
                for k in (i + 1)..<max(i + 1, x.count) { x[i] -= l[k][i] * x[k] }
                x[i] /= l[i][i]
            }
            return x
        }
    }
}
