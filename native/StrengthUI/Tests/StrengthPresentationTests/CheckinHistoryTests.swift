import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite("What a check-in gives back")
struct CheckinHistoryTests {
    static let utc = TimeZone(identifier: "UTC")!
    func row(_ id: String, _ day: String, _ time: String = "07:30", energy: Int? = nil, _ tags: String...) -> CheckinRow {
        CheckinRow(id: id, recordedAt: "\(day)T\(time):00.000Z", energy: energy, tags: tags)
    }
    func history(_ rows: CheckinRow..., phone: [CheckinRow] = []) -> CheckinHistory {
        CheckinHistory(server: rows, phone: phone, today: "2026-12-28", zone: Self.utc)
    }

    @Test("a tag said again in 7 days is counted, and an eighth day back is not")
    func tags() {
        let h = history(row("a", "2026-12-21", "07:30", "slept_badly"), row("b", "2026-12-22", "07:30", "slept_badly"),
                        row("c", "2026-12-26", "20:00", "slept_badly"), row("d", "2026-12-28", "07:30", "slept_badly"))
        #expect(h.line(for: "d", pain: nil, open: []) == "Third time you said “slept badly” in 7 days.")
    }

    @Test("a low energy is counted by days, and only against the same part of the day")
    func energy() {
        let h = history(row("a", "2026-12-25", energy: 2), row("b", "2026-12-25", "08:30", energy: 1), row("c", "2026-12-26", "18:00", energy: 1),
                        row("e", "2026-12-27", energy: 3), row("d", "2026-12-28", energy: 2))
        #expect(h.line(for: "d", pain: nil, open: []) == "Second morning at energy 1 or 2 in 7 days.")
        let alone = history(row("c", "2026-12-26", "18:00", energy: 1), row("d", "2026-12-28", energy: 2))
        #expect(alone.line(for: "d", pain: nil, open: []) == nil)
    }

    @Test("the most repeated thing is said")
    func most() {
        let h = history(row("a", "2026-12-26", energy: 1, "stressed"), row("b", "2026-12-26", "20:00", "stressed"), row("d", "2026-12-28", energy: 1, "stressed"))
        #expect(h.line(for: "d", pain: nil, open: []) == "Third time you said “stressed” in 7 days.")
    }

    @Test("then the count today, then an open injury, then nothing")
    func order() {
        let knee = TrackedPain(label: "left knee", openedOn: "2026-12-19", reports: 2)
        let hip = TrackedPain(label: "hip", openedOn: "2026-11-02", reports: 1)
        let two = history(row("a", "2026-12-28"), row("d", "2026-12-28", "12:00", energy: 4))
        #expect(two.line(for: "d", pain: nil, open: [knee]) == "Second check-in today.")
        let one = history(row("d", "2026-12-28", energy: 4))
        #expect(one.line(for: "d", pain: nil, open: [hip, knee]) == "Your left knee is still tracked, since Sat 19 Dec, and 1 more.")
        #expect(one.line(for: "d", pain: nil, open: [knee]) == "Your left knee is still tracked, since Sat 19 Dec.")
        #expect(one.line(for: "d", pain: nil, open: []) == nil)
        #expect(one.line(for: "missing", pain: nil, open: [knee]) == nil)
        #expect(one.line(for: "d", pain: knee, open: [knee]) == "Third check-in about your left knee since Sat 19 Dec.")
        let new = TrackedPain(label: "left knee", openedOn: "2026-12-28", reports: 0)
        #expect(one.line(for: "d", pain: new, open: []) == "Your left knee is tracked from today.")
    }

    @Test("this phone's copy and the server's are one check-in, and days are the account's")
    func merged() {
        let a = row("a", "2026-12-28", "06:00", energy: 3)
        #expect(history(a, phone: [a, row("b", "2026-12-28", "09:05", "great")]).todayLine == "Today: 06:00 energy 3 · 09:05 great")
        let ny = CheckinHistory(server: [row("a", "2026-12-28", "02:00")], phone: [], today: "2026-12-28", zone: TimeZone(identifier: "America/New_York")!)
        #expect(ny.todayLine == nil && ny.marks(gap: 0.1).first?.column == 12)
        #expect(ny.spoken == "Last 14 days: 1 check-in on 1 day.")
    }

    @Test("the strip holds 14 days, today last, early at the top, and marks do not cover each other")
    func strip() {
        let rows = [row("old", "2026-12-14"), row("first", "2026-12-15", "03:00"), row("x", "2026-12-28", "22:50"),
                    row("y", "2026-12-28", "22:55"), row("z", "2026-12-28", "23:30")]
        let marks = CheckinHistory(server: rows, phone: [], today: "2026-12-28", zone: Self.utc).marks(gap: 0.15)
        #expect(marks.map(\.id) == ["first", "x", "y", "z"])
        #expect(marks.first?.column == 0 && marks.first?.y == 0 && marks.last?.isToday == true && marks.last?.y == 1)
        #expect(marks[2].y - marks[1].y > 0.149 && marks[3].y - marks[2].y > 0.149)
        let many = CheckinHistory(server: (0..<20).map { row("m\($0)", "2026-12-28", "12:\(10 + $0)") }, phone: [], today: "2026-12-28", zone: Self.utc)
        #expect(many.marks(gap: 0.15).allSatisfy { (0...1).contains($0.y) } && many.marks(gap: 0.15).count == 20)
    }

    @Test("the made-up history falls in the demo's 14 days")
    func fixture() async throws {
        let today = "2026-12-28"
        let made = try #require(await FixtureReads(skiDay: today).checkins(ownerId: "x", since: CheckinHistory.since(today))).value
        #expect(CheckinHistory(server: made, phone: [], today: today, zone: Self.utc).marks(gap: 0.1).count == made.count && made.count == 10)
    }

    @Test("ordinals")
    func ordinals() {
        #expect([1, 10, 11, 12, 21, 22, 23, 111].map(CheckinHistory.nth) == ["First", "Tenth", "11th", "12th", "21st", "22nd", "23rd", "111th"])
    }
}
