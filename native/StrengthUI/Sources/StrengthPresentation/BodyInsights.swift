// The Body page over a night, a week, 30 days, 3 months and a year
// (docs/research/2026-12-28-hrv-body-insights.md). HRV with resting heart rate
// comes first. Every value is held against the athlete's own range, and every
// mark is named where it is drawn. There is no score, nothing is called good or
// bad, and nothing here changes a plan. The range is the server's
// (`v_wellness_signals`); averages over what is on screen are worked out here,
// to be shown only.

import Foundation
import StrengthCore
import StrengthReads

public enum BodySpan: String, CaseIterable, Sendable, Identifiable {
    case today, week, month, quarter, year
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .today: "Today"
        case .week: "7 days"
        case .month: "30 days"
        case .quarter: "3 months"
        case .year: "Year"
        }
    }
    /// Whole weeks from 3 months on, so a week's average is of seven days.
    public var days: Int {
        switch self {
        case .today: 1
        case .week: 7
        case .month: 30
        case .quarter: 91
        case .year: 364
        }
    }
}

public enum UsualPlace: String, Equatable, Sendable {
    case below, within, above
    static func of(_ v: Double, _ range: ClosedRange<Double>) -> UsualPlace {
        v < range.lowerBound ? .below : v > range.upperBound ? .above : .within
    }
}

/// One night on the usual range, drawn as a ruler; hours asleep as a bar from nought.
public struct BodyRuler: Equatable, Sendable {
    /// "61 ms last night", or that there is none.
    public var value: String
    /// 0 to 1 across. nil without a value or a range.
    public var at: Double?
    public var band: ClosedRange<Double>?
    /// The two ends of the range, as numbers with their unit.
    public var low: String
    public var high: String
    public var isBar: Bool
}

/// Nights over time. A mark is one night, or one week from 3 months on.
public struct BodyChart: Equatable, Sendable {
    public enum Look: Equatable, Sendable {
        /// Each night is its own number, at its height.
        case numbers
        /// From nought, so hours look like hours.
        case bars
        case line
    }

    public struct Mark: Equatable, Sendable, Identifiable {
        public var from: Int
        public var to: Int
        public var value: Double
        /// The number drawn for it, in `numbers` and over the seven bars.
        public var text: String
        /// "Mon 7 Dec: 55 ms", said when a finger is on it.
        public var said: String
        /// A new part starts after a gap, where the line breaks.
        public var part = 0
        public var id: Int { to }
        public var middle: Double { Double(from + to + 1) / 2 }
    }

    public struct Tick: Equatable, Sendable, Identifiable {
        public var at: Double
        public var text: String
        public var id: Double { at }
    }

    public var look: Look
    public var marks: [Mark]
    /// Nights with no reading, said to be so (7 days only).
    public var missing: [Int]
    public var band: ClosedRange<Double>?
    /// Written beside the band: "your usual", "56 to 62 ms".
    public var bandName: [String]
    /// Written above the line at `nameHeight`, with a thin line down to the mark it is about.
    public var lineName: String?
    public var nameAt: Mark?
    public var nameHeight: Double
    public var days: ClosedRange<Int>
    /// Bottom and top of the drawing.
    public var values: ClosedRange<Double>
    public var up: [Tick]
    public var along: [Tick]
    /// In place of the names in the drawing, when the text is too large for them.
    public var key: String
    /// What a finger does here.
    public var hint: String

    public func picked(_ x: Double) -> Mark? { marks.min { abs($0.middle - x) < abs($1.middle - x) } }
    /// The longest a finger can make the line above the chart.
    public var longest: String { marks.map(\.said).max { $0.count < $1.count } ?? "" }
}

public struct BodyPart: Identifiable, Equatable, Sendable {
    public enum Drawing: Equatable, Sendable {
        case ruler(BodyRuler)
        case chart(BodyChart)
        case none
    }
    public var id: String
    public var title: String
    /// What is measured, with its unit in words.
    public var about: String
    /// The figure of the range: "7-day average 61 ms". Today it stands on the ruler.
    public var figure: String?
    public var drawing: Drawing
    /// Against the usual range, in words.
    public var words: String
    public var spoken: String
    /// Last night's own: "61 ms", and where it is on the range. nil over a longer time.
    public var reading: String?
    public var place: UsualPlace?
}

