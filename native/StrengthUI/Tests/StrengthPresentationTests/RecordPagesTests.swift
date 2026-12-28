import Foundation
import StrengthCore
import Testing

@testable import StrengthPresentation

// The lift's page, the past session and the list of sessions. Synthetic only.

private let zone = TimeZone(identifier: "UTC")!
private let today = "2026-12-28" // a Monday

private func at(_ day: String, _ time: String = "17:30:00") -> Date { Dates.instant("\(day)T\(time)Z")! }

private func set(_ id: String, _ session: String, _ day: String, _ kg: Double, _ reps: Int, type: SetType = .working, entry: String? = "total",
                 typed: Double? = nil, unit: String? = nil, seconds: Int? = nil, rpe: Double? = nil, unsaved: String? = nil, exercise: String = "squat") -> RecordSet {
    RecordSet(id: id, sessionId: session, exerciseId: exercise, at: at(day, "17:3\(id.suffix(1)):00"), type: type,
              set: WrittenSet(kg: kg, entry: entry, enteredLoad: typed, enteredUnit: unit, reps: reps, seconds: seconds), rpe: rpe, unsaved: unsaved)
}

@Suite("A lift's page") struct LiftPageTests {
    func page(_ f: LiftFacts, _ unit: LoadUnit = .kg) -> LiftPage { LiftPage.build(f, unit: unit, today: today, timeZone: zone) }

    func squat() -> LiftFacts {
        var f = LiftFacts()
        f.estimates = [LiftEstimate(sessionId: "c", at: at("2026-12-22"), kg: 128.3), LiftEstimate(sessionId: "b", at: at("2026-10-09"), kg: 131),
                       LiftEstimate(sessionId: "a", at: at("2026-07-10"), kg: 118), LiftEstimate(sessionId: "old", at: at("2025-12-01"), kg: 110)]
        f.best = f.estimates[1]
        f.goalKg = 137.5
        return f
    }

    @Test("the newest estimate leads, then the best with its day") func lead() {
        let p = page(squat())
        #expect(p.lead == .init(figure: "128.3 kg", label: "Estimated max · Tue 22 Dec", best: "Best 131 kg, Fri 9 Oct"))
        #expect(page(squat(), .lb).lead?.best == "Best 288.8 lb, Fri 9 Oct")
        var f = squat()
        f.best = LiftEstimate(sessionId: "x", at: at("2024-03-01"), kg: 140)
        #expect(page(f).lead?.best == "Best 140 kg, Fri 1 Mar 2024")
        f.best = LiftEstimate(sessionId: "c", at: at("2026-12-22"), kg: 140)
        f.estimates[0].kg = 140
        #expect(page(f).lead?.best == "Your best")
    }

    @Test("26 weeks of dots, the best marked, the goal inside the frame, never from zero") func chart() throws {
        let c = try #require(page(squat()).chart)
        #expect(c.points.map(\.id) == ["a", "b", "c"], "last year's session is off the chart")
        #expect(c.points.map(\.isBest) == [false, true, false])
        #expect(c.goal == 137.5 && c.goalLabel == "Goal 137.5 kg")
        #expect(c.values.lowerBound > 100 && c.values.upperBound > 137.5)
        #expect(c.days.count == 26 * 7 + 1)
        #expect(c.ticks.map(\.label) == ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        #expect(c.spoken == "Estimated max, kg. 3 sessions in the last 26 weeks, from 118 kg, Fri 10 Jul to 128.3 kg, Tue 22 Dec. Best 131 kg, Fri 9 Oct. Goal 137.5 kg.")
        #expect(c.nearest(0)?.id == "a" && c.nearest(1e9)?.id == "c")
        // An all-time best from before the chart marks nothing on it.
        var f = squat()
        f.best = LiftEstimate(sessionId: "x", at: at("2024-03-01"), kg: 140)
        #expect(page(f).chart?.points.contains(where: \.isBest) == false)
        f.estimates = [f.estimates[0]]
        #expect(page(f).chart == nil && page(f).lead != nil)
    }

    @Test("with no estimate, the most reps at the load used most") func measured() throws {
        func b(_ kg: Double, _ n: Int, _ s: String, _ day: String) -> LiftBest {
            LiftBest(kind: "rep_capacity", kg: kg, isSeconds: false, sessionId: s, at: at(day), value: n)
        }
        var f = LiftFacts()
        f.points = [b(0, 12, "a", "2026-12-01"), b(0, 15, "b", "2026-12-08"), b(0, 14, "c", "2026-12-15"), b(10, 9, "d", "2026-12-22")]
        f.records = [b(10, 9, "d", "2026-12-22"), b(0, 15, "b", "2026-12-08")]
        let p = page(f), c = try #require(p.chart)
        #expect(p.lead == .init(figure: "14 reps", label: "Most reps in one set · Bodyweight · Tue 15 Dec", best: "Best 15 reps, Tue 8 Dec"))
        #expect(c.points.map(\.value) == [12, 15, 14] && c.title == "Most reps in one set · Bodyweight" && c.goal == nil)
        #expect(p.records.map(\.set) == ["10 kg × 9", "Bodyweight × 15"])

        var hold = LiftFacts()
        hold.points = [LiftBest(kind: "hold_time", kg: 0, isSeconds: true, sessionId: "a", at: at("2026-12-15"), value: 45)]
        hold.records = hold.points
        #expect(page(hold).lead?.figure == "45 s" && page(hold).lead?.best == "Your best at this load" && page(hold).chart == nil)
        #expect(page(hold).records.map(\.set) == ["45 s"])
        #expect(page(LiftFacts()) == LiftPage(lead: nil, chart: nil, sessions: [], weeks: nil, records: [], allRecords: []))
    }

