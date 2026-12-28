// The weeks Program and Today show, and what each of their days is. Pure.
//
// Days are counted, never timed: a week in which the clocks change is still
// seven days. The lifter chooses the day a week starts on; a running plan's
// weeks always start on Monday, so its days are matched by date.

import Foundation
import StrengthReads

public enum ProgramWeek {
    /// The seven days around `day`, from the week start (0 = Sunday), `away` weeks on.
    public static func dates(_ day: String, startsOn: Int, away: Int = 0) -> [String] {
        guard let n = Dates.dayNumber(day) else { return [day] }
        let first = start(n, startsOn) + 7 * away
        return (0..<7).map { Dates.day(fromNumber: first + $0) }
    }

    /// How many weeks `day`'s week is from today's: 1 is next week.
    public static func away(_ day: String, today: String, startsOn: Int) -> Int? {
        guard let n = Dates.dayNumber(day), let t = Dates.dayNumber(today) else { return nil }
        return (start(n, startsOn) - start(t, startsOn)) / 7
    }

    /// 1970-01-01 was a Thursday: (n + 4) mod 7 is 0 on Sundays.
    static func start(_ n: Int, _ startsOn: Int) -> Int { n - ((n + 4 - startsOn) % 7 + 7) % 7 }

    /// The Mondays a running plan is read by for these days, in order.
    public static func mondays(_ dates: [String]) -> [String] { Set(dates.compactMap(Dates.weekStart)).sorted() }

    /// Weeks from the Monday `base` to the Monday `monday`.
    public static func offset(_ monday: String, from base: String) -> Int? {
        guard let m = Dates.dayNumber(monday), let b = Dates.dayNumber(base), (m - b) % 7 == 0 else { return nil }
        return (m - b) / 7
    }
}

/// What a day of the lifting plan is, the same on Today's strip and Program's days.
public enum PlanDayMark: Equatable, Sendable {
    case done, missed, skipped, draft, planned, rest

    /// One workout planned on the day.
    public struct Work: Equatable, Sendable {
        public var isDone: Bool
        public var isSkipped: Bool
        public var isDraft: Bool

        public init(isDone: Bool, isSkipped: Bool, isDraft: Bool) {
            self.isDone = isDone
            self.isSkipped = isSkipped
            self.isDraft = isDraft
        }
    }

    /// Done and skipped outrank an empty draft, and a draft is never missed.
    public static func of(_ work: [Work], on date: String, today: String) -> PlanDayMark {
        guard !work.isEmpty else { return .rest }
        if work.contains(where: \.isDone) { return .done }
        if work.contains(where: { !$0.isSkipped && !$0.isDraft }) { return date < today ? .missed : .planned }
        return work.contains { !$0.isSkipped } ? .draft : .skipped
    }

    /// Under the strip's day.
    public func label(isToday: Bool) -> String {
        switch self {
        case .done: "Done"
        case .missed: "Missed"
        case .skipped: "Skip"
        case .draft: "Draft"
        case .planned: isToday ? "Today" : "Plan"
        case .rest: isToday ? "Today" : "Rest"
        }
    }

    public var spoken: String {
        switch self {
        case .done: "done"
        case .missed: "missed"
        case .skipped: "skipped"
        case .draft: "draft"
        case .planned: "planned"
        case .rest: "no lifting"
        }
    }
}

public extension RunningPlanState {
    /// The week that was read holds `day`.
    func covers(_ day: String) -> Bool {
        guard let n = Dates.dayNumber(day), let monday = Dates.dayNumber(weekStart) else { return false }
        return (0..<7).contains(n - monday)
    }
}

/// A coach's runs on the days shown, whichever of the plan's weeks they are in.
public struct ShownRuns: Equatable, Sendable {
    /// Only the days the plan says something about.
    public var days: [PlanWeekDay]
    /// The days whose week gave no answer: not the same as no runs.
    public var unread: [String]
    let count: Int

    public static func build(_ dates: [String], from states: [RunningPlanState], today: String) -> ShownRuns {
        var days: [PlanWeekDay] = [], unread: [String] = []
        for date in dates {
            guard let state = states.first(where: { $0.covers(date) }) else {
                unread.append(date)
                continue
            }
            if let day = PlanWeekModel.day(state, date, today: today) { days.append(day) }
        }
        return ShownRuns(days: days, unread: unread, count: dates.count)
    }

    /// The label under a day of the week strip that has no lifting.
    public var strip: [String: String] {
        Dictionary(days.map { ($0.id, $0.runs.isEmpty ? "Unread" : "Run") }, uniquingKeysWith: { a, _ in a })
    }

    /// What is said besides the days: a week without runs, or one that could not be read.
    public func note(away: Int) -> String? {
        let which = away == 0 ? "this" : "that"
        if let first = unread.first, let last = unread.last {
            return unread.count == count ? "Couldn’t read \(which) week’s runs. Pull down to try again."
                : "Couldn’t read the runs for \(PlanWeekText.range(first, last)). Pull down to try again."
        }
        return days.isEmpty ? "The plan has no runs \(which) week." : nil
    }
}

/// A day of Today's week strip: the lifting's mark, what was recorded, one word.
public struct StripFace: Equatable, Sendable {
    /// nil on a day with no lifting that has something else to show.
    public var mark: PlanDayMark?
    /// The sports recorded, one symbol each.
    public var symbols: [String]
    /// A coach's run, still to do, where there is no lifting.
    public var isRunPlanned: Bool
    public var word: String

    /// `planned`: what a coach's plan says of the day ("Run", "Unread"), if anything.
    public static func of(_ mark: PlanDayMark, isToday: Bool, done: [DoneActivity], planned: String?) -> StripFace {
        let isFree = mark == .rest, symbols = Array(Set(done.map(\.symbol))).sorted().prefix(2)
        let isRunPlanned = isFree && done.isEmpty && planned == "Run"
        let own = mark.label(isToday: isToday)
        return StripFace(mark: isFree && (isRunPlanned || !done.isEmpty) ? nil : mark, symbols: Array(symbols), isRunPlanned: isRunPlanned,
                         word: isFree && !isToday ? done.last?.word ?? planned ?? own : own)
    }
}
