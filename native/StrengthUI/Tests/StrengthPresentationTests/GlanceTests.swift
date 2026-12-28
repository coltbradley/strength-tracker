import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

// Made-up data only. Monday 28 December 2026.
private let squat = GlanceLift(name: "Barbell Squat", rows: [("1×8-15 @ 60 kg", true), ("3×3-5 @ 112.5 kg", false)])
private let more = ["Romanian Deadlift", "Face Pull", "Dumbbell Row"].map { GlanceLift(name: $0, rows: [("3×10", false)]) }

private func workout(_ id: String, _ title: String, _ state: GlanceWorkout.State = .planned, lifts: [GlanceLift] = [squat] + more) -> GlanceWorkout {
    GlanceWorkout(id: id, title: title, state: state, lifts: lifts)
}

private func snapshot(_ days: [GlanceDay], open: GlanceOpen? = nil, hasProgram: Bool = true, startsOn: Int = 1) -> GlanceSnapshot {
    GlanceSnapshot(owner: "a", savedAt: Date(timeIntervalSince1970: 1_798_444_800), from: "2026-12-28", through: "2027-01-10",
                   weekStartsOn: startsOn, hasProgram: hasProgram, days: days, open: open)
}

private let plain = snapshot([
    GlanceDay(day: "2026-12-28", lifting: [workout("w1", "Full Body")]),
    GlanceDay(day: "2026-12-29", runs: [GlanceRun(title: "Hill repeats", facts: "About 50 min")]),
    GlanceDay(day: "2026-12-30", lifting: [workout("w2", "Upper A")]),
])

@Suite("What a widget says")
struct GlanceFaceTests {
    @Test("today's workout, its first lifts in Today's words, and how many more")
    func today() {
        let f = GlanceFace.build(plain, on: "2026-12-28")
        #expect(f.eyebrow == "Today" && f.title == "Full Body" && f.sport == .lift && f.place == .today)
        #expect(f.shown(2).lifts.map(\.plan) == ["3×3-5 @ 112.5 kg", "3×10"], "its warm-up is left out")
        #expect(f.shown(2).more == "2 more" && f.shown(4).more == nil)
        #expect(f.spoken == "Today is Full Body. It starts with Barbell Squat, Romanian Deadlift and Face Pull.")
    }

