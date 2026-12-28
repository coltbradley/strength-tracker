// The month Program shows: whole weeks round a calendar month, and on each day
// what is planned and what was done. Pure: the grid prints what is decided here.
//
// The lifting's states are the week's own (`PlanDayMark`). A coach's run is
// never called missed, and nothing here is divided by anything.

import Foundation
import StrengthReads

public struct ProgramMonth: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case lift, run, other }

    public enum State: Equatable, Sendable {
        case done, missed, skipped, draft, planned
        /// Planned, not recorded, and its day has passed. Only said of runs, where nobody knows why.
        case past
        /// The coach's plan has something here that could not be read.
        case unread
    }

    public struct Mark: Equatable, Sendable, Identifiable {
        public var id: String { "\(symbol) \(state)" }
        public var kind: Kind
        /// An SF Symbol: the sport is never told by colour alone.
        public var symbol: String
        public var state: State
    }

    public struct Day: Equatable, Sendable, Identifiable {
        /// YYYY-MM-DD.
        public var id: String
        public var number: String
        /// "Tue 8".
        public var title: String
        public var isToday: Bool
        /// In the month itself, and not in a neighbour whose week it shares.
        public var isInMonth: Bool
        public var isRace: Bool
        public var marks: [Mark]
        /// What the day holds: "Lower A done", "Run planned: Easy".
        public var words: [String]
        /// The whole day in one sentence.
        public var spoken: String
    }

    public struct Week: Equatable, Sendable, Identifiable {
        /// Its first day.
        public var id: String
        /// The season's blocks, where one starts and in the first week: "Peak from 14 Dec".
        public var block: String?
        public var days: [Day]
    }

    /// "December 2026".
    public var title: String
    /// "Mon" and on, from the day a week starts on.
    public var weekdays: [String]
    public var weeks: [Week]

    // MARK: Which days

    /// Every day of the weeks that hold `day`'s month.
    public static func dates(_ day: String, startsOn: Int) -> [String] {
        guard let n = first(day).flatMap(Dates.dayNumber), let next = first(ofMonth: 1, from: day).flatMap(Dates.dayNumber) else { return [] }
        let from = ProgramWeek.start(n, startsOn), to = ProgramWeek.start(next - 1, startsOn) + 7
        return (from..<to).map(Dates.day(fromNumber:))
    }

    /// The first day of the month `away` months from `day`'s.
    public static func first(ofMonth away: Int, from day: String) -> String? {
        guard Dates.dayNumber(day) != nil, let year = Int(day.prefix(4)), let month = Int(day.dropFirst(5).prefix(2)) else { return nil }
        let n = year * 12 + month - 1 + away
        return String(format: "%04d-%02d-01", n / 12, n % 12 + 1)
    }

    static func first(_ day: String) -> String? { first(ofMonth: 0, from: day) }

    public static func isSame(_ a: String, _ b: String) -> Bool { a.prefix(7) == b.prefix(7) }

    public static func name(_ day: String) -> String {
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        guard let month = Int(day.dropFirst(5).prefix(2)), names.indices.contains(month - 1) else { return day }
        return "\(names[month - 1]) \(day.prefix(4))"
    }

    // MARK: What is on them

    /// One workout of the plan, on the day the plan has it now.
    public struct Lift: Equatable, Sendable {
        public var date: String
        public var title: String
        public var work: PlanDayMark.Work

        public init(date: String, title: String, work: PlanDayMark.Work) {
            self.date = date
            self.title = title
            self.work = work
        }
    }

    public struct Facts: Equatable, Sendable {
        /// Any day of the month.
        public var day: String
        public var startsOn: Int
        public var today: String
        public var lifts: [Lift]
        /// The days whose lifting was read. nil: none yet.
        public var read: ClosedRange<String>?
        public var runs: [PlannedRun]
        /// Days of the coach's plan that could not be read.
        public var unread: Set<String>
        public var done: [String: [DoneActivity]]
        /// Lifting that no planned day here stands for.
        public var lifted: [String: [DoneLifting]]
        public var races: [RaceDay]
        public var phases: [PlanPhase]

        public init(day: String, startsOn: Int, today: String, lifts: [Lift] = [], read: ClosedRange<String>? = nil, runs: [PlannedRun] = [],
                    unread: Set<String> = [], done: [String: [DoneActivity]] = [:], lifted: [String: [DoneLifting]] = [:],
                    races: [RaceDay] = [], phases: [PlanPhase] = []) {
            self.day = day
            self.startsOn = startsOn
            self.today = today
            self.lifts = lifts
            self.read = read
            self.runs = runs
            self.unread = unread
            self.done = done
            self.lifted = lifted
            self.races = races
            self.phases = phases
        }
    }

    public static func build(_ f: Facts) -> ProgramMonth {
        let dates = Self.dates(f.day, startsOn: f.startsOn)
        let lifts = Dictionary(grouping: f.lifts, by: \.date), runs = Dictionary(grouping: f.runs, by: \.content.plannedOn)
        let races = Dictionary(grouping: f.races, by: \.eventOn)
        let weeks = stride(from: 0, to: dates.count, by: 7).map { i in
            let days = Array(dates[i..<i + 7])
            return Week(id: days[0], block: Self.block(f.phases, days, isFirst: i == 0), days: days.map { d in
                day(d, f, lifts: lifts[d] ?? [], runs: (runs[d] ?? []).sorted { $0.position < $1.position }, races: races[d] ?? [])
            })
        }
        return ProgramMonth(title: Self.name(f.day), weekdays: PlanBoard.weekdays(startsOn: f.startsOn), weeks: weeks)
    }

    static func day(_ d: String, _ f: Facts, lifts: [Lift], runs: [PlannedRun], races: [RaceDay]) -> Day {
        let done = f.done[d] ?? [], isRead = f.read?.contains(d) == true
        var marks: [Mark] = [], words = races.map { "Race: \($0.name)" }

        let mark = PlanDayMark.of(lifts.map(\.work), on: d, today: f.today)
        let lifted = f.lifted[d] ?? []
        if let state = Self.state(mark) { marks.append(Mark(kind: .lift, symbol: liftSymbol, state: state)) }
        // Beside a planned one that was not done, and not in its place.
        if !lifted.isEmpty, mark != .done { marks.append(Mark(kind: .lift, symbol: liftSymbol, state: .done)) }
        words += lifts.map { Self.said($0, d, f.today) } + lifted.map(\.spoken)
        if lifts.isEmpty, !isRead { words.append("Lifting not read yet") }

        // A coach's race is the race, once.
        let isCoachRace = runs.contains { $0.content.sourceLabels.contains("race") }
        let ran = done.contains { $0.symbol == runSymbol }
        if !ran, f.unread.contains(d) {
            marks.append(Mark(kind: .run, symbol: runSymbol, state: .unread))
        } else if !ran, !runs.isEmpty {
            marks.append(Mark(kind: .run, symbol: runSymbol, state: d < f.today ? .past : .planned))
        }
        words += runs.map { "\($0.content.sourceLabels.contains("race") ? "Race" : "Run") planned: \($0.content.title)" }
        if f.unread.contains(d) { words.append("A run could not be read from the plan") }

        for item in done where !marks.contains(where: { $0.symbol == item.symbol && $0.kind != .lift }) {
            marks.append(Mark(kind: item.symbol == runSymbol ? .run : .other, symbol: item.symbol, state: .done))
        }
        // A name of its own may not say which sport it was.
        words += done.map { $0.title.localizedCaseInsensitiveContains($0.word) ? "\($0.title) done" : "\($0.spoken): \($0.title)".capitalizedFirst }

        let short = Dates.shortDay(d)
        let sentence = words.isEmpty ? ["nothing planned"] : words
        let isRace = !races.isEmpty || isCoachRace
        return Day(id: d, number: Int(d.suffix(2)).map(String.init) ?? "", title: short.split(separator: " ").prefix(2).joined(separator: " "),
                   isToday: d == f.today, isInMonth: isSame(d, f.day), isRace: isRace, marks: marks, words: words,
                   spoken: ([short] + (d == f.today ? ["today"] : []) + sentence).joined(separator: ", "))
    }

    static let liftSymbol = "dumbbell.fill"
    static let runSymbol = Sport.symbol("run")

    static func state(_ mark: PlanDayMark) -> State? {
        switch mark {
        case .done: .done
        case .missed: .missed
        case .skipped: .skipped
        case .draft: .draft
        case .planned: .planned
        case .rest: nil
        }
    }

    /// "Lower A done", each workout by its own state.
    static func said(_ lift: Lift, _ d: String, _ today: String) -> String {
        let mark = PlanDayMark.of([lift.work], on: d, today: today)
        return mark == .draft ? "\(lift.title), a draft" : "\(lift.title) \(mark.spoken)"
    }

    // MARK: Blocks

    /// Named once where it starts, and in the month's first week, which may lie in the middle of one.
    static func block(_ phases: [PlanPhase], _ days: [String], isFirst: Bool) -> String? {
        guard let first = days.first, let last = days.last else { return nil }
        let here = phases.filter { $0.startsOn <= last && $0.endsOn >= first && $0.startsOn <= $0.endsOn }
            .sorted { ($0.startsOn, $0.position) < ($1.startsOn, $1.position) }
        let said = here.compactMap { p -> String? in
            if p.startsOn > first {
                let on = Dates.shortDay(p.startsOn).split(separator: " ").dropFirst().joined(separator: " ")
                return "\(p.name) from \(on)"
            }
            return isFirst || p.startsOn == first ? p.name : nil
        }
        return said.isEmpty ? nil : said.joined(separator: " · ")
    }
}
