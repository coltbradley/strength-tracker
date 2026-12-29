import Foundation
@testable import StrengthReads
import Testing
@testable import StrengthPresentation

private let tuesday = "2026-12-08", thisMonday = "2026-12-07", lastMonday = "2026-11-30"

private func closed(today: String = thisMonday) async throws -> WeekReviewFacts {
    let reads = FixtureReads()
    var f = WeekReviewFacts(monday: lastMonday, today: today)
    f.week = try #require(await reads.week(offset: -1)).value
    f.next = try #require(await reads.week(offset: 0)).value
    let window = TrendWindow.ending(tuesday, weeks: 26)
    f.lifts = try #require(await reads.strengthPanel(window)).value
    f.noticing = NoticingData(window: window, flags: [], records: [], names: [])
    f.body = try #require(await reads.body(window)).value
    f.body?.window.today = today
    f.runs = RunningPlanState(today: today, weekStart: thisMonday)
    return f
}
private func build(_ f: WeekReviewFacts) -> WeekReview { WeekReview.build(f, unit: .kg, timeZone: utc) }
private func at(_ s: String) throws -> Date { try #require(Dates.instant(s)) }

/// Saved weeks by their distance, as a phone keeps them, with no connection.
private struct OldCopies: WeekReviewReads {
    /// What stands under each distance: this Monday's copies were saved last week.
    var mondays: [Int: String]

    func picture() async -> Cached<TrainingPicture>? { nil }
    func today() async -> Cached<TrainingWeek>? { nil }
    func week(offset: Int) async -> Cached<TrainingWeek>? {
        mondays[offset].map { Cached(value: TrainingWeek(picture: FixtureReads.picture, seasonConfirmed: false, weekStart: $0),
                                     fetchedAt: Date(timeIntervalSince1970: 100), stale: SavedCopy.isOn ? nil : .refused("busy")) }
    }
    func runningPlan(week offset: Int) async -> Cached<RunningPlanState>? { nil }
    func trendsLead() async -> Cached<LeadSnapshot>? { nil }
    func loadTrend(_ window: TrendWindow) async -> Cached<LoadTrendData>? { nil }
    func strengthPanel(_ window: TrendWindow) async -> Cached<StrengthPanelData>? { nil }
    func runHistory(today: String) async -> Cached<RunHistory>? { nil }
    func legsTrend(_ window: TrendWindow) async -> Cached<LegsTrendData>? { nil }
    func runIntensity(_ window: TrendWindow) async -> Cached<RunIntensityData>? { nil }
    func noticing(_ window: TrendWindow) async -> Cached<NoticingData>? {
        Cached(value: NoticingData(window: window, flags: [], records: [], names: []), fetchedAt: Date(timeIntervalSince1970: 900), stale: nil)
    }
    func muscleSets(_ window: TrendWindow) async -> Cached<MuscleData>? { nil }
    func lifting(_ window: TrendWindow) async -> Cached<LiftingData>? { nil }
    func body(_ window: TrendWindow) async -> Cached<BodyData>? { nil }
    func trainingYear(_ year: Int, finished: Bool, again: Bool) async -> Cached<TrainingYearRecord>? { nil }
}

@Suite("Your week")
struct WeekReviewTests {
    @Test("the page opens on the week that ends today, else on the last full one, and pages by name")
    func which() {
        #expect(WeekReview.opensOn("2026-12-13") == 0)
        #expect(WeekReview.opensOn("2026-12-14") == -1 && WeekReview.opensOn("2026-12-12") == -1)
        #expect(WeekReview.monday(-1, today: "2026-12-13") == lastMonday)
        #expect((0...3).map { WeekReview.title(-$0, today: tuesday) } == ["This week", "Last week", "Week of Mon 23 Nov", "Week of Mon 16 Nov"])
        #expect(WeekReview.range("2026-11-30") == "30 Nov to 6 Dec" && WeekReview.range(thisMonday) == "7 to 13 Dec")
    }

    @Test("Today offers it on Sunday from 17:00 and on Monday, by the account's clock")
    func offered() throws {
        #expect(WeekReview.offered(try at("2026-12-13T16:59:00Z"), utc) == nil)
        #expect(WeekReview.offered(try at("2026-12-13T17:00:00Z"), utc) == thisMonday)
        #expect(WeekReview.offered(try at("2026-12-14T08:00:00Z"), utc) == thisMonday)
        #expect(WeekReview.offered(try at("2026-12-15T00:00:00Z"), utc) == nil)
        // The same instant is Sunday evening in Los Angeles and Monday in London.
        let la = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(WeekReview.offered(try at("2026-12-14T02:00:00Z"), la) == thisMonday)
        #expect(WeekReview.offered(try at("2026-12-14T20:00:00Z"), TimeZone(identifier: "Pacific/Auckland")!) == nil)
    }

    @Test("what was done is the server's sums, with planned and done as two counts and skiing apart from running")
    func done() async throws {
        let r = build(try await closed())
        #expect(r.done.map(\.title) == ["Lifting", "Running", "Skiing", "Also"])
        #expect(r.done.map(\.value) == ["2 sessions · 31 working sets · 9,800 kg moved", "50 min · 8.4 km · 1 run · ↑60 m · ↓58 m",
                                        "1 ski day · total descent 3,214 m", "1 walk"])
        #expect(r.done[0].detail == "Lifting days planned 3 · done 2")
        #expect(r.nothing == nil && r.unread == nil)
        let words = r.done.flatMap { [$0.value, $0.detail ?? ""] }.joined()
        #expect(!words.contains("%"))
    }

    @Test("a day shows what was done on it, once, and never what was not")
    func picture() async throws {
        var f = try await closed()
        // The watch's own copy of a lift is not a second session, nor a run.
        f.week?.activities.append(Activity(id: "w", sport: "strength", startedAt: "2026-11-30T17:00:00Z"))
        let days = build(f).days
        #expect(days.map { $0.marks.count } == [1, 0, 2, 0, 0, 1, 1])
        #expect(days.allSatisfy { $0.marks.allSatisfy(\.filled) })
        // Lower A was planned for Tuesday and done on Wednesday.
        #expect(days[1].spoken == "Tue 1 Dec: nothing recorded" && days[2].spoken == "Wed 2 Dec: lift, run")
        #expect(days[5].spoken == "Sat 5 Dec: ski")
    }

    @Test("a sum that skipped something says so, and an unread week is not an empty one")
    func unknown() async throws {
        var f = try await closed()
        f.week?.totals?.legs = WeekLegs(runs: 2, runMovingMin: nil, runKm: 8.4, runsWithoutDistance: 1, ascentM: nil, runsWithoutAscent: 2, descentM: 58)
        f.week?.activities = [Activity(id: "s", sport: "ski", startedAt: "2026-12-05T09:00:00Z")]
        var r = build(f)
        #expect(r.done[1].value == "time unknown · 8.4 km + 1 unknown · 2 runs · ascent unknown · ↓58 m")
        #expect(r.done[2].value == "1 ski day · total descent unknown")

        f.week = TrainingWeek(picture: FixtureReads.picture, seasonConfirmed: true, weekStart: lastMonday, totals: WeekTotals())
        r = build(f)
        #expect(r.nothing == "Nothing recorded in this week." && r.days.isEmpty && r.done.isEmpty)

        f.week = nil
        f.lifts = nil
        f.runs = nil
        r = build(f)
        #expect(r.nothing == nil)
        #expect(r.unread == "Couldn’t read what you did, how your lifts moved and the runs to come. Pull down to try again.")
        f.isFirstLook = true
        #expect(build(f).unread == nil)
    }

    @Test("lifts are the server's word on that week: up, a record, or not there")
    func lifts() async throws {
        var f = try await closed()
        #expect(build(f).lifts.map(\.name) == ["Barbell Squat"])
        #expect(build(f).lifts.first?.text.hasPrefix("Estimated max ") == true)
        #expect(build(f).lifts.first?.text.hasSuffix(" kg, up against 4 or more weeks ago") == true)
        // Week 17 of the made-up data holds a record on each; here one of them is up as well.
        let monday = FixtureReads.monday(17), hinge = try #require(f.lifts?.weeks.firstIndex { $0.weekStart == monday && $0.exerciseId == "Romanian_Deadlift" })
        f.lifts?.weeks[hinge].status = "up"
        f.monday = monday
        let old = build(f)
        #expect(old.lifts.map(\.text)[0] == "New rep record")
        #expect(old.lifts.map(\.text)[1].hasPrefix("New rep record. Estimated max "))
        // Saved before that week began, it says nothing of it.
        f.lifts?.window.today = "2026-10-01"
        #expect(build(f).lifts.isEmpty && build(f).unread?.contains("how your lifts moved") == true)
    }

    @Test("at most one thing to notice: a flag of that week, or today's safety sentence before it")
    func remark() async throws {
        var f = try await closed(today: tuesday)
        f.monday = thisMonday
        f.noticing = try #require(await FixtureReads().noticing(TrendWindow.ending(tuesday, weeks: 8))).value
        let flagged = try #require(build(f).remark)
        #expect(flagged.lift?.exerciseId == "Barbell_Bench_Press" && flagged.lift?.text == flagged.text && !flagged.isSafety)
        f.monday = lastMonday
        #expect(build(f).remark == nil)

        f.monday = thisMonday
        f.week?.picture.verdict = Verdict(row: 2, sentence: "See a clinician.")
        f.week?.picture.runningHold = .held(Verdict(row: 4, sentence: "Hold running."))
        #expect(build(f).remark == WeekReview.Remark(text: "See a clinician.", detail: "Hold running.", isSafety: true))
        // Yesterday's sentence says "today" of another day.
        f.today = "2026-12-09"
        #expect(build(f).remark?.isSafety == false)
    }

    @Test("body signals are the last seven days', so only the week they are of has them")
    func body() async throws {
        let f = try await closed()
        let r = build(f)
        #expect(r.bodyTitle == "Your body, 7 days to Mon 7 Dec")
        #expect(r.body?.rows.contains { $0.note.hasPrefix("average of ") } == true)
        var older = f
        older.today = tuesday
        older.body?.window.today = tuesday
        #expect(build(older).body == nil && build(older).unread == nil)
        // A copy from another week is not this week's.
        var stale = f
        stale.body?.window.today = "2026-11-20"
        #expect(build(stale).body == nil && build(stale).unread?.contains("your body signals") == true)
    }

    @Test("what comes is from today on: lifting, the coach's runs, a race; a skipped day is left out")
    func coming() async throws {
        var f = try await closed(today: tuesday)
        f.runs = RunningPlanState(today: tuesday, weekStart: thisMonday, live: RunningPlan(
            id: "p", sourceKind: "coach_text", sourceLabel: "Coach", coversFrom: thisMonday, coversTo: "2026-12-13", revision: 1,
            unreadable: [.init(item: "cut off", on: "2026-12-11")], createdAt: "2026-12-06T10:00:00Z"), runs: [
                PlannedRun(id: "a", sourceLabel: "Coach", content: RunContent(plannedOn: thisMonday, title: "Over", durationMin: 30)),
                PlannedRun(id: "b", sourceLabel: "Coach", content: RunContent(plannedOn: "2026-12-10", title: "Easy", durationMin: 45)),
            ])
        f.next?.days[3].skippedAt = "2026-12-08T09:00:00Z"
        f.next?.picture.season?.goal = PictureGoal(name: "Winter 10 km", eventOn: "2026-12-13", daysToGo: 5)
        let r = build(f)
        #expect(r.comingTitle == "The rest of this week")
        #expect(r.coming.map(\.title) == ["Tue 8 Dec", "Thu 10 Dec", "Fri 11 Dec", "Sun 13 Dec"])
        #expect(r.coming.map { $0.items.map(\.text) } == [["Lower A"], ["Upper B", "Easy · 45 min"], ["A run that could not be read from the plan"], ["Winter 10 km"]])
        #expect(r.coming[3].items[0].modality == nil)
        // A season nobody confirmed names no race.
        f.next?.seasonConfirmed = false
        f.week?.seasonConfirmed = false
        #expect(build(f).coming.count == 3)

        #expect(build(try await closed()).comingTitle == "This week")
        #expect(build(try await closed()).coming.first?.items.first?.text == "Upper A · done")
        var older = f
        older.monday = "2026-11-23"
        #expect(build(older).coming.isEmpty && build(older).unread == nil)
    }

    @Test("a copy saved last week is found under its old distance and says it is old")
    func savedCopies() async throws {
        let reads = OldCopies(mondays: [-1: "2026-11-23", 0: lastMonday, 1: thisMonday])
        let answer = try #require(await WeekReviewFacts.read(reads, monday: lastMonday, today: thisMonday))
        #expect(answer.value.week?.weekStart == lastMonday && answer.value.next?.weekStart == thisMonday)
        #expect(answer.stale == .refused("busy") && answer.fetchedAt == Date(timeIntervalSince1970: 100))
        #expect(!answer.value.isFirstLook)
        let first = try #require(await SavedCopy.of { await WeekReviewFacts.read(reads, monday: lastMonday, today: thisMonday) })
        #expect(first.value.isFirstLook && first.stale == nil && first.value.week?.weekStart == lastMonday)
        // Nothing that is another week's is shown.
        let none = try #require(await WeekReviewFacts.read(OldCopies(mondays: [-1: "2026-10-05"]), monday: lastMonday, today: thisMonday))
        #expect(none.value.week == nil)
    }

    @Test("one reading asks for everything the week can show")
    func reading() async throws {
        let answer = try #require(await WeekReviewFacts.read(FixtureReads(), monday: thisMonday, today: tuesday))
        #expect(answer.value.week?.weekStart == thisMonday && answer.value.next?.weekStart == "2026-12-14")
        #expect(answer.value.body != nil && answer.value.lifts != nil && answer.value.noticing != nil)
        let older = try #require(await WeekReviewFacts.read(FixtureReads(), monday: "2026-11-16", today: tuesday))
        #expect(older.value.next == nil && older.value.body == nil && older.value.runs == nil)
    }
}