    @Test("a lift with only warm-ups keeps them")
    func warmupsOnly() { #expect(GlanceLift(name: "Bike", rows: [("1×10", true)]).plan == "1×10") }

    @Test("the next day's words come from the plan, never yesterday's")
    func tomorrow() {
        let run = GlanceFace.build(plain, on: "2026-12-29")
        #expect(run.eyebrow == "Today · Run" && run.title == "Hill repeats" && run.sport == .run && run.detail == "About 50 min")
        #expect(GlanceFace.build(plain, on: "2026-12-30").title == "Upper A")
    }

    @Test("done only from a proven state, and it says where it is")
    func done() {
        var s = plain
        #expect(GlanceFace.build(s, on: "2026-12-28").eyebrow == "Today")
        s.session(nil, finished: ["w1"])
        let f = GlanceFace.build(s, on: "2026-12-28")
        #expect(f.eyebrow == "Done on this phone" && f.title == "Full Body" && f.word == "Done")
        #expect(f.detail == "Next: Hill repeats, Tue 29 Dec")
        s.days[0].lifting[0].state = .done
        s.session(nil, finished: ["w1"])
        #expect(GlanceFace.build(s, on: "2026-12-28").eyebrow == "Done", "the server's word is not taken back")
    }

    @Test("an open workout leads, on the day it was begun and no other")
    func open() {
        var s = plain
        s.session(GlanceOpen(title: "Full Body", day: "2026-12-28"), finished: [])
        #expect(GlanceFace.build(s, on: "2026-12-28").place == .session)
        #expect(GlanceFace.build(s, on: "2026-12-28").eyebrow == "In progress")
        #expect(GlanceFace.build(s, on: "2026-12-29").eyebrow == "Today · Run")
    }

    @Test("nothing today: the next day with something, by name")
    func next() {
        let s = snapshot([GlanceDay(day: "2026-12-28", lifting: [workout("s", "Skipped", .skipped), workout("d", "Draft", .draft, lifts: [])]),
                          GlanceDay(day: "2026-12-30", lifting: [workout("w2", "Upper A")])])
        let f = GlanceFace.build(s, on: "2026-12-28")
        #expect(f.eyebrow == "Next · Wed 30 Dec" && f.title == "Upper A" && f.word == "Wed" && f.inline == "Wed: Upper A")
        #expect(f.place == .program("2026-12-30"))
        #expect(GlanceFace.build(s, on: "2026-12-31").title == "Nothing planned")
        #expect(GlanceFace.build(s, on: "2026-12-31").detail == "Up to Sun 10 Jan")
        #expect(GlanceFace.build(snapshot([], hasProgram: false), on: "2026-12-28").title == "No program yet")
    }

    @Test("lifting and a run on one day: both are named, and a recorded run is not asked for again")
    func both() {
        var s = snapshot([GlanceDay(day: "2026-12-28", lifting: [workout("w1", "Full Body")], runs: [GlanceRun(title: "Easy", facts: nil)])])
        #expect(GlanceFace.build(s, on: "2026-12-28").also == "Also: Easy")
        s.session(nil, finished: ["w1"])
        #expect(GlanceFace.build(s, on: "2026-12-28").title == "Easy")
        #expect(GlanceFace.build(s, on: "2026-12-28").also == "Full Body: done on this phone")
        s.days[0].recorded = ["run"]
        #expect(GlanceFace.build(s, on: "2026-12-28").title == "Full Body")
        s.days[0].recorded = ["ski"]
        #expect(GlanceFace.build(s, on: "2026-12-28").title == "Easy", "a ski day is not the run")
    }

    @Test("a run the app would question sends you to the app, without saying why")
    func held() {
        let hold = PlanToday(runs: [PlanTodayRun(id: "r", title: "Hill repeats", facts: "About 50 min", steps: [], words: ["RPE 7"], source: "From Hollis",
                                                 planned: PlannedRun(id: "r", sourceLabel: "Hollis", content: RunContent(plannedOn: "2026-12-28", title: "Hill repeats")))],
                             unread: nil, source: nil, hold: PlanHold(sentence: "Hold running: left shin 4/10 today.", message: "m"), holdUnknown: nil)
        let s = snapshot([GlanceDay(day: "2026-12-28", runs: GlanceRun.today(hold))])
        #expect(GlanceFace.build(s, on: "2026-12-28").detail == "Open the app before this run.")
        let written = String(decoding: try! JSONEncoder().encode(s), as: UTF8.self)
        for word in ["shin", "RPE", "Hollis"] { #expect(!written.contains(word)) }
    }

    @Test("no file, or a day it does not know: open the app, and nothing about a day")
    func unknown() {
        for (s, day) in [(nil, "2026-12-28"), (plain, "2027-01-11"), (plain, "2026-12-27")] as [(GlanceSnapshot?, String)] {
            let f = GlanceFace.build(s, on: day)
            #expect(f.title == "Open the app" && f.week.isEmpty && f.place == .today)
        }
    }

    @Test("the week: filled is done, an outline is planned, and a day gone by is never called missed")
    func week() {
        var s = plain
        s.days[1].recorded = ["run"]
        let w = GlanceFace.build(s, on: "2026-12-31").week
        #expect(w.map(\.letter).joined() == "MTWTFSS" && w.map(\.id).first == "2026-12-28" && w[3].isToday)
        #expect(w[0].lifting == .planned && w[0].spoken == "Mon 28 Dec, lift planned")
        #expect(w[1].running == .done && w[1].spoken == "Tue 29 Dec, run done")
        #expect(w[4].lifting == nil && w[4].running == nil)
        let sunday = snapshot([], startsOn: 0)
        #expect(GlanceFace.build(sunday, on: "2027-01-02").week.first?.id == "2026-12-27")
        #expect(GlanceFace.build(sunday, on: "2027-01-03").week.first?.id == "2027-01-03")
    }

    @Test("long and odd names stay one line of at most 80 characters")
    func longNames() {
        let s = workout("w", "Upper\nA " + String(repeating: "long ", count: 40), lifts: [GlanceLift(name: String(repeating: "x", count: 200), rows: [("3×5", false)])])
        #expect(s.title.count == 80 && s.title.hasPrefix("Upper A long") && s.lifts[0].name.count == 80)
        #expect(workout("w", "Many", lifts: Array(repeating: squat, count: 9)).liftCount == 9)
        #expect(workout("w", "Many", lifts: Array(repeating: squat, count: 9)).lifts.count == GlanceWorkout.mostLifts)
    }
}

@Suite("When a widget changes")
struct GlanceTimelineTests {
    @Test("at each midnight where the phone is, also when the clocks change, until past what it knows")
    func midnights() throws {
        let zone = try #require(TimeZone(identifier: "America/Denver"))
        var s = plain
        s.from = "2026-10-31"
        s.through = "2026-11-02"
        let now = try #require(Dates.instant("2026-11-01T04:30:00Z")) // Saturday 22:30, the clocks go back that night
        let all = GlanceTimeline.moments(s, now: now, zone: zone)
        #expect(all.map { Dates.localDate($0, zone) } == ["2026-10-31", "2026-11-01", "2026-11-02", "2026-11-03"])
        #expect(all[2].timeIntervalSince(all[1]) == 25 * 3600)
        #expect(GlanceFace.build(s, on: Dates.localDate(all[3], zone)).title == "Open the app")
        #expect(GlanceTimeline.moments(nil, now: now, zone: zone) == [now])
        let late = try #require(Dates.instant("2026-12-01T00:00:00Z"))
        #expect(GlanceTimeline.moments(s, now: late, zone: zone) == [late])
    }

    @Test("the same instant is another day in another zone")
    func zones() throws {
        let at = try #require(Dates.instant("2026-12-29T02:00:00Z"))
        let denver = try #require(TimeZone(identifier: "America/Denver")), tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(GlanceFace.build(plain, on: Dates.localDate(at, denver)).title == "Full Body")
        #expect(GlanceFace.build(plain, on: Dates.localDate(at, tokyo)).title == "Hill repeats")
    }
}

@Suite("The snapshot's file")
struct GlanceFileTests {
    private let file = GlanceFile(directory: FileManager.default.temporaryDirectory.appendingPathComponent("glance-\(UUID().uuidString)"))

    @Test("written, read back, and gone after a sign-out")
    func roundTrip() throws {
        #expect(file.read() == nil)
        try file.delete()
        try file.write(plain)
        #expect(file.read() == plain)
        try file.delete()
        #expect(file.read() == nil && !FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test("another version, and a broken file, are not read")
    func versions() throws {
        try file.write(plain)
        let newer = String(decoding: try Data(contentsOf: file.url), as: UTF8.self).replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        #expect(newer.contains("\"version\":2"))
        try Data(newer.utf8).write(to: file.url)
        #expect(file.read() == nil)
        try Data("{".utf8).write(to: file.url)
        #expect(file.read() == nil)
    }

    @Test("only the time it was saved is no news")
    func news() {
        var later = plain
        later.savedAt += 60
        #expect(plain.says(sameAs: later) && plain != later)
        later.days.removeLast()
        #expect(!plain.says(sameAs: later))
    }
}

@Suite("Where a tap goes")
struct GlancePlaceTests {
    @Test("each place survives its address, and nothing else is one")
    func addresses() {
        for p in [GlancePlace.today, .session, .checkIn, .program("2026-12-30"), .runs, .skiSeason, .races, .body, .race("race-next"), .activity("0b1c-9")] { #expect(GlancePlace(p.url) == p) }
        for bad in ["set-glance://start", "set-glance://program/2026-13-40", "set-glance://race", "set-glance://activity/a%2Fb", "set-glance://activity/", "https://today", "file:///today"] {
            #expect(GlancePlace(URL(string: bad)!) == nil)
        }
    }

    @Test("a start asked from outside never begins a second session")
    func start() {
        let now = Date()
        func ask(_ age: TimeInterval = 1, open: Bool = false, orphan: Bool = false, checked: Bool = true, ready: [String] = ["w"]) -> GlanceStart {
            .decide(asked: now - age, now: now, hasOpen: open, hasOrphan: orphan, checked: checked, ready: ready)
        }
        #expect(ask() == .start("w"))
        #expect(ask(open: true) == .resume)
        #expect(ask(orphan: true) == .leave && ask(checked: false) == .leave)
        #expect(ask(ready: []) == .leave && ask(ready: ["a", "b"]) == .leave)
        #expect(ask(61) == .leave && ask(-5) == .leave && ask(61, open: true) == .leave)
    }
}

@Suite("The rest outside the app")
struct RestFaceTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func face(_ gone: TimeInterval, next: String? = "Barbell Squat, set 3", stale: Bool = false) -> RestFace {
        RestFace(startedAt: start, endsAt: start + 90, exerciseName: "Face Pull", next: next, plan: "3-5 @ 112.5 kg", now: start + gone, isStale: stale)
    }

    @Test("down to the end, then up from the last set")
    func clocks() {
        #expect(face(10).label == "Rest" && face(10).clock == start...(start + 90))
        #expect(face(90).label == "Rest over" && face(90).clock == start...(start + 3600))
        #expect(face(89.9, stale: true).isOver)
        #expect(RestFace(startedAt: start, endsAt: start - 5, exerciseName: "x", next: nil, plan: nil, now: start - 9, isStale: false).clock == start...start)
    }

    @Test("the next set in words, or the lift just done")
    func words() {
        #expect(face(1).title == "Barbell Squat, set 3" && face(1).detail == "3-5 @ 112.5 kg")
        #expect(face(1, next: nil).title == "Face Pull" && face(1, next: nil).detail == nil)
    }
}
