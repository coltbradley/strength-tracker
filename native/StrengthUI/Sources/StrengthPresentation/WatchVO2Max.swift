// The watch's own VO2 max, beside the page's own answer and never against it.
// Its level can be well off a laboratory's, but it repeats, so only the change
// is read. Speed at the same heart rate is the page's answer; when the two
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
    public var axis: MonthAxis
    /// Said when the newest reading is old.
    public var last: String?
    public var spoken: String

    public static let title = "VO2 max from your watch"
    public static let key = "Each dot is a day your watch made a new estimate. The line is the average of the four weeks around that day, and the band how far one reading usually lies from it."
    /// Read under "How this is worked out".
    static let meaning = [
        "VO2 max is Garmin's estimate, from your speed against your heart rate, and is shown when your watch has sent one. In studies its level was 3 to 10% off a laboratory's, and lower than the truth in the fittest, but it repeats well. So its level says little, and its change over months more.",
        "Heat, hills, trail, a heart rate read at the wrist and a new watch move it without your fitness changing. A change is said when the first and last third of this time differ by 2 points or more, and by twice what readings usually differ.",
    ]

    /// Worth a word, and how many times the usual scatter.
    static let least = 2.0, scatters = 2.0
    /// Days in the average, and after which a reading is old.
    static let window = 28, old = 28

    /// `speed` is the page's own answer over the same time. nil without readings.
    public static func build(_ readings: [VO2MaxReading], speed: Fitness.Trend?, range: LookBack, today: String) -> WatchVO2Max? {
        let since = range.since(today).flatMap(Dates.dayNumber) ?? .min
        let dots = readings.compactMap { r in Dates.dayNumber(r.day).map { Fitness.Dot(id: r.day, day: $0, value: r.value) } }
            .filter { $0.day >= since }.sorted { $0.day < $1.day }
        guard let newest = dots.last else { return nil }
        let change = MonthsChange.of(dots.map { .init(day: $0.day, value: $0.value) }, least: least)
        let lately = mean(dots.filter { $0.day > newest.day - window })
        func whole(_ v: Double) -> Int { Int(v.rounded()) }

        let sentence: String
        var up: Bool?
        if let c = change {
            if c.isClear, abs(c.by) >= scatters * c.scatter {
                up = c.by > 0
                sentence = "\(c.by > 0 ? "Up" : "Down") about \(abs(whole(c.late.mean) - whole(c.early.mean))) over this time: around \(whole(c.early.mean)) then, \(whole(c.late.mean)) now."
            } else {
                sentence = "No clear change over this time: around \(whole(mean(dots)))."
            }
        } else {
            sentence = "Around \(whole(lately)). Too few readings yet to say whether it changes."
        }
        let (beside, next) = change == nil ? (nil, nil) : words(up, speed)
        let scatter = change?.scatter ?? 0
        // The watch itself shows whole points, so the band is never narrower than one.
        let half = max(1, scatter)
        let line = change == nil ? [] : dots.map { d -> Point in
            // Around the day and not before it, or the line would trail a rise.
            let m = mean(dots.filter { abs($0.day - d.day) <= window / 2 })
            return Point(day: d.day, mean: m, low: m - half, high: m + half)
        }
        let isOld = (Dates.dayNumber(today) ?? newest.day) - newest.day > old
        return WatchVO2Max(sentence: sentence, beside: beside, next: next, dots: dots, line: line, axis: MonthAxis(dots.map(\.day)),
                           last: isOld ? "The newest estimate is from \(Dates.longDay(newest.id))." : nil,
                           spoken: ["\(title), \(TrendsText.count(dots.count, "reading")).", sentence, beside, next].compactMap { $0 }.joined(separator: " "))
    }

    private static func mean(_ d: [Fitness.Dot]) -> Double { d.reduce(0) { $0 + $1.value } / Double(max(1, d.count)) }

    /// Never a second answer: each case says how it stands to the first.
    private static func words(_ up: Bool?, _ speed: Fitness.Trend?) -> (String?, String?) {
        let compared = speed.map { MonthsChange.of($0.dots.map { .init(day: $0.day, value: $0.value) }, least: 0) != nil } ?? false
        // Seconds to the kilometre or mile: fewer is quicker.
        let quicker = speed.flatMap { s in s.levels.count == 2 ? s.levels[1].value < s.levels[0].value : nil }
        let lowers = "Heat, illness, a break from running or runs without a chest strap each lower it for a while, so look there first."
        switch (up, quicker) {
        case (nil, nil): return (nil, nil)
        case (nil, let q?):
            return ("Your speed at the same heart rate got \(q ? "better" : "worse"). Go by that: it moves before this does, and leaves out hills and wrist readings.", nil)
        case (true?, true?):
            return ("It agrees with your speed at the same heart rate.", "Thresholds measured before this may now be too low. A new time trial would bring your zones up to date.")
        case (false?, false?):
            return ("It agrees with your speed at the same heart rate.", lowers)
        case (let u?, _?):
            return ("Your speed at the same heart rate went the other way. Go by that: it only counts level ground and a chest strap, and this one also moves with heat, hills and wrist readings.", u ? nil : lowers)
        case (let u?, nil):
            return (compared ? "Your speed at the same heart rate shows no clear change, so take this as a hint and not as an answer."
                        : "There are too few runs with a chest strap to hold it against your speed at the same heart rate.", u ? nil : lowers)
        }
    }
}
