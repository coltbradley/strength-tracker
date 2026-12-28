import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

private let today = "2026-12-28"

private func picture(_ v: Verdict, hold: RunningHold = .clear, asOf: String = today) -> TrainingPicture {
    var p = FixtureReads.picture
    p.asOf = asOf
    p.verdict = v
    p.runningHold = hold
    return p
}

private func fresh<T: Sendable>(_ v: T, _ stale: StaleReason? = nil) -> Cached<T> { Cached(value: v, fetchedAt: Date(timeIntervalSince1970: 0), stale: stale) }

private let nothing = Verdict(row: 9, sentence: "On plan. Nothing flagged.", rows: [])
private let lower = TodayFacts.Lift(id: "d1", title: "Lower B", date: today, exercises: ["sq": "Barbell Squat"])
private let knee = TodayFacts.Injury(id: "e1", label: "left knee", openedOn: "2026-12-19", lastOn: "2026-12-25", reports: 2)
private let deload = Adaptation(
    id: "a1", kind: "deload", modality: "strength", startsOn: "2026-12-29", endsOn: "2027-01-04",
    change: .init(volumePct: -40, intensity: "held"), explanation: "Two flat weeks.",
    evidence: .init(asOf: "2026-12-27", count: 4), guardrail: .init(status: "passed"))

private func plannedRun(_ day: String, labels: [String] = []) -> PlannedRun {
    PlannedRun(id: "r-\(day)", sourceLabel: "Hollis Running", position: 0, content: RunContent(plannedOn: day, title: "Easy 30", sourceLabels: labels), plan: nil)
}

private func runToday(_ p: TrainingPicture? = picture(nothing)) -> PlanToday? {
    var s = RunningPlanState(today: today, weekStart: today)
    s.runs = [plannedRun(today)]
    return PlanToday.build(s, day: today, picture: p, asked: true)
}

/// Lower B is planned, everything was read, and nothing speaks against it.
private func facts(_ v: Verdict = nothing, _ change: (inout TodayFacts) -> Void = { _ in }) -> TodayFacts {
    var f = TodayFacts(today: today, isPlanFresh: true)
    f.lifts = [lower]
    f.isRunRead = true
    f.picture = fresh(picture(v))
    f.adaptations = fresh([])
    f.injuries = []
    change(&f)
    return f
}

private func said(_ f: TodayFacts, ignored: Set<String> = []) -> String? { TodayLine.decide(f, ignored: ignored).map { "\($0.what) | \($0.why)" } }

