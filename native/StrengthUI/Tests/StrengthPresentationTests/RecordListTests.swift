import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

private let zone = TimeZone(identifier: "America/Los_Angeles")!
/// A Monday.
private let today = "2026-12-28"
private func at(_ s: String) -> Date { Dates.instant(s.contains("T") ? s : s + "T20:00:00Z")! }

private func session(_ id: String, _ when: String, _ label: String? = nil, lifts: [String] = ["Barbell Squat"], sets: Int? = 18, open: Bool = false,
                     unsent: Bool = false) -> PastSession {
    PastSession(id: id, started: at(when), ended: open ? nil : at(when).addingTimeInterval(4_200), label: label, lifts: lifts,
                liftSets: Dictionary(uniqueKeysWithValues: lifts.map { ($0.lowercased(), 3) }), sets: sets, isUnsent: unsent)
}

private func activity(_ id: String, _ sport: String, _ when: String, name: String? = nil, moving: Double? = 3_000, metres: Double? = 10_000,
                      up: Double? = nil, down: Double? = nil, ski: SkiTotals? = nil) -> Activity {
    Activity(id: id, sport: sport, name: name, startedAt: when.contains("T") ? when : when + "T16:00:00+00:00", elapsedS: moving.map { $0 + 300 }, movingS: moving,
             distanceM: metres, ascentM: up, descentM: down, ski: ski)
}

private func list(_ sessions: [PastSession], _ activities: [Activity], strength: RecordList.Reach = .back(nil), endurance: RecordList.Reach = .back(nil),
                  startsOn: Int = 1, zone: TimeZone = zone) -> RecordList {
    RecordList.build(sessions: sessions, strength: strength, activities: activities, endurance: endurance, today: today, timeZone: zone, startsOn: startsOn)
}

private extension RecordList {
    func weeks(_ choice: RecordChoice = RecordChoice(), _ search: String = "") -> [Week] { shown(choice, search: search, timeZone: zone).weeks }
    func ids(_ choice: RecordChoice = RecordChoice(), _ search: String = "") -> [String] { weeks(choice, search).flatMap { $0.entries.map(\.source) } }
}

private func pick(_ change: (inout RecordChoice) -> Void) -> RecordChoice {
    var c = RecordChoice()
    change(&c)
    return c
}

@Suite("The record as one list") struct RecordListTests {
    let sessions = [session("upper", "2026-12-28", "Upper A", lifts: ["Bench Press", "Row"]), session("lower", "2026-12-26", "Lower A", lifts: ["Barbell Squat", "Romanian Deadlift"]),
                    session("free", "2026-12-15", lifts: ["Barbell Squat", "Row", "Curl"]), session("old", "2025-06-02", "Upper A", lifts: ["Bench Press"])]
    let activities = [
        activity("trail", "trail_run", "2026-12-27", name: "Long trail run", moving: 9_100, metres: 24_600, up: 1_330),
        activity("road", "run", "2026-12-23", name: "Morning", up: 40), activity("track", "track", "2026-12-22"),
        activity("ski", "ski", "2026-12-20", metres: 40_000, ski: SkiTotals(activityId: "ski", descentM: 2_280, runs: 6, lifts: 5, climbs: 0)),
        activity("hike", "hike", "2026-12-19", up: 410), activity("bike", "bike", "2026-12-18", name: "Commute"),
        activity("copy", "strength", "2026-12-28"),
    ]
    var everything: RecordList { list(sessions, activities) }

    @Test("both sides together, newest first, by week; the watch's copy of a session is left out") func all() {
        let weeks = everything.weeks()
        #expect(weeks.map(\.title) == ["This week", "Last week", "Week of Mon 14 Dec", "Week of Mon 2 Jun 2025"])
        #expect(weeks.map { $0.entries.map(\.source) } == [["upper"], ["trail", "lower", "road", "track"], ["ski", "hike", "bike", "free"], ["old"]])
        #expect(weeks[1].entries[0].id == "activity:trail" && weeks[1].entries[1].id == "session:lower")
    }

