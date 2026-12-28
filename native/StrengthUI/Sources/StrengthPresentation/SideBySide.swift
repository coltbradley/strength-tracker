// Two kinds of days held beside each other, and when a difference between them
// is worth a sentence (docs/decisions.md, 2026-12-28, "Lifting and running side
// by side"). It says what came together, never what caused what. Below the
// rules here nothing is claimed; the days are still drawn, so anyone can look.

import Foundation

/// One day's figure on one of the two sides.
struct SidePoint: Equatable, Sendable {
    var day: Int
    var value: Double
    var isFirst: Bool
    /// Something else was going on that day too, which the caller names.
    var isTangled = false
}

enum SideBySide {
    /// Days needed on each side. With 8, the middle half of a side is four real
    /// days and not one or two, and a rank test can reach the certainty asked
    /// for below; with 5 it cannot.
    static let fewest = 8
    /// From one person, less than 6 weeks is a guess (docs/endurance-research.md),
    /// as for a usual range on Body.
    static let leastSpan = 42
    /// Days are only held against days of the same four weeks, so that getting
    /// fitter or a hot summer is not taken for a difference between the sides.
    static let stretch = 28
    /// The chance that a whole group of comparisons says anything at all when
    /// there is nothing to say.
    static let doubt = 0.05

    /// The days that have one of the other kind in the same four weeks.
    static func comparable(_ points: [SidePoint]) -> [SidePoint] {
        stretches(points).flatMap { $0 }.sorted { $0.day < $1.day }
    }

    static func stretches(_ points: [SidePoint]) -> [[SidePoint]] {
        guard let last = points.map(\.day).max() else { return [] }
        return Dictionary(grouping: points) { (last - $0.day) / stretch }.sorted { $0.key < $1.key }.map(\.value)
            .filter { s in s.contains(where: \.isFirst) && s.contains { !$0.isFirst } }
    }

    struct Trial: Equatable, Sendable {
        /// How often days dealt out by chance would lie this far apart.
        var p: Double
        var isHigher: Bool
    }

    /// A rank test inside each stretch, added up (van Elteren's, unweighted):
    /// one odd day cannot carry it. Widened when both the figures and the sides
    /// come in runs, since such days are not separate evidence. nil: nothing to test.
    static func trial(_ points: [SidePoint]) -> Trial? {
        var score = 0.0, variance = 0.0, placed: [(day: Int, value: Double, side: Double)] = []
        for days in stretches(points) {
            let n = Double(days.count), m = Double(days.filter(\.isFirst).count)
            var ties = 0.0
            for (_, same) in Dictionary(grouping: days, by: \.value) {
                let t = Double(same.count)
                ties += t * t * t - t
            }
            for d in days {
                // Each day's rank from the middle: how many are lower less how many are higher.
                let rank = days.reduce(0.0) { $0 + (d.value > $1.value ? 1 : d.value < $1.value ? -1 : 0) }
                if d.isFirst { score += rank }
                placed.append((d.day, rank / n, (d.isFirst ? 1 : 0) - m / n))
            }
            variance += m * (n - m) / 3 * ((n + 1) - ties / (n * (n - 1)))
        }
        guard variance > 0 else { return nil }
        placed.sort { $0.day < $1.day }
        let together = runs(placed.map(\.value)) * runs(placed.map(\.side))
        if together > 0 { variance *= (1 + together) / (1 - together) }
        let z = max(0, abs(score) - 1) / variance.squareRoot()
        return Trial(p: erfc(z / 2.0.squareRoot()), isHigher: score > 0)
    }

    /// How much one entry is like the next, 0 to 0.9.
    private static func runs(_ v: [Double]) -> Double {
        let all = v.reduce(0) { $0 + $1 * $1 }
        guard all > 0 else { return 0 }
        return min(0.9, max(0, zip(v, v.dropFirst()).reduce(0) { $0 + $1.0 * $1.1 } / all))
    }

