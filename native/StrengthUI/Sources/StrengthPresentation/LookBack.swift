// How far back a page looks: one set of names for every page of analysis, each
// offering those its data can answer, and each remembering what was chosen.
// Body has its own, in days (`BodySpan`); a run's totals have theirs (`RunRange`).

import Foundation
import StrengthReads

public enum LookBack: String, CaseIterable, Identifiable, Sendable {
    case month, quarter, year, all

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .month: "4 weeks"
        case .quarter: "3 months"
        case .year: "1 year"
        case .all: "All"
        }
    }

    /// Whole weeks, for what is counted by the week.
    public var weeks: Int {
        switch self {
        case .month: 4
        case .quarter: 13
        case .year: 52
        case .all: 1_040
        }
    }

    public func window(_ today: String) -> TrendWindow { .ending(today, weeks: weeks) }

    /// The first local day of it; nil for all.
    public func since(_ today: String) -> String? {
        let days: Int
        switch self {
        case .month: days = 28
        case .quarter: days = 91
        case .year: days = 365
        case .all: return nil
        }
        return Dates.dayNumber(today).map { Dates.day(fromNumber: $0 - days + 1) }
    }

    /// What a read is asked again for: a refresh, or another range. Every card
    /// that looks as far back as was chosen has this as its key.
    public func key(_ reload: Int) -> Int { reload * 10 + (Self.allCases.firstIndex(of: self) ?? 0) }

    /// A page's choices, the one it starts with, and where the device keeps the one made.
    public struct Page: Sendable {
        public let key: String
        public let choices: [LookBack]
        public let start: LookBack
    }

    /// Trends' lifts and the Strength page, so both compare with the same weeks. Rest and balance are read for no longer.
    public static let strength = Page(key: "strength-range", choices: [.month, .quarter], start: .quarter)
    /// A year, because under some months of runs no change can be told from chance (`MonthsChange`).
    public static let running = Page(key: "fitness-range", choices: [.quarter, .year, .all], start: .year)
    public static let climbs = Page(key: "climbs-range", choices: [.quarter, .year, .all], start: .year)
    public static let load = Page(key: "load-range", choices: [.quarter, .year], start: .quarter)
    public static let injuries = Page(key: "injuries-range", choices: [.quarter, .year], start: .year)
}