    @Test("each filter alone, and a side drops what was chosen of the other") func filters() {
        let l = everything
        #expect(l.ids(pick { $0.show(.strength) }) == ["upper", "lower", "free", "old"])
        #expect(l.ids(pick { $0.show(.endurance) }) == ["trail", "road", "track", "ski", "hike", "bike"])
        #expect(l.ids(pick { $0.choose(.runs) }) == ["trail", "road", "track"] && l.ids(pick { $0.choose(.ski) }) == ["ski"])
        #expect(l.ids(pick { $0.choose(.foot) }) == ["hike"] && l.ids(pick { $0.choose(.other) }) == ["bike"])
        #expect(l.ids(pick { $0.choose(.trail) }) == ["trail"] && l.ids(pick { $0.choose(.track) }) == ["track"])
        #expect(l.ids(pick { $0.choose(.init(id: "barbell squat", name: "Barbell Squat")) }) == ["lower", "free"])
        #expect(l.ids(pick { $0.choose(workout: "Upper A") }) == ["upper", "old"])

        var c = pick { $0.choose(.track) }
        c.span = .thisMonth
        #expect(c.chips(today: today).map(\.title) == ["Runs", "Track", "This month"])
        c.remove(.kind)
        #expect(c.chips(today: today).map(\.title) == ["This month"] && c.side == .endurance, "a track without its runs is nothing")
        c.show(.strength)
        #expect(c.chips(today: today).map(\.part) == [.span], "the time holds for both sides")
        c.choose(.ski)
        c.clear()
        #expect(!c.isNarrowed && c.side == .endurance && c.chips(today: today).isEmpty)
    }

    @Test("a stretch of time is of the account's days") func span() {
        let l = everything
        func ids(_ s: RecordChoice.Span) -> [String] { l.ids(pick { $0.span = s }) }
        #expect(ids(.year(2025)) == ["old"] && ids(.year(2024)).isEmpty && ids(.year(2026)).count == 9 && ids(.thisMonth).count == 9)
        let edges = list([session("in", "2026-09-28T07:30:00Z"), session("out", "2026-09-28T06:30:00Z"), session("newYear", "2026-01-01T07:30:00Z")], [])
        #expect(edges.ids(pick { $0.span = .lastThreeMonths }) == ["in"], "half past eleven the evening before is a day too early")
        #expect(edges.ids(pick { $0.span = .year(2025) }) == ["newYear"], "still New Year's Eve in Los Angeles")
        func from(_ day: String, _ s: RecordChoice.Span) -> String { Dates.day(fromNumber: s.days(today: Dates.dayNumber(day)!).lowerBound) }
        #expect(from("2026-05-31", .lastThreeMonths) == "2026-02-28" && from("2026-01-15", .lastThreeMonths) == "2025-10-15" && from("2026-03-01", .lastThreeMonths) == "2025-12-01")
        #expect(from("2026-03-31", .thisMonth) == "2026-03-01")
        #expect(RecordChoice.Span.year(2026).title(today: today) == "This year" && RecordChoice.Span.year(2025).title(today: today) == "2025")
    }

    @Test("a search goes through everything, by name, lift, kind or day, and with the filters") func search() {
        let l = everything
        #expect(l.ids(.init(), "squat") == ["lower", "free"] && l.ids(.init(), "BENCH upper") == ["upper", "old"])
        #expect(l.ids(.init(), "trail") == ["trail"] && l.ids(.init(), "hike") == ["hike"] && l.ids(.init(), "ski") == ["ski"])
        #expect(l.ids(.init(), "27 dec") == ["trail"] && l.ids(.init(), "sunday") == ["trail", "ski"] && l.ids(.init(), "june 2025") == ["old"])
        #expect(l.ids(pick { $0.show(.endurance) }, "squat").isEmpty && l.ids(pick { $0.span = .year(2025) }, "upper") == ["old"])
        #expect(l.ids(.init(), "quat").isEmpty && l.ids(.init(), " · ").count == 10, "nothing asked for is no search")
    }

