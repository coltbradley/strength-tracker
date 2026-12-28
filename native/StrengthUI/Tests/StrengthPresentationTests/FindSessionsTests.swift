import Foundation
import Testing
@testable import StrengthPresentation

@Suite struct FindSessionsTests {
    let london = TimeZone(identifier: "Europe/London")!
    func weeks() -> [PastWeek] {
        let all = [("a", "2026-12-22T18:00:00Z", "Upper A"), ("b", "2026-12-12T18:00:00Z", "Full Body · Squat Focus"),
                   ("c", "2026-08-03T23:30:00Z", nil), ("d", "2025-12-22T18:00:00Z", "Day 2 Décline")]
        return PastWeek.list(all.map { PastSession(id: $0.0, started: Dates.instant($0.1)!, ended: nil, label: $0.2, lifts: ["Bench Press"], sets: 1) },
                             today: "2026-12-28", timeZone: london)
    }
    func found(_ q: String) -> [String] { FindSessions.matching(q, in: weeks()).flatMap { $0.rows.map(\.id) } }

    @Test func byTitle() {
        #expect(found("upp") == ["a"] && found("SQUAT full") == ["b"] && found("decline") == ["d"])
        #expect(found("bench") == ["c"], "a session with no name goes by its lifts, as its row does")
        #expect(found("Day 2") == ["d"], "a number in a title")
        #expect(found("pper").isEmpty && found("upper squat").isEmpty)
    }
    @Test func byDay() {
        #expect(found("22 dec") == ["a", "d"] && found("dec 22nd") == ["a", "d"] && found("22 december 2025") == ["d"])
        #expect(found("tue") == ["a", "c"] && found("Saturday") == ["b"])
        #expect(found("2026-12-22") == ["a"] && found("22/12") == ["a", "d"] && found("12/22/2026") == ["a"])
        #expect(found("12") == ["b"], "a number alone is the day, not the month")
        #expect(found("2025") == ["d"] && found("august") == ["c"])
        #expect(found("4 aug") == ["c"], "half past midnight on the lifter's own clock")
        #expect(found("upper dec") == ["a"] && found("31 feb").isEmpty && found("1 2 3").isEmpty)
    }
    @Test func nothingAskedFindsNothingAndWeeksKeepTheirNames() {
        #expect(found("").isEmpty && found("  ·").isEmpty && found("99999999999999999999").isEmpty)
        #expect(FindSessions.matching("dec", in: weeks()).map(\.title) == ["Last week", "Week of Mon 7 Dec", "Week of Mon 22 Dec 2025"])
    }
}
