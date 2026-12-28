import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

let utc = TimeZone(identifier: "UTC")!
let auckland = TimeZone(identifier: "Pacific/Auckland")!

@Suite("Dates")
struct DatesTests {
    @Test("Postgres timestamps parse with and without fractional seconds")
    func instants() throws {
        let a = try #require(Dates.instant("2026-12-03T17:02:00+00:00"))
        let b = try #require(Dates.instant("2026-12-03T17:02:00.250000+00:00"))
        let c = try #require(Dates.instant("2026-12-03 17:02:00Z"))
        #expect(b.timeIntervalSince(a) == 0.25)
        #expect(a == c)
        #expect(Dates.instant("yesterday") == nil)
    }

    @Test("the calendar day is the user's zone's, not UTC's")
    func localDay() throws {
        let t = try #require(Dates.instant("2026-12-03T17:02:00+00:00"))
        #expect(Dates.localDate(t, utc) == "2026-12-03")
        #expect(Dates.localDate(t, auckland) == "2026-12-04")
    }

    @Test("weeks start on Monday")
    func weeks() {
        #expect(Dates.weekStart("2026-12-07") == "2026-12-07") // Monday
        #expect(Dates.weekStart("2026-12-06") == "2026-11-30") // Sunday
        #expect(Dates.weekStart("2026-12-03") == "2026-11-30")
        #expect(Dates.shortDay("2026-12-03") == "Thu 3 Dec")
    }
}

@Suite("History")
struct HistoryTests {
    @Test("sessions group into weeks of the user's calendar, newest first, with server set counts")
    func grouping() {
        let page = HistoryPage(
            sessions: [
                HistorySession(id: "late-sunday", plannedWorkoutId: "pw", startedAt: "2026-12-06T20:00:00+00:00", endedAt: "2026-12-06T21:05:30+00:00", sessionRpe: nil),
                HistorySession(id: "open", plannedWorkoutId: nil, startedAt: "2026-12-02T08:00:00+00:00", endedAt: nil, sessionRpe: 8),
            ],
            setCounts: [SessionSetCount(sessionId: "late-sunday", totalSets: 10, workingSets: 7)],
            days: [PlannedDay(id: "pw", programId: "p", dayIndex: 0, label: "Lower A", scheduledDate: "2026-12-06", skippedAt: nil, exerciseCount: 4)]
        )
        let inUTC = RecordTimeline.build(history: page, activities: nil, lifts: nil, today: "2026-12-08", timeZone: utc).weeks(.lifting)
        #expect(inUTC.map(\.title) == ["Last week"])
        let rows = inUTC[0].rows
        #expect(rows.map(\.source) == ["late-sunday", "open"])
        #expect(rows[0].title == "Lower A")
        #expect(rows[0].line == "Sun 6 Dec · 1 h 5 min · 10 sets", "no rating is made up")
        #expect(rows[1].title == "Session")
        #expect(rows[1].line == "Wed 2 Dec · open · no sets · RPE 8")

        // Sunday 20:00 UTC is Monday morning in Auckland: a new week there.
        let inNZ = RecordTimeline.build(history: page, activities: nil, lifts: nil, today: "2026-12-08", timeZone: auckland).weeks(.lifting)
        #expect(inNZ.map(\.title) == ["This week", "Last week"])
    }
}

@Suite("Lift trends")
struct LiftTrendTests {
    let data = LiftTrendData(
        points: [
            BestE1rmPoint(exerciseId: "sq", sessionId: "s2", performedAt: "2026-11-10T10:00:00+00:00", bestE1rmKg: 145),
            BestE1rmPoint(exerciseId: "sq", sessionId: "s1", performedAt: "2026-11-03T10:00:00+00:00", bestE1rmKg: 132.5),
            BestE1rmPoint(exerciseId: "bp", sessionId: "s1", performedAt: "2026-11-03T10:00:00+00:00", bestE1rmKg: 100),
            BestE1rmPoint(exerciseId: "gone", sessionId: "s1", performedAt: "not a time", bestE1rmKg: 1),
        ],
        exercises: [ExerciseName(id: "sq", name: "Squat"), ExerciseName(id: "bp", name: "Bench")]
    )

