import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

// Made-up data only.
private func lift(_ date: String, _ title: String = "Lower A", done: Bool = false, skipped: Bool = false, draft: Bool = false) -> ProgramMonth.Lift {
    .init(date: date, title: title, work: .init(isDone: done, isSkipped: skipped, isDraft: draft))
}

private func run(_ date: String, _ title: String = "Easy", labels: [String] = [], position: Int = 0) -> PlannedRun {
    PlannedRun(id: "r-\(date)-\(position)", sourceLabel: "Hollis Running", position: position, content: RunContent(plannedOn: date, title: title, sourceLabels: labels))
}

private func phase(_ id: String, _ name: String, _ from: String, _ to: String, position: Int = 0, modality: String = "strength") -> PlanPhase {
    PlanPhase(id: id, position: position, name: name, kind: nil, modality: modality, startsOn: from, endsOn: to, focus: nil, sessionsPerWeek: nil)
}

private func facts(_ day: String = "2026-12-28", startsOn: Int = 1, today: String = "2026-12-16", lifts: [ProgramMonth.Lift] = [],
                   read: ClosedRange<String>? = "2026-11-01"..."2027-02-01") -> ProgramMonth.Facts {
    .init(day: day, startsOn: startsOn, today: today, lifts: lifts, read: read)
}

private func day(_ id: String, _ f: ProgramMonth.Facts) throws -> ProgramMonth.Day {
    try #require(ProgramMonth.build(f).weeks.flatMap(\.days).first { $0.id == id })
}

@Suite("The month Program shows")
struct ProgramMonthTests {
    @Test("a month is whole weeks from the chosen start, across the year's end")
    func edges() {
        let monday = ProgramMonth.dates("2026-12-28", startsOn: 1)
        #expect(monday.first == "2026-11-30" && monday.last == "2027-01-03" && monday.count == 35)
        let sunday = ProgramMonth.dates("2026-12-01", startsOn: 0)
        #expect(sunday.first == "2026-11-29" && sunday.last == "2027-01-02" && sunday.count == 35)
        // Four weeks and no neighbour; and six.
        #expect(ProgramMonth.dates("2027-02-14", startsOn: 1) == (0..<28).map { Dates.day(fromNumber: Dates.dayNumber("2027-02-01")! + $0) })
        #expect(ProgramMonth.dates("2027-08-31", startsOn: 1).count == 42)
        #expect(ProgramMonth.dates("soon", startsOn: 1).isEmpty)
    }

    @Test("every month from every start holds all its days once, where the clocks change too", arguments: 0..<7)
    func whole(startsOn: Int) throws {
        for away in 0..<26 {
            let first = try #require(ProgramMonth.first(ofMonth: away, from: "2026-01-31"))
            let next = try #require(ProgramMonth.first(ofMonth: 1, from: first))
            let dates = ProgramMonth.dates(first, startsOn: startsOn)
            #expect(dates.count % 7 == 0 && (28...42).contains(dates.count) && Set(dates).count == dates.count)
            #expect(dates.filter { ProgramMonth.isSame($0, first) }.count == Dates.dayNumber(next)! - Dates.dayNumber(first)!)
            #expect(ProgramWeek.dates(first, startsOn: startsOn) == Array(dates.prefix(7)))
        }
    }

    @Test("months are counted over a year's end, and named")
    func months() {
        #expect(ProgramMonth.first(ofMonth: 1, from: "2026-12-31") == "2027-01-01")
        #expect(ProgramMonth.first(ofMonth: -1, from: "2027-01-31") == "2026-12-01")
        #expect(ProgramMonth.first(ofMonth: -13, from: "2027-01-31") == "2025-12-01")
        #expect(ProgramMonth.name("2026-12-28") == "December 2026")
        #expect(ProgramMonth.build(facts(startsOn: 6)).weekdays.first == "Sat")
        #expect(!ProgramMonth.isSame("2026-12-28", "2025-12-28"))
    }

    @Test("a day's lifting has the week's own states and words")
    func states() throws {
        let f = facts(lifts: [lift("2026-12-14", done: true), lift("2026-12-15"), lift("2026-12-16"), lift("2026-12-17", draft: true),
                              lift("2026-12-08", draft: true), lift("2026-12-09", skipped: true)])
        func state(_ d: String) throws -> ProgramMonth.State? { try day(d, f).marks.first?.state }
        #expect(try state("2026-12-14") == .done && state("2026-12-15") == .missed && state("2026-12-16") == .planned)
        // An empty day is a draft, before today and after it.
        #expect(try state("2026-12-17") == .draft && state("2026-12-08") == .draft && state("2026-12-09") == .skipped)
        #expect(try state("2026-12-18") == nil)
        #expect(try day("2026-12-15", f).spoken == "Tue 15 Dec, Lower A missed")
        #expect(try day("2026-12-16", f).spoken == "Wed 16 Dec, today, Lower A planned")
        #expect(try day("2026-12-08", f).spoken == "Tue 8 Dec, Lower A, a draft")
        #expect(try day("2026-12-18", f).spoken == "Fri 18 Dec, nothing planned")
    }

