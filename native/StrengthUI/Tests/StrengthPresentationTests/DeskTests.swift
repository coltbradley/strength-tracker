import Foundation
import StrengthReads
import Testing

@testable import StrengthPresentation

// The Mac's record list, its two pages and the way around its window. Synthetic only.

private let zone = TimeZone(identifier: "UTC")!
private let today = "2026-12-08"

@Suite("Everything done, in one list") struct RecordTimelineTests {
    func activity(_ id: String, _ sport: String, _ at: String, name: String? = nil) -> Activity {
        Activity(id: id, sport: sport, name: name, startedAt: at, elapsedS: 3_600, movingS: 3_500, distanceM: 10_000, perceivedRpe: 4)
    }

    var history: HistoryPage {
        HistoryPage(sessions: [
            HistorySession(id: "s2", plannedWorkoutId: "d1", startedAt: "2026-12-07T17:00:00Z", endedAt: "2026-12-07T18:00:00Z", sessionRpe: 7),
            HistorySession(id: "s1", plannedWorkoutId: nil, startedAt: "2026-11-24T17:00:00Z", endedAt: nil, sessionRpe: nil),
            HistorySession(id: "s0", plannedWorkoutId: nil, startedAt: "2026-10-01T17:00:00Z", endedAt: "2026-10-01T17:30:00Z", sessionRpe: nil),
        ], setCounts: [SessionSetCount(sessionId: "s2", totalSets: 18, workingSets: 12), SessionSetCount(sessionId: "s1", totalSets: 1, workingSets: 1)],
        days: [PlannedDay(id: "d1", programId: "p", dayIndex: 0, label: nil, scheduledDate: nil, skippedAt: nil, exerciseCount: 3)])
    }

    var lifts: SessionLifts {
        SessionLifts(lifts: ["s2": ["sq", "bp"], "s1": ["bp"]], exercises: [ExerciseName(id: "sq", name: "Barbell Squat"), ExerciseName(id: "bp", name: "Développé couché")])
    }

    func page(hasOlder: Bool) -> ActivityPage {
        ActivityPage(activities: [activity("r1", "trail_run", "2026-12-07T07:00:00Z", name: "Ridge loop"), activity("w1", "strength", "2026-12-07T17:00:00Z"),
                                  activity("k1", "ski", "2026-11-28T09:00:00Z"), activity("h1", "hike", "2026-11-25T09:00:00Z")], copies: [], weeks: [], hasOlder: hasOlder)
    }

    func timeline(hasOlder: Bool = false) -> RecordTimeline {
        RecordTimeline.build(history: history, activities: page(hasOlder: hasOlder), lifts: lifts, today: today, timeZone: zone)
    }

    @Test("sessions and activities by week, the watch's copy of a session left out") func all() {
        let weeks = timeline().weeks(.all)
        #expect(weeks.map(\.title) == ["This week", "Week of Mon 23 Nov", "Week of Mon 28 Sep"])
        #expect(weeks[0].rows.map(\.id) == ["session:s2", "activity:r1"])
        #expect(weeks[1].rows.map(\.source) == ["k1", "h1", "s1"])
        #expect(weeks.flatMap(\.rows).allSatisfy { $0.id == $0.page.key })
        #expect(weeks[0].rows[0].title == "Day 1" && weeks[0].rows[0].line == "Mon 7 Dec · 1 h · 18 sets · RPE 7")
        #expect(weeks[0].rows[0].detail == "Barbell Squat, Développé couché")
        #expect(weeks[0].rows[1].title == "Ridge loop" && weeks[0].rows[1].line.hasPrefix("Mon 7 Dec · ") && weeks[0].rows[1].line.hasSuffix("RPE 4"))
        #expect(weeks[1].rows[2].title == "Développé couché" && weeks[1].rows[2].detail == nil)
        #expect(weeks[1].rows[2].line == "Tue 24 Nov · open · 1 set")
        #expect(weeks[2].rows[0].title == "Session" && weeks[2].rows[0].line == "Thu 1 Oct · 30 min · no sets")
    }

