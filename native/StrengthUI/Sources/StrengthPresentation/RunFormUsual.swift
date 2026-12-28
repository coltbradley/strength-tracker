// A run beside the runner's own others of its kind: at each speed and slope both
// have, this run less the other one. The mean of that over the others is how far
// it is from the usual, and how much it differs from one to the next is how wide
// the usual is. No number from anywhere else.

import Foundation
import StrengthReads

/// A quiet range: where nine of ten of the runner's own runs fall.
public struct FormUsual: Equatable, Sendable {
    /// This run less the usual, at the same speeds and slopes.
    public var by: Double
    /// Half as wide as the usual range.
    public var half: Double
    public var runs: Int

    public var isUsual: Bool { abs(by) <= half }
}

public struct RunFormUsual: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var measure: FormMeasure
        /// "247 ms"; nil: "not recorded by the watch".
        public var value: String?
        /// "9 ms longer than usual", "As usual", or why it cannot be said.
        public var words: String
        /// "Usually 232 to 246 ms here."
        public var range: String?
        /// Its numbers alone.
        public var usualSpan: String?
        public var usual: FormUsual?
        public var id: String { measure.rawValue }
    }

    /// One slope of one measure.
    public struct Slope: Equatable, Sendable, Identifiable {
        public var slope: FormSlope
        public var value: String
        public var words: String
        public var id: String { slope.rawValue }
    }

    /// This run and the usual around one speed, as a chart draws them.
    public struct Point: Equatable, Sendable, Identifiable {
        /// Metres a second.
        public var speed: Double
        public var value: Double
        public var low: Double?
        public var high: Double?
        public var id: Double { speed }
    }

    let own: RunFormDigest
    let others: [RunFormDigest]
    let form: RunForm
    public let isPartial: Bool

    /// Fewer other runs than this have no usual.
    static let fewest = 4
    /// Seconds two runs must share to be set beside each other.
    static let shared = 240.0, sharedOnSlope = 90.0

    public init(_ form: RunForm, _ history: RunFormHistory) {
        self.form = form
        own = form.digest()
        others = history.digests.filter { $0.id != form.run.id && !$0.cells.isEmpty }
        isPartial = history.isPartial
    }

    /// The runs one is set beside: its own kind, as the ground and a belt differ.
    public static func sports(_ sport: String) -> [String] { sport == "run" || sport == "track" ? ["run", "track"] : [sport] }
    public static func kind(_ sport: String) -> String {
        switch sport {
        case "trail_run": "trail runs"
        case "treadmill_run": "treadmill runs"
        default: "road and track runs"
        }
    }
    /// How many the card and the page read.
    public static let reads = 20

    // MARK: two runs

    /// `a` less `b` where they were at like speed on like slope, and for how many seconds.
    static func less(_ m: FormMeasure, _ a: RunFormDigest, _ b: RunFormDigest, where fits: (FormCell) -> Bool = { _ in true }) -> (by: Double, seconds: Double)? {
        let theirs = Dictionary(b.cells.map { (FormCell(grade: $0.grade, speed: $0.speed), $0) }, uniquingKeysWith: { x, _ in x })
        let sa = a.slopes[m.channel] ?? [0, 0], sb = b.slopes[m.channel] ?? [0, 0]
        guard sa.count == 2, sb.count == 2 else { return nil }
        var sum = 0.0, n = 0.0
        for c in a.cells {
            let cell = FormCell(grade: c.grade, speed: c.speed)
            guard fits(cell), let o = theirs[cell], let x = c.means[m.channel], let y = o.means[m.channel] else { continue }
            let w = min(x.s, y.s)
            sum += w * (x.m - y.m - (sa[0] + sb[0]) / 2 * (c.v - o.v) - (sa[1] + sb[1]) / 2 * (c.g - o.g))
            n += w
        }
        return n > 0 ? (sum / n, n) : nil
    }

    private func comparable(_ m: FormMeasure) -> [RunFormDigest] { m.isBySensor ? others.filter { $0.hasPod == own.hasPod } : others }

    private func pairs(_ m: FormMeasure, _ slope: FormSlope?) -> [Double] {
        comparable(m).compactMap { o in
            guard let d = Self.less(m, own, o, where: { slope == nil || FormSlope.of(bin: $0.grade) == slope }) else { return nil }
            return d.seconds >= (slope == nil ? Self.shared : Self.sharedOnSlope) ? d.by : nil
        }
    }

    public func usual(_ m: FormMeasure, on slope: FormSlope? = nil) -> FormUsual? { Self.usual(m, pairs(m, slope)) }

    static func usual(_ m: FormMeasure, _ all: [Double]) -> FormUsual? {
        guard all.count >= fewest else { return nil }
        let n = Double(all.count), mean = all.reduce(0, +) / n
        let spread = (all.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)).squareRoot()
        // Nine of ten, wider while there are few to tell from.
        return FormUsual(by: mean, half: max(m.smallest, (1.645 + 2.3 / (n - 1)) * spread * (1 + 1 / n).squareRoot()), runs: all.count)
    }

    // MARK: rows

    public func row(_ m: FormMeasure) -> Row {
        guard let mean = form.mean(m) else {
            return Row(measure: m, words: m == .balance ? "Not recorded by the watch. It takes a chest strap or a pod." : "Not recorded by the watch.")
        }
        guard let u = usual(m) else { return Row(measure: m, value: m.word(mean), words: "Too few runs like this one yet to say what is usual.") }
        let span = Self.range(m, mean - u.by - u.half, mean - u.by + u.half)
        return Row(measure: m, value: m.word(mean), words: Self.words(m, u), range: "Usually \(span) at this speed and slope.", usualSpan: span, usual: u)
    }

    static func words(_ m: FormMeasure, _ u: FormUsual) -> String { u.isUsual ? "As usual" : "\(m.change(u.by)) than usual" }

    /// "232 to 246 ms": the unit once.
    static func range(_ m: FormMeasure, _ low: Double, _ high: Double, isChange: Bool = false) -> String {
        span(m, m.shown(low), m.shown(high), isChange: isChange)
    }
    /// For values as `FormMeasure.shown` gives them.
    static func span(_ m: FormMeasure, _ low: Double, _ high: Double, isChange: Bool = false) -> String {
        let a = m.word(shown: low), b = m.word(shown: high)
        guard a != b, let unit = b.firstIndex(where: { $0 == " " || $0 == "%" }) else { return b }
        return a.replacingOccurrences(of: String(b[unit...]), with: "") + (isChange ? " → " : " to ") + b
    }

    /// Uphill, flat and downhill apart, only those that were run.
    public func slopes(_ m: FormMeasure) -> [Slope] {
        guard form.run.sport != "treadmill_run" else { return [] }
        return FormSlope.allCases.compactMap { slope in
            var sum = 0.0, n = 0.0
            for b in form.blocks where b.counts(m) {
                if let v = b[m], let c = b.bin, FormSlope.of(bin: c.grade) == slope {
                    sum += v * b.seconds
                    n += b.seconds
                }
            }
            guard n >= 60 else { return nil }
            return Slope(slope: slope, value: m.word(sum / n), words: usual(m, on: slope).map { Self.words(m, $0) } ?? "Too few runs to say what is usual")
        }
    }

    /// "Beside your 14 trail runs before it, only where speed and slope were alike."
    public var basis: String {
        let n = others.count, kind = Self.kind(form.run.sport)
        guard n >= Self.fewest else { return "What is usual shows once there are \(Self.fewest) earlier \(kind) to set it beside." }
        return "Beside your \(n) \(kind) before it, only where speed and slope were alike.\(isPartial ? " Some could not be read just now." : "")"
    }

    /// Said where the strap decides which runs count.
    public func sensorNote(_ m: FormMeasure) -> String? {
        guard m.isBySensor, others.contains(where: { $0.hasPod != own.hasPod }) else { return nil }
        return own.hasPod ? "Only runs with the strap on are compared: the wrist reads this differently." : "Only runs without a strap are compared: a strap reads this differently."
    }

    // MARK: against speed

    /// Slow to fast. The usual has the run-to-run differences taken out, so it
    /// does not jump where another run comes in.
    public func points(_ m: FormMeasure, on slope: FormSlope) -> [Point] {
        let whole = usual(m, on: slope), rivals = whole == nil ? [] : comparable(m)
        let level = rivals.map { o in Self.less(m, own, o, where: { FormSlope.of(bin: $0.grade) == slope }) }
        let speeds = Set(own.cells.filter { FormSlope.of(bin: $0.grade) == slope }.map(\.speed)).sorted()
        return speeds.compactMap { s in
            var sum = 0.0, n = 0.0, far = 0.0
            for c in own.cells where c.speed == s && FormSlope.of(bin: c.grade) == slope {
                guard let x = c.means[m.channel] else { continue }
                sum += x.m * x.s
                far += c.v * x.s
                n += x.s
            }
            guard n >= 30 else { return nil }
            var point = Point(speed: far / n, value: sum / n)
            if let whole {
                let here = zip(rivals, level).compactMap { o, level -> Double? in
                    guard let level, level.seconds >= Self.sharedOnSlope,
                          let d = Self.less(m, own, o, where: { $0.speed == s && FormSlope.of(bin: $0.grade) == slope }), d.seconds >= 20 else { return nil }
                    return d.by - level.by
                }
                if here.count >= 3 {
                    let middle = point.value - whole.by - here.reduce(0, +) / Double(here.count)
                    (point.low, point.high) = (middle - whole.half, middle + whole.half)
                }
            }
            return point
        }
    }
}

