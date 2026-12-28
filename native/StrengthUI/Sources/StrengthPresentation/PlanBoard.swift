// The Mac's board of weeks: rows of weeks, each day with its lifting
// and the running coach's plan beside it. Pure: the board prints this.
//
// States are the iPhone's words (ProgramView). A run is never called missed,
// and a week's numbers are counts of what the plan asks for, never a ratio.

import Foundation
import StrengthCore
import StrengthReads

public enum PlanMark: Equatable, Sendable {
    case done, today, missed, skipped, draft, planned

    public static func of(_ day: PlanBoardDay, today: String) -> PlanMark {
        if day.isDone { return .done }
        if day.skippedAt != nil { return .skipped }
        if day.rows.isEmpty { return .draft }
        guard let date = day.scheduledDate else { return .planned }
        return date == today ? .today : date < today ? .missed : .planned
    }

    /// "" for a day that is simply planned.
    public var word: String {
        switch self {
        case .done: "Done"
        case .today: "Today"
        case .missed: "Missed"
        case .skipped: "Skipped"
        case .draft: "Draft"
        case .planned: ""
        }
    }
}

public struct PlanCardLift: Equatable, Sendable, Identifiable {
    public var id: String
    /// "A Bench Press" in a superset.
    public var name: String
    public var scheme: String
}

public struct PlanLiftCard: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var mark: PlanMark
    public var lifts: [PlanCardLift]
    /// "2 more lifts".
    public var more: String?
    /// Set instead of lifts on a day with nothing in it.
    public var empty: String?
    public var isLocked: Bool
    public var spoken: String
}

public struct PlanRunCard: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// "50 min", "2:50", "12.0 km".
    public var amount: String?
    public var spoken: String
    public var planned: PlannedRun
}

public struct PlanBoardCell: Equatable, Sendable, Identifiable {
    /// YYYY-MM-DD.
    public var id: String
    /// "21", and "1 Jan" where a month starts.
    public var number: String
    /// "Mon 21 Dec".
    public var spoken: String
    public var isToday: Bool
    public var isPast: Bool
    public var lifts: [PlanLiftCard]
    public var runs: [PlanRunCard]
}

/// A phase where it crosses one week: columns 0 to 6.
public struct PlanBand: Equatable, Sendable, Identifiable {
    public var id: String
    /// Said once a week, at the band's left end.
    public var name: String
    public var isRunning: Bool
    public var first: Int
    public var last: Int
    /// The band a week above and below joins on to.
    public var startsHere: Bool
    public var endsHere: Bool
}

public struct PlanBoardWeek: Equatable, Sendable, Identifiable {
    /// Its first day.
    public var id: String
    /// "This week", "Next week", "4 to 10 Jan".
    public var title: String
    /// "21 to 27 Dec", when the title does not say it.
    public var range: String?
    /// "3 days", "42 sets", "4 runs", "2 h 10 min".
    public var facts: [String]
    /// "1 done · 2 to go".
    public var counts: String
    public var isNow: Bool
    public var bands: [PlanBand]
    public var days: [PlanBoardCell]
}

public enum PlanBoard {
    /// Weeks read before this one, and from it on.
    public static let weeksBefore = 4
    public static let weeksFrom = 10
    /// "Earlier weeks" brings this many more.
    public static let earlierStep = 8
    static let liftsShown = 5

    /// The iPhone's setting of the same name, kept on each device for itself.
    public static let weekStartKey = SettingKeys.weekStartsOn.name
    public static let monday = 1
    /// What the settings offer, as the iPhone does.
    public static let weekStarts = [1, 6, 0]

    /// The columns' names, from the day a week starts on (0 = Sunday ... 6 = Saturday).
    public static func weekdays(startsOn: Int) -> [String] {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return (0..<7).map { names[(($0 + startsOn) % 7 + 7) % 7] }
    }

    /// The first day of `today`'s week, as a day number.
    static func weekStart(_ today: String, _ startsOn: Int) -> Int? {
        // 1970-01-01 was a Thursday: (n + 4) mod 7 is 0 on Sundays.
        Dates.dayNumber(today).map { n in n - ((n + 4 - startsOn) % 7 + 7) % 7 }
    }

    /// First and last day of what the board reads.
    public static func window(today: String, before: Int, from: Int = weeksFrom, startsOn: Int = 1) -> (from: String, to: String)? {
        guard let n = weekStart(today, startsOn) else { return nil }
        return (Dates.day(fromNumber: n - 7 * before), Dates.day(fromNumber: n + 7 * from - 1))
    }

