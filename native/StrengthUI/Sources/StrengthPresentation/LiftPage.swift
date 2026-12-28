// One lift's page. Every estimated max is a row of `v_session_best_e1rm`, every
// best set one of `v_strength_benchmark_points`, every weekly count one of
// `v_weekly_volume`: this file picks, orders and words them.

import Foundation
import StrengthCore

/// The best estimated max of one session.
public struct LiftEstimate: Equatable, Sendable {
    public var sessionId: String
    public var at: Date
    public var kg: Double
    public init(sessionId: String, at: Date, kg: Double) {
        self.sessionId = sessionId
        self.at = at
        self.kg = kg
    }
}

/// The best single set at one load in one session.
public struct LiftBest: Equatable, Sendable {
    /// "rep_capacity", "hold_time", "unilateral" or "hop_test".
    public var kind: String
    public var kg: Double
    public var isSeconds: Bool
    public var sessionId: String
    public var at: Date
    public var value: Int
    public init(kind: String, kg: Double, isSeconds: Bool, sessionId: String, at: Date, value: Int) {
        self.kind = kind
        self.kg = kg
        self.isSeconds = isSeconds
        self.sessionId = sessionId
        self.at = at
        self.value = value
    }
}

/// What the page is made from; whatever could not be read is nil.
public struct LiftFacts: Sendable {
    /// Newest first.
    public var estimates: [LiftEstimate] = []
    /// The highest there has ever been.
    public var best: LiftEstimate?
    /// The last 26 weeks, any order.
    public var points: [LiftBest] = []
    /// The best at each load, over the whole log.
    public var records: [LiftBest] = []
    /// The lift's newest sets, and whether there are older ones than these.
    public var sets: [RecordSet]?
    public var hasOlderSets = false
    /// Working sets by the Monday of their week; a week with none has no row.
    public var weeks: [String: Int]?
    public var goalKg: Double?
    public init() {}
}

/// Dots, one a session, with days since 1970 along the bottom.
public struct LiftChart: Equatable, Sendable {
    public struct Point: Equatable, Sendable, Identifiable {
        /// The session.
        public var id: String
        public var day: Int
        public var value: Double
        /// "128.3 kg, Tue 22 Dec".
        public var words: String
        /// The best there has ever been.
        public var isBest: Bool
    }
    public struct Tick: Equatable, Sendable, Identifiable {
        public var day: Int
        public var label: String
        public var id: Int { day }
    }

    /// "Estimated max, kg", "Most reps in one set · Bodyweight".
    public var title: String
    /// Oldest first.
    public var points: [Point]
    public var goal: Double?
    public var goalLabel: String?
    public var days: ClosedRange<Int>
    public var values: ClosedRange<Double>
    public var ticks: [Tick]
    public var spoken: String
    public var caption: String { "Last \(LiftPage.weeksCharted) weeks · \(TrendsText.count(points.count, "session"))" }

    /// The session nearest a touch.
    public func nearest(_ day: Double) -> Point? {
        points.min { abs(Double($0.day) + 0.5 - day) < abs(Double($1.day) + 0.5 - day) }
    }

    static func build(title: String, _ points: [Point], goal: (value: Double, label: String)?, last: Int) -> LiftChart? {
        // One dot says no more than the number above it.
        guard points.count > 1, let first = points.first, let newest = points.last else { return nil }
        let days = LiftPage.firstCharted(last)...(last + 1)
        let all = points.map(\.value) + (goal.map { [$0.value] } ?? [])
        let low = all.min() ?? 0, high = all.max() ?? 0
        let room = max((high - low) * 0.15, high * 0.02, 1)
        let ticks = days.compactMap { day -> Tick? in
            let name = Dates.day(fromNumber: day)
            // A month that starts at the very edge has no room for its name.
            guard name.hasSuffix("-01"), days.upperBound - day > 9 else { return nil }
            return Tick(day: day, label: String(Dates.shortDay(name).suffix(3)))
        }
        var spoken = "\(title). \(TrendsText.count(points.count, "session")) in the last \(LiftPage.weeksCharted) weeks, from \(first.words) to \(newest.words)."
        if let best = points.first(where: \.isBest), best.id != newest.id { spoken += " Best \(best.words)." }
        if let goal { spoken += " \(goal.label)." }
        return LiftChart(title: title, points: points, goal: goal?.value, goalLabel: goal?.label, days: days,
                         values: max(0, low - room)...(high + room), ticks: ticks, spoken: spoken)
    }
}

public struct LiftPage: Equatable, Sendable {
    static let weeksCharted = 26
    static let weeksCounted = 12