/// A night well outside the usual, with what was logged near it.
public struct BodyNight: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var text: String
    public var logged: String
}

/// Nights after something, against the other nights.
public struct BodyBeside: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public var title: String
    public var text: String
}

/// One range of one source.
public struct BodySide: Equatable, Sendable {
    /// HRV with resting heart rate, against the usual, in a sentence or two.
    public var reading: String
    /// What it can be used for, as far as the studies went. Never an order.
    public var use: String?
    public var logged: String?
    /// HRV, then resting heart rate.
    public var hearts: [BodyPart]
    public var sleep: BodyPart?
    public var standouts: [BodyNight] = []
    /// What "usual" is for the nights listed.
    public var standoutNote = ""
    public var moreStandouts: String?
    public var beside: [BodyBeside] = []
}

/// The nights of one source. Two sources are two of these, never averaged.
public struct BodyWatch: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var sides: [BodySpan: BodySide]
    public subscript(_ span: BodySpan) -> BodySide { sides[span]! }
}

public struct BodyInsights: Equatable, Sendable {
    /// A year drawn, and 6 days before it for the first 7-day average.
    public static let daysRead = 370
    /// Check-ins and training stand beside nights up to 3 months back.
    public static let contextDays = 98
    public static let footer = "Each signal on its own range, with its count. No readiness score, on purpose, and nothing here changes your plan."
    public static let noWatch = "Sleep, resting heart rate and HRV appear here once your watch syncs."
    public static let standoutsTitle = "Nights that stood out"
    public static let besideTitle = "Some nights against the others"
    public static let besideNote = "Side by side, not cause and effect. Several things can sit behind one night."
    public static let contextMissing = "Your check-ins and training couldn't be read, so they are not beside these nights."

    public var watches: [BodyWatch]
    /// "Nights from Garmin."
    public var source: String? {
        watches.isEmpty ? nil : "Nights from \(TrendsText.list(watches.map(\.name))). A night has the date of its morning."
    }

    static let hrvItem = "hrv_overnight_ms", hrItem = "resting_hr_bpm", sleepItem = "sleep_h"
    static let items = [hrvItem, hrItem, sleepItem]
    static let shownNights = 4

    /// `context` nil: it could not be read.
    public static func build(_ s: WellnessSnapshot, context: BodyContext?, today: String) -> BodyInsights {
        guard let end = Dates.dayNumber(today) else { return BodyInsights(watches: []) }
        let groups = Dictionary(grouping: s.signals.filter { items.contains($0.item) }) { "\($0.source):\($0.origin)" }
        return BodyInsights(watches: groups.keys.sorted().map { key in
            let mine = groups[key]!
            var series: [String: [Int: Double]] = [:]
            for n in s.nights where "\(n.source):\(n.origin)" == key {
                guard let day = Dates.dayNumber(n.day), day <= end else { continue }
                for item in items { if let v = WellnessModel.value(n, item) { series[item, default: [:]][day] = v } }
            }
            let nights = Nights(signals: Dictionary(mine.map { ($0.item, $0) }, uniquingKeysWith: { a, _ in a }), series: series, end: end)
            return BodyWatch(id: key, name: mine[0].attribution ?? Origin.label(origin: mine[0].origin, source: mine[0].source),
                             sides: Dictionary(uniqueKeysWithValues: BodySpan.allCases.map { ($0, nights.side($0, context)) }))
        })
    }

    // MARK: Ranges

    /// The server's range for a 7-day average: 28 nights, mean -/+ half an SD.
    /// The same nights as the view asks for, less its rule on the last 7 days,
    /// which is about the average and not about the range.
    static func weekRange(_ s: WellnessSignal) -> ClosedRange<Double>? {
        guard s.historyDays >= 42, s.baselineN >= 14, let low = s.bandLow, let high = s.bandHigh, low < high else { return nil }
        return low...high
    }

    /// One night moves more than an average of seven, so its range is twice as
    /// wide: mean -/+ one SD, from the same band.
    static func nightRange(_ s: WellnessSignal) -> ClosedRange<Double>? {
        weekRange(s).map { r in
            let half = (r.upperBound - r.lowerBound) / 2
            return (r.lowerBound - half)...(r.upperBound + half)
        }
    }

