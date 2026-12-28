// The Body page over a night, a week and a month
// (docs/research/2026-12-28-hrv-body-insights.md). Every value is held against
// the athlete's own range and carries its count. There is no score, nothing is
// called good or bad, and nothing here changes a plan. The range is the
// server's (`v_wellness_signals`); the 7-day line, the swing and the
// comparisons are worked out here from the nights on screen, to be shown only.

import Foundation
import StrengthCore
import StrengthReads

public enum BodySpan: String, CaseIterable, Sendable, Identifiable {
    case today, week, month
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .today: "Today"
        case .week: "7 days"
        case .month: "30 days"
        }
    }
    public var days: Int {
        switch self {
        case .today: 1
        case .week: 7
        case .month: 30
        }
    }
}

public enum UsualPlace: String, Equatable, Sendable {
    case below, within, above
    static func of(_ v: Double, _ range: ClosedRange<Double>) -> UsualPlace {
        v < range.lowerBound ? .below : v > range.upperBound ? .above : .within
    }
}

/// One signal: a figure, a dot on the usual range, and why on a tap.
public struct BodyGauge: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var value: String
    /// "within your usual range", or why there is no range.
    public var words: String
    /// "Swings 9% night to night, usually 11%."
    public var swing: String?
    /// 0 to 1 across. nil without a value or a range.
    public var dot: Double?
    public var band: ClosedRange<Double>?
    /// Shown on a tap: the range and what it rests on.
    public var why: [String]
    public var spoken: String { [title, value, words, swing].compactMap { $0 }.joined(separator: ", ") }
}

public struct BodyTrend: Identifiable, Equatable, Sendable {
    /// A 7-day average on the day it ends. A new `part` starts after a gap.
    public struct Average: Equatable, Sendable, Identifiable {
        public var day: Int
        public var value: Double
        public var part: Int
        public var id: Int { day }
    }
    public var id: String
    public var title: String
    public var value: String
    public var note: String
    public var points: [WellnessPoint]
    public var line: [Average]
    public var band: ClosedRange<Double>?
    public var days: ClosedRange<Int>
    /// "The 7-day average was outside your usual range on 3 of 28 days."
    public var words: String
    public var spoken: String { [title, value, note, words].joined(separator: ", ") }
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

/// The nights of one source. Two sources are two of these, never averaged.
public struct BodyWatch: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var night: [BodyGauge]
    /// The one short reading at the top, when there is something to read.
    public var nightReading: String
    public var nightLogged: String?
    public var week: [BodyGauge]
    public var weekReading: String
    public var month: [BodyTrend]
    public var standouts: [BodyNight]
    /// How many more nights stood out than are listed.
    public var moreStandouts: String?
    public var beside: [BodyBeside]
}

public struct BodyInsights: Equatable, Sendable {
    /// 30 days drawn, and 6 before them for the first 7-day average.
    public static let daysRead = 36
    public static let footer = "Each signal on its own range, with its count. No readiness score, on purpose, and nothing here changes your plan."
    public static let noWatch = "Sleep, resting heart rate and HRV appear here once your watch syncs."
    public static let besideNote = "Side by side, not cause and effect. Several things can sit behind one night."
    public static let contextMissing = "Your check-ins and training couldn't be read, so they are not beside these nights."

    public var watches: [BodyWatch]
    /// "Nights from Garmin."
    public var source: String? { watches.isEmpty ? nil : "Nights from \(TrendsText.list(watches.map(\.name)))." }

    static let items = ["hrv_overnight_ms", "resting_hr_bpm", "sleep_h"]
    static let shownNights = 4

