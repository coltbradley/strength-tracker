import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

// Made-up data only.
private let tuesday = "2026-12-08"

private func run(_ id: String, _ day: String, _ title: String, km: Double? = nil, min: Double? = nil, target: String? = nil,
                 steps: [PlanStep]? = nil, labels: [String] = [], position: Int = 0) -> PlannedRun {
    PlannedRun(id: id, sourceLabel: "Hollis Running", position: position,
               content: RunContent(plannedOn: day, title: title, distanceKm: km, durationMin: min, target: target, steps: steps, sourceLabels: labels))
}

private let hills = run("r-tue", tuesday, "Hill repeats", min: 50, steps: [
    PlanStep(kind: "warm_up", durationS: 900, target: "easy"),
    PlanStep(kind: "work", repeats: 6, durationS: 240, target: "uphill"),
    PlanStep(kind: "cool_down", durationS: 600, target: "easy"),
], labels: ["key"])

private func plan(unreadable: [RunningPlan.Unread] = [], from: String = "2026-12-07", to: String = "2026-12-20") -> RunningPlan {
    RunningPlan(id: "plan-1", sourceKind: "coach_text", sourceLabel: "Hollis Running", coversFrom: from, coversTo: to, revision: 2,
                unreadable: unreadable, createdAt: "2026-12-07T03:30:00.123456+00:00", confirmedAt: "2026-12-07T04:00:00+00:00")
}

private func state(live: RunningPlan? = plan(unreadable: [.init(item: "cut off in the screenshot", on: "2026-12-12")]),
                   runs: [PlannedRun] = [run("r-mon", "2026-12-07", "Easy", min: 40), hills,
                                         run("r-sun", "2026-12-13", "Long run", min: 170, labels: ["long"])]) -> RunningPlanState {
    RunningPlanState(today: tuesday, weekStart: "2026-12-07", live: live, runs: runs)
}

private func picture(_ hold: RunningHold, on day: String = tuesday) -> TrainingPicture {
    var p = FixtureReads.picture
    p.asOf = day
    p.runningHold = hold
    return p
}

private func hold(_ v: Verdict, on day: String = tuesday, _ s: RunningPlanState = state()) -> PlanHold? {
    PlanToday.build(s, day: tuesday, picture: picture(.held(v), on: day))?.hold
}

@Suite("A coach's plan in the week")
struct PlanWeekModelTests {
    @Test("each planned run says whose it is; no run is missed; an unread day says so")
    func days() {
        let m = PlanWeekModel.build(state(), today: tuesday, zone: utc)
        #expect(m.days.map(\.title) == ["Mon 7 Dec", "Tue 8 Dec", "Sat 12 Dec", "Sun 13 Dec"])
        #expect(m.days.flatMap(\.runs).map(\.detail) == ["Easy · 40 min · planned", "key · Hill repeats · 50 min · today", "Long run · 2:50 · planned"])
        #expect(m.days.flatMap(\.runs).allSatisfy { $0.source == "From Hollis Running" })
        #expect(m.days.map(\.isToday) == [false, true, false, false])
        #expect(m.days.map(\.unread) == [nil, nil, "not read from the plan", nil])
        #expect(m.strip == ["2026-12-07": "Run", "2026-12-08": "Run", "2026-12-12": "Unread", "2026-12-13": "Run"])
        #expect(!m.days.flatMap(\.runs).contains { $0.detail.contains("missed") || $0.detail.contains("%") })
    }

    @Test("key and long come only from the coach's labels")
    func labels() {
        let s = state(runs: [run("a", tuesday, "Intervals", km: 12), run("b", tuesday, "Sunday", min: 180, labels: ["long", "easy"], position: 1),
                             run("c", tuesday, "Unnamed", position: 2)])
        #expect(PlanWeekModel.build(s, today: "2026-12-09", zone: utc).days.flatMap(\.runs).map(\.detail)
            == ["Intervals · 12.0 km · planned", "long · Sunday · 3:00 · planned", "Unnamed · planned"])
    }

    @Test("the card gives revision, days and the import day in the account's zone, or leaves that out")
    func card() {
        let zone = TimeZone(identifier: "America/Denver")!
        #expect(PlanWeekModel.build(state(), today: tuesday, zone: zone).card?.facts == "Revision 2 · 7 to 20 Dec · imported Sun 6 Dec")
        let s = state(live: plan(unreadable: [.init(item: "a line of handwriting")], from: "2026-11-30", to: "2026-12-13"))
        let card = PlanWeekModel.build(s, today: tuesday, zone: nil).card
        #expect(card?.facts == "Revision 2 · 30 Nov to 13 Dec")
        #expect(card?.unread == ["a line of handwriting"])
    }

    @Test("a waiting draft says what was read, and with no plan there is nothing")
    func draft() {
        var s = RunningPlanState(today: tuesday, weekStart: "2026-12-07")
        #expect(PlanWeekModel.build(s, today: tuesday, zone: utc) == PlanWeekModel(days: [], card: nil, draft: nil))
        s.draft = plan(unreadable: [.init(item: "cut off", on: "2026-12-12")], to: "2026-12-13")
        s.draftRuns = [hills]
        #expect(PlanWeekModel.build(s, today: tuesday, zone: utc).draft
            == PlanWeekDraft(source: "From Hollis Running", facts: "7 to 13 Dec · 1 run read · 1 not read"))
    }

    @Test("a withdrawal drops today and later, and keeps earlier days")
    func withdrawn() {
        let s = PlanWeekModel.withdrawn(state())
        #expect(s.live == nil)
        #expect(s.runs.map(\.id) == ["r-mon"])
        #expect(PlanWithdrawal(sourceLabel: "Hollis Running").title == "Stop using Hollis Running’s plan?")
    }

    @Test("a failure says nothing changed, and why")
    func failures() {
        #expect(PlanWeekText.failure(RunningPlanError.offline).contains("nothing changed"))
        #expect(PlanWeekText.failure(RunningPlanError.refused("That plan was already withdrawn.")) == "That plan was already withdrawn.")
        #expect(PlanWeekText.failure(CancellationError()).contains("nothing changed"))
    }
}

