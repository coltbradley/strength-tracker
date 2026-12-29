import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"
private let ultra = Activity(id: "u", sport: "trail_run", name: "Ridge\n50", startedAt: "2026-09-12T14:00:00Z", elapsedS: 30_000, distanceM: 50_712.4,
                             ascentM: 2_410.6, descentM: 2_398, avgHr: 141)

private func before(_ n: Int, km: Double, hr: Double = 140) -> [Activity] {
    (0..<n).map { Activity(id: "b\($0)", sport: "run", startedAt: "2026-08-0\($0 + 1)T08:00:00Z", elapsedS: 3_600, distanceM: km * 1000, avgHr: hr) }
}
private func saved(_ d: RaceDraft) throws -> RaceEvent { try d.event().get() }

@Suite("A race as it is typed in")
struct RaceDraftTests {
    @Test("from a run everything is filled in, and saved untouched it keeps the run's own figures in either unit")
    func fromRun() throws {
        for unit in [DistanceUnit.km, .mi] {
            let d = RaceDraft.from(ultra, id: "new", races: [], timeZone: utc, unit: unit)
            #expect(d.isNew && d.name == "Ridge 50" && d.day == "2026-09-12" && d.terrain == "trail" && d.priority == "B")
            #expect(d.distance == (unit == .km ? "50.7" : "31.5") && d.climb == (unit == .km ? "2411" : "7909"))
            let e = try saved(d)
            #expect(e.id == "new" && e.activityId == "u" && e.distanceKm == 50.712 && e.ascentM == 2_411 && e.descentM == 2_398 && e.notes == nil)
        }
        // The day is the athlete's own.
        #expect(RaceDraft.from(ultra, id: "x", races: [], timeZone: TimeZone(identifier: "Pacific/Auckland")!, unit: .km).day == "2026-09-13")
    }

    @Test("a race entered for that day gets the run, and what was typed for it stays")
    func link() throws {
        let entered = RaceEvent(id: "e", name: "Ridge Ultra", eventOn: "2026-09-12", priority: "A", distanceKm: 50, notes: "Goal: just finish\nBring poles")
        let e = try saved(RaceDraft.from(ultra, id: "new", races: [RaceEntry(event: entered)], timeZone: utc, unit: .km))
        // The run's own figures are a change to the race as it was entered; a new race has nothing before it.
        #expect(RaceDraft.from(ultra, id: "new", races: [RaceEntry(event: entered)], timeZone: utc, unit: .km).was == entered)
        #expect(RaceDraft.from(ultra, id: "new", races: [], timeZone: utc, unit: .km).was == nil && RaceDraft.change(entered).was == entered)
        #expect(RaceDraft.change(entered).title == "Edit race" && RaceDraft.from(ultra, id: "n", races: [], timeZone: utc).title == "This was a race")
        #expect(e.id == "e" && e.name == "Ridge Ultra" && e.distanceKm == 50 && e.ascentM == 2_411 && e.activityId == "u" && e.notes == entered.notes)
        var taken = entered
        taken.activityId = "other"
        #expect(RaceDraft.from(ultra, id: "new", races: [RaceEntry(event: taken)], timeZone: utc, unit: .km).isNew)
    }

    @Test("a goal time is its own column, 'just finish' the first line of the notes, one of the two at a time")
    func goal() throws {
        var c = RaceDraft.change(RaceEvent(id: "e", name: "N", eventOn: today, notes: "Bring poles", goalTimeS: 34_200), unit: .km)
        #expect(c.goal == .time && c.hours == "9" && c.minutes == "30" && c.seconds == "00")
        #expect(try saved(c) == RaceEvent(id: "e", name: "N", eventOn: today, notes: "Bring poles", goalTimeS: 34_200))
        c.goal = .finish
        #expect(try saved(c).goalTimeS == nil && saved(c).notes == "Goal: just finish\nBring poles")
        c = RaceDraft.change(try saved(c), unit: .km)
        #expect(c.goal == .finish)
        (c.goal, c.hours, c.minutes) = (.time, "10", "")
        #expect(try saved(c).goalTimeS == 36_000 && saved(c).notes == "Bring poles")
        c.goal = .none
        #expect(try saved(c).goalTimeS == nil && saved(c).notes == "Bring poles")
        // Both at once, from an older app: the column wins, and the next save has one.
        let both = RaceDraft.change(RaceEvent(id: "e", name: "N", eventOn: today, notes: "Goal: just finish", goalTimeS: 34_200), unit: .km)
        #expect(both.goal == .time)
        #expect(try saved(both).notes == nil && saved(both).goalTimeS == 34_200)
    }

