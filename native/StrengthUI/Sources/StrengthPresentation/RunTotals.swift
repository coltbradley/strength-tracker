// Time run and distance run. `RunTotals` is the one place that adds up runs or
// words such a sum: from single runs, or from a week the server has added up.
// It rounds as `v_legs_weekly` does (minutes to a tenth, distance to 10 metres),
// so a Monday week reads the same on every page.
//
// A run is a road, trail, treadmill or track run (`is_running_sport`). Its time
// is moving time, or the whole time when the watch gave no moving time. Days
// are the account's, and weeks begin on the day chosen in the settings: these
// sums are made here from single runs. A week the server adds up (`v_legs_weekly`)
// always begins on Monday, whatever is chosen.

import Foundation
import StrengthCore
import StrengthReads

public struct RunTotals: Equatable, Sendable {
    public var runs: Int
    /// nil when no run's time is known; 0 only when there were no runs. So for `metres`.
    public var minutes: Double?
    public var metres: Double?
    public var withoutTime = 0
    /// Runs the distance leaves out: it is then a floor.
    public var withoutDistance: Int
    /// nil also when there was nothing to climb: a treadmill.
    public var ascentM: Double?
    /// A treadmill has no climb to be unknown.
    public var withoutAscent: Int

    public init(_ all: [RunRecord]) {
        let some = all.filter { Sport.isRun($0.sport) }
        let times = some.compactMap { $0.movingS ?? $0.elapsedS }, far = some.compactMap(\.distanceM), up = some.compactMap(\.ascentM)
        runs = some.count
        minutes = times.isEmpty && runs > 0 ? nil : (times.reduce(0, +) / 6).rounded() / 10
        metres = far.isEmpty && runs > 0 ? nil : (far.reduce(0, +) / 10).rounded() * 10
        withoutTime = runs - times.count
        withoutDistance = runs - far.count
        ascentM = up.isEmpty ? nil : up.reduce(0, +)
        withoutAscent = some.filter { $0.ascentM == nil && !Sport.isIndoor($0.sport) }.count
    }

    public init(_ w: LegsWeek) { self.init(w.runs, w.runMovingMin, w.runKm, w.runsWithoutDistance, w.ascentM, w.runsWithoutAscent) }
    public init(_ w: WeekLegs) { self.init(w.runs, w.runMovingMin, w.runKm, w.runsWithoutDistance, w.ascentM, w.runsWithoutAscent) }

    private init(_ runs: Int, _ minutes: Double?, _ km: Double?, _ noDistance: Int, _ ascentM: Double?, _ noAscent: Int) {
        self.runs = runs
        self.minutes = minutes
        metres = km.map { ($0 * 100).rounded() * 10 }
        withoutDistance = noDistance
        self.ascentM = ascentM
        withoutAscent = noAscent
    }

    // MARK: Words

    /// "265 min". nil: unknown.
    public var time: String? { minutes.map { Self.words(Self.time($0, hours: false)) } }
    /// "42.1 km", "26.2 mi". nil: unknown.
    public var distance: String? { metres.map { Self.words(Self.distance($0)) } }

    /// A figure in pieces, so that a number can stand larger than its unit.
    public struct Piece: Codable, Equatable, Sendable {
        public var number: String
        public var unit: String
    }

    static func words(_ pieces: [Piece]) -> String { pieces.map { "\($0.number) \($0.unit)" }.joined(separator: " ") }

    /// "265 min", or with `hours`, from ten hours on, "12 h 40 min", and from a hundred "160 h".
    static func time(_ minutes: Double, hours: Bool) -> [Piece] {
        let n = Int(minutes.rounded())
        if hours, isLong(minutes: minutes) { return [Piece(number: EnduranceText.whole(minutes / 60), unit: "h")] }
        guard hours, n >= 600 else { return [Piece(number: EnduranceText.whole(Double(n)), unit: "min")] }
        return [Piece(number: EnduranceText.whole(Double(n / 60)), unit: "h")] + (n % 60 == 0 ? [] : [Piece(number: String(n % 60), unit: "min")])
    }