    @Test("a day that was not read is never called free")
    func unread() throws {
        let f = facts(lifts: [lift("2026-12-15")], read: "2026-12-14"..."2026-12-20")
        #expect(try day("2026-12-21", f).spoken == "Mon 21 Dec, Lifting not read yet")
        #expect(try day("2026-12-18", f).spoken.hasSuffix("nothing planned"))
        #expect(try day("2026-12-15", facts(read: nil)).spoken.hasSuffix("Lifting not read yet"))
    }

    @Test("a day that was moved is on its new date alone")
    func moved() throws {
        let moved = lift("2027-01-02")
        let f = facts(lifts: [moved])
        #expect(ProgramMonth.build(f).weeks.flatMap(\.days).filter { !$0.marks.isEmpty }.map(\.id) == ["2027-01-02"])
        // The same day, from the month before and from its own.
        #expect(try !day("2027-01-02", f).isInMonth)
        var january = f
        january.day = "2027-01-15"
        #expect(try day("2027-01-02", january).isInMonth)
        #expect(try day("2027-01-02", january).marks == day("2027-01-02", f).marks)
    }

    @Test("lifting, a run and a ski day on one day are three marks and one sentence")
    func together() throws {
        var f = facts(lifts: [lift("2026-12-12", done: true), lift("2026-12-12", "Upper B")])
        f.runs = [run("2026-12-12")]
        f.done = ["2026-12-12": [DoneActivity(id: "a", title: "Ski day", symbol: "figure.skiing.downhill", word: "Ski", spoken: "ski done"),
                                 DoneActivity(id: "b", title: "Second half", symbol: "figure.skiing.downhill", word: "Ski", spoken: "ski done")]]
        let d = try day("2026-12-12", f)
        #expect(d.marks.map(\.kind) == [.lift, .run, .other] && d.marks.map(\.state) == [.done, .past, .done])
        #expect(d.words == ["Lower A done", "Upper B missed", "Run planned: Easy", "Ski day done", "Ski done: Second half"])
        #expect(d.spoken == "Sat 12 Dec, " + d.words.joined(separator: ", "))
    }

    @Test("a run that was done stands for the planned one, and one that was not is never missed")
    func runs() throws {
        var f = facts()
        f.runs = [run("2026-12-14"), run("2026-12-15"), run("2026-12-16"), run("2026-12-20", "Long run", labels: ["long"])]
        f.done = ["2026-12-14": [DoneActivity(id: "a", title: "Run", symbol: "figure.run", word: "Run", spoken: "run done")]]
        f.unread = ["2026-12-19"]
        #expect(try day("2026-12-14", f).marks.map(\.state) == [.done])
        #expect(try day("2026-12-14", f).words == ["Run planned: Easy", "Run done"])
        #expect(try day("2026-12-15", f).marks.map(\.state) == [.past] && day("2026-12-16", f).marks.map(\.state) == [.planned])
        #expect(try day("2026-12-19", f).marks.map(\.state) == [.unread])
        #expect(ProgramMonth.build(f).weeks.flatMap(\.days).allSatisfy { !$0.spoken.contains("missed") })
    }

    @Test("a race stands out, whoever named it")
    func races() throws {
        var f = facts()
        f.races = [RaceDay(id: "e", name: "Ridge Loop 25 km", eventOn: "2026-12-27")]
        f.runs = [run("2026-12-20", "Turkey trot", labels: ["race"])]
        #expect(try day("2026-12-27", f).isRace && day("2026-12-20", f).isRace && !day("2026-12-21", f).isRace)
        #expect(try day("2026-12-27", f).spoken == "Sun 27 Dec, Race: Ridge Loop 25 km")
        #expect(try day("2026-12-20", f).words == ["Race planned: Turkey trot"])
    }

