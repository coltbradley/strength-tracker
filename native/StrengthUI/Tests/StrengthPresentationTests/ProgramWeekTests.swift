import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

// Made-up data only.
private func state(_ monday: String, _ days: [String], unreadable: String? = nil) -> RunningPlanState {
    let live = RunningPlan(id: "p", sourceKind: "coach_text", sourceLabel: "Hollis Running", coversFrom: monday, coversTo: monday, revision: 1,
                           unreadable: unreadable.map { [.init(item: "cut off", on: $0)] } ?? [], createdAt: "2026-12-01T00:00:00Z")
    return RunningPlanState(today: "2026-12-30", weekStart: monday, live: live, runs: days.enumerated().map { i, day in
        PlannedRun(id: "r-\(day)", sourceLabel: "Hollis Running", position: i, content: RunContent(plannedOn: day, title: "Easy"))
    })
}

@Suite("The weeks Program shows")
struct ProgramWeekTests {
    @Test("a week is seven days from the chosen start, across a year's end")
    func dates() {
        #expect(ProgramWeek.dates("2026-12-30", startsOn: 1) == ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"])
        #expect(ProgramWeek.dates("2026-12-30", startsOn: 0).first == "2026-12-27")
        #expect(ProgramWeek.dates("2026-12-27", startsOn: 0).first == "2026-12-27")
        #expect(ProgramWeek.dates("2026-12-27", startsOn: 1).first == "2026-12-21")
        #expect(ProgramWeek.dates("bad", startsOn: 1) == ["bad"])
    }

    @Test("weeks follow one another where the clocks change", arguments: 0..<7)
    func clocks(startsOn: Int) {
        // The clocks change on 8 and 29 March, 25 October and 1 November 2026.
        for today in ["2026-03-01", "2026-03-22", "2026-03-28", "2026-10-24", "2026-10-31"] {
            let run = (-2...3).flatMap { ProgramWeek.dates(today, startsOn: startsOn, away: $0) }
            let first = Dates.dayNumber(run[0])!
            #expect(run == (0..<42).map { Dates.day(fromNumber: first + $0) })
        }
    }

    @Test("a day asked for is found in its own week")
    func away() {
        func away(_ day: String, _ startsOn: Int = 1) -> Int? { ProgramWeek.away(day, today: "2026-12-30", startsOn: startsOn) }
        #expect(away("2026-12-28") == 0 && away("2027-01-03") == 0)
        #expect(away("2027-01-04") == 1 && away("2026-12-27") == -1 && away("2027-01-11") == 2)
        #expect(away("2027-01-03", 0) == 1 && away("2026-12-27", 0) == 0)
        #expect(away("soon") == nil)
        for n in -20...20 {
            let day = Dates.day(fromNumber: Dates.dayNumber("2026-12-30")! + n)
            #expect(ProgramWeek.dates("2026-12-30", startsOn: 6, away: away(day, 6)!).contains(day))
        }
    }

    @Test("a week that starts on Sunday lies in two of the plan's weeks")
    func mondays() {
        let sunday = ProgramWeek.dates("2026-12-30", startsOn: 0)
        #expect(ProgramWeek.mondays(sunday) == ["2026-12-21", "2026-12-28"])
        #expect(ProgramWeek.mondays(ProgramWeek.dates("2026-12-30", startsOn: 1)) == ["2026-12-28"])
        #expect(ProgramWeek.offset("2026-12-21", from: "2026-12-28") == -1)
        #expect(ProgramWeek.offset("2026-12-22", from: "2026-12-28") == nil)
    }
}

@Suite("A coach's runs on the days shown")
struct ShownRunsTests {
    private let week = ProgramWeek.dates("2026-12-30", startsOn: 0)
    private let before = state("2026-12-21", ["2026-12-22", "2026-12-27"])
    private let now = state("2026-12-28", ["2026-12-30", "2027-01-03"], unreadable: "2027-01-02")