    /// The one number: "128.3 kg", "Estimated max · Tue 22 Dec", "Best 131 kg, Fri 9 Oct".
    public struct Lead: Equatable, Sendable {
        public var figure: String
        public var label: String
        public var best: String
    }
    public struct Session: Equatable, Sendable, Identifiable {
        public var id: String
        public var day: String
        public var sets: String
    }
    public struct Record: Equatable, Sendable, Identifiable {
        public var id: String
        /// "120 kg × 3".
        public var set: String
        public var day: String
    }
    public struct Week: Equatable, Sendable, Identifiable {
        /// Its Monday.
        public var id: Int
        public var sets: Int
    }
    public struct Weeks: Equatable, Sendable {
        /// Oldest first, this week last.
        public var bars: [Week]
        /// "3 this week".
        public var headline: String
        public var spoken: String
    }

    public var lead: Lead?
    public var chart: LiftChart?
    /// Newest first.
    public var sessions: [Session]
    public var weeks: Weeks?
    /// Heaviest first, without the ones a heavier set has beaten.
    public var records: [Record]
    public var allRecords: [Record]

    public static func build(_ f: LiftFacts, unit: LoadUnit, today: String, timeZone: TimeZone) -> LiftPage {
        let days = PageDays(today: today, timeZone: timeZone)
        let (lead, chart) = f.best == nil && f.estimates.isEmpty ? measured(f, unit, days) : estimated(f, unit, days)
        let records = f.records.sorted { ($0.kg, $0.value) > ($1.kg, $1.value) }
        func line(_ r: LiftBest) -> Record {
            Record(id: "\(r.kind)|\(r.kg)", set: words(r, f.sets ?? [], unit), day: days.words(r.at))
        }
        return LiftPage(lead: lead, chart: chart, sessions: sessions(f, unit, days), weeks: f.weeks.flatMap { weeks($0, days) },
                        records: records.filter { r in !records.contains { beats($0, r) } }.map(line), allRecords: records.map(line))
    }

    /// The first day of the 26 weeks that end with `last`.
    static func firstCharted(_ last: Int) -> Int { last - weeksCharted * 7 + 1 }

    /// The first instant whose rows the charts can use, a day early for any time zone.
    public static func since(_ now: Date) -> Date { now.addingTimeInterval(-Double(weeksCharted * 7 + 1) * 86_400) }

    /// The same as a day, for reads that take one.
    public static func chartedFrom(today: String) -> String {
        Dates.dayNumber(today).map { Dates.day(fromNumber: firstCharted($0) - 1) } ?? today
    }

    /// The Monday the weekly bars start on.
    public static func firstWeek(today: String) -> String? {
        Dates.dayNumber(today).map { Dates.day(fromNumber: PastWeek.monday($0) - 7 * (weeksCounted - 1)) }
    }

    // MARK: The number and its chart

    static func estimated(_ f: LiftFacts, _ unit: LoadUnit, _ days: PageDays) -> (Lead?, LiftChart?) {
        let newest = f.estimates.max { $0.at < $1.at }
        let best = [f.best, f.estimates.max { $0.kg < $1.kg }].compactMap { $0 }.max { $0.kg < $1.kg }
        guard let newest = newest ?? best, let best else { return (nil, nil) }
        func said(_ e: LiftEstimate) -> String { "\(DisplayLoad.formatLoadWithUnit(e.kg, unit)), \(days.words(e.at))" }
        let points = f.estimates.sorted { $0.at < $1.at }.compactMap { e -> LiftChart.Point? in
            guard let day = days.charted(e.at) else { return nil }
            return .init(id: e.sessionId, day: day, value: DisplayLoad.convertedLoadValue(e.kg, unit), words: said(e), isBest: e.sessionId == best.sessionId)
        }
        let goal = f.goalKg.map { (value: DisplayLoad.convertedLoadValue($0, unit), label: "Goal \(DisplayLoad.formatLoadWithUnit($0, unit))") }
        return (Lead(figure: DisplayLoad.formatLoadWithUnit(newest.kg, unit), label: "Estimated max · \(days.words(newest.at))",
                     best: newest.kg >= best.kg ? "Your best" : "Best \(said(best))"),
                LiftChart.build(title: "Estimated max, \(unit.rawValue)", points, goal: goal, last: days.last))
    }

