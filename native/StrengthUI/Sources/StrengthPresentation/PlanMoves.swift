// What dropping a day (or a saved workout) on a date does, and what a copy
// makes. Pure: the desk sends what is decided here.
//
// The plan has ONE locking function that changes a day's date, and it trades
// two days (`swap_day_order`). There is none that moves a day to an empty date,
// so that drop offers a copy and says why, rather than writing the table bare.

import Foundation
import StrengthCore
import StrengthReads

/// Something to say yes to before it is sent.
public struct PlanAsk: Equatable, Sendable, Identifiable {
    public enum Action: Equatable, Sendable {
        case copyDay(String, to: String)
        /// The first days of two weeks.
        case copyWeek(from: String, to: String)
        case useTemplate(String, on: String)
        /// An empty day.
        case planDay(on: String)
        case remove(row: String, day: String)
        case discardDraft(String)
    }
    public var id: String { title }
    public var title: String
    public var message: String
    public var yes: String
    public var isDestructive: Bool
    public var action: Action
}

public enum PlanDrop: Equatable, Sendable {
    case nothing
    case trade(with: String)
    case ask(PlanAsk)
    case refuse(String)
}

public enum PlanMoves {
    /// Copies stay until the web app removes them, and that is said first.
    static let stays = "A copy cannot be undone here. The web app can remove a day."

    public static func drop(_ day: PlanBoardDay, on date: String, days: [PlanBoardDay], today: String) -> PlanDrop {
        guard date != day.scheduledDate else { return .nothing }
        let title = DayTitle.of(day.label, index: day.dayIndex), when = Dates.shortDay(date)
        let there = days.filter { $0.scheduledDate == date }
        guard !there.isEmpty else {
            guard date >= today else { return .refuse("\(when) has passed. Drop it on today or later.") }
            guard !day.rows.isEmpty else { return .refuse("\(title) is empty, so there is nothing to copy. Plan a day on \(when) instead.") }
            var ask = copy(day, to: date, days: days)
            ask.message = "A day can trade places with another planned day, but not move to an empty date yet. A copy leaves \(title) where it is. " + stays
            return .ask(ask)
        }
        if day.isLocked { return .refuse("\(title) has a session, so it stays where it is.") }
        let sameProgram = there.filter { $0.programId == day.programId }
        guard !sameProgram.isEmpty else { return .refuse("\(when) belongs to another program. Only days of one program can trade places.") }
        let free = sameProgram.filter { !$0.isLocked }
        guard let other = free.first else {
            return .refuse("\(DayTitle.of(sameProgram[0].label, index: sameProgram[0].dayIndex)) has a session, so it stays on \(when).")
        }
        guard free.count == 1 else { return .refuse("\(when) has \(free.count) workouts, so it is not clear which one to trade with.") }
        for (moved, to) in [(day, date), (other, day.scheduledDate ?? date)] where to < today {
            return .refuse("That would put \(DayTitle.of(moved.label, index: moved.dayIndex)) on \(Dates.shortDay(to)), which has passed.")
        }
        return .trade(with: other.id)
    }

    /// The date an arrow key goes to, for the same rules as a drop.
    public static func date(_ day: PlanBoardDay, by days: Int) -> String? {
        day.scheduledDate.flatMap(Dates.dayNumber).map { Dates.day(fromNumber: $0 + days) }
    }

    public static func copy(_ day: PlanBoardDay, to date: String, days: [PlanBoardDay]) -> PlanAsk {
        PlanAsk(title: "Copy \(DayTitle.of(day.label, index: day.dayIndex)) to \(Dates.shortDay(date))?",
                message: already(days, on: [date]) + stays, yes: "Copy", isDestructive: false, action: .copyDay(day.id, to: date))
    }

    public static func plan(on date: String) -> PlanAsk {
        PlanAsk(title: "Plan a day on \(Dates.shortDay(date))?", message: "It starts empty, for you to add lifts to. It cannot be undone here. The web app can remove a day.",
                yes: "Plan a day", isDestructive: false, action: .planDay(on: date))
    }

