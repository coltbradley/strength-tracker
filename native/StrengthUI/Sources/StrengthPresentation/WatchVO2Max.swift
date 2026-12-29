// VO2 max two ways, the watch's and ours (OwnVO2Max.swift), beside the page's own
// answer and never against it.
// Its level can be well off a laboratory's, but it repeats, so only the change
// is read. Pace at the same heart rate is the page's answer; when the two
// differ this says so and which to go by. Rules, sources and how often a
// sentence is wrong: docs/decisions.md, 2026-12-28, "VO2 max".

import Foundation
import StrengthReads

public struct WatchVO2Max: Equatable, Sendable {
    /// The usual level on one day, and how far readings usually lie from it.
    public struct Point: Equatable, Sendable, Identifiable {
        public var day: Int
        public var mean: Double
        public var low: Double
        public var high: Double
        public var id: Int { day }
    }

    public var sentence: String
    /// Beside the page's own answer; nil when there is nothing to square.
    public var beside: String?
    /// What to do with it; nil when nothing changed.
    public var next: String?
    public var dots: [Fitness.Dot]
    public var line: [Point]
    /// Ours, where there is enough to draw it: the page's own trend in other units, a stretch each.
    public var own: [[Point]]
    /// Where ours lies and what it rests on, or what it takes.
    public var ours: String
    public var axis: MonthAxis
    /// Said when the newest reading is old.
    public var last: String?
    public var spoken: String

    public static let title = "VO2 max, estimated"
    public var key: String {
        let watch = "Blue is your watch, with its usual wobble."
        return line.isEmpty ? (dots.isEmpty ? "The line is ours, from your runs." : "Blue is your watch. Dashed is ours.") : own.isEmpty ? watch : watch + " Dashed is ours."
    }
    /// Read under "How this is worked out".
    static let meaning = [
        "The watch's VO2 max is Garmin's estimate. In studies its level was 3 to 10% off a laboratory's, and lower than the truth in the fittest, but it repeats well. So its level says little, and its change over months more.",
        "Heat, hills, trail, illness, a heart rate read at the wrist and a new watch move it without your fitness changing. Pace at the same heart rate counts only level ground and a chest strap, with warm air evened out, so go by that where the two differ.",
        "Our own takes your pace at the same heart rate on level road with a chest strap, the oxygen that speed costs most runners, your resting heart rate and the highest two such runs reached. Nothing Garmin worked out goes in. It is that pace in other units, not another opinion on it. The range held the true value for 8 in 10 made-up runners; if you never ran all out with the strap, it reads low.",
        "A change in the watch's is said when the first and last third of this time, or of the last year if it is longer, differ by 2 points or more, or 3 in under nine months, and by twice what readings usually differ.",
    ]

    /// Worth a word, and how many times the usual scatter. In less than `long` days a slow wander passes for a change more easily.
    static let least = 2.0, leastSoon = 3.0, long = 270, scatters = 2.0
    /// Days in the average, and after which a reading is old.
    static let window = 28, old = 28
    /// Days a change is read over at most, as the page's own answer reaches a year back.
    static let year = 400