    @Test("one series per exercise, oldest first, the most-trained lift first")
    func series() {
        let trends = LiftTrends.build(data, timeZone: utc)
        #expect(trends.map(\.name) == ["Squat", "Bench"])
        #expect(trends[0].points.map(\.e1rmKg) == [132.5, 145])
    }

    @Test("a row is two of the server's values side by side, printed by the one formatter")
    func rows() throws {
        let rows = LiftTrends.rows(data, timeZone: utc, unit: .kg, today: "2026-12-08")
        #expect(rows[0].value == "145 kg" && rows[0].was == "132.5 kg in early November")
        #expect(rows[0].line.count == 2 && rows[0].line[1].y > rows[0].line[0].y)
        // One session: nothing to stand beside.
        #expect(rows[1].was == nil)
        let lb = LiftTrends.rows(data, timeZone: utc, unit: .lb, today: "2026-12-08")
        #expect(lb[0].value == DisplayLoad.formatLoadWithUnit(145, .lb))
    }

    @Test("an exercise the reader cannot see is unnamed, not dropped")
    func unknownName() {
        let d = LiftTrendData(points: [BestE1rmPoint(exerciseId: "x", sessionId: "s", performedAt: "2026-11-03T10:00:00Z", bestE1rmKg: 50)], exercises: [])
        #expect(LiftTrends.build(d, timeZone: utc).map(\.name) == ["Unknown exercise"])
    }
}

@Suite("Season")
struct SeasonTests {
    @Test("phases sit on the plan's span by lane; the current phase is the server's, not today's dates")
    func timeline() throws {
        let snapshot = SeasonSnapshot(
            plan: TrainingPlan(id: "tp", objective: "Get strong", startsOn: "2026-01-01", endsOn: "2026-01-10", confirmedAt: nil, lead: nil),
            phases: [
                PlanPhase(id: "a", position: 0, name: "A", kind: nil, modality: "strength", startsOn: "2026-01-01", endsOn: "2026-01-05", focus: nil, sessionsPerWeek: nil),
                PlanPhase(id: "b", position: 1, name: "B", kind: nil, modality: "both", startsOn: "2026-01-06", endsOn: "2026-01-10", focus: nil, sessionsPerWeek: nil),
            ],
            // Today (Jan 8) falls in B's dates, but the athlete has not confirmed moving on.
            state: [PhaseState(track: "strength", phaseId: "a", phaseName: "A", phaseStartedOn: "2026-01-01", currentEndsOn: "2026-01-09", daysInPhase: 8)]
        )
        let t = try #require(SeasonTimeline.build(snapshot, today: "2026-01-08"))
        #expect(!t.isConfirmed)
        #expect(t.lanes.map(\.id) == ["strength", "running"])
        let strength = t.lanes[0]
        #expect(strength.phases.map(\.id) == ["a", "b"])
        #expect(strength.phases[0].startFraction == 0 && strength.phases[0].endFraction == 0.5)
        #expect(strength.phases[1].endFraction == 1)
        #expect(strength.phases.map(\.isCurrent) == [true, false])
        #expect(t.lanes[1].phases.map(\.id) == ["b"])
        #expect(t.lanes[1].current == nil)
        #expect(t.todayFraction == 0.7)
        #expect(SeasonTimeline.build(snapshot, today: "2026-02-01")?.todayFraction == nil)
    }

    @Test("no live plan: no timeline")
    func noPlan() {
        #expect(SeasonTimeline.build(SeasonSnapshot(plan: nil, phases: [], state: []), today: "2026-01-01") == nil)
    }