    /// `context` nil: it could not be read.
    public static func build(_ s: WellnessSnapshot, context: BodyContext?, today: String) -> BodyInsights {
        guard let end = Dates.dayNumber(today) else { return BodyInsights(watches: []) }
        let known = s.signals.filter { items.contains($0.item) }
        let groups = Dictionary(grouping: known) { "\($0.source):\($0.origin)" }
        return BodyInsights(watches: groups.keys.sorted().map { key in
            watch(key, groups[key]!.sorted { items.firstIndex(of: $0.item)! < items.firstIndex(of: $1.item)! }, s.nights, LoggedDays(context, end: end), end)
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

    static func noRange(_ s: WellnessSignal) -> String {
        s.historyDays < 42 || s.baselineN < 14 ? "no usual range yet" : "no usual range"
    }

    static func whyNoRange(_ s: WellnessSignal) -> String {
        if s.historyDays < 42 { return "A usual range needs 6 weeks of nights. The first one here is \(TrendsText.count(s.historyDays, "day")) old." }
        if s.baselineN < 14 { return "A usual range needs 14 nights from the four weeks before this one. There are \(s.baselineN)." }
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

    // MARK: One source

    static func watch(_ key: String, _ signals: [WellnessSignal], _ all: [WellnessNight], _ logged: LoggedDays, _ end: Int) -> BodyWatch {
        let nights = all.compactMap { n -> (day: Int, night: WellnessNight)? in
            guard "\(n.source):\(n.origin)" == key, let day = Dates.dayNumber(n.day), day <= end else { return nil }
            return (day, n)
        }.sorted { $0.day < $1.day }
        func values(_ item: String) -> [Int: Double] {
            Dictionary(nights.compactMap { n in WellnessModel.value(n.night, item).map { (n.day, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        let series = Dictionary(uniqueKeysWithValues: items.map { ($0, values($0)) })
        func signal(_ item: String) -> WellnessSignal? { signals.first { $0.item == item } }

        func place(_ item: String, on day: Int) -> UsualPlace? {
            guard let s = signal(item), let r = nightRange(s), let v = series[item]?[day] else { return nil }
            return Self.place(v, r, item)
        }
        let hrv = place("hrv_overnight_ms", on: end), hr = place("resting_hr_bpm", on: end)
        let read = items.contains { series[$0]?[end] != nil }

        let shown = (end - 29)...end
        // One night in three leaves its range for no reason, and either signal
        // can. A night stands out when the two agree, or one is twice as far out.
        func far(_ item: String, _ day: Int) -> Bool {
            guard let s = signal(item), let r = nightRange(s), let v = series[item]?[day] else { return false }
            let half = (r.upperBound - r.lowerBound) / 2
            return v < r.lowerBound - half || v > r.upperBound + half
        }
        let out = shown.reversed().filter { day in
            switch (place("hrv_overnight_ms", on: day), place("resting_hr_bpm", on: day)) {
            case (.below?, .above?), (.above?, .below?): true
            default: far("hrv_overnight_ms", day) || far("resting_hr_bpm", day)
            }
        }
        let listed = out.prefix(shownNights).map { day -> BodyNight in
            let said = ["hrv_overnight_ms", "resting_hr_bpm"].compactMap { item -> String? in
                guard let p = place(item, on: day), p != .within, let v = series[item]?[day] else { return nil }
                return "\(short(item)) \(WellnessModel.text(v, item)), \(p.rawValue) usual"
            }
            let iso = Dates.day(fromNumber: day)
            return BodyNight(id: iso, title: Dates.shortDay(iso), text: said.joined(separator: " · "),
                             logged: logged.near(day).map { "Logged: \($0)" } ?? (logged.known ? "Nothing logged near it" : ""))
        }
        let latest = nights.last { n in items.contains { WellnessModel.value(n.night, $0) != nil } }?.day

        return BodyWatch(
            id: key, name: signals[0].attribution ?? Origin.label(origin: signals[0].origin, source: signals[0].source),
            night: signals.map { gauge(night: $0, series[$0.item]?[end]) },
            nightReading: read ? nightReading(hrv, hr, isRead: ["hrv_overnight_ms", "resting_hr_bpm"].contains { series[$0]?[end] != nil }) : missing(latest),
            nightLogged: read ? logged.near(end).map { "Logged: \($0)" } : nil,
            week: signals.map { gauge(week: $0, (end - 6...end).compactMap { series["hrv_overnight_ms"]?[$0] }) },
            weekReading: weekReading(signal("hrv_overnight_ms").flatMap(weekPlace), signal("resting_hr_bpm").flatMap(weekPlace),
                                    hasHrv: signal("hrv_overnight_ms") != nil),
            month: signals.map { trend($0, series[$0.item] ?? [:], shown) },
            standouts: listed,
            moreStandouts: out.count > shownNights ? "and \(TrendsText.count(out.count - shownNights, "more night", "more nights"))" : nil,
            beside: logged.known ? beside(series, logged, shown) : []
        )
    }

    static func short(_ item: String) -> String { item == "resting_hr_bpm" ? "Heart rate" : item == "sleep_h" ? "Sleep" : "HRV" }

    // MARK: Today

    static func gauge(night s: WellnessSignal, _ v: Double?) -> BodyGauge {
        let range = nightRange(s)
        var why: [String] = []
        if let range {
            why.append("On a single night you are usually at \(span(range, s.item)), from \(TrendsText.count(s.baselineN, "night")).")
            why.append("About one night in three falls outside, with nothing behind it.")
        } else {
            why.append(whyNoRange(s))
        }
        let words = v == nil ? "nothing for last night" : range.map { Self.words(place(v!, $0, s.item)) } ?? noRange(s)
        return BodyGauge(id: "\(s.item):\(s.origin)", title: WellnessModel.title(s.item), value: v.map { WellnessModel.text($0, s.item) } ?? "No reading",
                         words: words, dot: v.flatMap { v in range.map { across(v, $0) } }, band: range.map { _ in track }, why: why)
    }

    static func missing(_ latest: Int?) -> String {
        guard let latest else { return "Nothing for last night yet." }
        return "Nothing for last night yet. The newest night is \(Dates.shortDay(Dates.day(fromNumber: latest)))."
    }

    /// The two together, in words. Never a verdict on the athlete.
    static func nightReading(_ hrv: UsualPlace?, _ hr: UsualPlace?, isRead: Bool) -> String {
        guard let hrv, let hr else {
            guard let one = hrv ?? hr else {
                return isRead ? "Not enough nights yet to say what is usual for you." : "No HRV or heart rate from last night."
            }
            let name = hrv == nil ? "Resting heart rate" : "HRV"
            return "\(name) was \(words(one)). The other is not there to compare."
        }
        switch (hrv, hr) {
        case (.within, .within): return "An ordinary night for you."
        case (.below, .above): return "HRV down and heart rate up, so the two agree. That often follows hard training, a late dinner, alcohol, poor sleep or illness."
        case (.above, .below): return "HRV up and heart rate down, so the two agree. Higher is not better, only unusual."
        case (.below, .below), (.above, .above): return "HRV and heart rate moved the same way, which is unusual. They don't tell one story."
        case (.within, _): return "Only heart rate was outside your usual. On a single night that is common."
        case (_, .within): return "Only HRV was outside your usual. On a single night that is common."
        }
    }

    // MARK: 7 days

    static func weekPlace(_ s: WellnessSignal) -> UsualPlace? {
        guard s.recentN >= 3, let mean = s.recentMean, let r = weekRange(s) else { return nil }
        return place(mean, r, s.item)
    }

    static func gauge(week s: WellnessSignal, _ hrv: [Double]) -> BodyGauge {
        let range = weekRange(s), mean = s.recentN >= 3 ? s.recentMean : nil
        let nights = TrendsText.count(s.recentN, "night")
        let words = mean == nil ? "\(nights) so far, an average needs 3" : weekPlace(s).map(Self.words) ?? noRange(s)
        let why = [range.map { "Your 7-day average is usually \(span($0, s.item)), from \(TrendsText.count(s.baselineN, "night"))." } ?? whyNoRange(s)]
        return BodyGauge(id: "\(s.item):\(s.origin)", title: WellnessModel.title(s.item),
                         value: mean.map { WellnessModel.text($0, s.item) } ?? "No average",
                         words: mean == nil ? words : "\(words), \(nights)", swing: s.item == "hrv_overnight_ms" ? swing(hrv, s) : nil,
                         dot: mean.flatMap { m in range.map { across(m, $0) } }, band: range.map { _ in track }, why: why)
    }

    /// The night-to-night spread as a share of the average, from 5 nights or
    /// more: with fewer, a week's spread is not reliable.
    static func swing(_ week: [Double], _ s: WellnessSignal) -> String? {
        guard week.count >= 5, let sd = sd(week) else {
            return nil
        }
        let now = Int((sd / mean(week) * 100).rounded())
        guard let r = weekRange(s) else { return "Swings \(now)% night to night" }
        let usual = Int(((r.upperBound - r.lowerBound) / ((r.upperBound + r.lowerBound) / 2) * 100).rounded())
        return "Swings \(now)% night to night, usually \(usual)%"
    }

    /// `hasHrv` false: this watch never gave any.
    static func weekReading(_ hrv: UsualPlace?, _ hr: UsualPlace?, hasHrv: Bool) -> String {
        guard let hrv else {
            if !hasHrv, let hr { return "Heart rate was \(words(hr)) over the week." }
            return hasHrv ? "Not enough nights yet for a week of HRV against your usual." : "Not enough nights yet to say what is usual for you."
        }
        // Said once a week like this is there; the rest is behind "What this means".
        let studies = "In the studies, that is when a hard session was swapped for an easy one. How you feel counts too."
        switch (hrv, hr) {
        case (.within, .within?), (.within, nil): return "An ordinary week for you."
        case (.within, _): return "HRV was as usual, and heart rate was \(words(hr!))."
        case (.below, .above?): return "HRV down and heart rate up, over several nights and not just one. \(studies)"
        default: return "HRV was \(words(hrv)) over the week. \(studies)"
        }
    }

    // MARK: 30 days

    static func trend(_ s: WellnessSignal, _ values: [Int: Double], _ days: ClosedRange<Int>) -> BodyTrend {
        let points = days.compactMap { d in values[d].map { WellnessPoint(day: d, value: $0, typed: false, id: String(d)) } }
        let line = averages(values, days), range = weekRange(s)
        let outside = range.map { r in line.filter { place($0.value, r, s.item) != .within }.count }
        let words: String = if line.isEmpty {
            "Too few nights for a 7-day average."
        } else if let outside, let range {
            outside == 0 ? "The 7-day average stayed within your usual, \(span(range, s.item))."
                : "The 7-day average was outside your usual, \(span(range, s.item)), on \(outside) of \(line.count) days."
        } else {
            whyNoRange(s)
        }
        return BodyTrend(id: "\(s.item):\(s.origin)", title: WellnessModel.title(s.item),
                         value: points.count < 3 ? "Not enough data" : WellnessModel.text(mean(points.map(\.value)), s.item),
                         note: points.count < 3 ? "\(TrendsText.count(points.count, "night")) in 30 days" : "average of \(points.count) nights",
                         points: points, line: line, band: range, days: days, words: words)
    }

    /// For each day, the mean of the nights in the 7 days it ends, from 3 nights.
    static func averages(_ values: [Int: Double], _ days: ClosedRange<Int>) -> [BodyTrend.Average] {
        var out: [BodyTrend.Average] = [], part = 0
        for day in days {
            let week = (day - 6...day).compactMap { values[$0] }
            guard week.count >= 3 else { continue }
            if let last = out.last, last.day != day - 1 { part += 1 }
            out.append(.init(day: day, value: mean(week), part: part))
        }
        return out
    }

    static func beside(_ series: [String: [Int: Double]], _ logged: LoggedDays, _ days: ClosedRange<Int>) -> [BodyBeside] {
        logged.factors(days, sleep: series["sleep_h"] ?? [:]).compactMap { f in
            let said = ["hrv_overnight_ms", "resting_hr_bpm"].compactMap { item -> String? in
                let v = (series[item] ?? [:]).filter { days.contains($0.key) }
                let with = v.filter { f.nights.contains($0.key) }.map(\.value)
                let rest = v.filter { !f.nights.contains($0.key) && !f.unknown.contains($0.key) }.map(\.value)
                // Fewer than 3 on either side is an anecdote.
                guard with.count >= 3, rest.count >= 3, let sd = sd(v.map(\.value)) else { return nil }
                let a = mean(with), b = mean(rest)
                let counts = "\(with.count) nights against \(rest.count)"
                guard abs(a - b) >= sd / 2, Int(a.rounded()) != Int(b.rounded()) else { return "\(short(item)) about the same (\(counts))" }
                return "\(short(item)) \(WellnessModel.text(a, item)), otherwise \(WellnessModel.text(b, item)) (\(counts))"
            }
            return said.isEmpty ? nil : BodyBeside(title: f.title, text: said.joined(separator: "\n"))
        }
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

    init(_ context: BodyContext?, end: Int) {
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
        let days = load.compactMap { d, v in v.map { (day: d, load: $0) } }.filter { $0.day >= end - 30 && $0.day < end && $0.load > 0 }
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
        Section(title: "How it swings",
                text: "The same average with bigger drops and rebounds can mean more strain than the average shows. It is under HRV in the 7-day view, from 5 nights or more."),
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