    /// `pace` is the page's own answer, `anchors` the thresholds in use. nil without readings and without a line of ours.
    static func build(_ readings: [VO2MaxReading], pace: Fitness.Held?, steady: OwnVO2Max.Steady? = nil, heart: FitnessHeart? = nil, anchors: [RunAnchor] = [], range: LookBack, today: String) -> WatchVO2Max? {
        let since = range.since(today).flatMap(Dates.dayNumber) ?? .min
        let dots = readings.compactMap { r in Dates.dayNumber(r.day).map { Fitness.Dot(id: r.day, day: $0, value: r.value) } }
            .filter { $0.day >= since }.sorted { $0.day < $1.day }
        let mine = steady.flatMap { s in heart.flatMap { OwnVO2Max(s, $0) } }
        let own = mine?.lines.map { $0.map { Point(day: $0.day, mean: $0.value, low: $0.value, high: $0.value) } } ?? []
        guard let newest = dots.last else {
            guard let mine, !own.isEmpty else { return nil }
            let sentence = "Probably \(mine.low) to \(mine.high), from \(TrendsText.count(mine.runs, "run"))."
            let ours = "Our own estimate, not a lab test. Your watch has sent none for this time."
            return WatchVO2Max(sentence: sentence, dots: [], line: [], own: own, ours: ours, axis: MonthAxis(own.flatMap { $0.map(\.day) }), spoken: "\(title). \(sentence) \(ours)")
        }
        let recent = dots.filter { $0.day > newest.day - year }, days = newest.day - recent[0].day
        let change = MonthsChange.of(recent.map { .init(day: $0.day, value: $0.value) }, least: days < long ? leastSoon : least)
        let lately = mean(dots.filter { $0.day > newest.day - window })
        func whole(_ v: Double) -> Int { Int(v.rounded()) }

        let sentence: String
        var up: Bool?
        if let c = change {
            if c.isClear, abs(c.by) >= scatters * c.scatter {
                up = c.by > 0
                sentence = "Your watch says \(c.by > 0 ? "up" : "down") about \(abs(whole(c.late.mean) - whole(c.early.mean))): around \(whole(c.early.mean)) then, \(whole(c.late.mean)) now."
            } else {
                sentence = "Your watch says no clear change: around \(whole(mean(recent)))."
            }
        } else {
            sentence = "Your watch says around \(whole(lately)). Too few readings yet to say whether it changes."
        }
        let isOld = (Dates.dayNumber(today) ?? newest.day) - newest.day > old
        // Of the page's own answer, what falls in the time the readings are from.
        let steps = pace?.steps.filter { $0.id <= days + 30 } ?? []
        var quicker = steps.last(where: \.isClear).map { $0.by < 0 }
        // That card may only be sure over a longer time. It then bears the watch out where the shorter one leans the same way.
        let longer = quicker == nil ? pace?.steps.last { $0.id > days + 30 && $0.isClear }.map { $0.by < 0 } : nil
        if let up, longer == up, let last = steps.last, last.by != 0, (last.by < 0) == up { quicker = up }
        // Under "faster than a year ago", that the last months are alike would only puzzle.
        let isQuiet = up == nil && longer != nil
        let beside = change == nil || isOld || isQuiet ? nil : Self.beside(up, quicker, isCompared: !steps.isEmpty, isAtEdge: pace?.isAtEdge == true)
        // Not when one was tested since it rose; the watch's own figure and an age are no test.
        let rose = change?.late.days.lowerBound ?? .max
        let isTested = anchors.contains { !["watch_estimate", "maf"].contains($0.method) && (Dates.dayNumber($0.measuredOn) ?? .min) >= rose }
        let next = !isOld && up == true && quicker == true && !isTested ? "Time to test your threshold again." : nil
        let scatter = change?.scatter ?? 0
        // The watch itself shows whole points, so the band is never narrower than one.
        let half = max(1, scatter)
        let line = change == nil ? [] : dots.map { d -> Point in
            // Around the day and not before it, or the line would trail a rise.
            let m = mean(dots.filter { abs($0.day - d.day) <= window / 2 })
            return Point(day: d.day, mean: m, low: m - half, high: m + half)
        }
        let ours: String = mine.map { "Ours: probably \($0.low) to \($0.high), from \(TrendsText.count($0.runs, "run")). An estimate, not a lab test." }
            ?? (steady == nil ? "For one of our own it takes a few road runs with a chest strap." : "For one of our own it takes your resting heart rate, and your highest from two runs with a chest strap.")
        return WatchVO2Max(sentence: sentence, beside: beside, next: next, dots: dots, line: line, own: own, ours: ours, axis: MonthAxis(dots.map(\.day) + own.flatMap { $0.map(\.day) }),
                           last: isOld ? "The newest estimate is from \(Dates.longDay(newest.id))." : nil,
                           spoken: ["\(title), \(TrendsText.count(dots.count, "reading")).", sentence, beside, next, ours].compactMap { $0 }.joined(separator: " "))
    }

    private static func mean(_ d: [Fitness.Dot]) -> Double { d.reduce(0) { $0 + $1.value } / Double(max(1, d.count)) }

    /// Never a second answer: one sentence on how the watch's stands to the first, which ours always moves with.
    private static func beside(_ up: Bool?, _ quicker: Bool?, isCompared: Bool, isAtEdge: Bool) -> String? {
        guard isCompared else { return up == nil ? nil : "Too few runs with a chest strap to check it against." }
        if up == quicker { return "Your runs say the same." }
        let first = "go by the pace at \(isAtEdge ? "the top of zone 2" : "the same heart rate")."
        guard up == nil, let quicker else { return "Your runs don't show it: \(first)" }
        return "Your runs show a \(quicker ? "gain" : "loss"): \(first)"
    }
}
