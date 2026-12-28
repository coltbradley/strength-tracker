import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"

private func run(_ id: String, _ day: String, km: Double?, s: Double, up: Double? = nil, down: Double? = nil, sport: String = "trail_run") -> Activity {
    Activity(id: id, sport: sport, startedAt: "\(day)T08:00:00Z", elapsedS: s, distanceM: km.map { $0 * 1000 }, ascentM: up, descentM: down)
}

private let hill = RaceEntry(event: RaceEvent(id: "hill", name: "Hill 50", eventOn: "2027-06-05", distanceKm: 50, ascentM: 2_400, descentM: 2_650, terrain: "trail"))

private func facts(_ race: RaceEntry, _ others: [RaceEntry] = []) -> RaceFacts {
    var f = RaceFacts(today: today, races: others + [race], race: race)
    f.record = RaceRecord()
    f.build = RaceBuild(
        day: today,
        before: [run("t", "2026-12-07", km: 7, s: 2_400, sport: "treadmill_run"), run("a", "2026-12-05", km: 24.6, s: 9_612, up: 1_330, down: nil),
                 run("b", "2026-11-14", km: 18, s: 10_800, up: 900, down: 950), run("old", "2026-09-01", km: 42, s: 20_000, up: 3_000, down: 3_000)])
    f.runs = []
    f.season = SeasonSnapshot(plan: nil, phases: [], state: [])
    return f
}

