// "Pace at the top of your zone 2": one heart rate, the pace held at it, and
// what that was one, three, six and twelve months ago. The heart rate is the
// athlete's own zone edge where enough runs come near it. HeldTrend.swift has
// the sums; every word is here. Threshold is the same reading at another heart
// rate, and another line (power) would be one more `Held`.

import Foundation
import StrengthCore
import StrengthReads

extension Fitness {
    /// Pace at one heart rate over the months.
    public struct Held: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case easy, threshold }
        /// The level on a day, seconds to a kilometre or mile, and between what it lies nine times in ten.
        public struct Level: Equatable, Sendable, Identifiable {
            public var id: Int { day }
            public var day: Int
            public var value: Double
            public var quick: Double
            public var slow: Double
        }
        public struct Line: Equatable, Sendable, Identifiable {
            public var id: Int
            public var levels: [Level]
        }
        /// "3 months ago", "6:01 /km", "9 s faster now".
        public struct Step: Equatable, Sendable, Identifiable {
            public var id: Int
            public var when: String
            public var pace: String
            public var change: String
            public var isClear: Bool
        }

        public var kind: Kind
        public var id: String { kind.rawValue }
        public var title: String
        /// Where it is now, and against when it changed.
        public var sentence: String
        /// Why the heart rate is not the zone's edge, or what a change would have to be to show.
        public var note: String?
        public var steps: [Step]
        public var dots: [Dot]
        public var lines: [Line]
        public var axis: MonthAxis
        /// Newest first, as `dots` backwards.
        public var rows: [WeekText]
        public var key: String
        public var spoken: String
        /// Whether a change is spoken of.
        public var saysChange: Bool
    }

    /// The zones' own edges by heart rate.
    struct HeartEdges: Equatable, Sendable {
        var easy: Double?
        var threshold: Double?
        init(easy: Double? = nil, threshold: Double? = nil) {
            self.easy = easy
            self.threshold = threshold
        }
        init(_ zones: AthleteZones?) {
            let bands = zones?.hr.flatMap { $0.outcome == "ok" ? $0.zones : nil } ?? []
            easy = bands.first { $0.zone == 2 }?.high
            threshold = bands.first { $0.zone == 4 }?.high
        }
    }

    public static let heldTitle = "Pace at the top of your zone 2"
    static let heldTitleElse = "Pace at the same heart rate"
    static let heldTitleHard = "Pace at your threshold heart rate"
    /// Days read, whatever is shown: a year ago needs the runs of six weeks around it.
    static let heldDays = 410
    /// Six minutes near the heart rate at least.
    static let enough = 360.0
    /// A beat more is about this much more speed.
    static let beat = 0.01

    /// Each run at `bpm`, from its level running within `reach` beats of it.
    static func points(_ runs: [Run], at bpm: Double, reach: Double) -> [HeldTrend.Point] {
        runs.compactMap { r in
            let near = r.digest.level.filter { abs($0.bpm - bpm) <= reach && $0.metres > 0 && $0.seconds > 0 }, n = near.reduce(0) { $0 + $1.seconds }
            guard n >= enough else { return nil }
            func mean(_ x: (FitnessDigest.Level) -> Double) -> Double { near.reduce(0) { $0 + $1.seconds * x($1) } / n }
            let off = mean { $0.bpm } - bpm
            return .init(id: r.run.id, day: r.day, speed: near.reduce(0) { $0 + $1.metres } / n * exp(-beat * off), seconds: n, air: r.digest.air, off: off, minute: mean { $0.minute ?? 30 })
        }
    }

    /// The heart rate most run at: the middle of all the level minutes, to 5 beats.
    static func usual(_ runs: [Run]) -> Double? {
        let all = runs.flatMap(\.digest.level).sorted { $0.bpm < $1.bpm }, whole = all.reduce(0) { $0 + $1.seconds }
        var sum = 0.0
        for l in all {
            sum += l.seconds
            if sum >= whole / 2 { return (l.bpm / 5).rounded() * 5 }
        }
        return nil
    }

    /// `since`: the first day shown. Older runs still count for what is said.
    static func held(_ straps: [Run], edges: HeartEdges, since: Int, today: Int, _ todayText: String) -> [Held] {
        // Road and trail are never mixed: the kind of ground with the most to say.
        let kinds = Dictionary(grouping: straps.filter { !Sport.isIndoor($0.run.sport) }) { $0.run.sport == "trail_run" }
        func most(at bpm: Double, _ reach: Double) -> (isTrail: Bool, points: [HeldTrend.Point]) {
            [false, true].map { ($0, points(kinds[$0] ?? [], at: bpm, reach: reach)) }.max { $0.1.count < $1.1.count }!
        }
        guard let usual = usual((kinds[false] ?? []) + (kinds[true] ?? [])) else { return [] }
        var bpm = edges.easy ?? usual, found = most(at: bpm, 12), note: String?, title = edges.easy == nil ? heldTitleElse : heldTitle
        // Few runs come near the edge: the heart rate they are at says more.
        if let easy = edges.easy {
            let other = most(at: usual, 12)
            if found.points.count < fewest || found.points.count * 2 < other.points.count {
                (bpm, found, title) = (usual, other, heldTitleElse)
                note = "Few of your runs come near the top of your zone 2, \(Int(easy)) bpm, so this is where you run most."
            }
        }
        var out: [Held] = []
        if let h = one(.easy, title, bpm, found, note, straps, since, today, todayText) { out.append(h) }
        if let hard = edges.threshold, hard > bpm + 5 {
            let runs = most(at: hard, 7.5)
            // Said only where it says something: enough runs, and one lately.
            if let h = one(.threshold, heldTitleHard, hard, runs, nil, straps, since, today, todayText), !h.steps.isEmpty { out.append(h) }
        }
        return out
    }

    private static func one(_ kind: Held.Kind, _ title: String, _ bpm: Double, _ found: (isTrail: Bool, points: [HeldTrend.Point]), _ note: String?,
                            _ runs: [Run], _ since: Int, _ today: Int, _ todayText: String) -> Held? {
        guard let t = HeldTrend(found.points, today: today) else { return nil }
        let unit = DistanceUnit.current, heart = "\(Int(bpm.rounded())) bpm", byId = Dictionary(runs.map { ($0.run.id, $0) }, uniquingKeysWith: { a, _ in a })
        func pace(_ s: Double) -> String { unit.pace(s) ?? "" }
        /// As the two paces are written, so the difference is theirs. Fewer seconds is quicker.
        func gone(_ from: Double, _ to: Double) -> Int { Int(unit.seconds(to).rounded()) - Int(unit.seconds(from).rounded()) }
        func words(_ by: Int) -> String { "\(abs(by)) s \(by < 0 ? "faster" : "slower")" }

        var steps: [Held.Step] = [], clear: [(HeldTrend.Change, Int)] = [], far: HeldTrend.Change?
        for (ago, c) in zip(HeldTrend.asked, t.changes) {
            guard let now = t.now, let c else { continue }
            let by = gone(c.then.speed, now.speed), isClear = c.isClear && by != 0
            if isClear { clear.append((c, by)) }
            far = c
            // Four weeks seldom show anything; an empty row there would only be noise.
            if ago == 30, !isClear { continue }
            steps.append(.init(id: ago, when: ago == 365 ? "A year ago" : ago == 30 ? "A month ago" : "\(ago == 91 ? 3 : 6) months ago", pace: pace(c.then.speed),
                               change: isClear ? "\(words(by)) now" : "no clear change", isClear: isClear))
        }
        func when(_ c: HeldTrend.Change) -> String {
            switch c.ago {
            case 365: "a year ago"
            case 30: "a month ago"
            default: "in \(month(today - c.ago))"
            }
        }
        var more = note.map { [$0] } ?? [], sentence: String
        if let now = t.now {
            if let (c, by) = clear.last {
                sentence = "At \(heart) you now run \(pace(now.speed)), \(words(by)) than \(when(c))."
                // Up over the year and down since the summer are both true.
                if let (d, other) = clear.first(where: { ($0.1 < 0) != (by < 0) }) { sentence += " It is \(words(other)) than \(when(d))." }
            } else {
                sentence = "At \(heart) you run about \(pace(now.speed))."
                if let far {
                    let least = max(1, Int((unit.seconds(now.speed) * far.least).rounded()))
                    sentence += " No clear change since \(far.ago == 365 ? "a year ago" : far.ago == 30 ? "last month" : month(today - far.ago))."
                    more.append("A change of less than about \(least) s would not show yet.")
                } else {
                    sentence += " It takes about three months of runs to say whether it changes."
                }
            }
        } else {
            let last = found.points.map(\.day).max() ?? today
            sentence = today - last > HeldTrend.near ? "Your last run that can say was \(Dates.day(Dates.day(fromNumber: last), today: todayText)), so where you are now is not known."
                : "It takes \(HeldTrend.fewest) runs with a chest strap in six weeks to say where you are now."
        }
        let dots = t.dots.filter { $0.day >= since }.map { Dot(id: $0.id, day: $0.day, value: unit.seconds($0.speed)) }
        guard !dots.isEmpty else { return nil }
        let lines = t.lines.enumerated().compactMap { i, line -> Held.Line? in
            let l = line.filter { $0.day >= since }.map { Held.Level(day: $0.day, value: unit.seconds($0.speed), quick: unit.seconds($0.high), slow: unit.seconds($0.low)) }
            return l.count > 1 ? Held.Line(id: i, levels: l) : nil
        }
        let rows = dots.reversed().enumerated().map { i, d in WeekText(monday: i, title: byId[d.id]?.when(todayText) ?? "", text: unit.pace(seconds: d.value)) }
        return Held(kind: kind, title: title, sentence: sentence, note: more.isEmpty ? nil : more.joined(separator: " "), steps: steps, dots: dots, lines: lines,
                    axis: MonthAxis(dots.map(\.day)), rows: rows,
                    key: "Each dot is one \(found.isTrail ? "trail run" : "road run") at \(heart), evened out for warm air. The band is where your pace most likely was. Higher is faster.",
                    spoken: "\(title), \(TrendsText.count(dots.count, "run")). \(sentence)", saysChange: !clear.isEmpty)
    }

    /// "June".
    static func month(_ day: Int) -> String {
        ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][Dates.civil(day).month - 1]
    }
}