    /// Which of several trials stand (Holm): the more that are looked at, the
    /// surer each has to be.
    static func standing(_ trials: [Trial?]) -> [Bool] {
        let order = trials.indices.filter { trials[$0] != nil }.sorted { trials[$0]!.p < trials[$1]!.p }
        var out = trials.map { _ in false }
        for (i, at) in order.enumerated() {
            guard trials[at]!.p <= doubt / Double(order.count - i) else { break }
            out[at] = true
        }
        return out
    }

    // MARK: Figures

    static func median(_ v: [Double]) -> Double { quantile(v, 0.5) }

    static func quantile(_ v: [Double], _ q: Double) -> Double {
        let s = v.sorted()
        guard let last = s.last else { return 0 }
        let at = q * Double(s.count - 1), i = Int(at)
        return i + 1 < s.count ? s[i] + (at - Double(i)) * (s[i + 1] - s[i]) : last
    }
}

// MARK: What is shown

/// One figure on two kinds of days: every day a dot, the middle marked.
public struct SideComparison: Identifiable, Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        /// Far enough apart to say so.
        case apart
        case alike
        /// Something else came with one side only.
        case tangled
    }

    public struct Side: Equatable, Sendable {
        /// "After a leg day".
        public var label: String
        /// "18 runs".
        public var count: String
        /// The middle day's figure, "146 bpm".
        public var value: String
        public var dots: [DrawnPoint]
        /// Where the middle day and the middle half of the days lie, 0 to 1.
        public var middle: Double
        public var half: ClosedRange<Double>
        var halfText: String
        var spoken: String { "\(label), \(count): middle \(value), half of them between \(halfText)" }
    }

    public var id: String
    public var title: String
    public var verdict: Verdict
    public var sentence: String
    /// Something that may lie behind it just as well.
    public var caveat: String?
    public var first: Side
    public var second: Side
    /// What the ends of the picture mean: "slower", "faster".
    public var low: String
    public var high: String

    public var spoken: String {
        ["\(title). \(sentence)", caveat, first.spoken + ".", second.spoken + "."].compactMap { $0 }.joined(separator: " ")
    }
}

/// What is compared and how it is said.
struct SideMeasure: Sendable {
    var id: String
    var title: String
    /// "a higher heart rate", "a lower heart rate".
    var more: String
    var less: String
    var low: String
    var high: String
    var text: @Sendable (Double) -> String
    /// The first figure in a sentence, when it needs a word more.
    var long: (@Sendable (Double) -> String)?
}

struct SideGroups: Sendable {
    /// "Easy runs after a leg day came with".
    var opening: String
    /// "on other days".
    var other: String
    var first: String
    var second: String
    /// "run".
    var noun: String
    /// "easy run after a leg day" and "easy runs after a leg day", for what is still needed.
    var firstNeeded: (String, String)
    var secondNeeded: (String, String)
    /// "came the day after a hard run".
    var tangle = ""
}

/// A comparison before it is known which of its group may be said.
struct SideDraft {
    var measure: SideMeasure
    var groups: SideGroups
    var points: [SidePoint]
    var trial: SideBySide.Trial?
    /// What is missing, when there is too little.
    var needs: String?

    init(_ measure: SideMeasure, _ groups: SideGroups, _ all: [SidePoint]) {
        self.measure = measure
        self.groups = groups
        points = SideBySide.comparable(all)
        let a = points.filter(\.isFirst).count, b = points.count - a, least = SideBySide.fewest
        if a < least {
            needs = Self.needs(a, groups.firstNeeded)
        } else if b < least {
            needs = Self.needs(b, groups.secondNeeded)
        } else {
            let span = points.last!.day - points[0].day + 1
            if span < SideBySide.leastSpan { needs = "Needs days from 6 weeks. These cover \(TrendsText.count(span, "day"))." }
        }
        if needs == nil, !isTangled { trial = SideBySide.trial(points) }
    }

    private static func needs(_ n: Int, _ words: (String, String)) -> String {
        let more = SideBySide.fewest - n
        return "Needs \(more) more \(more == 1 ? words.0 : words.1) (\(n) of \(SideBySide.fewest) so far)."
    }