    /// No estimate can be made (long sets, bodyweight, holds): the most reps or
    /// seconds of each session, at the one load it was done at in most sessions.
    static func measured(_ f: LiftFacts, _ unit: LoadUnit, _ days: PageDays) -> (Lead?, LiftChart?) {
        let shown = f.points.filter { days.charted($0.at) != nil }
        let loads = Dictionary(grouping: shown) { "\($0.kind)|\($0.kg)" }.values.map { $0.sorted { $0.at < $1.at } }
        guard let most = loads.max(by: { ($0.count, $0.last!.at) < ($1.count, $1.last!.at) }), let newest = most.last else { return (nil, nil) }
        let record = f.records.first { $0.kind == newest.kind && $0.kg == newest.kg }
        let best = [record, most.max { $0.value < $1.value }].compactMap { $0 }.max { $0.value < $1.value } ?? newest
        let what = switch newest.kind {
        case "hold_time": "Longest hold"
        case "unilateral": "Most reps in one set, one side"
        case "hop_test": "Most hops in one set"
        default: "Most reps in one set"
        }
        func value(_ b: LiftBest) -> String { b.isSeconds ? "\(b.value) s" : TrendsText.count(b.value, b.kind == "hop_test" ? "hop" : "rep") }
        func said(_ b: LiftBest) -> String { "\(value(b)), \(days.words(b.at))" }
        let load = load(newest, f.sets ?? [], unit)
        let points = most.compactMap { b in
            days.charted(b.at).map { LiftChart.Point(id: b.sessionId, day: $0, value: Double(b.value), words: said(b), isBest: b.sessionId == best.sessionId) }
        }
        return (Lead(figure: value(newest), label: "\(what) · \(load) · \(days.words(newest.at))",
                     best: newest.value >= best.value ? "Your best at this load" : "Best \(said(best))"),
                LiftChart.build(title: "\(what) · \(load)", points, goal: nil, last: days.last))
    }

    // MARK: Sessions, weeks, records

    static func sessions(_ f: LiftFacts, _ unit: LoadUnit, _ days: PageDays) -> [Session] {
        let by = Dictionary(grouping: f.sets ?? [], by: \.sessionId).mapValues { $0.sorted { $0.at < $1.at } }
        var newestFirst = by.values.sorted { $0[0].at > $1[0].at }
        // The oldest session read may be cut off in the middle.
        if f.hasOlderSets, newestFirst.count > 1 { newestFirst.removeLast() }
        return newestFirst.map { sets in
            let work = sets.filter { $0.type != .warmup }
            return Session(id: sets[0].sessionId, day: days.words(sets[0].at), sets: SetWords.many((work.isEmpty ? sets : work).map(\.set), unit))
        }
    }

    static func weeks(_ counts: [String: Int], _ days: PageDays) -> Weeks? {
        let now = PastWeek.monday(days.last)
        let bars = (0..<weeksCounted).map { i -> Week in
            let monday = now - 7 * (weeksCounted - 1 - i)
            return Week(id: monday, sets: counts[Dates.day(fromNumber: monday)] ?? 0)
        }
        guard bars.contains(where: { $0.sets > 0 }), let current = bars.last else { return nil }
        let headline = "\(TrendsText.count(current.sets, "set")) this week"
        let earlier = bars.dropLast().map { "\($0.sets)" }.joined(separator: ", ")
        return Weeks(bars: bars, headline: headline, spoken: "Working sets a week. \(headline). The \(weeksCounted - 1) weeks before, oldest first: \(earlier).")
    }

    /// A heavier set of as many reps, or as long: `r` then says nothing new.
    static func beats(_ a: LiftBest, _ r: LiftBest) -> Bool { a.isSeconds == r.isSeconds && a.kg > r.kg && a.value >= r.value }

    /// The views hold whole loads. How it was typed is on the set itself, where
    /// that is among the ones read; otherwise the whole load, said to be that
    /// where the lift is also logged by the hand.
    static func written(_ b: LiftBest, _ sets: [RecordSet]) -> (set: WrittenSet, isTotal: Bool) {
        let same = sets.filter { $0.set.kg == b.kg }
        var set = same.first { $0.sessionId == b.sessionId }?.set ?? same.first?.set ?? WrittenSet(kg: b.kg, reps: 0)
        set.reps = b.isSeconds ? 0 : b.value
        set.seconds = b.isSeconds ? b.value : nil
        return (set, set.entry == nil && b.kg > 0 && sets.contains { $0.set.entry == "per_side" })
    }

    static func load(_ b: LiftBest, _ sets: [RecordSet], _ unit: LoadUnit) -> String {
        let w = written(b, sets)
        return SetWords.load(w.set, unit) + (w.isTotal ? " total" : "")
    }

    static func words(_ b: LiftBest, _ sets: [RecordSet], _ unit: LoadUnit) -> String {
        let w = written(b, sets)
        return SetWords.one(w.set, unit) + (w.isTotal ? " (total load)" : "")
    }
}

/// Days on the lifter's calendar, seen from today.
struct PageDays {
    let today: String
    let timeZone: TimeZone
    var last: Int { Dates.dayNumber(today) ?? 0 }

    func words(_ at: Date) -> String { Dates.day(Dates.localDate(at, timeZone), today: today) }

    /// The day, if it is in the 26 weeks the charts show.
    func charted(_ at: Date) -> Int? {
        Dates.dayNumber(Dates.localDate(at, timeZone)).flatMap { $0 >= LiftPage.firstCharted(last) && $0 <= last ? $0 : nil }
    }
}
