import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

// Made-up data only.
private let origin = PlannedRun.Origin(revision: 2, sourceKind: "coach_screenshot", confirmedAt: "2026-12-07T03:30:00+00:00")

private func planned(_ c: RunContent, _ plan: PlannedRun.Origin? = origin) -> PlannedRun {
    PlannedRun(id: "r-1", sourceLabel: "Hollis Running", content: c, plan: plan)
}

private func answer(_ run: FinishedRun) -> Cached<FinishedRun> { Cached(value: run, fetchedAt: Date(), stale: nil) }

@Suite("A planned run's page")
struct PlannedRunPageTests {
    @Test("the coach's words as written, whose plan it is, and which revision")
    func page() {
        let p = PlannedRunPage.build(planned(RunContent(
            plannedOn: "2026-12-08", title: "Hill repeats", description: " Strong but controlled. ", durationMin: 50, target: "RPE 7",
            steps: [PlanStep(kind: "work", repeats: 6, durationS: 240, target: "uphill")], sourceLabels: ["key"])),
            zone: TimeZone(identifier: "America/Denver"))
        #expect(p.day == "Tue 8 Dec" && p.title == "Hill repeats")
        #expect(p.facts == "About 50 min · your coach calls it key")
        #expect(p.steps.map(\.detail) == ["6 × 4 min uphill"])
        #expect(p.target == "RPE 7" && p.notes == "Strong but controlled." && p.bare == nil)
        #expect(p.source == "From Hollis Running")
        #expect(p.plan == "Revision 2 · read from a screenshot · you confirmed it Sun 6 Dec")
    }

    @Test("what is not known is left out, and a bare plan says so")
    func bare() {
        let p = PlannedRunPage.build(planned(RunContent(plannedOn: "2026-12-08", title: "Easy", description: " "), nil), zone: nil)
        #expect(p.plan == nil && p.notes == nil && p.facts == nil)
        #expect(p.bare == "The plan gives no steps, target or notes for this run.")
        #expect(PlannedRunPage.build(planned(RunContent(plannedOn: "2026-12-08", title: "Easy")), zone: nil).plan == "Revision 2 · read from a screenshot")
    }

    @Test("a finished run is named with why it was matched")
    func done() {
        let a = Activity(id: "a1", sport: "run", startedAt: "2026-12-08T06:40:00+00:00", elapsedS: 3_000, distanceM: 9_200)
        #expect(PlannedRunDone.build(answer(FinishedRun(activity: a, matchedBy: "day")), plannedOn: "2026-12-08", today: "2026-12-09", zone: utc)
            == .run(id: "a1", title: "Run", facts: "Tue 8 Dec · 50:00 · 9.2 km", why: "Matched because you ran it that day."))
        guard case .run(_, _, _, let why) = PlannedRunDone.build(answer(FinishedRun(activity: a, matchedBy: "athlete")), plannedOn: "2026-12-08", today: "2026-12-09", zone: utc)
        else { Issue.record("no run"); return }
        #expect(why == "You matched it to this plan.")
    }

    @Test("without one: nothing for today or later, a plain sentence for the past, never missed")
    func none() {
        func say(_ a: Cached<FinishedRun>?, _ day: String) -> PlannedRunDone? { PlannedRunDone.build(a, plannedOn: day, today: "2026-12-08", zone: utc) }
        #expect(say(answer(FinishedRun()), "2026-12-07") == .note("No finished run is matched to this one."))
        #expect(say(answer(FinishedRun()), "2026-12-08") == nil && say(answer(FinishedRun()), "2026-12-10") == nil)
        #expect(say(nil, "2026-12-07") == .note("Could not check for a finished run."))
        #expect(say(nil, "2026-12-10") == nil)
    }
}