    private func side(_ isFirst: Bool) -> [SidePoint] { points.filter { $0.isFirst == isFirst } }
    private func tangled(_ isFirst: Bool) -> Int { side(isFirst).filter(\.isTangled).count }

    /// Half of one side or more had it and the other had not.
    var isTangled: Bool {
        let a = side(true).count, b = side(false).count
        guard a > 0, b > 0 else { return false }
        return abs(Double(tangled(true)) / Double(a) - Double(tangled(false)) / Double(b)) >= 0.5
    }

    /// `stands`: sure enough beside the others of its group. Said only when the
    /// middle days also lie the same way, half a usual spread apart (the rule
    /// of Body's "beside what you logged"), and do not print alike.
    func compared(stands: Bool) -> SideComparison {
        let a = side(true).map(\.value), b = side(false).map(\.value), all = a + b
        let low = all.min() ?? 0, high = all.max() ?? 1, text = measure.text
        func place(_ v: Double) -> Double { high > low ? (v - low) / (high - low) : 0.5 }
        func drawn(_ v: [Double], _ label: String) -> SideComparison.Side {
            let from = SideBySide.quantile(v, 0.25), to = SideBySide.quantile(v, 0.75), mid = SideBySide.median(v)
            return SideComparison.Side(label: label, count: TrendsText.count(v.count, groups.noun), value: text(mid), dots: Self.swarm(v.map(place)),
                                       middle: place(mid), half: place(from)...place(to), halfText: "\(text(from)) and \(text(to))")
        }
        let first = drawn(a, groups.first), second = drawn(b, groups.second)
        let ma = SideBySide.median(a), mb = SideBySide.median(b)
        let isApart = stands && trial.map { $0.isHigher == (ma > mb) } == true && first.value != second.value
            && abs(ma - mb) >= (BodyInsights.sd(all) ?? .infinity) / 2

        var out = SideComparison(id: measure.id, title: measure.title, verdict: .alike, sentence: "No clear difference.", caveat: nil,
                                 first: first, second: second, low: measure.low, high: measure.high)
        if isTangled {
            out.verdict = .tangled
            out.sentence = "Can't be told: \(tangled(true)) of these \(a.count) also \(groups.tangle), against \(tangled(false)) of the \(b.count) others."
        } else if isApart {
            out.verdict = .apart
            out.sentence = "\(groups.opening) \(ma > mb ? measure.more : measure.less): \((measure.long ?? text)(ma)), against \(second.value) \(groups.other)."
            out.caveat = weekday(true) ?? weekday(false)
        }
        return out
    }

    /// Nearly all of one side on one day of the week, and few of the other.
    private func weekday(_ isFirst: Bool) -> String? {
        func day(_ p: SidePoint) -> Int { ((p.day + 3) % 7 + 7) % 7 }
        let mine = side(isFirst), others = side(!isFirst)
        guard let (most, same) = Dictionary(grouping: mine, by: day).max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }),
              same.count * 10 >= mine.count * 7, others.filter({ day($0) == most }).count * 5 <= others.count else { return nil }
        let name = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][most]
        return "\(same.count) of the \(mine.count) “\((isFirst ? groups.first : groups.second).lowercased())” were on a \(name), so it may be about \(name)s just as well."
    }

    /// Dots on one line. Those that would cover each other stand in a column,
    /// closer together the more there are, so that no day is hidden.
    static func swarm(_ x: [Double]) -> [DrawnPoint] {
        var columns: [[Double]] = []
        for x in x.sorted() {
            if let start = columns.last?.first, x - start < 0.028 { columns[columns.count - 1].append(x) } else { columns.append([x]) }
        }
        var out: [DrawnPoint] = []
        for column in columns {
            let step = min(0.2, 0.84 / Double(max(1, column.count - 1)))
            for (i, x) in column.enumerated() {
                out.append(DrawnPoint(id: out.count, x: x, y: 0.5 + (Double(i) - Double(column.count - 1) / 2) * step))
            }
        }
        return out
    }
}