/// One measure over months, always at the same speed on the flat.
public struct FormTrend: Equatable, Sendable, Identifiable {
    public struct Point: Equatable, Sendable, Identifiable {
        public var id: String
        public var day: Int
        public var value: Double
        public var date: String
    }

    public var measure: FormMeasure
    /// Oldest first.
    public var points: [Point]
    /// Where nine of ten of them fall.
    public var low: Double
    public var high: Double
    /// "Last 4 weeks 247 ms. Before that 241 ms."
    public var headline: String
    public var spoken: String
    /// The first and the last day drawn.
    public var from: String
    public var to: String
    public var id: String { measure.rawValue }

    /// How many runs it reads.
    public static let reads = 60
    static let fewest = 4

    /// The speed most of the flat running was at: the easy one.
    public static func easySpeed(_ all: [RunFormDigest]) -> Double? {
        var seconds: [Int: Double] = [:]
        for d in all {
            for c in d.cells where FormSlope.of(bin: c.grade) == .flat {
                seconds[c.speed, default: 0] += c.means[FormMeasure.cadence.channel]?.s ?? 0
            }
        }
        let total = seconds.values.reduce(0, +)
        guard total > 0 else { return nil }
        var sum = 0.0
        for (speed, n) in seconds.sorted(by: { $0.key < $1.key }) {
            sum += n
            if sum >= total / 2 { return (Double(speed) + 0.5) * FormCell.width }
        }
        return nil
    }