    public static func weeks(_ data: PlanBoardData, today: String, before: Int, from: Int = weeksFrom, startsOn: Int = 1, unit: LoadUnit) -> [PlanBoardWeek] {
        guard let now = weekStart(today, startsOn) else { return [] }
        let days = Dictionary(grouping: data.days, by: { $0.scheduledDate ?? "" })
        let runs = Dictionary(grouping: data.runs, by: \.content.plannedOn)
        return (-before..<from).map { offset in
            let first = now + 7 * offset
            let dates = (0..<7).map { Dates.day(fromNumber: first + $0) }
            let range = PlanWeekText.range(dates[0], dates[6])
            let mine = dates.flatMap { days[$0] ?? [] }, theirs = dates.flatMap { runs[$0] ?? [] }
            let title = switch offset {
            case -1: "Last week"
            case 0: "This week"
            case 1: "Next week"
            default: range
            }
            return PlanBoardWeek(
                id: dates[0], title: title, range: abs(offset) <= 1 ? range : nil, facts: facts(mine, theirs), counts: counts(mine, today: today),
                isNow: offset == 0, bands: bands(data.phases, dates), days: dates.map { date in
                    PlanBoardCell(id: date, number: number(date), spoken: Dates.shortDay(date), isToday: date == today, isPast: date < today,
                                  lifts: (days[date] ?? []).sorted { ($0.dayIndex, $0.id) < ($1.dayIndex, $1.id) }.map { card($0, today: today, unit: unit) },
                                  runs: (runs[date] ?? []).sorted { $0.position < $1.position }.map(run))
                })
        }
    }

    static func number(_ date: String) -> String {
        let parts = Dates.shortDay(date).split(separator: " ")
        guard parts.count == 3 else { return date }
        return parts[1] == "1" ? "1 \(parts[2])" : String(parts[1])
    }

    // MARK: Cards

    public static func card(_ day: PlanBoardDay, today: String, unit: LoadUnit) -> PlanLiftCard {
        let mark = PlanMark.of(day, today: today)
        let all = PlanDayPage.lifts(day.rows, unit: unit)
        let title = DayTitle.of(day.label, index: day.dayIndex)
        let empty = day.rows.isEmpty ? "Nothing in it yet" : nil
        let said = [title, mark.word, day.isLocked && !day.isDone ? "locked" : "", empty ?? PlanWords.count(all.count, "lift")].filter { !$0.isEmpty }
        // Never "1 more lift" where that lift would have fitted.
        let shown = all.count <= liftsShown + 1 ? all : Array(all.prefix(liftsShown))
        return PlanLiftCard(id: day.id, title: title, mark: mark, lifts: shown,
                            more: shown.count < all.count ? "\(all.count - shown.count) more lifts" : nil,
                            empty: empty, isLocked: day.isLocked, spoken: said.joined(separator: ", "))
    }

    static func run(_ r: PlannedRun) -> PlanRunCard {
        let amount = PlanWeekText.amount(r.content)
        return PlanRunCard(id: r.id, title: r.content.title, amount: amount,
                           spoken: ["Run", r.content.title, amount].compactMap { $0 }.joined(separator: ", "), planned: r)
    }

    // MARK: A week's facts

    static func facts(_ days: [PlanBoardDay], _ runs: [PlannedRun]) -> [String] {
        let real = days.filter { !$0.rows.isEmpty }
        let sets = real.flatMap(\.rows).filter { $0.setType != .warmup }.reduce(0) { $0 + $1.sets }
        var out: [String] = []
        if !real.isEmpty { out += [PlanWords.count(real.count, "day"), PlanWords.count(sets, "set")] }
        if !runs.isEmpty { out += [PlanWords.count(runs.count, "run")] + amounts(runs.map(\.content)) }
        return out
    }

    /// Time where the coach gave a time, else distance. A run that gives
    /// neither is said, so a sum is never read as all of them.
    static func amounts(_ runs: [RunContent]) -> [String] {
        let timed = runs.compactMap(\.durationMin), far = runs.filter { $0.durationMin == nil }.compactMap(\.distanceKm)
        let silent = runs.count - timed.count - far.count
        var out: [String] = []
        if !timed.isEmpty { out.append(length(timed.reduce(0, +))) }
        if !far.isEmpty { out.append((timed.isEmpty ? "" : "and ") + EnduranceText.distance(far.reduce(0, +) * 1000)) }
        if silent > 0, !out.isEmpty { out.append("\(silent) with no length given") }
        return out
    }

    static func length(_ minutes: Double) -> String {
        let n = Int(minutes.rounded()), h = n / 60, m = n % 60
        return h == 0 ? "\(m) min" : m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    static func counts(_ days: [PlanBoardDay], today: String) -> String {
        let marks = days.map { PlanMark.of($0, today: today) }
        func n(_ these: PlanMark...) -> Int { marks.filter(these.contains).count }
        return PlanWords.week(done: n(.done), toGo: n(.today, .planned), missed: n(.missed), skipped: n(.skipped))
    }

    // MARK: Phases

    static func bands(_ phases: [PlanPhase], _ dates: [String]) -> [PlanBand] {
        guard let first = dates.first, let last = dates.last else { return [] }
        return phases.filter { $0.startsOn <= last && $0.endsOn >= first && $0.startsOn <= $0.endsOn }
            .sorted { ($0.modality == "running" ? 1 : 0, $0.startsOn, $0.position) < ($1.modality == "running" ? 1 : 0, $1.startsOn, $1.position) }
            .map { p in
                PlanBand(id: p.id, name: p.name, isRunning: p.modality == "running", first: dates.firstIndex { $0 >= p.startsOn } ?? 0,
                         last: dates.lastIndex { $0 <= p.endsOn } ?? 6, startsHere: p.startsOn >= first, endsHere: p.endsOn <= last)
            }
    }
}
