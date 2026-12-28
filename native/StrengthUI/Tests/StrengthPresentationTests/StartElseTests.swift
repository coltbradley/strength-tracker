import Testing
@testable import StrengthPresentation

@Suite("Start something else")
struct StartElseTests {
    func day(_ id: String, _ date: String?, done: Bool = false, skipped: Bool = false, draft: Bool = false) -> StartElse.Day {
        StartElse.Day(id: id, title: "Day \(id)", date: date, isDone: done, isSkipped: skipped, isDraft: draft)
    }

    func labels(_ days: [StartElse.Day]) -> [String] { StartElse.days(days, today: "2026-12-30").map(\.label) }

    @Test("the week's days that are not done, by date, missed and skipped ones said as such")
    func offered() {
        #expect(labels([day("4", "2027-01-02"), day("2", "2026-12-29", skipped: true), day("1", "2026-12-28")])
            == ["Day 1, Mon 28 Dec, missed", "Day 2, Tue 29 Dec, skipped", "Day 4, Sat 2 Jan 2027"])
    }

    @Test("a done day, an empty draft and a day without a date are not offered")
    func left() {
        #expect(labels([day("1", "2026-12-28", done: true), day("2", "2026-12-29", draft: true), day("3", nil),
                        day("4", "2026-12-28", done: true, skipped: true)]).isEmpty)
    }

    @Test("today's workout has its own Start, unless it was skipped")
    func today() {
        #expect(labels([day("1", "2026-12-30")]).isEmpty)
        #expect(labels([day("1", "2026-12-30", skipped: true)]) == ["Day 1, today, skipped"])
    }
}