    /// "42.1 km", and from a thousand on "1,240 km".
    static func distance(_ metres: Double) -> [Piece] {
        let unit = DistanceUnit.current
        return [Piece(number: isLong(metres) ? EnduranceText.whole(unit.far(metres)) : unit.distanceNumber(metres), unit: unit.symbol)]
    }

    static func isLong(minutes: Double) -> Bool { minutes >= 6_000 }
    static func isLong(_ metres: Double) -> Bool { DistanceUnit.current.far(metres) >= 1000 }
}

/// How far back the running card looks. The device remembers it under `key`.
public enum RunRange: String, CaseIterable, Sendable, Identifiable {
    case week, month, quarter, year
    public static let key = "run-totals-range"
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .week: "This week"
        case .month: "4 weeks"
        case .quarter: "3 months"
        case .year: "Year"
        }
    }
}

public struct RunTotalsModel: Equatable, Sendable {
    /// Time or distance: its number, how it compares, and its chart.
    public struct Measure: Equatable, Sendable {
        /// "Time run".
        public var label: String
        public var pieces: [RunTotals.Piece]
        /// "+ 1 run without distance".
        public var missing: String?
        /// "40 min more", "The same", "Not compared".
        public var change: String
        /// Label, number and comparison as one sentence.
        public var spoken: String
        /// "Minutes run, by week".
        public var chartTitle: String
        public var bars: [Bar]
        /// Every day or week of the chart, for a finger on it.
        public var texts: [WeekText]
        public var chartSpoken: String
    }

    /// One day of the week, or one week. A year's first and last weeks are cut at the year.
    public struct Bar: Equatable, Sendable, Identifiable {
        public var from: Int
        public var to: Int
        /// nil: there were runs, and none of them has this. Marked, never a zero bar.
        public var value: Double?
        /// A run is left out: marked "+".
        public var isFloor: Bool
        /// Still going on: drawn faint.
        public var soFar: Bool
        public var id: Int { from }
        /// The bar's edges, with the room either side of it.
        public var start: Double { Double(from) + 0.12 * Double(to - from) }
        public var end: Double { Double(to) - 0.12 * Double(to - from) }
        public var middle: Double { Double(from + to) / 2 }
    }

    public struct Tick: Equatable, Sendable, Identifiable {
        public var at: Double
        public var label: String
        public var id: Double { at }
    }

    public struct Page: Equatable, Sendable {
        /// "7 to 9 Dec, so far".
        public var span: String
        public var totals: RunTotals
        public var time: Measure
        public var distance: Measure
        /// "Compared with the same days of last week."
        public var against: String
        /// "4 runs · ↑1,960 m".
        public var facts: String
        public var factsSpoken: String
        /// Days since 1970, to the one after the last. A week and a year are drawn whole.
        public var domain: ClosedRange<Int>
        public var ticks: [Tick]
        /// A day's letter stands under the middle of its bar.
        public var isByDay: Bool

        /// "This week: 72 min · 12.3 km · 2 runs", while its card is closed.
        public func line(_ range: RunRange) -> String {
            "\(range.label): " + [RunTotals.words(time.pieces), RunTotals.words(distance.pieces), TrendsText.count(totals.runs, "run")].joined(separator: " · ")
        }

        /// The day or week under a finger.
        public func picked(_ x: Double, _ measure: Measure) -> WeekText? {
            measure.bars.first { Double($0.from) <= x && x < Double($0.to) }.flatMap { b in measure.texts.first { $0.monday == b.from } }
        }
    }

    public static let counted = "Moving time of road, trail, track and treadmill runs. Walks, hikes and ski days are not counted."
    public static let empty = "No runs yet. They appear here after a sync."

    private var pages: [RunRange: Page]
    public func page(_ range: RunRange) -> Page? { pages[range] }