private func build(_ f: RaceFacts) throws -> RacePage { try #require(RacePage.build(f, timeZone: utc)) }

@Suite("A race's page")
struct RacePageTests {
    @Test("before a trail race: what it asks beside the biggest day of twelve weeks, with its date, and no score")
    func asks() throws {
        let page = try build(facts(hill))
        #expect(page.isAhead && page.figure == "179 days" && page.figureNote == "to go" && page.kind == "Main race · Trail")
        #expect(page.facts.map(\.value) == ["50 km", "2,400 m", "2,650 m"])
        #expect(page.asks.map(\.title) == ["Distance", "Time running", "Climb", "Descent"])
        let by = Dictionary(uniqueKeysWithValues: page.asks.map { ($0.title, $0) })
        // The 42 km run is older than twelve weeks.
        #expect(by["Distance"]?.have == "Longest run 24.6 km, Sat 5 Dec")
        #expect(by["Time running"]?.asks == "Not known: no earlier race like it")
        #expect(by["Time running"]?.have == "Longest run 3:00:00, Sat 14 Nov")
        #expect(by["Climb"]?.asks == "2,400 m in one day" && by["Climb"]?.detail == nil)
        #expect(by["Descent"]?.have == "Most in one run 950 m, Sat 14 Nov")
        // Indoors has no height to miss.
        #expect(by["Descent"]?.detail == "1 run without a recorded height is left out.")
        #expect(!page.asks.contains { $0.spoken.contains("%") })
        #expect(page.unread == nil && page.debrief.isEmpty && page.laps.isEmpty && page.nothing.isEmpty)
    }

    @Test("a flat road race asks nothing of the hills, and is read beside the last one like it")
    func road() throws {
        let last = RaceEntry(event: RaceEvent(id: "s26", name: "Spring 5 km 2026", eventOn: "2026-03-29", distanceKm: 5, terrain: "road"),
                             debrief: RaceDebrief(eventId: "s26", finishS: 1_500))
        let page = try build(facts(RaceEntry(event: RaceEvent(id: "s27", name: "Spring 5 km", eventOn: "2027-03-28", distanceKm: 5, terrain: "road")), [last, hill]))
        #expect(page.asks.map(\.title) == ["Distance", "Time running"])
        #expect(page.asks[1].asks == "25:00 at Spring 5 km 2026, Sun 29 Mar")
        #expect(page.others.map(\.id) == ["s26"])
    }

    @Test("a race is comparable by its name without the year, or by distance on the same ground")
    func comparable() {
        func race(_ id: String, _ name: String, _ km: Double?, _ terrain: String?, on day: String = "2026-05-01", _ outcome: String = "finished") -> RaceEntry {
            RaceEntry(event: RaceEvent(id: id, name: name, eventOn: day, distanceKm: km, terrain: terrain), debrief: RaceDebrief(eventId: id, outcome: outcome))
        }
        let e = race("me", "Valley 10 2027", 10, "road", on: "2027-05-01")
        let all = [e, race("same", "valley 10, 2025", nil, nil), race("longer", "Valley 10 2024", 12, "road"), race("near", "Lake 10", 10.5, "road"),
                   race("trail", "Fell 10", 10, "trail"), race("dns", "City 10", 10, "road", "dns"), race("later", "Park 10", 10, "road", on: "2027-01-01")]
        #expect(Set(RacePage.comparable(e, all, today).map(\.id)) == ["same", "near"])
        #expect(RacePage.name("Valley 10") != RacePage.name("Valley 5"))
    }

    @Test("key runs are the coach's own labels before race day, and phases only of a confirmed season")
    func untilThen() async throws {
        let reads = FixtureReads()
        let f = try #require(await RaceFacts.read(reads, id: nil, today: today)).value
        let page = try build(f)
        #expect(page.id == "race-next" && page.sessions.map(\.title) == ["6 × 800 m", "Long run"])
        #expect(page.season.map(\.label) == ["Strength", "Running"] && page.season.last?.value == "Base, to Sun 3 Jan 2027")
        #expect(page.season.last?.detail == "Then Build from Mon 4 Jan 2027")
        #expect(page.sections.map(\.title) == ["0 to 2.5 km", "2.5 to 5 km"] && page.sections[0].effort == "RPE 7 to 8" && page.sections[0].went == nil)
        var draft = f
        draft.season?.plan?.confirmedAt = nil
        #expect(try build(draft).season.isEmpty)
    }

    @Test("after: the time, the laps beside the plan, the debrief and the run")
    func after() async throws {
        let f = try #require(await RaceFacts.read(FixtureReads(), id: "race-ridge", today: today)).value
        #expect(f.build == nil)
        let page = try build(f)
        #expect(!page.isAhead && page.figure == "1:29:12" && page.figureNote == "finish time" && page.runId == "r-1")
        #expect(page.facts.contains(Fact(label: "Pace", value: "6:49 /km")) && page.facts.contains(Fact(label: "Your watch", value: "1:30:00")))
        #expect(page.sections[0].went == "5 laps, heart rate 144 to 158" && page.sections[1].went == "8 laps, heart rate 153 to 166")
        #expect(page.laps.count == 13 && page.laps[0].pace == "6:38" && page.laps[1].clock == "14:13")
        #expect(page.debrief.map(\.label) == ["Conditions", "Lessons"] && page.debrief[0].value == "11 °C. Fog on top, wet roots")
        #expect(page.asks.isEmpty && page.unread == nil && page.nothing.isEmpty)
    }

    @Test("race day is ahead until something is known of it; a race with nothing says so")
    func day() throws {
        var race = RaceEntry(event: RaceEvent(id: "d", name: "Day", eventOn: today))
        #expect(try build(facts(race)).figure == "Today")
        race.run = run("r", today, km: 10, s: 3_000)
        let run = try build(facts(race))
        #expect(!run.isAhead && run.figure == "50:00" && run.figureNote == "from your watch, start to stop" && run.nothing == ["No debrief is written for this race."])
        race.event.eventOn = "2026-12-01"
        race.run = nil
        #expect(try build(facts(race)).figure == "No time" && build(facts(race)).nothing.count == 2)
        race.debrief = RaceDebrief(eventId: "d", outcome: "dnf", stoppedAtKm: 31)
        let stopped = try build(facts(race))
        #expect(stopped.figure == "Did not finish" && stopped.facts.map(\.value) == ["31 km"])
    }

    @Test("a part that failed is named, but not while saved copies stand in")
    func missing() throws {
        var f = facts(hill)
        f.season = nil
        f.build = nil
        #expect(try build(f).unread == "Couldn’t load your runs and your season. Refresh to try again.")
        f.isFirstLook = true
        #expect(try build(f).unread == nil)
        f.race = nil
        #expect(RacePage.build(f, timeZone: utc) == nil)
    }

    @Test("the list: to come soonest first, run newest first, and nothing at all without a race")
    func list() throws {
        #expect(RaceList.build([], today: today) == nil)
        let list = try #require(RaceList.build(FixtureReads.raceEntries + [hill], today: today))
        #expect(list.ahead.map(\.id) == ["race-next", "hill"] && list.past.map(\.id) == ["race-ridge", "race-spring"])
        #expect(list.ahead[0].value == "110 days" && list.past[0].detail == "13.1 km · ↑ 690 m · 6:49 /km")
        #expect(RaceFacts.find(nil, in: [hill] + FixtureReads.raceEntries, today: today)?.id == "race-next")
    }

    @Test("in miles nothing stays metric")
    func miles() async throws {
        let f = try #require(await RaceFacts.read(FixtureReads(), id: "race-ridge", today: today)).value
        try DistanceUnit.$override.withValue(.mi) {
            let page = try build(f)
            #expect(page.facts[0].value == "8.1 mi" && page.sections[0].title == "0 to 3.1 mi" && page.laps[0].end == "0.6")
            #expect(try build(facts(hill)).asks[2].asks == "7,874 ft in one day")
        }
    }
}