    /// How many more nights a range needs, or why there is none.
    static func whyNoRange(_ s: WellnessSignal) -> String {
        if s.historyDays < 42 { return "That takes 6 weeks of nights: \(42 - s.historyDays) more to go." }
        if s.baselineN < 14 {
            return "That takes 14 nights from the four weeks before this one. There are \(s.baselineN): \(14 - s.baselineN) more to go."
        }
        return "The nights before this week did not vary, so there is no range to draw."
    }

    /// Compared as printed, so 55 is never called below "55 to 66".
    static func place(_ v: Double, _ r: ClosedRange<Double>, _ item: String) -> UsualPlace {
        .of(printed(v, item), printed(r.lowerBound, item)...printed(r.upperBound, item))
    }

    static func printed(_ v: Double, _ item: String) -> Double { item == "sleep_h" ? (v * 60).rounded() / 60 : v.rounded() }

    static func words(_ p: UsualPlace) -> String {
        switch p {
        case .below: "below your usual range"
        case .within: "within your usual range"
        case .above: "above your usual range"
        }
    }

    static func span(_ r: ClosedRange<Double>, _ item: String) -> String {
        item == "sleep_h" ? "\(WellnessModel.text(r.lowerBound, item)) to \(WellnessModel.text(r.upperBound, item))"
            : "\(Int(r.lowerBound.rounded())) to \(WellnessModel.text(r.upperBound, item))"
    }

    /// The range sits in the middle third of the track; a far value rests at the end.
    static func across(_ v: Double, _ r: ClosedRange<Double>) -> Double {
        min(1, max(0, 1.0 / 3 + (v - r.lowerBound) / (r.upperBound - r.lowerBound) / 3))
    }
    static let track = (1.0 / 3)...(2.0 / 3)

    static func weekPlace(_ s: WellnessSignal) -> UsualPlace? {
        guard s.recentN >= 3, let mean = s.recentMean, let r = weekRange(s) else { return nil }
        return place(mean, r, s.item)
    }

    static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(1, v.count)) }

    /// The sample SD, or nil when there is none.
    static func sd(_ v: [Double]) -> Double? {
        guard v.count >= 2 else { return nil }
        let m = mean(v), sum = v.reduce(0) { $0 + ($1 - m) * ($1 - m) }
        let sd = (sum / Double(v.count - 1)).squareRoot()
        return sd > 0 ? sd : nil
    }
}

/// What was logged, by the night it stands beside. A night carries the date of
/// its morning, so training and stress on one day belong to the next night's date.
struct LoggedDays {
    struct Factor {
        var title: String
        var nights: Set<Int>
        /// Nights that could belong to either side.
        var unknown: Set<Int> = []
    }

    let known: Bool
    private var tags: [Int: Set<String>] = [:]
    /// nil: some of the day's training has no known load.
    private var load: [Int: Double?] = [:]
    private let big: Set<Int>

    /// `days`: how far back the biggest training days are looked for.
    init(_ context: BodyContext?, end: Int, days span: Int = 30) {
        known = context != nil
        for c in context?.checkIns ?? [] {
            if let d = Dates.dayNumber(c.localDate) { tags[d, default: []].formUnion(c.tags) }
        }
        for (iso, rows) in Dictionary(grouping: context?.load ?? [], by: \.localDate) {
            guard let d = Dates.dayNumber(iso) else { continue }
            let parts = rows.compactMap(\.whole)
            load.updateValue(parts.count == rows.count ? parts.reduce(0, +) : nil, forKey: d)
        }
        // The biggest quarter of the training days whose load is known.
        let days = load.compactMap { d, v in v.map { (day: d, load: $0) } }.filter { $0.day >= end - span && $0.day < end && $0.load > 0 }
        let cut = days.count >= 8 ? days.map(\.load).sorted(by: >)[days.count / 4 - 1] : .infinity
        // When the days are much alike, none of them is a big one.
        let picked = days.filter { $0.load >= cut }
        big = picked.count * 5 <= days.count * 2 ? Set(picked.map(\.day)) : []
    }

    /// "slept badly, a big training day before", or nil.
    func near(_ night: Int) -> String? {
        var out: [String] = []
        if tags[night]?.contains("sick") == true || tags[night - 1]?.contains("sick") == true { out.append("sick") }
        if tags[night]?.contains("slept_badly") == true { out.append("slept badly") }
        if tags[night - 1]?.contains("stressed") == true { out.append("stressed the day before") }
        if big.contains(night - 1) { out.append("a big training day before") }
        return out.isEmpty ? nil : out.joined(separator: ", ")
    }