    /// nil when there is no run at all. `startsOn`: the first day of a week, 0 for Sunday.
    public static func build(_ h: RunHistory, timeZone: TimeZone, startsOn: Int) -> RunTotalsModel? {
        guard let today = Dates.dayNumber(h.today) else { return nil }
        let runs = h.runs.compactMap { r in Dates.instant(r.startedAt).flatMap { Dates.dayNumber(Dates.localDate($0, timeZone)) }.map { (day: $0, run: r) } }
            .filter { $0.day <= today && Sport.isRun($0.run.sport) }
        guard !runs.isEmpty else { return nil }
        let days = Dictionary(grouping: runs, by: \.day).mapValues { $0.map(\.run) }
        return RunTotalsModel(pages: Dictionary(uniqueKeysWithValues: RunRange.allCases.map { ($0, page($0, days, today, startsOn)) }))
    }

    // MARK: Which days

    /// The days counted, both ends in, the same days of the range before, and
    /// what those are called. An unfinished range is never set beside a whole one.
    struct Days: Equatable {
        var now: ClosedRange<Int>
        var before: ClosedRange<Int>
        var isWhole: Bool
        var name: String
        /// First day to the day after the last, to draw.
        var domain: ClosedRange<Int>
        var startsOn: Int

        init(_ range: RunRange, _ today: Int, startsOn: Int) {
            self.startsOn = startsOn
            (now, before, domain, isWhole, name) = (today...today, today...today, today...today + 1, true, "")
            func number(_ day: String) -> Int { Dates.dayNumber(day) ?? today }
            let begun = ProgramWeek.start(today, startsOn)
            func weeks(_ n: Int, _ earlier: String) {
                let first = begun - 7 * (n - 1)
                now = first...today
                before = first - 7 * n...today - 7 * n
                domain = first...begun + 7
                isWhole = today == begun + 6
                name = isWhole ? earlier : "the same days of \(earlier)"
            }
            switch range {
            case .week: weeks(1, "last week")
            case .month: weeks(4, "the 4 weeks before")
            case .quarter: weeks(13, "the 13 weeks before")
            case .year:
                let day = Dates.day(fromNumber: today), year = Int(day.prefix(4)) ?? 1970
                let first = number("\(year)-01-01"), next = number("\(year + 1)-01-01")
                // A 29 February stands beside the 28th.
                let same = Dates.dayNumber("\(year - 1)\(day.dropFirst(4))") ?? number("\(year - 1)-02-28")
                now = first...today
                before = number("\(year - 1)-01-01")...same
                domain = first...next
                isWhole = today == next - 1
                name = isWhole ? "\(year - 1)" : "the same days of \(year - 1)"
            }
        }

        /// The days or weeks begun so far, cut at the ends of what is drawn.
        func bars(byDay: Bool) -> [(from: Int, to: Int)] {
            var out: [(Int, Int)] = [], from = now.lowerBound
            while from <= now.upperBound {
                let to = byDay ? from + 1 : min(ProgramWeek.start(from, startsOn) + 7, domain.upperBound)
                out.append((from, to))
                from = to
            }
            return out
        }
    }

    // MARK: One range

