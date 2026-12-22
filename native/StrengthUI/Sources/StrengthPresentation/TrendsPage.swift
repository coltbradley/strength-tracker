// The Trends page (ST-134; frames R1 to R3 and the cards of M1 to M3): which
// card comes when, and the pieces every card's charts share. The block's lead
// decides the order and nothing else; every card is on the page in every lead.

import Foundation
import StrengthReads

public enum TrendsCard: String, CaseIterable, Sendable, Identifiable {
    case load, strength, legs, intensity, feel
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .load: "Load"
        case .strength: "Strength"
        case .legs: "Legs"
        case .intensity: "Running intensity"
        case .feel: "How you feel"
        }
    }
}

public struct TrendsPage: Equatable, Sendable {
    public enum Focus: String, Sendable { case strength, endurance, balanced, notSet, unknown }
    public var focus: Focus
    public var cards: [TrendsCard]
    /// "Strength focus", "No focus set".
    public var label: String
    /// Why the order is what it is, when that needs saying.
    public var note: String?

    /// The focus is the lead of the confirmed current phases, each inheriting
    /// the season's when it names none (frames 2). It is never inferred from
    /// training. nil: the lead could not be read and none was saved.
    public static func build(_ lead: LeadSnapshot?) -> TrendsPage {
        guard let lead else {
            return page(.unknown, "Focus not known", "Your season couldn't be read, so the cards are in the balanced order.")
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

    static func page(_ focus: Focus, _ label: String, _ note: String?) -> TrendsPage {
        let cards: [TrendsCard] = focus == .strength
            ? [.load, .strength, .legs, .intensity, .feel]
            : [.load, .legs, .intensity, .strength, .feel]
        return TrendsPage(focus: focus, cards: cards, label: label, note: note)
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
        var last = "", ticks: [Tick] = []
        for monday in mondays {
            let label = String(Dates.shortDay(Dates.day(fromNumber: monday)).suffix(3))
            // The first week may be the tail of a month: its label would crowd the next.
            if label != last, !last.isEmpty { ticks.append(Tick(day: monday, label: label)) }
            last = label
        }
        self.ticks = ticks
    }

    /// First day to the day after the last.
    public var domain: ClosedRange<Int> { mondays.first!...(mondays.last! + 7) }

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
}

enum TrendsText {
    /// "Week of Mon 7 Dec", with "so far" and the day it runs to when partial.
    static func week(_ monday: Int, partialTo today: String? = nil) -> String {
        let name = "Week of \(Dates.shortDay(Dates.day(fromNumber: monday)))"
        return today.map { "\(name), so far (to \(Dates.shortDay($0)))" } ?? name
    }

    /// "1 run", "3 runs".
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    /// "6", "6.5": sets and scale points, at most one decimal. Not for loads.
    static func short(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    static func range(_ low: Double, _ high: Double) -> String { "\(EnduranceText.whole(low))–\(EnduranceText.whole(high))" }
}