    @Test("the filters, and a search by lift, name or sport without accents") func narrowed() {
        let t = timeline()
        func ids(_ f: RecordFilter, _ s: String = "") -> [String] { t.weeks(f, search: s).flatMap(\.rows).map(\.source) }
        #expect(ids(.lifting) == ["s2", "s1", "s0"])
        #expect(ids(.running) == ["r1"] && ids(.skiing) == ["k1"], "a hike is only in the whole list")
        #expect(ids(.all, "developpe") == ["s2", "s1"])
        #expect(ids(.all, "trail") == ["r1"] && ids(.all, "ridge loop") == ["r1"])
        #expect(ids(.all, "24 nov") == ["s1"])
        #expect(ids(.running, "squat").isEmpty)
        #expect(ids(.all, "monday december") == ["s2", "r1"] && ids(.running, "december") == ["r1"])
    }

    @Test("a search puts sessions, runs and ski days in one list by week") func found() {
        let runs = RecordTimeline.build(history: nil, activities: page(hasOlder: false), lifts: nil, today: today, timeZone: zone)
        let past = PastWeek.list([PastSession(id: "s2", started: Dates.instant("2026-12-07T17:00:00Z")!, ended: nil, label: "Upper", lifts: [], sets: 3),
                                  PastSession(id: "s0", started: Dates.instant("2026-12-06T17:00:00Z")!, ended: nil, label: "Lower", lifts: [], sets: 3)],
                                 today: today, timeZone: zone, startsOn: 0)
        let all = FoundWeek.list(past, runs.weeks(.all, startsOn: 0))
        #expect(all.map(\.title) == ["This week", "Week of Sun 22 Nov"])
        #expect(all[0].rows.map(\.id) == ["session:s2", "activity:r1", "session:s0"])
        #expect(all[1].rows.map(\.id) == ["activity:k1", "activity:h1"])
        #expect(FoundWeek.list(FindSessions.matching("lower", in: past), runs.weeks(.all, search: "lower", startsOn: 0)).flatMap(\.rows).map(\.id) == ["session:s0"])
        #expect(FoundWeek.list([], runs.weeks(.all, search: "ridge")).flatMap(\.rows).map(\.id) == ["activity:r1"] && FoundWeek.list([], []).isEmpty)
    }

    @Test("with older runs unread, the whole list stops where they do") func cut() {
        let t = timeline(hasOlder: true)
        #expect(t.weeks(.all).flatMap(\.rows).map(\.source) == ["s2", "r1", "k1", "h1"])
        #expect(t.weeks(.lifting).flatMap(\.rows).count == 3)
        #expect(t.hasOlder(.all) && t.hasOlder(.running) && !t.hasOlder(.lifting))
        // Endurance has no answer: strength still shows.
        let alone = RecordTimeline.build(history: history, activities: nil, lifts: nil, today: today, timeZone: zone)
        #expect(alone.weeks(.all).flatMap(\.rows).count == 3)
        #expect(alone.weeks(.all)[0].rows[0].title == "Day 1")
    }
}

@Suite("The record's rows in words") struct RecordReadTests {
    @Test("the sample lift and session make whole pages") func sample() async throws {
        let reads = FixtureReads()
        for id in ["Barbell_Squat", "Barbell_Bench_Press", "Barbell_Deadlift", "Romanian_Deadlift", "Split_Squat", "Plank"] {
            let lift = try #require(await reads.lift(id: id, chartedFrom: "2026-06-01", weeksFrom: "2026-09-21")).value
            let page = LiftPage.build(LiftFacts(lift), unit: .kg, today: today, timeZone: zone)
            #expect(lift.name != nil && page.lead != nil && page.chart != nil && page.weeks != nil && !page.sessions.isEmpty && !page.records.isEmpty, "\(id)")
        }
        for row in [FixtureReads.sessions[0].id, "s-1", "s-0", "fx-3", "ts-1"] {
            let held = try #require(await reads.session(id: row)).value
            let read = try #require(SessionRead.build(held, unit: .kg, today: today, timeZone: zone))
            #expect(!read.isEmpty && read.page.lifts.allSatisfy { read.names[$0.id] != nil }, "\(row)")
        }
        let none = try #require(await reads.session(id: "none")).value
        #expect(SessionRead.build(none, unit: .kg, today: today, timeZone: zone) == nil)
        let page = try #require(await reads.activities(limit: 200)).value
        for a in page.activities {
            let held = await reads.activity(id: a.id)
            #expect(held?.value.activity != nil, "\(a.id)")
        }
    }