@Suite("A coach's run today")
struct PlanTodayTests {
    @Test("the run card says its size, what the coach calls it, and its steps in words")
    func card() throws {
        let today = try #require(PlanToday.build(state(), day: tuesday, picture: nil))
        #expect(today.hold == nil && today.unread == nil)
        let r = try #require(today.runs.first)
        #expect(r.title == "Hill repeats")
        #expect(r.facts == "About 50 min · your coach calls it key")
        #expect(r.steps.map(\.name) == ["Warm-up", "Work", "Cool-down"])
        #expect(r.steps.map(\.detail) == ["15 min easy", "6 × 4 min uphill", "10 min easy"])
    }

    @Test("nothing is made up when the plan gives no size, label or detail")
    func bare() throws {
        let s = state(runs: [run("a", tuesday, "Run", steps: [
            PlanStep(kind: "other"), PlanStep(kind: "strides", repeats: 6), PlanStep(kind: "work", repeats: 5, distanceM: 400, durationS: 90),
            PlanStep(kind: "recovery", repeats: 1, durationS: 30), PlanStep(kind: "work", distanceM: 1500, target: "steady"),
        ])])
        let r = try #require(PlanToday.build(s, day: tuesday, picture: nil)?.runs.first)
        #expect(r.facts == nil)
        #expect(r.steps.map(\.detail) == ["no detail in the plan", "6 times", "5 × 400 m · 1:30", "30 s", "1.5 km steady"])
    }

    @Test("a day without the plan shows nothing; an unread day says so and is never rest")
    func quiet() throws {
        #expect(PlanToday.build(state(), day: "2026-12-11", picture: nil) == nil)
        let sat = try #require(PlanToday.build(state(), day: "2026-12-12", picture: nil))
        #expect(sat.runs.isEmpty)
        #expect(sat.unread == "Not read from the plan. Check what your coach sent for today.")
        #expect(sat.source == "From Hollis Running")
    }

    @Test("a saved answer uses the phone's day, a fresh one the account's")
    func day() {
        #expect(PlanToday.day(state(), saved: false, device: "2026-12-09") == tuesday)
        #expect(PlanToday.day(state(), saved: true, device: "2026-12-09") == "2026-12-09")
    }

    @Test("pain on the running side holds the run, in the server's words")
    func pain() throws {
        let v = Verdict(row: 4, sentence: "Hold running: left shin 4/10 since Sat.", side: "running",
                        params: VerdictFacts(site: "left shin", nrs: 4, day: "2026-12-05"))
        let h = try #require(hold(v))
        #expect(h.sentence == "Hold running: left shin 4/10 since Sat. Talk to your running coach before Hill repeats.")
        #expect(h.message == "Pain in my left shin was 4/10 on Saturday. Should I skip Tuesday’s run, Hill repeats, or swap it?")
    }

    @Test("facts the server did not give are left out of the message")
    func plainer() throws {
        let unknown = Verdict(row: 4, sentence: "Hold running: pain 4.5/10.", side: "running", params: VerdictFacts(site: "pain", nrs: 4.5))
        #expect(try #require(hold(unknown)).message.hasPrefix("My pain was 4.5/10. Should"))
        let none = Verdict(row: 4, sentence: "Hold running.", side: "running")
        #expect(try #require(hold(none)).message.hasPrefix("I have pain, and my training app says to hold running."))
    }