    private static func page(_ range: RunRange, _ runs: [Int: [RunRecord]], _ today: Int, _ startsOn: Int) -> Page {
        let days = Days(range, today, startsOn: startsOn), byDay = range == .week
        func totals(_ span: ClosedRange<Int>) -> RunTotals { RunTotals(span.flatMap { runs[$0] ?? [] }) }
        let now = totals(days.now), before = totals(days.before)
        let bars = days.bars(byDay: byDay).map { b in (b.from, b.to, totals(b.from...min(b.to - 1, today))) }

        func measure(_ isTime: Bool) -> Measure {
            func value(_ t: RunTotals) -> Double? { isTime ? t.minutes : t.metres.map(DistanceUnit.current.far) }
            func missing(_ t: RunTotals) -> Int { isTime ? t.withoutTime : t.withoutDistance }
            func pieces(_ t: RunTotals, hours: Bool) -> [RunTotals.Piece]? {
                isTime ? t.minutes.map { RunTotals.time($0, hours: hours) } : t.metres.map(RunTotals.distance)
            }
            let what = isTime ? "time" : "distance", label = isTime ? "Time run" : "Distance run"
            let shown = pieces(now, hours: !byDay) ?? [RunTotals.Piece(number: "Unknown", unit: "")]
            let left = missing(now) == 0 ? nil : "\(missing(now) == now.runs ? "" : "+ ")\(TrendsText.count(missing(now), "run")) without \(what)"
            let change = !nearlyAll(now, missing(now)) || !nearlyAll(before, missing(before)) ? nil : isTime ? difference(now.minutes, before.minutes, !byDay) : difference(metres: now.metres, before.metres)
            let title = "\(isTime ? "Minutes" : DistanceUnit.current.label) run, by \(byDay ? "day" : "week")"
            let texts = bars.map { from, to, t in
                let floor = missing(t) > 0 ? " + \(TrendsText.count(missing(t), "run")) without \(what)" : ""
                let words = t.runs == 0 ? "no runs" : "\(pieces(t, hours: false).map { RunTotals.words($0) + floor } ?? "\(what) unknown") · \(TrendsText.count(t.runs, "run"))"
                return WeekText(monday: from, title: name(from, byDay, isLast: to > today, today, startsOn), text: words)
            }
            let number = shown[0].unit.isEmpty ? "unknown" : RunTotals.words(shown)
            let spoken = ["\(label), \(range.label.lowercased())\(days.isWhole ? "" : " so far"): \(number)", left.map { "Plus \($0.replacingOccurrences(of: "+ ", with: ""))" },
                          change.map { $0 == same ? "The same as \(days.name)" : "\($0) than \(days.name)" } ?? "Not compared with \(days.name)"]
            return Measure(
                label: label, pieces: shown, missing: left, change: change ?? "Not compared",
                spoken: spoken.compactMap { $0 }.joined(separator: ". ") + ".",
                chartTitle: title,
                bars: bars.map { from, to, t in Bar(from: from, to: to, value: value(t), isFloor: missing(t) > 0 && value(t) != nil, soFar: to > today && !days.isWhole) },
                texts: texts, chartSpoken: chartSpoken(title, texts, bars.map { value($0.2) ?? 0 })
            )
        }

        let time = measure(true), distance = measure(false)
        return Page(
            span: PlanWeekText.range(Dates.day(fromNumber: days.now.lowerBound), Dates.day(fromNumber: today)) + (days.isWhole ? "" : ", so far"),
            totals: now, time: time, distance: distance, against: against(days, now, before),
            facts: facts(now), factsSpoken: facts(now).replacingOccurrences(of: "↑", with: "climbed "),
            domain: days.domain, ticks: ticks(range, days), isByDay: byDay
        )
    }

    private static let same = "The same"

    /// Of the two numbers as they are shown, so the page adds up.
    static func difference(_ now: Double?, _ before: Double?, _ hours: Bool) -> String? {
        guard let now, let before else { return nil }
        if hours, RunTotals.isLong(minutes: now) || RunTotals.isLong(minutes: before) {
            let d = (now / 60).rounded() - (before / 60).rounded()
            return d == 0 ? same : "\(EnduranceText.whole(abs(d))) h \(d > 0 ? "more" : "less")"
        }
        let d = now.rounded() - before.rounded()
        return d == 0 ? same : "\(RunTotals.words(RunTotals.time(abs(d), hours: hours))) \(d > 0 ? "more" : "less")"
    }