@Suite("The line on Today")
struct TodayLineTests {
    @Test("nothing to say against the plan is said only when all of it was read, today")
    func clear() {
        #expect(said(facts()) == "Lower B stays as planned | Nothing you have recorded says to change it.")
        #expect(TodayLine.decide(facts())?.opens == false && TodayLine.decide(facts())?.canIgnore == false)
        #expect(said(facts { $0.run = runToday() }) == "Lower B and Easy 30 stay as planned | Nothing you have recorded says to change them.")
        let gaps: [(inout TodayFacts) -> Void] = [
            { $0.picture = nil }, { $0.adaptations = nil }, { $0.injuries = nil }, { $0.isPlanFresh = false },
            { $0.picture = fresh(picture(nothing), .offline) }, { $0.adaptations = fresh([], .offline) },
            { $0.picture = fresh(picture(nothing, asOf: "2026-12-27")) }, { $0.picture = fresh(picture(nothing, hold: .unknown)) },
            { $0.picture = fresh(picture(Verdict(row: 9, sentence: "On plan. Nothing flagged."))) },
            { $0.hasLifted = true }, { $0.lifts = [] },
        ]
        for (i, gap) in gaps.enumerated() { #expect(said(facts(nothing, gap)) == nil, "gap \(i)") }
    }

    @Test("a day with nothing planned and nothing missed says nothing, and so does a phone that read nothing")
    func silent() {
        #expect(said(facts { $0.lifts = [] }) == nil)
        #expect(said(TodayFacts(today: today, isPlanFresh: false)) == nil)
    }

    @Test("a red flag, an illness and a pain keep the server's words, come first and cannot be put away")
    func safety() {
        let stop = Verdict(row: 1, sentence: "Stop running: night pain. See a clinician.", also: 1, side: "running", rows: [1, 6])
        let f = facts(stop) { $0.adaptations = fresh([deload]); $0.injuries = [knee] }
        let line = TodayLine.decide(f, ignored: ["safety"])
        #expect(line?.what == "Stop running: night pain. See a clinician.")
        #expect(line?.why == "This is about running. Lower B is still in today’s plan. Only you can change that.")
        #expect(line?.isSafety == true && line?.canIgnore == false && line?.actions == [] && line?.details == ["1 more like it."])

        let fever = Verdict(row: 3, sentence: "Rest today: fever since yesterday.", rows: [3])
        #expect(TodayLine.decide(facts(fever))?.actions == [.openDay(id: "d1", title: "Lower B")])
        #expect(said(facts(fever) { $0.lifts = [] }) == "Rest today: fever since yesterday. | ")
        // What was held stays held in a saved answer, and says it is one.
        let saved = TodayLine.decide(facts(fever) { $0.picture = fresh(picture(fever), .offline) })
        #expect(saved?.details == ["This is what this phone saved earlier today."])
    }

    @Test("a hold shown with its planned run is not said twice, and nothing is put beside it")
    func heldRun() {
        let v = Verdict(row: 4, sentence: "Hold running: left shin 4/10 today.", side: "running", rows: [4])
        let p = picture(v, hold: .held(v))
        #expect(TodayLine.decide(facts { $0.picture = fresh(p); $0.run = runToday(p); $0.adaptations = fresh([deload]) }) == nil)
        // A second flag, of the same row or another, is not lost behind the hold.
        for more in [Verdict(row: 4, sentence: v.sentence, also: 1, side: "running", rows: [4]), Verdict(row: 4, sentence: v.sentence, side: "running", rows: [4, 3])] {
            let q = picture(more, hold: .held(more))
            let line = TodayLine.safety(facts { $0.picture = fresh(q); $0.run = runToday(q); $0.adaptations = nil })
            #expect(line?.what == "More than one safety flag is open today" && line?.canIgnore == false)
        }
        // Without a run planned, the line is where it is said.
        #expect(TodayLine.decide(facts { $0.picture = fresh(p) })?.what == v.sentence)
        // A row above the hold does not hide it.
        let refer = Verdict(row: 2, sentence: "Worth a word with a sports physician: low energy you reported.", rows: [2, 4])
        let both = picture(refer, hold: .held(v))
        #expect(TodayLine.decide(facts { $0.picture = fresh(both) })?.why.hasPrefix("Hold running: left shin 4/10 today. Lower B") == true)
        #expect(TodayLine.decide(facts { $0.picture = fresh(both); $0.run = runToday(both) })?.what == refer.sentence)
    }

    @Test("coming back after days off is said for the side that has work today")
    func returning() {
        let v = Verdict(row: 5, sentence: "Returning after 18 days off lifting: first session at about 90% of the previous load.", side: "lifting", rows: [5, 6])
        #expect(said(facts(v) { $0.adaptations = fresh([deload]) })
            == "Returning after 18 days off lifting | First session at about 90% of the previous load.")
        #expect(said(facts(v) { $0.lifts = [] }) == nil)
        let run = Verdict(row: 5, sentence: "Returning after 20 days off running: drop back 2-3 weeks.", side: "running", rows: [5])
        #expect(said(facts(run)) == nil, "no run today, and no all-clear either")
        #expect(TodayLine.decide(facts(run) { $0.run = runToday() })?.what == "Returning after 20 days off running")
    }