    @Test("day state: done needs an ended session; zero exercises is a draft, never missed")
    func dayStates() {
        func day(_ id: String, _ date: String, count: Int? = 3, skipped: String? = nil) -> PlannedDay {
            PlannedDay(id: id, programId: "p", dayIndex: 0, label: nil, scheduledDate: date, skippedAt: skipped, exerciseCount: count)
        }
        let done: Set<String> = ["d"]
        let today = "2026-12-07"
        #expect(DayState.of(day("d", "2026-12-01"), done: done, today: today) == .done)
        #expect(DayState.of(day("s", "2026-12-01", skipped: "2026-12-01T09:00:00Z"), done: done, today: today) == .skipped)
        #expect(DayState.of(day("e", "2026-12-01", count: 0), done: done, today: today) == .draft)
        #expect(DayState.of(day("m", "2026-12-01"), done: done, today: today) == .notDone)
        #expect(DayState.of(day("t", "2026-12-07"), done: done, today: today) == .today)
        #expect(DayState.of(day("u", "2026-12-09"), done: done, today: today) == .upcoming)
        #expect(DayState.of(day("n", "2026-12-01", count: nil), done: done, today: today) == .notDone)
    }

    @Test("calendar rows are dated, ordered and titled")
    func rows() {
        let cal = PlanCalendar(days: [
            PlannedDay(id: "b", programId: "p", dayIndex: 1, label: "", scheduledDate: "2026-12-09", skippedAt: nil, exerciseCount: 2),
            PlannedDay(id: "a", programId: "p", dayIndex: 0, label: "Lower", scheduledDate: "2026-12-08", skippedAt: nil, exerciseCount: 2),
            PlannedDay(id: "x", programId: "p", dayIndex: 2, label: "Undated", scheduledDate: nil, skippedAt: nil, exerciseCount: 2),
        ], doneDayIds: [])
        let rows = PlanCalendarModel.rows(cal, today: "2026-12-07")
        #expect(rows.map(\.id) == ["a", "b"])
        #expect(rows.map(\.title) == ["Lower", "Day 2"])
    }
}

@Suite("Freshness")
struct FreshnessTests {
    @Test("offline and refused say different things; fresh says nothing")
    func banners() {
        let at = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-30 ...
        #expect(Freshness.banner(stale: nil, fetchedAt: at, timeZone: utc) == nil)
        let offline = Freshness.banner(stale: .offline, fetchedAt: at, timeZone: utc)
        let refused = Freshness.banner(stale: .refused("JWT expired"), fetchedAt: at, timeZone: utc)
        #expect(offline?.hasPrefix("Offline.") == true)
        #expect(refused?.hasPrefix("Couldn't refresh (JWT expired).") == true)
    }
}

@Suite("Fixtures")
struct FixtureTests {
    @Test("the fixture history and season build without dropping rows")
    func fixtures() async throws {
        let reads = FixtureReads()
        let history = try #require(await reads.history(limit: 50))
        let timeline = RecordTimeline.build(history: history.value, activities: nil, lifts: nil, today: "2026-12-08", timeZone: utc)
        #expect(timeline.weeks(.all).flatMap(\.rows).count == FixtureReads.sessions.count)
        let trends = try #require(await reads.liftTrends(weeks: 26))
        #expect(LiftTrends.build(trends.value, timeZone: utc).count == 3)
        let season = try #require(await reads.season())
        #expect(SeasonTimeline.build(season.value, today: "2026-12-07")?.lanes.count == 2)
    }
}

@Suite("Review fixes")
struct ReviewFixTests {
    @Test("an impossible calendar day is refused, not rolled into the next month")
    func impossibleDay() {
        #expect(Dates.dayNumber("2026-02-30") == nil)
        #expect(Dates.weekStart("2026-02-30") == nil)
        #expect(Dates.shortDay("2026-02-30") == "2026-02-30")
        #expect(Dates.dayNumber("2028-02-29") != nil)
    }
}
