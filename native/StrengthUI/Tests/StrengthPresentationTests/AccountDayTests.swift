import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite("The account's day (B-4)")
struct AccountDayTests {
    let auckland = TimeZone(identifier: "Pacific/Auckland")!
    let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    @Test("one instant is two different days for a Mac and an account in different zones")
    func differentZones() throws {
        // 10:30 UTC on 8 December: 23:30 that day in Auckland, 02:30 in Los Angeles.
        let before = try #require(Dates.instant("2026-12-08T10:30:00Z"))
        #expect(AccountDay(before, auckland).today == "2026-12-08")
        #expect(AccountDay(before, losAngeles).today == "2026-12-08")
        // Half an hour on, Auckland's day has turned and Los Angeles' has not.
        let after = before.addingTimeInterval(1_800)
        #expect(AccountDay(after, auckland).today == "2026-12-09")
        #expect(AccountDay(after, losAngeles).today == "2026-12-08")
        #expect(AccountDay(after, auckland) != AccountDay(before, auckland))
    }

    @Test("a planned day is today, not missed, by the account's day whatever the Mac's zone")
    func plannedDay() throws {
        let now = try #require(Dates.instant("2026-12-09T05:00:00Z")) // still 8 December in Los Angeles
        let day = PlannedDay(id: "pw", programId: "p", dayIndex: 0, label: "Lower", scheduledDate: "2026-12-08", skippedAt: nil, exerciseCount: 4)
        let calendar = PlanCalendar(days: [day], doneDayIds: [])
        #expect(PlanCalendarModel.rows(calendar, today: AccountDay(now, losAngeles).today).first?.state == .today)
        #expect(PlanCalendarModel.rows(calendar, today: AccountDay(now, auckland).today).first?.state == .notDone)
    }

    @Test("windows count calendar days across a clock change")
    func clockChange() throws {
        // 00:30 on 2 November in Los Angeles; clocks went back on the 1st.
        let now = try #require(Dates.instant("2026-11-02T08:30:00Z"))
        let day = AccountDay(now, losAngeles)
        #expect(day.today == "2026-11-02")
        #expect(day.adding(-1) == "2026-11-01")
        #expect(day.adding(-14) == "2026-10-19")
        #expect(day.adding(28) == "2026-11-30")
        // The day clocks go back has 25 hours: 86,400 seconds on from its
        // 00:30 is still the same day.
        let late = try #require(Dates.instant("2026-11-01T07:30:00Z"))
        #expect(Dates.localDate(late.addingTimeInterval(86_400), losAngeles) == "2026-11-01")
        #expect(AccountDay(late, losAngeles).adding(1) == "2026-11-02")
    }

    @Test("no answer or an unknown name is no zone, never the Mac's")
    func noZone() {
        func answer(_ s: String) -> Cached<String> { Cached(value: s, fetchedAt: Date(), stale: nil) }
        #expect(AccountDay.zone(nil) == nil)
        #expect(AccountDay.zone(answer("Not/AZone")) == nil)
        #expect(AccountDay.zone(answer("Europe/London"))?.identifier == "Europe/London")
    }
}