    public static func use(_ template: PlanBoardDay, on date: String, days: [PlanBoardDay], today: String) -> PlanDrop {
        let when = Dates.shortDay(date)
        guard date >= today else { return .refuse("\(when) has passed. Drop it on today or later.") }
        guard !template.rows.isEmpty else { return .refuse("That saved workout is empty.") }
        return .ask(PlanAsk(title: "Add \(DayTitle.of(template.label, index: template.dayIndex)) to \(when)?",
                            message: already(days, on: [date]) + "Its loads are the ones it was saved with. " + stays, yes: "Add", isDestructive: false,
                            action: .useTemplate(template.id, on: date)))
    }

    /// nil when the week has nothing to copy, or the next one has passed.
    public static func copyWeek(from start: String, to target: String, days: [PlanBoardDay], today: String) -> PlanAsk? {
        let pairs = weekCopies(from: start, to: target, days: days)
        guard !pairs.isEmpty, pairs.allSatisfy({ $0.date >= today }), let last = Dates.dayNumber(target) else { return nil }
        let dates = pairs.map(\.date)
        return PlanAsk(title: "Copy \(PlanWords.count(pairs.count, "day")) to \(PlanWeekText.range(target, Dates.day(fromNumber: last + 6)))?",
                       message: already(days, on: dates) + skipped(pairs.map(\.day)) + "Loads stay as they are. " + stays, yes: "Copy", isDestructive: false,
                       action: .copyWeek(from: start, to: target))
    }

    /// Each day with something in it, on the same weekday.
    static func weekCopies(from start: String, to target: String, days: [PlanBoardDay]) -> [(day: PlanBoardDay, date: String)] {
        guard let a = Dates.dayNumber(start), let b = Dates.dayNumber(target) else { return [] }
        return days.compactMap { d in
            guard !d.rows.isEmpty, let n = d.scheduledDate.flatMap(Dates.dayNumber), (a..<a + 7).contains(n) else { return nil }
            return (d, Dates.day(fromNumber: n - a + b))
        }.sorted { ($0.date, $0.day.dayIndex) < ($1.date, $1.day.dayIndex) }
    }

    /// Copied like the rest, so it is said: skipping it may have been the point.
    static func skipped(_ days: [PlanBoardDay]) -> String {
        let said = days.filter { $0.skippedAt != nil && !$0.isDone }.map { "\(DayTitle.of($0.label, index: $0.dayIndex)) on \(Dates.shortDay($0.scheduledDate ?? ""))" }
        return said.isEmpty ? "" : "Skipped, and copied too: \(said.joined(separator: ", ")). "
    }

    /// "Lower A is already on Mon 4 Jan and stays. "
    static func already(_ days: [PlanBoardDay], on dates: [String]) -> String {
        let there = days.filter { d in d.scheduledDate.map(dates.contains) ?? false }
        guard !there.isEmpty else { return "" }
        let said = there.map { "\(DayTitle.of($0.label, index: $0.dayIndex)) on \(Dates.shortDay($0.scheduledDate ?? ""))" }
        return "Already there, and staying: \(said.joined(separator: ", ")). "
    }

    // MARK: Requests

    /// A copy of a day's rows under the request's own id, as the iPhone copies.
    static func create(_ day: PlanBoardDay, on date: String, programId: String?, at: Date, newId: () -> String) -> PlanRequest {
        let id = newId()
        let rows = day.rows.enumerated().map { i, r in PrescriptionInsert.copy(r, id: newId(), plannedWorkoutId: id, position: i) }
        return PlanRequest(id: id, at: at, write: .create(PlanNewDay(
            programId: programId, label: day.label, scheduledDate: date, notes: day.notes, planNote: day.planNote, prescriptions: rows)))
    }
}