    @Test("a record a heavier set has matched is only in the full list") func records() {
        func b(_ kg: Double, _ n: Int) -> LiftBest { LiftBest(kind: "rep_capacity", kg: kg, isSeconds: false, sessionId: "\(kg)", at: at("2026-12-15"), value: n) }
        var f = squat()
        f.records = [b(100, 5), b(120, 3), b(110, 5), b(102.06, 8), b(60, 8)]
        #expect(page(f).records.map(\.set) == ["120 kg × 3", "110 kg × 5", "102.1 kg × 8"])
        #expect(page(f).allRecords.map(\.set) == ["120 kg × 3", "110 kg × 5", "102.1 kg × 8", "100 kg × 5", "60 kg × 8"])
    }

    @Test("a load typed by the hand reads that way, and an unknown one says it is the total") func byTheHand() {
        var f = LiftFacts()
        f.sets = [set("1", "a", "2026-12-15", 58.97, 12, entry: "per_side", typed: 65, unit: "lb")]
        f.records = [58.97, 70].map { LiftBest(kind: "rep_capacity", kg: $0, isSeconds: false, sessionId: "a", at: at("2026-12-15"), value: 12) }
        #expect(page(f, .lb).allRecords.map(\.set) == ["154.3 lb × 12 (total load)", "65 lb each × 12"])
    }

    @Test("sessions newest first, warm-ups left out, the cut-off one dropped") func sessions() {
        var f = LiftFacts()
        f.sets = [set("3", "b", "2026-12-22", 110, 4), set("2", "b", "2026-12-22", 110, 5), set("1", "b", "2026-12-22", 60, 8, type: .warmup),
                  set("1", "a", "2025-12-15", 100, 5)]
        #expect(page(f).sessions == [.init(id: "b", day: "Tue 22 Dec", sets: "110 kg × 5, 4"), .init(id: "a", day: "Mon 15 Dec 2025", sets: "100 kg × 5")])
        f.hasOlderSets = true
        #expect(page(f).sessions.map(\.id) == ["b"])
    }

    @Test("twelve weeks of sets, a week with none is a zero") func weeks() throws {
        var f = LiftFacts()
        f.weeks = ["2026-12-21": 9, "2026-12-28": 1, "2026-01-05": 40]
        let w = try #require(page(f).weeks)
        #expect(w.bars.count == 12 && w.bars.suffix(3).map(\.sets) == [0, 9, 1] && w.headline == "1 set this week")
        #expect(LiftPage.firstWeek(today: today) == Dates.day(fromNumber: w.bars[0].id))
        f.weeks = ["2026-01-05": 40]
        #expect(page(f).weeks == nil)
    }
}

