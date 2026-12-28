import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

/// Noon UTC on the fixture's Tuesday.
private let noon = Dates.instant("2026-12-08T12:00:00+00:00")!

private func base() async throws -> TrainingWeek { try #require(await FixtureReads().today()).value }
private func fullWeek() async throws -> TrainingWeek { try #require(await FixtureReads().week(offset: 0)).value }
private func today(_ w: TrainingWeek, now: Date = noon) -> TodayModel { TodayModel.build(w, unit: .kg, now: now) }

private func planned(_ id: String, _ date: String?, _ label: String?, exercises: Int = 4, skipped: String? = nil) -> PlannedDay {
    PlannedDay(id: id, programId: "p", dayIndex: 0, label: label, scheduledDate: date, skippedAt: skipped, exerciseCount: exercises)
}
private func session(_ id: String, plan: String? = nil, _ start: String, ended: String?, rpe: Double? = nil) -> HistorySession {
    HistorySession(id: id, plannedWorkoutId: plan, startedAt: start, endedAt: ended, sessionRpe: rpe)
}

@Suite("Today")
struct TodayTests {
    @Test("each lead orders the sides and the glance; the maintained side always has its card", arguments: [
        ("strength", true, "Strength focus", [Modality.lift, .run], [true, false], ["Load", "Strength", "Legs", "Feel"]),
        ("endurance", true, "Endurance focus", [.run, .lift], [true, false], ["Load", "Legs", "Strength", "Feel"]),
        ("balanced", true, "Balanced", [.lift, .run], [true, true], ["Load", "Legs", "Strength", "Feel"]),
        ("endurance", false, "No focus set", [.lift, .run], [true, true], ["Load", "Legs", "Strength", "Feel"]),
        (nil, true, "No focus set", [.lift, .run], [true, true], ["Load", "Legs", "Strength", "Feel"]),
    ] as [(String?, Bool, String, [Modality], [Bool], [String])])
    func lead(lead: String?, confirmed: Bool, title: String, order: [Modality], leads: [Bool], glance: [String]) async throws {
        var w = try await base()
        w.picture.season?.lead = lead
        w.seasonConfirmed = confirmed
        w.days = []
        w.activities = []
        let m = today(w)
        #expect(m.focus.title == title)
        #expect(m.sides.map(\.modality) == order)
        #expect(m.sides.map(\.leads) == leads)
        #expect(m.glance.map(\.label) == glance)
    }

    @Test("no season, a draft season and a season with no lead say which, and none is guessed from training")
    func noPlan() async throws {
        var w = try await base()
        #expect(today(w).focus.detail == "Strength: Intensification, week 4 of 8 · Running: Base, week 10 of 13 · Spring 5 km in 110 days")
        w.picture.season?.lead = nil
        #expect(today(w).focus.detail.hasSuffix("This season names no lead, so it is shown as balanced"))
        w.seasonConfirmed = false
        #expect(today(w).focus.detail == "Your season is a draft you have not confirmed. Shown as balanced.")
        w.picture.season = nil
        #expect(today(w).focus == FocusLine(title: "No focus set", detail: "No season yet. Shown as balanced."))
    }

    @Test("a double day keeps both sessions, each with its own state and mark")
    func doubleDay() async throws {
        let m = today(try await base())
        #expect(m.date == "Tue 8 Dec" && m.outOfDate == nil)
        let lift = try #require(m.sides[0].items.first), run = try #require(m.sides[1].items.first)
        #expect(lift.title == "Lower A" && lift.state == .planned && !lift.filled)
        #expect(lift.facts == "Barbell Squat, Barbell Deadlift")
        #expect(run.stateText == "Done 06:52" && run.filled)
        #expect(m.strip[1].marks == [.init(modality: .lift, filled: false), .init(modality: .run, filled: true)])
        #expect(m.strip[1].spoken == "Tue 8 Dec: lift planned, run done" && m.strip[1].isToday)
        #expect(m.sides[0].counts == "Lifts this week 1 · your minimum 3 · next: Thu 10 Dec, Upper B")
    }

    @Test("what was recorded opens, and a planned day names lifts that open")
    func pages() async throws {
        let w = try await base(), m = today(w), lift = try #require(m.sides[0].items.first)
        #expect(lift.page == nil && lift.lifts.map(\.name) == ["Barbell Squat", "Barbell Deadlift"])
        #expect(m.sides[1].items.first?.page == .activity("tr-2"))
        var done = w
        done.sessions.append(session("a", plan: "tw-2", "2026-12-08T07:00:00+00:00", ended: "2026-12-08T08:00:00+00:00"))
        #expect(today(done).sides[0].items.first?.page == .session("a"))
    }

    @Test("a planned run stands in for the empty line, and its hold is the day's first sentence")
    func plannedRun() async throws {
        var w = try await base()
        w.activities.removeAll { $0.id == "tr-2" }
        let hold = PlanHold(sentence: "Hold running. Talk to your running coach before Easy.", message: "…")
        var plan = PlanToday(runs: [], unread: "Not read", source: nil, hold: nil, holdUnknown: nil)
        let calm = TodayModel.build(w, unit: .kg, now: noon, plan: plan)
        #expect(calm.sides[1].empty == nil && calm.plan == plan && calm.verdict == w.picture.verdict.sentence)
        plan.hold = hold
        let held = TodayModel.build(w, unit: .kg, now: noon, plan: plan)
        #expect(held.verdict == hold.sentence && held.isSafety)
    }

    @Test("a second session of either kind keeps its own slot")
    func second() async throws {
        var w = try await base()
        w.sessions += [session("a", plan: "tw-2", "2026-12-08T07:00:00+00:00", ended: "2026-12-08T08:00:00+00:00"),
                       session("b", "2026-12-08T18:00:00+00:00", ended: "2026-12-08T18:20:00+00:00"),
                       session("c", plan: "tw-2", "2026-12-08T20:00:00+00:00", ended: nil)]
        w.activities.append(Activity(id: "r2", sport: "trail_run", startedAt: "2026-12-08T17:00:00+00:00"))
        let m = today(w)
        #expect(m.sides[0].items.map(\.title) == ["Lower A", "Lift", "Lower A"])
        #expect(m.sides[0].items.map(\.tag) == [nil, "Added", "Same plan again"])
        #expect(m.sides[0].items.map(\.state) == [.done, .done, .open])
        #expect(m.sides[1].items.map(\.title) == ["Run", "Trail run"])
        #expect(m.strip[1].marks.count == 5)
    }

    @Test("a rest day and an empty account say so, and planned runs are unknown, not none")
    func nothing() async throws {
        var w = try await base()
        w.days.removeAll { $0.id == "tw-2" }
        w.activities.removeAll { $0.id == "tr-2" }
        var m = today(w)
        #expect(m.sides.map(\.empty) == ["Nothing planned today", "No run recorded today"])
        #expect(m.sides.flatMap(\.items).isEmpty)
        #expect(m.sides[1].note == nil && m.plan == nil)
        #expect(TodayModel.build(w, unit: .kg, now: noon, planFailed: true).sides[1].note == "Could not check for a planned run.")
        #expect(m.sides[0].counts.hasSuffix("next: Thu 10 Dec, Upper B"))
        #expect(m.strip[1].spoken == "Tue 8 Dec: nothing planned or recorded")

        w = TrainingWeek(picture: w.picture, seasonConfirmed: false, weekStart: "2026-12-07")
        w.picture.season = nil
        w.picture.lines = PictureLines(load: LoadLine(weekStart: "2026-12-07"), legs: LegsLine(runs: 0, baselineRuns: 0, nextAllowedMin: 10, missing: "no runs this week"),
                                       strength: StrengthLine(missing: "no primary lift yet"), feel: FeelLine(bucket: "midday", missing: "not enough check-ins"))
        m = today(w)
        #expect(m.sides.map(\.counts) == ["Nothing recorded yet", "Nothing recorded yet"])
        // The 10 minute floor rests on no runs at all, so it is not printed as advice.
        #expect(m.glance.map(\.value) == ["No sessions this week", "No runs in the recent window", "No primary lift yet", "Not enough check-ins"])
    }

    @Test("no heart rate, no rating and no load are said in words")
    func unknowns() async throws {
        let run = try #require(today(try await base()).sides[1].items.first)
        #expect(run.facts == "37:20 · 6.5 km · elevation unknown · no heart rate · unrated · from your file")
        #expect(run.load == "load unknown")
    }

    @Test("an estimate is named as one, a watch's copy of a lift is not a run, and an over-long clock says so")
    func loads() async throws {
        var w = try await base()
        w.loads = [SessionLoad(sourceId: "tr-2", durationMin: 37, loadAu: nil, loadAuEst: 210),
                   SessionLoad(sourceId: "a", durationMin: 300, durationOver4h: true, loadAu: nil)]
        w.sessions.append(session("a", plan: "tw-2", "2026-12-08T07:00:00+00:00", ended: "2026-12-08T12:00:00+00:00"))
        w.activities.append(Activity(id: "wl", sport: "strength", startedAt: "2026-12-08T07:00:00+00:00", source: "manual", origin: "manual"))
        let m = today(w)
        #expect(m.sides[1].items[0].load == "load about 210, estimated")
        #expect(m.sides[1].items[1].tag == "Watch copy, not counted" && m.sides[1].items[1].load == nil)
        #expect(m.sides[1].items[1].facts?.hasSuffix("unrated · entered by you") == true)
        #expect(m.sides[0].items[0].facts == "300 min (over 4 h, so it may have been left open) · no sets logged · unrated")
    }

    @Test("the load line keeps rated and estimated apart and names what each leaves out")
    func loadLine() {
        let l = LoadText.line(LoadLine(weekStart: "2026-12-07", loadAu: 900, loadAuEst: 210, sessions: 5, ratedSessions: 3, estimatedSessions: 1, withheldSessions: 1,
                                       usual: LoadBand(minAu: 1000, maxAu: 1450, weeks: 6)))
        #expect(l.value == "900, plus about 210 estimated · 3 of 5 sessions rated")
        #expect(l.detail == "1 unrated and left out · 1 more left out because of where it came from · your usual week 1,000 to 1,450, from 6 weeks")
        let none = LoadText.line(LoadLine(weekStart: "2026-12-07", sessions: 2, usualMissing: "vs usual: not enough rated sessions"))
        #expect(none.value == "Load unknown · 0 of 2 sessions rated")
    }

    @Test("legs, strength and feel carry their counts, and a source is named once")
    func glance() {
        let legs = TodayModel.legs(LegsLine(runs: 3, descentM: 150, runsWithoutDescent: 1, descentUsual: DescentBand(minM: 300, maxM: 500, weeks: 5), baselineRuns: 30,
                                            baselineMaxMin: 90, nextAllowedMin: 100, attribution: ["Garmin, Your own file", "Your own file"]))
        #expect(legs.value == "Longest recent run 90 min (n=30) · next allowed up to 100 min")
        #expect(legs.detail == "descent this week 150 m + 1 unknown · your usual 300 to 500 m (5 weeks) · source: Garmin, Your own file")
        #expect(TodayModel.strength(StrengthLine(lift: "Barbell Squat"), .kg).detail == "no estimated 1RM for this lift")
        #expect(TodayModel.strength(StrengthLine(lift: "Barbell Squat", medianE1rmKg: 100, medianPoints: 1, status: "not_enough_data"), .kg).detail
            == "median of 1 week · not enough weeks to compare")
        let feel = TodayModel.feel(FeelLine(bucket: "morning", energy: EnergyMean(mean: 3.2, n: 6, lower: true), episodes: [
            PictureEpisode(bodyRegion: "calf", side: "left", openedOn: "2026-12-01", worstNrs14d: 3, painChecks14d: 4, nextMorning: "same"),
            PictureEpisode(bodyRegion: "wrist", side: nil, openedOn: "2026-12-02", worstNrs14d: nil, painChecks14d: 0, nextMorning: nil),
        ]))
        #expect(feel.value == "Energy, morning 3.2 of 5 (n=6), lower than your usual")
        #expect(feel.detail == "left calf since Tue 1 Dec: worst 3/10 in 14 days (n=4), the same next morning · wrist since Wed 2 Dec: no pain check in 14 days")
    }

    @Test("a safety verdict is marked, points at its line, and counts the rest")
    func verdict() async throws {
        var w = try await base()
        w.picture.verdict = Verdict(row: 5, sentence: "Energy is lower.", pointsAt: "feel", also: 2)
        var m = today(w)
        #expect(!m.isSafety && m.verdictDetail == "About: Feel · 2 more like it")
        #expect(m.glance.filter(\.flagged).map(\.label) == ["Feel"])
        w.picture.verdict = Verdict(row: 4, sentence: "Stop.")
        m = today(w)
        #expect(m.isSafety && m.verdictDetail == nil)
    }

    @Test("today is the account's day: an answer from before its midnight is called old, the device's midnight is not")
    func accountDay() async throws {
        var w = try await base()
        w.picture.tz = "Pacific/Auckland"
        // 11:30 UTC on the 8th is half past midnight on the 9th in Auckland.
        let late = Dates.instant("2026-12-08T11:30:00+00:00")!
        #expect(today(w, now: late).outOfDate == "This is Tue 8 Dec, not today. Refresh to see today.")
        #expect(TodayModel.accountDay(w, now: late) == "2026-12-09")
        #expect(today(w, now: Dates.instant("2026-12-07T11:30:00+00:00")!).outOfDate == nil)
    }
}

@Suite("Week")
struct WeekTests {
    @Test("the week's rows and totals follow the lead, and the plan is two counts, never a ratio")
    func week() async throws {
        var w = try await fullWeek()
        var m = WeekModel.build(w, now: noon, unit: .kg)
        #expect(m.title == "This week" && m.range == "Mon 7 Dec to Sun 13 Dec")
        #expect(m.days.map(\.items.count) == [2, 2, 0, 1, 0, 1, 0])
        #expect(m.days[0].items.map(\.modality) == [.lift, .run])
        #expect(m.days[0].items[0].facts == "52 min · 18 sets · RPE 7" && m.days[0].items[0].load == "load 364")
        #expect(m.totals.map(\.label) == ["Lifting", "Load", "Legs", "Run", "Plan"])
        #expect(m.totals[0].value == "1 session · 14 working sets · 4,120 kg moved")
        #expect(m.totals[2].value == "quads 6 · glutes 4.5 · hamstrings 0 · calves 0 · adductors 0")
        #expect(m.totals[3].value == "72 min · 12.3 km · 2 runs · ↑24 m · ↓22 m + 1 unknown")
        #expect(m.totals[4].value == "Lifting days planned 4 · done 1")
        #expect(m.totals[4].detail == "sessions done: 1 lift, 2 runs · your minimum: 3 lifts, 2 runs")
        w.picture.season?.lead = "endurance"
        m = WeekModel.build(w, now: noon, unit: .kg)
        #expect(m.days[0].items.map(\.modality) == [.run, .lift])
        #expect(m.totals.map(\.label) == ["Lifting", "Load", "Run", "Legs", "Plan"])
        let words = m.totals.map { $0.value + ($0.detail ?? "") }.joined()
        #expect(!words.contains("%"))
    }

    @Test("done needs a finished session; a draft is never missed; a skip is a skip")
    func states() async throws {
        var w = try await fullWeek()
        w.days = [planned("open", "2026-12-07", "Open"), planned("draft", "2026-12-07", "Draft", exercises: 0),
                  planned("skip", "2026-12-07", "Skip", skipped: "2026-12-07T09:00:00+00:00"), planned("gone", "2026-12-07", nil),
                  planned("now", "2026-12-08", "Now"), planned("later", "2026-12-09", "Later", exercises: 0)]
        w.sessions = [session("s", plan: "open", "2026-12-07T17:00:00+00:00", ended: nil)]
        w.activities = []
        let days = WeekModel.build(w, now: noon, unit: .kg).days
        #expect(days[0].items.map(\.stateText) == ["Started, not finished", "Draft, no exercises yet", "Skipped", "Planned, no session"])
        #expect(days[0].items[3].title == "Day 1")
        #expect(days[1].items.map(\.state) == [.planned])
        #expect(days[2].items.map(\.state) == [.draft])
        #expect(days.flatMap(\.items).filter(\.filled).isEmpty)
        // Neither a draft nor a skip draws a mark on Today's strip.
        #expect(today(w).strip[0].marks.count == 2)
    }

    @Test("a planned day done on another date shows on both days, once as the plan and once as the session")
    func moved() async throws {
        var w = try await fullWeek()
        w.days = [planned("d", "2026-12-07", "Lower")]
        w.otherDays = [planned("old", "2026-12-04", "Upper")]
        w.sessions = [session("s", plan: "d", "2026-12-09T17:00:00+00:00", ended: "2026-12-09T18:00:00+00:00"),
                      session("o", plan: "old", "2026-12-08T17:00:00+00:00", ended: "2026-12-08T18:00:00+00:00")]
        w.activities = []
        let days = WeekModel.build(w, now: noon, unit: .kg).days
        #expect(days[0].items.map(\.stateText) == ["Done on Wed 9 Dec"])
        #expect(days[1].items.map(\.title) == ["Upper"] && days[1].items[0].tag == "Planned for Fri 4 Dec")
        #expect(days[2].items.map(\.tag) == ["Planned for Mon 7 Dec"])
    }

    @Test("a session belongs to the account's local day, at both edges of the week")
    func edges() async throws {
        var w = try await fullWeek()
        w.picture.tz = "Pacific/Auckland" // UTC+13 in December
        w.days = []
        w.sessions = [session("in", "2026-12-06T11:00:00+00:00", ended: "2026-12-06T12:00:00+00:00"),
                      session("before", "2026-12-06T10:59:00+00:00", ended: "2026-12-06T12:00:00+00:00")]
        w.activities = [Activity(id: "last", sport: "run", startedAt: "2026-12-13T10:59:00+00:00"),
                        Activity(id: "next", sport: "run", startedAt: "2026-12-13T11:00:00+00:00")]
        let days = WeekModel.build(w, now: noon, unit: .kg).days
        #expect(days[0].items.map(\.id) == ["in"])
        #expect(days[6].items.map(\.id) == ["last"])
        #expect(days.flatMap(\.items).count == 2)
    }

    @Test("other weeks are named, across a year's end; a week to come has a plan and no totals")
    func otherWeeks() async throws {
        var w = try await fullWeek()
        w.weekStart = "2026-11-30"
        #expect(WeekModel.build(w, now: noon, unit: .kg).title == "Last week")
        w.weekStart = "2026-12-28"
        let m = WeekModel.build(w, now: noon, unit: .kg)
        #expect(m.title == "Week of Mon 28 Dec" && m.range == "Mon 28 Dec to Sun 3 Jan")
        #expect(m.totals.map(\.label) == ["Plan"])
        #expect(m.days.filter(\.isToday).isEmpty)
    }

    @Test("missing sums are unknown, and the plan line says only what the server counted")
    func missing() async throws {
        var w = try await fullWeek()
        w.totals = WeekTotals(legs: WeekLegs(runs: 1, runMovingMin: nil, runKm: nil, runsWithoutDistance: 1, ascentM: nil, runsWithoutAscent: 1, descentM: nil, runsWithoutDescent: 1),
                              plan: WeekPlan(plannedDays: 6, plannedDaysDone: 1))
        w.counts?.walksHikes = 1
        w.counts?.disruptionKinds = ["time_zone"]
        let t = WeekModel.build(w, now: noon, unit: .kg).totals
        #expect(t[0].value == "No sets this week")
        #expect(t[1].value == "No sessions this week")
        #expect(t[2].value == "No lower-body working sets logged this week")
        #expect(t[3].value == "time unknown · distance unknown · 1 run · ascent unknown · descent unknown")
        #expect(t[3].detail == "1 walk or hike not in these sums")
        #expect(t[4].value == "Lifting days planned 6 · done 1")
        #expect(t[4].detail?.hasPrefix("sessions done:") == true)
        #expect(t[4].detail?.hasSuffix("this week: time zone") == true)
    }
}
