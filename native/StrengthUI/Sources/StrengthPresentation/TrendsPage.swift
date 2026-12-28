// The Trends page (decision 2026-12-28, over frames R1 to R3): short blocks
// that each answer one question, in the order the block's lead gives them, and
// the pieces every chart shares. Every block is on the page in every lead.

import Foundation
import StrengthCore
import StrengthReads

public enum TrendsBlock: String, CaseIterable, Sendable, Identifiable {
    case noticing, lifts, running, body, season, week, muscles
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .noticing: "Worth noticing"
        case .lifts: "Are you getting stronger?"
        case .muscles: "Enough for each muscle?"
        case .week: "How big was the week?"
        case .running: "Running"
        case .body: "Body"
        case .season: "Races and season"
        }
    }
}

public struct TrendsPage: Equatable, Sendable {
    public enum Focus: String, Sendable { case strength, endurance, balanced, notSet, unknown }
    public var focus: Focus
    public var blocks: [TrendsBlock]
    /// "Strength focus", "No focus set".
    public var label: String
    /// Why the order is what it is, when that needs saying.
    public var note: String?

    /// The focus is the lead of the confirmed current phases, each inheriting
    /// the season's when it names none (frames 2). It is never inferred from
    /// training. nil: the lead could not be read and none was saved.
    public static func build(_ lead: LeadSnapshot?) -> TrendsPage {
        guard let lead else {
            return page(.unknown, "Focus not known", "Your season couldn't be read, so the order of this page is the balanced one.")
        }
        guard lead.hasSeason else { return page(.notSet, "No focus set", nil) }
        let named = Set(lead.current.compactMap { $0.blockLead ?? lead.seasonLead })
        if named.count > 1 {
            return page(.balanced, "Balanced", "Your current phases name different leads, so this block is shown as balanced.")
        }
        switch named.first ?? lead.seasonLead {
        case "strength": return page(.strength, "Strength focus", nil)
        case "endurance": return page(.endurance, "Endurance focus", nil)
        case "balanced": return page(.balanced, "Balanced", nil)
        default: return page(.notSet, "No focus set", nil)
        }
    }

    /// Whether the first screen is all there, so that showing it moves nothing
    /// afterwards. A slow read is waited for only so long (`patience`).
    public func isReady(hasNoticed: Bool, settled: Set<TrendsBlock>, hasWaited: Bool) -> Bool {
        hasWaited || (hasNoticed && settled.isSuperset(of: blocks.filter { $0 != .noticing }.prefix(2)))
    }
    public static let patience = 2.0

    /// The blocks to draw, with the notices where they have their place.
    public func shown(_ notices: NoticePlace) -> [TrendsBlock] {
        let rest = blocks.filter { $0 != .noticing }
        guard notices.isThere else { return rest }
        return notices.isFirst ? [.noticing] + rest : rest + [.noticing]
    }

    static func page(_ focus: Focus, _ label: String, _ note: String?) -> TrendsPage {
        let blocks: [TrendsBlock] = focus == .endurance
            ? [.noticing, .running, .lifts, .body, .season, .week, .muscles]
            : [.noticing, .lifts, .running, .body, .season, .week, .muscles]
        return TrendsPage(focus: focus, blocks: blocks, label: label, note: note)
    }
}

public extension TrendWindow {
    /// `weeks` whole weeks, the last one holding `today` (YYYY-MM-DD).
    static func ending(_ today: String, weeks: Int) -> TrendWindow {
        let monday = Dates.weekStart(today).flatMap(Dates.dayNumber) ?? 0
        return TrendWindow(weeks: weeks, since: Dates.day(fromNumber: monday - 7 * (weeks - 1)), today: today)
    }
}

/// The weeks a chart spans. Days are counted from 1970-01-01, so a label never
/// depends on the device's time zone.
public struct WeekAxis: Equatable, Sendable {
    public struct Tick: Equatable, Sendable, Identifiable {
        public var day: Int
        public var label: String
        public var id: Int { day }
    }
    /// Each week's Monday.
    public var mondays: [Int]
    /// The first Monday of each month, labelled with the month.
    public var ticks: [Tick]

    public init(_ window: TrendWindow) {
        let first = Dates.dayNumber(window.since) ?? 0
        mondays = (0..<max(1, window.weeks)).map { first + 7 * $0 }
        // Over a year, not every month has room for its name.
        let step = mondays.count <= 53 ? 1 : mondays.count <= 156 ? 3 : mondays.count <= 312 ? 6 : 12
        var last = "", ticks: [Tick] = []
        for monday in mondays {
            let day = Dates.day(fromNumber: monday), month = Int(day.dropFirst(5).prefix(2)) ?? 1
            guard (month - 1) % step == 0 else { last = " "; continue }
            let label = step > 1 && month == 1 ? String(day.prefix(4)) : String(Dates.shortDay(day).suffix(3))
            // The first week may be the tail of a month: its label would crowd the next.
            if label != last, !last.isEmpty { ticks.append(Tick(day: monday, label: label)) }
            last = label
        }
        // Nor has a month that has only just begun room for its name: it was cut to "D…".
        let end = mondays.last! + 7, room = (end - mondays[0]) / 9
        self.ticks = ticks.filter { end - $0.day > room }
    }