    static func difference(metres now: Double?, _ before: Double?) -> String? {
        guard let now, let before else { return nil }
        let unit = DistanceUnit.current, whole = RunTotals.isLong(now) || RunTotals.isLong(before)
        func shown(_ m: Double) -> Double { whole ? unit.far(m).rounded() : Double(unit.distanceNumber(m)) ?? 0 }
        let d = shown(now) - shown(before)
        guard abs(d) > 0.05 else { return same }
        return "\(whole ? EnduranceText.whole(abs(d)) : String(format: "%.1f", abs(d))) \(unit.symbol) \(d > 0 ? "more" : "less")"
    }

    /// One run in fifty may lack a number without making the sums unlike: the number still says "+ 1 run without".
    private static func nearlyAll(_ t: RunTotals, _ missing: Int) -> Bool { missing * 50 <= t.runs }

    private static func against(_ days: Days, _ now: RunTotals, _ before: RunTotals) -> String {
        func why(_ what: String, _ path: KeyPath<RunTotals, Int>) -> String? {
            guard !nearlyAll(now, now[keyPath: path]) || !nearlyAll(before, before[keyPath: path]) else { return nil }
            return "\(what) is not compared: \(!nearlyAll(now, now[keyPath: path]) ? "a run has none" : "a run of that time has none")."
        }
        return ["Compared with \(days.name)\(before.runs == 0 ? ", which had no runs" : "").", why("Time", \.withoutTime), why("Distance", \.withoutDistance)]
            .compactMap { $0 }.joined(separator: " ")
    }

    private static func facts(_ t: RunTotals) -> String {
        guard t.runs > 0 else { return "No runs" }
        let left = t.withoutAscent > 0 ? " + \(TrendsText.count(t.withoutAscent, "run")) unknown" : ""
        let climb = t.ascentM.map { "↑\(EnduranceText.height($0))\(left)" } ?? (left.isEmpty ? nil : "climb unknown")
        return [TrendsText.count(t.runs, "run"), climb].compactMap { $0 }.joined(separator: " · ")
    }

    private static func name(_ from: Int, _ byDay: Bool, isLast: Bool, _ today: Int, _ startsOn: Int) -> String {
        let day = Dates.shortDay(Dates.day(fromNumber: from))
        if byDay { return from == today ? "\(day), so far" : day }
        // A year may begin in the middle of a week.
        guard ProgramWeek.start(from, startsOn) == from else { return "From \(day)" }
        return TrendsText.week(from, partialTo: isLast ? Dates.day(fromNumber: today) : nil)
    }

    /// All of a short chart; of a long one its newest and its biggest.
    private static func chartSpoken(_ title: String, _ texts: [WeekText], _ values: [Double]) -> String {
        if texts.count <= 7 { return ([title] + texts.map(\.line)).joined(separator: ". ") }
        let most = zip(texts, values).max { $0.1 < $1.1 }?.0
        return ([title] + [texts.last?.line, most.map { "The most: \($0.line)" }].compactMap { $0 }).joined(separator: ". ")
    }

    /// "M" for a Monday.
    static func letter(_ day: Int) -> String { String(Dates.shortDay(Dates.day(fromNumber: day)).prefix(1)) }

    private static func ticks(_ range: RunRange, _ days: Days) -> [Tick] {
        let first = days.domain.lowerBound, end = days.domain.upperBound
        switch range {
        case .week: return (first..<end).map { Tick(at: Double($0) + 0.5, label: letter($0)) }
        case .month:
            return stride(from: first, to: end, by: 7).map { Tick(at: Double($0), label: Dates.shortDay(Dates.day(fromNumber: $0)).split(separator: " ").dropFirst().joined(separator: " ")) }
        case .quarter, .year:
            // Only a month with room for its name, and every other one of a year.
            let months = (first..<end).filter { Dates.day(fromNumber: $0).hasSuffix("-01") && end - $0 > (end - first) / 14 }
            return stride(from: 0, to: months.count, by: range == .year ? 2 : 1).map {
                Tick(at: Double(months[$0]), label: String(Dates.shortDay(Dates.day(fromNumber: months[$0])).suffix(3)))
            }
        }
    }
}