    // MARK: Pages

    @Test("the list stops where the shorter side does, and that week has no sums") func edge() {
        // Runs are read back to Sunday 20 December; workouts all the way.
        let l = list(sessions, Array(activities.prefix(4)), endurance: .back(at("2026-12-20T16:00:00Z")))
        let shown = l.shown(.init(), timeZone: zone)
        #expect(shown.weeks.flatMap { $0.entries.map(\.source) } == ["upper", "trail", "lower", "road", "track", "ski"], "no workout stands alone below it")
        #expect(shown.weeks.map { $0.sums != nil } == [true, true, false], "the week of the edge is not whole")
        #expect(shown.weeks[2].spoken == "Week of Mon 14 Dec, Not all loaded yet")
        #expect(shown.wants == [.endurance])
        // One side by itself goes as far as it was read.
        let strength = l.shown(pick { $0.show(.strength) }, timeZone: zone)
        #expect(strength.weeks.count == 4 && strength.weeks.allSatisfy { $0.sums != nil } && strength.wants.isEmpty)
    }

    @Test("only the side that holds the list back is read on, both when they stop together or for a search") func wants() {
        let l = list(sessions, activities, strength: .back(at("2026-12-15")), endurance: .back(at("2026-12-18")))
        #expect(l.shown(.init(), timeZone: zone).wants == [.endurance])
        #expect(l.shown(.init(), search: "squat", timeZone: zone).wants == [.endurance, .strength])
        #expect(l.shown(pick { $0.show(.strength) }, timeZone: zone).wants == [.strength])
        #expect(list([], [], strength: .back(at("2026-12-18")), endurance: .back(at("2026-12-18"))).shown(.init(), timeZone: zone).wants.count == 2)
        // What was asked for is all read: nothing more to ask, and its weeks are whole.
        let month = l.shown(pick { $0.span = .thisMonth }, timeZone: zone)
        #expect(month.wants == [.endurance])
        let read = list(sessions, activities, endurance: .back(at("2026-11-30T20:00:00Z"))).shown(pick { $0.span = .thisMonth }, timeZone: zone)
        #expect(read.wants.isEmpty && read.weeks.allSatisfy { $0.sums != nil })
    }

    @Test("a search shows what there is below the edge, without sums") func searchBelow() {
        let l = list(sessions, activities, endurance: .back(at("2026-12-20T16:00:00Z")))
        let found = l.shown(.init(), search: "upper", timeZone: zone)
        #expect(found.weeks.flatMap { $0.entries.map(\.source) } == ["upper", "old"] && found.weeks.map { $0.sums != nil } == [true, false])
    }

    @Test("a side with no answer hides nothing of the other, and no week is called whole") func missing() {
        for reach in [RecordList.Reach.reading, .failed] {
            let shown = list(sessions, [], endurance: reach).shown(.init(), timeZone: zone)
            #expect(shown.weeks.flatMap(\.entries).count == 4 && shown.weeks.allSatisfy { $0.sums == nil } && shown.wants.isEmpty)
            #expect(list(sessions, [], endurance: reach).weeks(pick { $0.show(.strength) }).allSatisfy { $0.sums != nil })
        }
    }