    @Test("a goal time in the notes, as it was written before, is read and moved by the next save")
    func oldGoal() throws {
        var d = RaceDraft.change(RaceEvent(id: "e", name: "N", eventOn: today, notes: "Goal: 9:30:00\nBring poles"), unit: .km)
        #expect(d.goal == .time && d.hours == "9" && d.minutes == "30" && d.seconds == "00")
        d.minutes = "05"
        #expect(try saved(d).notes == "Bring poles" && saved(d).goalTimeS == 32_700)
        d.goal = .none
        #expect(try saved(d).notes == "Bring poles" && saved(d).goalTimeS == nil)
        d.goal = .time
        d.minutes = "75"
        #expect(throws: RaceWriteError("Check the goal time.")) { try saved(d) }
        // Less than a minute is a slip, and the table takes none.
        (d.hours, d.minutes, d.seconds) = ("", "", "59")
        #expect(throws: RaceWriteError("Check the goal time.")) { try saved(d) }
        #expect(RaceGoal.split("Goal: go hard").goal == nil && RaceGoal.split("Goal: go hard").rest == "Goal: go hard")
        #expect(RaceGoal.split("Goal: just finish").goal == .finish && RaceGoal.finish.words == "Just finish" && RaceGoal.time(34_200).words == "9:30:00")
    }

    @Test("what is typed is read in its unit; empty is not said, and nonsense is refused")
    func typed() throws {
        var d = RaceDraft.next(id: "n", today: today, races: [], unit: .mi)
        #expect(d.priority == "A" && d.day == "2027-03-02" && d.distance.isEmpty)
        #expect(throws: RaceWriteError("Give the race a name.")) { try saved(d) }
        d.name = " Lake\t50 "
        d.distance = "31,1"
        d.climb = "7,874"
        let e = try saved(d)
        #expect(e.name == "Lake 50" && e.distanceKm == 50.051 && e.ascentM == 2_400 && e.descentM == nil && e.terrain == nil)
        for bad in ["0", "-5", "far", "1000000"] {
            d.distance = bad
            #expect(throws: RaceWriteError("Check the distance.")) { try saved(d) }
        }
        d.distance = ""
        d.climb = "x"
        #expect(throws: RaceWriteError("Check the climb.")) { try saved(d) }
        #expect(RaceDraft.next(id: "n", today: today, races: [RaceEntry(event: RaceEvent(id: "a", name: "A", eventOn: "2027-01-01"))]).priority == "B")
        #expect(RaceDraft.clean(String(repeating: "a", count: 200)).count == 120)
    }

    @Test("a cleared figure is cleared")
    func cleared() throws {
        var d = RaceDraft.change(RaceEvent(id: "e", name: "N", eventOn: today, distanceKm: 10, ascentM: 100), unit: .km)
        d.distance = ""
        d.climb = " "
        let e = try saved(d)
        #expect(e.distanceKm == nil && e.ascentM == nil)
    }

    @Test("a run is asked about in plain sight only where it stands out from the weeks before it")
    func offer() {
        func offer(_ run: Activity, _ b: [Activity], _ races: [RaceEntry] = []) -> RaceOffer? { RaceOffer.build(RaceBuild(day: today, run: run, before: b), races: races) }
        #expect(offer(ultra, before(8, km: 30)) == .ask(why: "Much longer than any run in the 12 weeks before it."))
        #expect(offer(ultra, before(8, km: 45)) == .ask(why: "Much longer than any run in the 12 weeks before it."))
        #expect(offer(ultra, []) == .ask(why: "A marathon or longer."))
        var short = ultra
        short.distanceM = 10_000
        #expect(offer(short, before(8, km: 12)) == .ask(why: "A higher average heart rate than on any run in the 12 weeks before it."))
        #expect(offer(short, before(8, km: 12, hr: 150)) == .ask(why: nil) && offer(short, before(3, km: 5)) == .ask(why: nil))
        short.sport = "ski"
        #expect(offer(short, []) == nil && RaceOffer.build(nil, races: []) == nil)
        #expect(offer(ultra, [], [RaceEntry(event: RaceEvent(id: "e", name: "Ridge", eventOn: "2026-09-12", activityId: "u"))]) == .race(id: "e", name: "Ridge"))
        // Linked by a copy that no longer counts.
        #expect(offer(ultra, [], [RaceEntry(event: RaceEvent(id: "e", name: "Ridge", eventOn: "2026-09-12", activityId: "copy"), run: ultra)]) == .race(id: "e", name: "Ridge"))
    }

    @Test("the longest runs are asked about until one race that was run is known")
    func guesses() {
        let next = RaceEntry(event: RaceEvent(id: "n", name: "N", eventOn: "2027-01-01"))
        #expect(RaceGuess.build([ultra], races: [next], today: today, timeZone: utc).map(\.detail) == ["50.7 km · Sat 12 Sep"])
        #expect(RaceGuess.build([ultra], races: [next, RaceEntry(event: RaceEvent(id: "o", name: "O", eventOn: "2026-01-01"))], today: today, timeZone: utc).isEmpty)
    }
}