    @Test("each day comes once, from the plan's week that holds it")
    func days() {
        let shown = ShownRuns.build(week, from: [now, before], today: "2026-12-30")
        #expect(shown.days.map(\.id) == ["2026-12-27", "2026-12-30", "2027-01-02"])
        #expect(shown.days.map(\.isToday) == [false, true, false])
        #expect(shown.strip == ["2026-12-27": "Run", "2026-12-30": "Run", "2027-01-02": "Unread"])
        #expect(shown.unread.isEmpty && shown.note(away: 0) == nil)
        let next = ShownRuns.build(ProgramWeek.dates("2026-12-30", startsOn: 0, away: 1), from: [now, before], today: "2026-12-30")
        #expect(next.days.map(\.id) == ["2027-01-03"])
    }

    @Test("a week that could not be read is not a week without runs")
    func unread() {
        let part = ShownRuns.build(week, from: [now], today: "2026-12-30")
        #expect(part.note(away: 0) == "Couldn’t read the runs for 27 Dec. Pull down to try again.")
        let none = ShownRuns.build(ProgramWeek.dates("2026-12-30", startsOn: 1, away: 1), from: [now, before], today: "2026-12-30")
        #expect(none.days.isEmpty && none.note(away: 1) == "Couldn’t read that week’s runs. Pull down to try again.")
        let empty = ShownRuns.build(ProgramWeek.dates("2026-12-30", startsOn: 1, away: 1), from: [state("2027-01-04", [])], today: "2026-12-30")
        #expect(empty.note(away: 1) == "The plan has no runs that week.")
    }
}

@Suite("A planned day's mark")
struct PlanDayMarkTests {
    private func work(_ done: Bool = false, skipped: Bool = false, draft: Bool = false) -> PlanDayMark.Work {
        PlanDayMark.Work(isDone: done, isSkipped: skipped, isDraft: draft)
    }

    private func mark(_ work: [PlanDayMark.Work], _ date: String = "2026-12-29") -> PlanDayMark { .of(work, on: date, today: "2026-12-30") }

    @Test("a draft is never missed, and neither is today")
    func marks() {
        #expect(mark([]) == .rest)
        #expect(mark([work()]) == .missed)
        #expect(mark([work()], "2026-12-30") == .planned && mark([work()], "2026-12-31") == .planned)
        #expect(mark([work(draft: true)]) == .draft && mark([work(skipped: true)]) == .skipped)
        #expect(mark([work(skipped: true), work(draft: true)]) == .draft)
        #expect(mark([work(skipped: true), work()]) == .missed)
        #expect(mark([work(), work(true)]) == .done)
        #expect(mark([work(true, skipped: true)]) == .done)
        #expect(PlanDayMark.planned.label(isToday: true) == "Today" && PlanDayMark.rest.label(isToday: true) == "Today")
        #expect(PlanDayMark.done.label(isToday: true) == "Done")
    }

    @Test("the strip's day shows the lifting, what was recorded and one word")
    func strip() {
        let run = DoneActivity(id: "r", title: "Morning run", facts: nil, symbol: "figure.run", word: "Run", spoken: "run done")
        let ski = DoneActivity(id: "s", title: "Ski day", facts: nil, symbol: "figure.skiing.downhill", word: "Ski", spoken: "ski done")
        // Lifting and a ski day on one day: both, and the word is the lifting's.
        #expect(StripFace.of(.planned, isToday: true, done: [ski], planned: "Run")
            == StripFace(mark: .planned, symbols: ["figure.skiing.downhill"], isRunPlanned: false, word: "Today"))
        #expect(StripFace.of(.missed, isToday: false, done: [run], planned: nil).word == "Missed")
        // No lifting: a run still to do is a dot of its own, and once recorded it is its symbol.
        #expect(StripFace.of(.rest, isToday: false, done: [], planned: "Run") == StripFace(mark: nil, symbols: [], isRunPlanned: true, word: "Run"))
        #expect(StripFace.of(.rest, isToday: false, done: [run, run, ski], planned: "Run")
            == StripFace(mark: nil, symbols: ["figure.run", "figure.skiing.downhill"], isRunPlanned: false, word: "Ski"))
        #expect(StripFace.of(.rest, isToday: false, done: [], planned: "Unread") == StripFace(mark: .rest, symbols: [], isRunPlanned: false, word: "Unread"))
        #expect(StripFace.of(.rest, isToday: true, done: [], planned: "Run") == StripFace(mark: nil, symbols: [], isRunPlanned: true, word: "Today"))
    }
}