    func factors(_ days: ClosedRange<Int>, sleep: [Int: Double]) -> [Factor] {
        func tagged(_ tag: String, _ shifts: [Int]) -> Set<Int> {
            Set(tags.filter { $0.value.contains(tag) }.keys.flatMap { d in shifts.map { d + $0 } })
        }
        // The shortest quarter of the nights in view.
        let slept = sleep.filter { days.contains($0.key) }
        let cut = slept.count >= 12 ? slept.values.sorted()[slept.count / 4 - 1] : -1
        let shorter = Set(slept.filter { $0.value <= cut }.keys)
        let isSpread = shorter.count * 5 <= slept.count * 2
        let all = [
            Factor(title: "After your biggest training days", nights: Set(big.map { $0 + 1 }),
                   unknown: Set(load.filter { $0.value == nil }.keys.map { $0 + 1 })),
            Factor(title: "On your shortest nights", nights: isSpread ? shorter : [], unknown: Set(days).subtracting(slept.keys)),
            Factor(title: "When you logged “slept badly”", nights: tagged("slept_badly", [0])),
            Factor(title: "The night after you logged “stressed”", nights: tagged("stressed", [1])),
            Factor(title: "Around days you logged “sick”", nights: tagged("sick", [0, 1])),
        ]
        return all.filter { !$0.nights.isEmpty }
    }
}

// MARK: What this means

public enum BodyMeaning {
    public struct Section: Identifiable, Sendable {
        public var id: String { title }
        public var title: String
        public var text: String
    }

    public struct Source: Identifiable, Sendable {
        public var id: String { title }
        public var title: String
        public var url: URL
    }

    public static let title = "What this means"

    public static let sections = [
        Section(title: "Your range, not a number",
                text: "HRV is how much the time between heartbeats varies. There is no good value to aim for, and higher is not better. What counts is whether you are inside your own usual range. Most changes from one night to the next are nothing."),
        Section(title: "A week says more than a night",
                text: "One night is easily moved, so its range here is wide. The average of 7 nights is steadier, so its range is half as wide, and leaving it means more."),
        Section(title: "The two together",
                text: "Strain usually lowers HRV and raises resting heart rate. When both move like that, it is more convincing than one alone. Both low at once can happen to endurance athletes in heavy training, and is not a sign of strain by itself."),
        Section(title: "How much it varies",
                text: "The same average with bigger drops and rebounds can mean more strain than the average shows. It is under HRV in the 7 days, from 5 nights or more."),
        Section(title: "What moves it",
                text: "Alcohol and illness most of all, then hard training. Also late meals, late workouts, poor sleep, heat, travel, altitude, stress and the menstrual cycle. Often it is more than one."),
        Section(title: "How the studies used it",
                text: "Hard sessions went ahead while the 7-day average was inside the usual range. When it left the range, above or below, the hard session became an easy one. In small trials, runners and cyclists who did this improved a little more than those on a fixed plan. This app does not change your plan from it."),
        Section(title: "Your watch measures at night",
                text: "The method was made for a reading after waking, sitting up. A night sits closer to the evening before, so a late dinner or workout shows more, and some strain shows less. Trust the week and the month over last night."),
        Section(title: "What it can't tell you",
                text: "Whether you are fit, recovered or ill, or why it moved. A normal night doesn't rule anything out. If you feel unwell, go by that and not by this page."),
    ]

    public static let credit = "Based on the writing and research of Marco Altini, who made HRV4Training. This page is our summary and not his, and he has no part in this app."

    public static let sources = [
        Source(title: "Your normal range", url: URL(string: "https://marcoaltini.substack.com/p/whats-your-normal-range-for-heart")!),
        Source(title: "HRV-guided training, a history", url: URL(string: "https://marcoaltini.substack.com/p/a-brief-history-of-heart-rate-variability")!),
        Source(title: "Morning or night?", url: URL(string: "https://marcoaltini.substack.com/p/heart-rate-variability-hrv-measurement")!),
        Source(title: "What moves it, in 28,175 people", url: URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC8659706/")!),
    ]
}