    @Test("a waiting proposal says what, when and on what it rests, and takes a yes or no")
    func proposal() {
        let line = TodayLine.decide(facts { $0.adaptations = fresh([deload, deload]); $0.injuries = [knee] })
        #expect(line?.what == "A deload is waiting for your answer")
        #expect(line?.why == "Lifting: volume down 40%, intensity held, 29 Dec to 4 Jan")
        #expect(line?.actions == [.decide("a1")])
        #expect(line?.details == ["Coach: Two flat weeks.", "Written from 4 entries in your record, up to Sun 27 Dec.",
                                  "Your answer is saved. It does not edit the plan: Lower B stays until you change it.", "1 more waits after this one."])
        // A saved copy may have been answered; a window that is over cannot be.
        #expect(said(facts { $0.adaptations = fresh([deload], .offline) }) == nil)
        var over = deload
        over.endsOn = "2026-12-27"
        #expect(TodayLine.decide(facts { $0.adaptations = fresh([over]) })?.id == "clear")
        // On a day off, and after today's work, it still waits.
        #expect(TodayLine.decide(facts { $0.adaptations = fresh([deload]); $0.lifts = []; $0.hasLifted = true })?.actions == [.decide("a1")])
    }

    @Test("every change the server allows has words")
    func changes() {
        #expect(TodayLine.change(.init(loadPct: 5)) == "load up 5%")
        #expect(TodayLine.change(.init(dropBackWeeks: 2, easyDays: 1)) == "drop back 2 weeks, 1 easy day")
        #expect(TodayLine.change(.init(firstSessionPct: 90, repeatLastWeek: true)) == "repeat last week, first session at 90% of the last load")
        #expect(TodayLine.change(.init(restartPhase: true, swap: "rest_for_session")) == "restart the phase, rest in place of a session")
        #expect(TodayLine.change(.init(note: "x")) == "see the coach’s words")
        var one = deload
        one.exerciseId = "sq"
        #expect(TodayLine.scope(one, facts()) == "Barbell Squat")
        one.exerciseId = "other"
        #expect(TodayLine.scope(one, facts()) == "One lift")
    }

    @Test("a lift to watch is said on the day that has it")
    func watchLift() {
        let v = Verdict(row: 8, sentence: "Watch Barbell Squat: e1RM down two sessions in a row.", pointsAt: "strength", side: "lifting",
                        params: VerdictFacts(flagKind: "e1rm_down", latestOn: "2026-12-22", exerciseId: "sq"), rows: [8, 9])
        #expect(said(facts(v) { $0.injuries = [knee] })
            == "Watch Barbell Squat in Lower B | Estimated max down two sessions in a row, last on Tue 22 Dec.")
        #expect(said(facts(v) { $0.lifts[0].exercises = [:] }) == nil)
    }

    @Test("a pain under the rule is said with its number and day, before an injury being tracked")
    func watch() {
        let v = Verdict(row: 9, sentence: "On plan. One thing to watch: left shin 2/10.", pointsAt: "feel",
                        params: VerdictFacts(site: "left shin", nrs: 2, day: "2026-12-27"), rows: [9])
        #expect(said(facts(v) { $0.injuries = [knee] })
            == "Lower B stays as planned | Left shin was 2/10, yesterday. Check in if it has changed.")
        let sick = Verdict(row: 9, sentence: "On plan. One thing to watch: resting HR above your baseline.", pointsAt: "feel", rows: [9])
        #expect(said(facts(sick)) == "Lower B stays as planned | One thing to watch: resting HR above your baseline.")
    }

    @Test("a confirmed injury is said with its count and last day, for 14 days")
    func injury() {
        #expect(said(facts { $0.injuries = [knee] })
            == "Lower B stays as planned | Left knee: 2 reports, the last on Fri 25 Dec. Check in if it has changed.")
        #expect(TodayLine.decide(facts { $0.injuries = [knee] })?.actions == [.checkIn])
        let quiet = TodayFacts.Injury(id: "e2", label: "hip", openedOn: "2026-12-20", lastOn: nil, reports: 0)
        #expect(said(facts { $0.injuries = [quiet] })?.contains("Hip: tracked since Sun 20 Dec.") == true)
        // Too long ago to say, and still open: neither a warning nor an all-clear.
        let old = TodayFacts.Injury(id: "e3", label: "hip", openedOn: "2026-10-01", lastOn: "2026-12-13", reports: 4)
        #expect(said(facts { $0.injuries = [old] }) == nil)
        // It needs no server verdict: this phone may know it offline.
        #expect(said(facts { $0.injuries = [knee]; $0.picture = nil }) != nil)
    }

    @Test("yesterday's long run is said only when the coach calls it that and one was recorded")
    func yesterday() {
        let done = DoneActivity(id: "x", title: "Morning run", facts: "2:50:00 · 28.0 km", symbol: "figure.run", word: "Run", spoken: "run done")
        let long = plannedRun("2026-12-27", labels: ["long"])
        #expect(said(facts { $0.yesterdayPlanned = [long]; $0.yesterdayDone = [done] })
            == "Lower B stays as planned | Yesterday had your coach’s long run. Recorded: 2:50:00 · 28.0 km.")
        #expect(TodayLine.decide(facts { $0.yesterdayPlanned = [long] })?.id == "clear")
        #expect(TodayLine.decide(facts { $0.yesterdayDone = [done] })?.id == "clear")
        #expect(TodayLine.decide(facts { $0.yesterdayPlanned = [plannedRun("2026-12-27")]; $0.yesterdayDone = [done] })?.id == "clear")
    }

    @Test("a missed day is offered only on a day with nothing planned, and only the latest")
    func missed() {
        let old = TodayFacts.Lift(id: "m1", title: "Upper A", date: "2026-12-23"), late = TodayFacts.Lift(id: "m2", title: "Upper B", date: "2026-12-26")
        func free(_ change: @escaping (inout TodayFacts) -> Void = { _ in }) -> TodayFacts {
            facts { $0.lifts = []; $0.missed = [late, old]; change(&$0) }
        }
        #expect(said(free()) == "Upper B can still be done | It was planned for Sat 26 Dec. Nothing is planned today.")
        #expect(TodayLine.decide(free())?.actions == [.start(id: "m2", title: "Upper B"), .openDay(id: "m2", title: "Upper B")])
        #expect(said(free { $0.hasLifted = true }) == nil)
        #expect(said(free { $0.run = runToday() })?.contains("Upper B") == false)
        #expect(said(free { $0.isRunRead = false }) == nil, "a run may be planned that was not read")
        #expect(said(free { $0.isPlanFresh = false }) == nil, "it may have been done since")
        #expect(TodayLine.decide(facts { $0.missed = [late] })?.id == "clear")
    }

    @Test("one put away makes room for the next, never for an all-clear, and comes back with new evidence")
    func ignoring() {
        let f = facts { $0.adaptations = fresh([deload]); $0.injuries = [knee] }
        #expect(TodayLine.decide(f, ignored: ["adaptation:a1"])?.id == "injury:e1:2026-12-25")
        #expect(TodayLine.decide(f, ignored: ["adaptation:a1", "injury:e1:2026-12-25"]) == nil)
        #expect(TodayLine.decide(f, ignored: ["adaptation:a1", "injury:e1:2026-12-20"]) != nil)
    }

    @Test("what is put away is one account's one day")
    func stored() {
        let one = TodayIgnored.adding("missed:m1", to: "", owner: "u1", day: today)
        let two = TodayIgnored.adding("watch:a: b", to: one, owner: "u1", day: today)
        #expect(TodayIgnored.ids(two, owner: "u1", day: today) == ["missed:m1", "watch:a: b"])
        #expect(TodayIgnored.ids(two, owner: "u2", day: today).isEmpty)
        #expect(TodayIgnored.adding("x", to: two, owner: "u1", day: "2026-12-29") == "u1|2026-12-29|x")
    }

    @Test("no sentence grades, praises or promises")
    func words() {
        let v = Verdict(row: 5, sentence: "Returning after 18 days off lifting: continue.", side: "lifting", rows: [5])
        let lines = [facts(), facts(v), facts { $0.adaptations = fresh([deload]) }, facts { $0.injuries = [knee] }].compactMap { TodayLine.decide($0) }
        #expect(lines.count == 4)
        for text in lines.flatMap({ [$0.what, $0.why] + $0.details }) + [TodayLine.accepted, TodayLine.declined] {
            for word in ["!", "score", "ready", "easy", "you feel", "should", "adherence"] { #expect(!text.lowercased().contains(word), "\(text)") }
        }
    }
}