    /// First day to the day after the last.
    public var domain: ClosedRange<Int> { mondays.first!...(mondays.last! + 7) }

    /// The week under a finger.
    public func picked(_ x: Double, from weeks: [WeekText]) -> WeekText? {
        monday(of: Int(x.rounded(.down))).flatMap { m in weeks.first { $0.monday == m } }
    }

    /// The Monday of the week `day` is in, inside the span.
    public func monday(of day: Int) -> Int? {
        mondays.last { $0 <= day }.flatMap { day < $0 + 7 ? $0 : nil }
    }
}

/// A range drawn behind one week.
public struct WeekBand: Equatable, Sendable, Identifiable {
    public var monday: Int
    public var low: Double
    public var high: Double
    public var median: Double?
    public var id: Int { monday }
}

/// A chart's week in words: what the screen shows when a week is picked, what
/// the week list prints, and what VoiceOver reads.
public struct WeekText: Equatable, Sendable, Identifiable {
    public var monday: Int
    public var title: String
    public var text: String
    public var id: Int { monday }

    public init(monday: Int, title: String, text: String) {
        self.monday = monday
        self.title = title
        self.text = text
    }

    public var line: String { "\(title): \(text)" }

    /// The longest lines there can be in one place: it is kept as tall as they
    /// need, so nothing under it moves when another week is picked.
    public static func longest(_ weeks: [WeekText], or headline: String) -> [String] {
        Array(Set([headline] + weeks.map(\.line)).sorted { ($0.count, $0) > ($1.count, $1) }.prefix(3))
    }
}

public enum TrendsText {
    /// "Week of Mon 7 Dec", with "so far" and the day it runs to when partial.
    static func week(_ monday: Int, partialTo today: String? = nil) -> String {
        let name = "Week of \(Dates.shortDay(Dates.day(fromNumber: monday)))"
        return today.map { "\(name), so far (to \(Dates.shortDay($0)))" } ?? name
    }

    /// "1 run", "3 runs".
    public static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    /// "6", "6.5": sets and scale points, at most one decimal. Not for loads.
    static func short(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    static func range(_ low: Double, _ high: Double) -> String { "\(EnduranceText.whole(low)) to \(EnduranceText.whole(high))" }

    /// "mid-June", "early November"; with the year when it is not today's.
    static func partOfMonth(_ day: String, today: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return day }
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let part = parts[2] <= 10 ? "early " : parts[2] <= 20 ? "mid-" : "late "
        return part + months[parts[1] - 1] + (day.prefix(4) == today.prefix(4) ? "" : " \(parts[0])")
    }

    /// "calves", "calves and lats", "calves, lats and 3 more".
    static func list(_ names: [String], shown: Int = 3) -> String {
        if names.count > shown { return names.prefix(shown - 1).joined(separator: ", ") + " and \(names.count - shown + 1) more" }
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "18,400 kg": `formatLoad`'s own digits, grouped, for weights added up.
    static func moved(_ kg: Double, _ unit: LoadUnit) -> String {
        let parts = DisplayLoad.formatLoad(kg, unit).split(separator: ".", maxSplits: 1)
        var whole = String(parts.first ?? "0"), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        let number = ([whole] + groups).joined(separator: ",") + (parts.count > 1 ? ".\(parts[1])" : "")
        return "\(number) \(unit.rawValue)"
    }

    /// Under a block whose read did not get a fresh answer. One line, because
    /// offline every block has one.
    public static func age(_ stale: StaleReason?, _ fetchedAt: Date, _ zone: TimeZone) -> String? {
        guard case .offline? = stale else { return Freshness.banner(stale: stale, fetchedAt: fetchedAt, timeZone: zone) }
        return "Offline. Saved \(Dates.shortDay(Dates.localDate(fetchedAt, zone))) \(EnduranceText.clock(fetchedAt, zone))."
    }
    public static let failed = "Couldn't load this part. Refresh to try again."
}

/// Where a point sits in a small drawing: 0 to 1 across, 0 to 1 up.
public struct DrawnPoint: Equatable, Sendable, Identifiable {
    public var id: Int
    public var x: Double
    public var y: Double
    /// Points of one unbroken stroke share a stretch.
    public var stretch: Int = 0
}