@Suite("A past session") struct SessionPageTests {
    @Test("the line and the name") func header() {
        let start = at("2026-12-22"), end = at("2026-12-22", "18:40:59")
        #expect(SessionPage.line(day: "2026-12-22", started: start, ended: end, sets: 18, rpe: 7, today: today) == "Tue 22 Dec · 1 h 10 min · 18 sets · RPE 7")
        #expect(SessionPage.line(day: "2026-12-22", started: start, ended: end, sets: 13, warmups: 1, rpe: nil, today: today)
            == "Tue 22 Dec · 1 h 10 min · 12 sets + 1 warm-up", "as the finish said it")
        #expect(SessionPage.line(day: "2025-12-22", started: start, ended: nil, sets: 1, rpe: nil, today: today) == "Mon 22 Dec 2025 · open · 1 set")
        #expect(SessionPage.line(day: "2026-12-22", started: start, ended: end, sets: nil, rpe: 6.5, today: today) == "Tue 22 Dec · 1 h 10 min · RPE 6.5")
        #expect(SessionPage.title(session: "s", label: "Upper A", lifts: ["Row"]) == "Upper A")
        #expect(SessionPage.title(session: "s", label: nil, lifts: ["Row", "Press", "Curl"]) == "Row, Press" && SessionPage.title(session: "s", label: "", lifts: []) == "Session")
    }

    @Test("sets together by kind, ratings only where given, a mark only for what is not saved") func lifts() throws {
        let sets = [set("1", "a", "2026-12-22", 60, 8, type: .warmup), set("2", "a", "2026-12-22", 110, 5, rpe: 8), set("3", "a", "2026-12-22", 110, 4, unsaved: "On this phone"),
                    set("4", "a", "2026-12-22", 0, 12, exercise: "dip"), set("5", "a", "2026-12-22", 90, 8, type: .backoff)]
        let p = SessionPage.build(sets: sets, notes: ["3": "Knee fine", "2": ""], planned: [], unit: .kg)
        #expect(p.lifts.map(\.id) == ["squat", "dip"])
        let squat = try #require(p.lifts.first)
        #expect(squat.lines.map(\.label) == ["Warm-up", nil, "Back-off"])
        #expect(squat.lines.map(\.words) == ["60 kg × 8", "110 kg × 5, 4", "90 kg × 8"])
        #expect(squat.sets.map(\.words) == ["Warm-up 1 · 60 kg × 8", "Set 1 · 110 kg × 5 · RPE 8", "Set 2 · 110 kg × 4", "Set 3 · 90 kg × 8 · back-off"])
        #expect(squat.sets.map(\.id) == ["1", "2", "3", "5"])
        #expect(squat.lines.map(\.rpe) == [nil, "RPE 8 · 1 set not rated", nil])
        #expect(squat.notes == [.init(id: "3", set: "110 kg × 4", text: "Knee fine")])
        #expect(squat.unsaved == ["1 set: On this phone"] && p.lifts[1].unsaved.isEmpty && squat.planned == nil)
    }

    @Test("what was planned, in words") func planned() {
        func p(_ sets: Int?, _ low: Int, _ high: Int, _ kg: Double? = nil, tracking: String = "reps", entry: String? = "total", unclear: Bool = false) -> AskedLift {
            AskedLift(id: "p", exerciseId: "squat", sets: sets, repsMin: low, repsMax: high, tracking: tracking,
                        load: kg.map { WrittenSet(kg: $0, entry: entry, reps: 0) }, isLoadUnclear: unclear)
        }
        #expect(SessionPage.plan([p(3, 3, 5, 112.5)], .kg) == "Planned 3 × 3–5 at 112.5 kg")
        #expect(SessionPage.plan([p(1, 3, 3, 120), p(2, 5, 5, 60, entry: "per_side")], .kg) == "Planned 1 × 3 at 120 kg · 2 × 5 at 30 kg each")
        #expect(SessionPage.plan([p(3, 10, 12, 60, entry: nil, unclear: true)], .kg) == "Planned 3 × 10–12")
        #expect(SessionPage.plan([p(2, 0, 0, tracking: "time"), p(1, 0, 0, tracking: "done")], .kg) == "Planned 2 sets, timed · 1 set")
        #expect(SessionPage.plan([p(nil, 8, 8)], .kg) == "Planned 8 reps" && SessionPage.plan([], .kg) == nil)
    }
}

@Suite("Past sessions by week") struct PastWeekTests {
    @Test("weeks start on Monday on the lifter's own calendar") func weeks() {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        func s(_ id: String, _ at: Date, _ label: String? = nil) -> PastSession {
            PastSession(id: id, started: at, ended: at.addingTimeInterval(4200), label: label, lifts: ["Row", "Press"], sets: 18)
        }
        // 05:00 UTC on Monday is still Sunday evening in Los Angeles.
        let weeks = PastWeek.list([s("now", at("2026-12-28", "20:00:00"), "Upper A"), s("sunday", at("2026-12-28", "05:00:00")),
                                   s("older", at("2026-12-08", "20:00:00")), s("year", at("2025-12-08", "20:00:00"))], today: today, timeZone: zone)
        #expect(weeks.map(\.title) == ["This week", "Last week", "Week of Mon 7 Dec", "Week of Mon 8 Dec 2025"])
        #expect(weeks[0].rows[0].title == "Upper A" && weeks[1].rows[0].title == "Row, Press")
        #expect(weeks[1].rows[0].line(today: today) == "Sun 27 Dec · 1 h 10 min · 18 sets")
    }

    @Test("a week starts on the day the account's does") func weekStart() {
        let zone = TimeZone(identifier: "UTC")!
        let all = ["2026-12-28", "2026-12-27", "2026-12-26", "2026-12-20"].map {
            PastSession(id: $0, started: at($0, "12:00:00"), ended: nil, label: nil, lifts: [], sets: nil)
        }
        func ids(_ startsOn: Int) -> [[String]] { PastWeek.list(all, today: "2026-12-28", timeZone: zone, startsOn: startsOn).map { $0.rows.map(\.id) } }
        #expect(ids(0) == [["2026-12-28", "2026-12-27"], ["2026-12-26", "2026-12-20"]])
        #expect(ids(1) == [["2026-12-28"], ["2026-12-27", "2026-12-26"], ["2026-12-20"]])
        #expect(ids(6) == [["2026-12-28", "2026-12-27", "2026-12-26"], ["2026-12-20"]])
        #expect(PastWeek.list(all, today: "2026-12-28", timeZone: zone, startsOn: 0).map(\.title) == ["This week", "Last week"])
        #expect((-10...10).allSatisfy { d in (0...6).allSatisfy { s in (0...6).contains(d - PastWeek.start(d, s)) } })
    }
}