    @Test("pages that arrive, overlap or are read again lose no row and double none") func paging() {
        let all = (0..<900).map { i in activity("a\(i)", "run", ISO8601DateFormatter().string(from: at("2026-12-28").addingTimeInterval(Double(-i) * 30_000))) }
        let lifted = (0..<200).map { i in session("s\(i)", ISO8601DateFormatter().string(from: at("2026-12-27").addingTimeInterval(Double(-i) * 170_000))) }
        var before: [String] = []
        for n in [200, 800, 900] {
            let page = ActivityPage(activities: Array(all.prefix(n)) + all.prefix(5), copies: [], weeks: [], hasOlder: n < 900)
            let l = list(lifted + lifted.prefix(3), page.activities, endurance: .of(page, failed: false))
            let now = l.shown(.init(), timeZone: zone).weeks.flatMap { $0.entries.map(\.id) }
            #expect(Set(now).count == now.count && Array(now.prefix(before.count)) == before, "what is on screen stays where it is")
            before = now
        }
        #expect(before.count == 1_100)
    }

    @Test("a set fixed or a workout not sent yet: one row, and never left out") func onThisPhone() {
        let l = list([session("new", "2026-12-28", "Upper A", sets: 4, open: true, unsent: true), session("stuck", "2026-01-05", unsent: true)], [],
                     strength: .back(at("2026-12-01")), endurance: .back(at("2026-12-01")))
        #expect(l.ids() == ["new", "stuck"], "older than the pages, and still here")
        #expect(l.weeks()[0].entries[0].facts == "Not sent yet · Open · 4 sets · Barbell Squat")
        let fixed = list([session("new", "2026-12-28", "Upper A", sets: 5)], [])
        #expect(fixed.ids() == ["new"] && fixed.weeks()[0].sums == "1 workout, 5 sets")
    }

    @Test("the reach of a page") func reach() {
        let one = activity("a", "run", "2026-12-20")
        func page(_ all: [Activity], _ older: Bool?) -> ActivityPage { ActivityPage(activities: all, copies: [], weeks: [], hasOlder: older) }
        #expect(RecordList.Reach.of(nil, failed: false) == .reading)
        #expect(RecordList.Reach.of(nil, failed: true) == .failed)
        #expect(RecordList.Reach.of(page([one], false), failed: false) == .back(nil))
        #expect(RecordList.Reach.of(page([], nil), failed: false) == .back(nil))
        #expect(RecordList.Reach.of(page([one], nil), failed: false) == .back(at("2026-12-20T16:00:00Z")), "an old copy does not say, so it is asked")
    }

    @Test("a longer page that is only an older copy never takes the newest away") func copies() {
        func page(_ ids: ClosedRange<Int>, older: Bool, _ fetched: String, _ stale: StaleReason?) -> Cached<ActivityPage> {
            Cached(value: ActivityPage(activities: ids.reversed().map { activity("a\($0)", "run", String(format: "2026-12-%02d", $0)) }, copies: [], weeks: [], hasOlder: older),
                   fetchedAt: at(fetched), stale: stale)
        }
        let held = page(10...20, older: true, "2026-12-28", nil), old = page(1...15, older: false, "2026-12-16", .offline)
        let laid = old.laid(over: held)
        #expect(laid.value.activities.map(\.id) == (1...20).reversed().map { "a\($0)" } && laid.value.hasOlder == false)
        #expect(laid.stale == .offline && laid.fetchedAt == held.fetchedAt)
        #expect(page(1...21, older: false, "2026-12-28", nil).laid(over: held).value.activities.count == 21, "the server's own word stands")
        #expect(page(12...15, older: false, "2026-12-16", .offline).laid(over: held).value.hasOlder == true, "nothing further back in it")
        #expect(old.laid(over: nil).value == old.value)
    }

    // MARK: Words

