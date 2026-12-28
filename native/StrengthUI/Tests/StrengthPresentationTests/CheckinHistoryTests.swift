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
        #expect(ny.todayLine == nil && ny.dots.isEmpty)
        #expect(ny.spoken == "Last 14 days: 1 check-in on 1 day.")
    }

    @Test("the chart holds 14 days, today last, higher for more energy, and leaves out what was not given")
    func chart() {
        let rows = [row("old", "2026-12-14", energy: 5), row("first", "2026-12-15", "03:00", energy: 1), row("none", "2026-12-20", "09:00", "pain"),
                    row("noon", "2026-12-28", "14:00", energy: 3), row("night", "2026-12-28", "23:30", energy: 5)]
        let h = CheckinHistory(server: rows, phone: [], today: "2026-12-28", zone: Self.utc)
        #expect(h.dots.map(\.id) == ["first", "noon", "night"] && h.dots.map(\.y) == [0, 0.5, 1])
        // Each inside its own day's fourteenth, by the hour.
        let days = h.dots.map { $0.x * 14 }
        #expect(abs(days[0] - 0.2) < 1e-9 && abs(days[1] - 13.5) < 1e-9 && abs(days[2] - 13.8) < 1e-9)
        #expect(h.hasChart)
        #expect(h.spoken == "Last 14 days: 4 check-ins on 3 days. Energy out of 5, oldest first: 1, 3, 5. Today: 14:00 energy 3 · 23:30 energy 5.")
    }

    @Test("one energy alone is no chart")
    func alone() {
        #expect(!history(row("a", "2026-12-28", energy: 4), row("b", "2026-12-27")).hasChart)
        #expect(!history().hasChart)
    }

    @Test("the made-up history falls in the demo's 14 days")
    func fixture() async throws {
        let today = "2026-12-28"
        let made = try #require(await FixtureReads(skiDay: today).checkins(ownerId: "x", since: CheckinHistory.since(today))).value
        let h = CheckinHistory(server: made, phone: [], today: today, zone: Self.utc)
        #expect(h.dots.count == made.filter { $0.energy != nil }.count && h.hasChart && made.count == 10)
    }

    @Test("ordinals")
    func ordinals() {
        #expect([1, 10, 11, 12, 21, 22, 23, 111].map(CheckinHistory.nth) == ["First", "Tenth", "11th", "12th", "21st", "22nd", "23rd", "111th"])
    }
}