    @Test("title, line, note and skips") func session() throws {
        let record = SessionRecord(
            session: SessionRow(id: "s", startedAt: "2026-12-01T17:00:00Z", endedAt: "2026-12-01T18:10:00Z", sessionRpe: 7.5, notes: ""),
            sets: [LoggedRow(id: "1", sessionId: "s", exerciseId: "sq", loadKg: 100, reps: 5, performedAt: "2026-12-01T17:10:00Z", rpe: 8)],
            notes: [SetNote(setId: "1", note: "Fast")], skips: [SkippedRow(id: "k", exerciseId: "x", scope: "warmups", reason: "Late")],
            planned: [PlannedRow(prescriptionId: "rx", exerciseId: "sq", repsMin: 3, repsMax: 5, loadKg: 102.5, loadEntry: "total", loggedEntry: "total", sets: 3, tracking: "reps")],
            exercises: [ExerciseName(id: "sq", name: "Squat")])
        let read = try #require(SessionRead.build(record, unit: .kg, today: today, timeZone: zone))
        #expect(read.title == "Squat" && read.line == "Tue 1 Dec · 1 h 10 min · 1 set · RPE 7.5" && read.note == nil)
        #expect(read.skips.map(\.words) == ["Exercise · warm-ups · Late"])
        #expect(read.page.lifts[0].planned == "Planned 3 × 3–5 at 102.5 kg" && read.page.lifts[0].notes.map(\.text) == ["Fast"])
    }

    @Test("a goal says what it is and what the last weeks hold") func goal() {
        var g = GoalProgress(goalId: "g", exerciseId: "sq", targetE1rmKg: 165, targetDate: "2027-03-28", recentBestE1rmKg: 153.75)
        #expect(RecordWords.goal(g, unit: .kg, today: today) == "Goal 165 kg by Sun 28 Mar 2027. Best of the last 45 days 153.75 kg.")
        g.targetDate = nil
        g.recentBestE1rmKg = nil
        #expect(RecordWords.goal(g, unit: .kg, today: today) == "Goal 165 kg. No estimate in the last 45 days.")
    }
}

@Suite("Around the Mac's window") struct DeskPlacesTests {
    @Test("each pane keeps its page, and back undoes one step") func panes() {
        var p = DeskPlaces()
        #expect(p.pane == .today && !p.canGoBack && p.title == "Today")
        p.show(.trends)
        p.open(.lift(id: "sq", name: "Squat"))
        #expect(p.title == "Squat")
        p.open(.session("s"))
        #expect(p.title == "Trends", "a session says its own name")
        p.show(.record)
        #expect(p.page(.record) == nil && p.page(.trends) == .session("s") && p.visited == [.today, .trends, .record])
        p.show(.trends)
        #expect(p.page(.trends) == .session("s"))
        p.goBack()
        #expect(p.pane == .record)
        p.goBack()
        p.goBack()
        #expect(p.pane == .trends && p.page(.trends) == .lift(id: "sq", name: "Squat"))
        p.goForward()
        #expect(p.page(.trends) == .session("s") && p.canGoForward)
        // A new step ends the way forward.
        p.show(.trends)
        #expect(p.page(.trends) == nil && !p.canGoForward)
    }

    @Test("asking for what already shows is no step") func noStep() {
        var p = DeskPlaces(.record)
        p.show(.record)
        p.open(.lift(id: "sq", name: nil))
        p.open(.lift(id: "sq", name: "Squat"))
        p.goBack()
        #expect(p.page(.record) == nil && !p.canGoBack)
        p.open(.session("a"), in: .trends)
        #expect(p.pane == .trends)
    }

    @Test("going down a list is one step back, not one a row") func selecting() {
        var p = DeskPlaces(.record)
        for id in ["a", "b", "c"] { p.select(.session(id)) }
        #expect(p.page(.record) == .session("c"))
        p.open(.lift(id: "sq", name: nil))
        p.goBack()
        #expect(p.page(.record) == .session("c"))
        p.select(.session("d"))
        p.goBack()
        #expect(p.page(.record) == .session("c"))
        p.goBack()
        #expect(p.page(.record) == nil && !p.canGoBack)
    }

    @Test("the panes, in the phone's order and words") func order() {
        #expect((DeskPane.tabs + DeskPane.wide) == DeskPane.allCases && DeskPane.allCases.map(\.number) == Array(1...6))
        #expect(DeskPane.tabs.map(\.title) == ["Today", "Program", "Record", "Trends"])
    }
}