    /// nil with too few runs at that speed.
    public static func build(_ m: FormMeasure, _ all: [RunFormDigest], at speed: Double, timeZone: TimeZone) -> FormTrend? {
        var runs = all.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }.filter { $0.cells.contains { $0.means[m.channel] != nil } }
        // One way of measuring only: the newest run's.
        if m.isBySensor, let newest = runs.last { runs = runs.filter { $0.hasPod == newest.hasPod } }
        let points = runs.compactMap { d -> Point? in
            var sum = 0.0, n = 0.0
            let slopes = d.slopes[m.channel] ?? [0, 0]
            for c in d.cells where FormSlope.of(bin: c.grade) == .flat && abs(c.v - speed) <= FormCell.width * 1.5 {
                guard let x = c.means[m.channel], slopes.count == 2 else { continue }
                sum += x.s * (x.m - slopes[0] * (c.v - speed) - slopes[1] * c.g)
                n += x.s
            }
            guard n >= 120, let at = Dates.instant(d.startedAt) else { return nil }
            let date = Dates.localDate(at, timeZone)
            guard let day = Dates.dayNumber(date) else { return nil }
            return Point(id: d.id, day: day, value: sum / n, date: Dates.shortDay(date))
        }
        guard points.count >= fewest, let last = points.last else { return nil }
        let n = Double(points.count), mean = points.reduce(0) { $0 + $1.value } / n
        let spread = (points.reduce(0) { $0 + ($1.value - mean) * ($1.value - mean) } / (n - 1)).squareRoot()
        let half = max(m.smallest, 1.645 * spread)
        let recent = points.filter { $0.day > last.day - 28 }, before = points.filter { $0.day <= last.day - 28 }
        func average(_ p: [Point]) -> String { m.word(p.reduce(0) { $0 + $1.value } / Double(p.count)) }
        let headline = recent.count >= 2 && before.count >= 2
            ? "Last 4 weeks \(average(recent)). Before that \(average(before))."
            : "\(average(points)) over \(points.count) runs."
        return FormTrend(measure: m, points: points, low: mean - half, high: mean + half, headline: headline,
                         spoken: "\(m.title) in \(points.count) runs, at the same speed on the flat. \(headline)",
                         from: points[0].date, to: last.date)
    }
}