    @Test("a block is named where it starts and in the first week")
    func blocks() {
        var f = facts()
        f.phases = [phase("a", "Volume", "2026-11-02", "2026-12-13"), phase("b", "Peak", "2026-12-14", "2027-01-10", position: 1),
                    phase("c", "Base", "2026-12-23", "2027-03-01", position: 2, modality: "running"), phase("d", "Later", "2027-01-11", "2027-02-01", position: 3)]
        #expect(ProgramMonth.build(f).weeks.map(\.block) == ["Volume", nil, "Peak", "Base from 23 Dec", nil])
        f.day = "2027-01-01"
        #expect(ProgramMonth.build(f).weeks.map(\.block) == ["Peak · Base", nil, "Later", nil, nil])
    }

    @Test("lifting done beside the plan is on its own day, once")
    func beside() throws {
        func s(_ id: String, _ at: String, _ planned: String? = nil, ended: Bool = true, sets: Int? = 18) throws -> (session: PastSession, plannedId: String?) {
            let start = try #require(Dates.instant(at))
            return (PastSession(id: id, started: start, ended: ended ? start.addingTimeInterval(4200) : nil, label: nil, lifts: ["Row", "Press"], sets: sets), planned)
        }
        let all = try [s("evening", "2026-12-11T05:30:00Z"), s("free", "2026-12-12T18:00:00Z"), s("open", "2026-12-13T18:00:00Z", ended: false),
                       s("empty", "2026-12-14T18:00:00Z", sets: 0), s("unknown", "2026-12-14T19:00:00Z", sets: nil),
                       s("late", "2026-12-15T18:00:00Z", "pw-9"), s("other", "2026-12-15T20:00:00Z", "pw-gone")]
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let days = DoneLifting.byDay(all, isWhole: true, timeZone: zone)
        #expect(days.mapValues { $0.map(\.id) } == ["2026-12-10": ["evening"], "2026-12-12": ["free"], "2026-12-15": ["late", "other"]])
        #expect(days["2026-12-12"]?.first?.facts == "1 h 10 min · 18 sets" && days["2026-12-12"]?.first?.spoken == "Lifting done: Row, Press")
        // Its sets may be among those too old to have been read: not taken for an empty one.
        #expect(DoneLifting.byDay(all, isWhole: false, timeZone: zone)["2026-12-14"]?.map(\.id) == ["unknown"])

        let shown = ProgramMonth.dates("2026-12-16", startsOn: 1)
        func ids(_ planned: Set<String>?, _ on: [String]? = nil) -> Set<String> {
            Set(DoneLifting.besidePlan(days, on: on ?? shown, planned: planned).values.joined().map(\.id))
        }
        // The day pw-9 shows its own; until the plan was read nobody knows which do.
        #expect(ids(["pw-9"]) == ["evening", "free", "other"] && ids(nil) == ["evening", "free"] && ids([], ["2026-12-12"]) == ["free"])

        let beside = DoneLifting.besidePlan(days, on: shown, planned: ["pw-9"])
        #expect(DoneLifting.summary("5 done", beside) { ProgramMonth.isSame($0, "2026-12-01") } == "5 done · 2 unplanned")
        #expect(DoneLifting.summary("", beside) { $0 == "2026-12-12" } == "1 unplanned" && DoneLifting.summary("5 done", beside) { _ in false } == "5 done")

        var f = facts(lifts: [lift("2026-12-10"), lift("2026-12-15", done: true)])
        f.lifted = beside
        #expect(try day("2026-12-12", f).marks.map(\.state) == [.done])
        #expect(try day("2026-12-12", f).spoken == "Sat 12 Dec, Lifting done: Row, Press")
        // A planned day that was not done stays so beside it; a done one is not marked twice.
        #expect(try day("2026-12-10", f).marks.map(\.state) == [.missed, .done] && Set(try day("2026-12-10", f).marks.map(\.id)).count == 2)
        #expect(try day("2026-12-15", f).marks.map(\.state) == [.done] && (try day("2026-12-15", f).words.count) == 2)
    }

    @Test("what was recorded belongs to the account's own day")
    func zones() throws {
        let late = Activity(id: "a", sport: "run", startedAt: "2027-01-01T04:30:00+00:00")
        for (zone, date) in [("America/Los_Angeles", "2026-12-31"), ("Pacific/Auckland", "2027-01-01")] {
            var f = facts()
            f.done = DoneActivities.byDay(ActivityPage(activities: [late], copies: [], weeks: []), timeZone: try #require(TimeZone(identifier: zone)))
            #expect(ProgramMonth.build(f).weeks.flatMap(\.days).filter { !$0.marks.isEmpty }.map(\.id) == [date])
        }
    }
}