    @Test("a week's sums: minutes and distance run first, what is unknown said, no ratio") func sums() {
        let l = everything
        #expect(l.weeks().map(\.sums) == [
            "1 workout, 18 sets",
            "Run 252 min, 44.6 km · 1 workout, 18 sets",
            "1 hike, 50 min, 10.0 km · 1 ski day, ↓2,280 m · 1 other, 50 min · 1 workout, 18 sets",
            "1 workout, 18 sets",
        ])
        #expect(l.weeks(pick { $0.choose(.trail) })[0].sums == "Run 152 min, 24.6 km", "of the rows in the list only")
        #expect(l.weeks(pick { $0.choose(.init(id: "barbell squat", name: "Barbell Squat")) }).map(\.sums) == ["1 workout, 3 sets", "1 workout, 3 sets"], "the sets of that lift")
        let unknown = list([session("a", "2026-12-28", sets: nil)], [activity("b", "run", "2026-12-28", moving: nil, metres: nil), activity("c", "run", "2026-12-28", metres: nil),
                                                                    activity("d", "ski", "2026-12-28"), activity("e", "ski", "2026-12-28", down: 900)])
        #expect(unknown.weeks()[0].sums == "Run 50 min + 1 unknown · 1 ski day, ↓900 m + 1 unknown · 1 workout")
        #expect(list([], [activity("b", "run", "2026-12-28", moving: nil, metres: nil)]).weeks()[0].sums == "1 run")
        #expect(l.weeks()[2].spoken == "Week of Mon 14 Dec, 1 hike, 50 min, 10.0 km, 1 ski day, down 2,280 m, 1 other, 50 min, 1 workout, 18 sets")
        DistanceUnit.$override.withValue(.mi) {
            #expect(l.weeks()[1].sums == "Run 252 min, 27.7 mi · 1 workout, 18 sets")
        }
    }

    @Test("a row says its kind, and what matters for it") func rows() {
        let all = Dictionary(uniqueKeysWithValues: everything.weeks().flatMap(\.entries).map { ($0.source, $0) })
        #expect(all["trail"]!.facts == "24.6 km · 2:31:40 · 6:10 /km · ↑1,330 m")
        #expect(all["road"]!.title == "Morning" && all["road"]!.facts == "Run · 10.0 km · 50:00 · 5:00 /km · ↑40 m")
        #expect(all["track"]!.title == "Track run" && all["track"]!.facts == "10.0 km · 50:00 · 5:00 /km")
        #expect(all["ski"]!.title == "Ski day" && all["ski"]!.facts == "↓2,280 m · 6 runs · 55:00")
        #expect(all["hike"]!.facts == "10.0 km · 50:00 · ↑410 m" && all["bike"]!.facts == "10.0 km · 50:00")
        #expect(all["upper"]!.facts == "18 sets · Bench Press, Row")
        #expect(all["free"]!.title == "Barbell Squat, Row" && all["free"]!.facts == "18 sets · Curl")
        #expect(Set(all.values.map(\.symbol)).count == 5)
        #expect(all["trail"]!.date(today: today) == "Sun 27 Dec" && all["old"]!.date(today: today) == "Mon 2 Jun 2025")
        #expect(all["trail"]!.spoken(today: today) == "Long trail run, Sun 27 Dec, 24.6 km, 2:31:40, 6:10 per km, up 1,330 m")
        let bare = list([session("s", "2026-12-28", lifts: [], sets: nil)], [activity("r", "run", "2026-12-27", moving: nil, metres: nil), activity("k", "ski", "2026-12-27T17:00:00+00:00", name: "Tignes", moving: nil)])
        #expect(bare.weeks().flatMap(\.entries).map(\.facts) == ["Workout · 1 h 10 min", "Ski day · descent unknown", "distance unknown · time unknown · climb unknown"])
        let lift = everything.weeks(pick { $0.choose(.init(id: "row", name: "Row")) })
        #expect(lift[0].entries[0].facts == "3 sets of Row · 1 h 10 min")
    }

    @Test("what there is to choose from") func choices() {
        let shown = everything.shown(.init(), timeZone: zone)
        #expect(shown.grounds == [.trail, .track] && shown.workouts == ["Upper A", "Lower A"] && shown.years == [2026, 2025])
        #expect(list([], [activity("a", "run", "2026-12-28")]).shown(.init(), timeZone: zone).grounds.isEmpty)
        #expect(list(sessions, [], strength: .back(at("2025-06-02"))).shown(.init(), timeZone: zone).years.last == 2021, "more than was read can be asked for")
        #expect(list([], []).shown(.init(), timeZone: zone).years == [2026])
    }

    @Test("a week starts on the day the account's does, on its own clock") func weekStart() {
        // 05:00 UTC on Monday is still Sunday evening in Los Angeles.
        #expect(list([session("late", "2026-12-28T05:00:00Z")], []).weeks()[0].title == "Last week")
        let utc = TimeZone(identifier: "UTC")!
        let all = ["2026-12-28", "2026-12-27", "2026-12-26", "2026-12-20"].map { session($0, $0 + "T12:00:00Z") }
        func ids(_ startsOn: Int) -> [[String]] {
            list(all, [], startsOn: startsOn, zone: utc).shown(.init(), timeZone: utc).weeks.map { $0.entries.map(\.source) }
        }
        #expect(ids(0) == [["2026-12-28", "2026-12-27"], ["2026-12-26", "2026-12-20"]])
        #expect(ids(1) == [["2026-12-28"], ["2026-12-27", "2026-12-26"], ["2026-12-20"]])
        #expect(ids(6) == [["2026-12-28", "2026-12-27", "2026-12-26"], ["2026-12-20"]])
        for day in -10...10 {
            for first in 0...6 { #expect((0...6).contains(day - PastWeek.start(day, first))) }
        }
    }

    @Test("days by arithmetic are the calendar's") func civil() {
        for n in stride(from: -40_000, through: 40_000, by: 13) {
            let c = Dates.civil(n)
            #expect(Dates.dayNumber(String(format: "%04d-%02d-%02d", c.year, c.month, c.day)) == n)
        }
        for hour in stride(from: 0, to: 9_000, by: 7) {
            let t = at("2026-01-01").addingTimeInterval(Double(hour) * 3_600)
            #expect(Dates.localDay(t, zone) == Dates.dayNumber(Dates.localDate(t, zone)))
        }
    }

    /// Not a limit to pass: the numbers for the report, and a guard against something quadratic.
    @Test("a long record") func speed() {
        let sports = ["run", "trail_run", "run", "track", "ski", "hike", "run", "walk"]
        func when(_ hours: Int) -> String { Dates.day(fromNumber: Dates.dayNumber(today)! - hours / 24) + String(format: "T%02d:15:00.123456+00:00", hours % 24) }
        let runs = (0..<3_000).map { (i: Int) -> Activity in
            let name: String? = i % 3 == 0 ? "Some Valley Running \(i)" : nil
            return activity("a\(i)", sports[i % sports.count], when(i * 29 + 3), name: name, up: Double(i % 900), down: 300)
        }
        let lifts = ["Barbell Squat", "Barbell Bench Press", "Romanian Deadlift", "Pull-up", "Face Pull", "Dumbbell Curl"]
        let lifted = (0..<1_000).map { (i: Int) -> PastSession in session("s\(i)", when(i * 60 + 9), "Upper \(i % 4)", lifts: Array(lifts[(i % 3)...])) }
        let clock = ContinuousClock()
        var l = list([], []), shown = RecordList.Shown()
        let build = clock.measure { l = list(lifted, runs) }
        let all = clock.measure { shown = l.shown(.init(), timeZone: zone) }
        let narrowed = clock.measure { _ = l.shown(pick { $0.choose(.trail) }, timeZone: zone) }
        let search = clock.measure { _ = l.shown(.init(), search: "squat dec", timeZone: zone) }
        let words = clock.measure { for e in shown.weeks.prefix(4).flatMap(\.entries) { _ = (e.title, e.facts, e.date(today: today), e.spoken(today: today)) } }
        print("RECORD SPEED: \(shown.weeks.count) weeks; build \(build), all \(all), one filter \(narrowed), search \(search), a screen's words \(words)")
        #expect(shown.weeks.flatMap(\.entries).count == 4_000)
        #expect(build + all + narrowed + search < .seconds(5))
    }
}