    @Test("a bone stress sign and a fever hold it too")
    func otherRows() throws {
        let bone = try #require(hold(Verdict(row: 1, sentence: "Stop running: pain hopping. See a clinician.", side: "running",
                                             params: VerdictFacts(flag: "pain hopping"))))
        #expect(bone.message == "My training app says to stop running and see a clinician: pain hopping. Can we talk about Tuesday’s run, Hill repeats?")
        let fever = try #require(hold(Verdict(row: 3, sentence: "Rest today: fever since yesterday.", params: VerdictFacts(day: "2026-12-07"))))
        #expect(fever.message.hasPrefix("I have been ill since Monday, with a fever."))
        let new = try #require(hold(Verdict(row: 40, sentence: "Hold running: heat.")))
        #expect(new.sentence.hasPrefix("Hold running: heat. Talk to") && new.message.hasPrefix("My training app says to hold running."))
    }

    @Test("only the server's own hold holds a run: never the verdict beside it, another day's picture or a rest day")
    func noHold() {
        let v = Verdict(row: 4, sentence: "Hold running.", side: "running")
        var p = picture(.clear)
        p.verdict = v
        #expect(PlanToday.build(state(), day: tuesday, picture: p)?.hold == nil)
        #expect(hold(v, on: "2026-12-07") == nil)
        #expect(hold(v, state(runs: [])) == nil)
    }

    @Test("a server that does not say is unknown, and that is said once it was asked")
    func unknownHold() {
        func said(_ p: TrainingPicture?, asked: Bool = true, _ s: RunningPlanState = state()) -> String? {
            PlanToday.build(s, day: tuesday, picture: p, asked: asked)?.holdUnknown
        }
        #expect(said(nil) == PlanHold.unknown && said(picture(.unknown)) == PlanHold.unknown)
        #expect(said(picture(.clear, on: "2026-12-07")) == PlanHold.unknown)
        #expect(said(picture(.clear)) == nil && said(picture(.held(Verdict(row: 3, sentence: "Rest.")))) == nil)
        #expect(said(nil, asked: false) == nil)
        #expect(said(nil, state(live: nil, runs: [run("m", "2026-12-07", "Easy")])) == nil)
    }

    @Test("a saved answer still holds, but its clear is no longer known")
    func savedHold() {
        func saved(_ h: RunningHold, _ stale: StaleReason?) -> RunningHold? {
            PlanToday.picture(Cached(value: TrainingWeek(picture: picture(h), seasonConfirmed: true, weekStart: "2026-12-07", totals: WeekTotals()),
                                     fetchedAt: Date(), stale: stale))?.runningHold
        }
        let held = RunningHold.held(Verdict(row: 4, sentence: "Hold running."))
        #expect(saved(.clear, nil) == .clear && saved(.clear, .offline) == .unknown && saved(held, .offline) == held)
        #expect(PlanToday.picture(Cached<TrainingPicture>?.none) == nil)
    }

    @Test("the hold decodes as held, clear or not said, and is saved as it came")
    func holdDecodes() throws {
        let sent = #"{"row":4,"key":"pain","also":0,"rows":[4],"rule":"pain.other","side":"running","points_at":"feel","sentence":"Hold running.","reason":"r","params":{"site":"left shin","nrs":4}}"#
        let bare = String(decoding: try JSONEncoder().encode(picture(.unknown)), as: UTF8.self)
        #expect(!bare.contains("running_hold"))
        func read(_ hold: String?) throws -> TrainingPicture {
            try JSONDecoder().decode(TrainingPicture.self, from: Data((hold.map { bare.dropLast() + ",\"running_hold\":\($0)}" } ?? bare).utf8))
        }
        #expect(try read(nil).runningHold == .unknown)
        #expect(try read("null").runningHold == .clear)
        guard case .held(let v) = try read(sent).runningHold else { Issue.record("not held"); return }
        #expect(v.sentence == "Hold running." && v.params?.site == "left shin")
        for h in [RunningHold.unknown, .clear, .held(v)] {
            #expect(try JSONDecoder().decode(TrainingPicture.self, from: JSONEncoder().encode(picture(h))) == picture(h))
        }
    }

    @Test("a verdict decodes with its facts, and an odd fact never fails the read")
    func decodes() throws {
        let json = #"{"row":4,"key":"pain","also":0,"rows":[4,9],"rule":"pain.other","side":"running","points_at":"feel","sentence":"Hold running.","params":{"side":"running","site":"left shin","nrs":4,"day":"2026-12-05","outcome":"block"}}"#
        let v = try JSONDecoder().decode(Verdict.self, from: Data(json.utf8))
        #expect(v.params == VerdictFacts(site: "left shin", nrs: 4, day: "2026-12-05") && v.rows == [4, 9])
        let odd = #"{"row":8,"also":0,"sentence":"x","side":null,"params":{"flag":["a"],"nrs":null}}"#
        #expect(try JSONDecoder().decode(Verdict.self, from: Data(odd.utf8)).params == VerdictFacts())
    }
}
