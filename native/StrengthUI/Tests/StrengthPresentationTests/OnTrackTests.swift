import Foundation
import StrengthCore
@testable import StrengthReads
import Testing
@testable import StrengthPresentation

private let zone = TimeZone(identifier: "UTC")!
/// A Tuesday.
private let today = "2026-12-08"
private let day0 = Dates.dayNumber(today)!
private func day(_ n: Int) -> String { Dates.day(fromNumber: day0 + n) }

private func run(_ n: Int, _ minutes: Double?, km: Double? = nil, down: Double? = nil, up: Double? = nil, sport: String = "run", id: String? = nil) -> BuildUpRun {
    BuildUpRun(id: id ?? "r\(n)-\(sport)", sport: sport, startedAt: "\(day(n))T07:00:00+00:00", elapsedS: minutes.map { $0 * 60 },
               distanceM: km.map { $0 * 1000 }, ascentM: up, descentM: down)
}
private func race(_ n: Int, km: Double? = 50, down: Double? = 1_900, up: Double? = 100, name: String = "Pine 50", priority: String = "A", run: String? = nil) -> BuildUpRace {
    BuildUpRace(id: "race\(n)", name: name, eventOn: day(n), priority: priority, distanceKm: km, ascentM: up, descentM: down, activityId: run)
}
/// Two runs a week from `from` to `to`, days before today: an easy hour and a long one.
private func weeks(_ from: Int, _ to: Int, long: Double, km: Double, down: Double) -> [BuildUpRun] {
    stride(from: from, through: to, by: 7).flatMap { [run($0, long, km: km, down: down, up: down), run($0 + 3 > -1 ? -1 : $0 + 3, 60, km: 10, down: 50, up: 50, id: "e\($0)")] }
}
private func planned(_ n: Int, _ minutes: Double?, km: Double? = nil, title: String = "Long run") -> PlannedRun {
    PlannedRun(id: "p\(n)", sourceLabel: "Hollis Running", position: 0, content: RunContent(plannedOn: day(n), title: title, distanceKm: km, durationMin: minutes))
}
private func build(_ d: BuildUpData, choice: String = "", weekStartsOn: Int = 1, hold: [OnTrackHold] = [], raceId: String? = nil) -> OnTrack? {
    OnTrack.build(OnTrackFacts(data: d, today: today, timeZone: zone, weekStartsOn: weekStartsOn, raceId: raceId, choice: choice, hold: hold))
}
private func line(_ m: OnTrack?, _ kind: OnTrack.Kind) -> OnTrack.Line? { m?.lines.first { $0.kind == kind } }

/// A race in 8 weeks, and one 28 weeks before it with bigger weeks before it.
private func twoRaces(ahead: Int = 56) -> BuildUpData {
    let behind = ahead - 196
    return BuildUpData(runs: weeks(-300, behind - 7, long: 240, km: 32, down: 1_400) + [run(behind, 430, km: 49.6, down: 1_950, id: "old")]
                        + weeks(behind + 28, -2, long: 180, km: 24, down: 900),
                       races: [race(behind, name: "Mill 50", run: "old"), race(ahead)])
}

@Suite("On track")
struct OnTrackTests {
    // MARK: a race and an earlier build

    @Test("beside the same days before the last race, the one furthest from what the race asks first")
    func earlierBuild() throws {
        let m = try #require(build(twoRaces()))
        #expect(m.title == "8 weeks to Pine 50" && m.isForToday && m.raceId == "race56")
        #expect(m.headline == "Behind your last build on downhill, long run and running time." && m.brief == "Behind your last build on downhill.")
        #expect(m.context.hasSuffix("beside the same weeks before Mill 50, 21 Jul 2026."), "\(m.context)")
        #expect(m.lines.map(\.kind) == [.descent, .longRun, .time], "\(m.lines.map(\.kind))")
        let long = try #require(line(m, .longRun))
        #expect(long.now == "3 h, 24.0 km" && long.standing == .behind)
        #expect(long.beside == "Behind your last build: 4 h, 32.0 km.")
        #expect(long.ask == "The race is 50 km; Mill 50 took 7 h 10 min.")
        let down = try #require(line(m, .descent))
        #expect(down.now == "900 m in one run" && down.beside == "Behind your last build: 1,400 m." && down.ask == "The race goes down 1,900 m.")
        #expect(down.detail == "950 m in the biggest week")
        #expect(m.offer == nil && m.chosen == "old")
        // No share, score or finish time is ever said.
        #expect(!(m.lines.map(\.spoken) + [m.headline, m.context]).joined().contains("%"))
    }

    @Test("miles and feet through the one formatter")
    func miles() throws {
        let m = DistanceUnit.$override.withValue(.mi) { build(twoRaces()) }
        #expect(line(m, .descent)?.now == "2,953 ft in one run" && line(m, .longRun)?.now == "3 h, 14.9 mi")
        #expect(line(m, .longRun)?.ask?.hasPrefix("The race is 31.1 mi") == true)
    }

    @Test("what differs too little is one quiet line, not a row")
    func same() throws {
        var d = twoRaces()
        d.races[1].descentM = 300
        d.runs = d.runs.map { r in
            var r = r
            if r.elapsedS == 240 * 60 { (r.elapsedS, r.descentM) = (190 * 60, 980) }
            return r
        }
        let m = try #require(build(d))
        #expect(m.headline == "About the same as your last build." && m.brief == nil)
        // The race still asks for more kilometres than were run.
        #expect(m.lines.map(\.kind) == [.longRun] && m.lines[0].standing == .same)
        #expect(m.same == "About the same: downhill, running time.")
    }

    @Test("a 5 km has no line about hills or a long run, a road marathon none about hills")
    func kinds() {
        var d = twoRaces()
        d.races[1].distanceKm = 5
        let kinds = Set(build(d)?.lines.map(\.kind) ?? [])
        #expect(kinds.isSubset(of: [.time, .strength]))
        d.races[1].distanceKm = 42.195
        d.races[1].descentM = 80
        #expect(line(build(d), .descent) == nil && line(build(d), .longRun) != nil)
        // The marathon says it goes down more than any run has.
        d.races[1].descentM = 2_400
        #expect(build(d)?.lines.first?.kind == .descent)
        // The server's bands: 42.2 is a marathon, 50 an ultra, 30 neither.
        #expect(OnTrack.measures(race(1, km: 46)).contains(.descent) == false && OnTrack.measures(race(1, km: 47)).contains(.descent))
        #expect(OnTrack.measures(race(1, km: 30)) == [.longRun, .time, .strength])
    }

    @Test("never more than four lines")
    func most() {
        var d = twoRaces()
        d.races[1].ascentM = 3_000
        d.lifts = stride(from: -300, through: -60, by: 2).map { "\(day($0))T17:00:00+00:00" }
        d.fuel = [BuildUpFuel(localDate: day(-100), carbsGPerH: 60), BuildUpFuel(localDate: day(-9), carbsGPerH: 30)]
        let hold = [-160, -167, -174].map { OnTrackHold(day: day($0), slowerLatePct: 3) } + [-9, -16, -23].map { OnTrackHold(day: day($0), slowerLatePct: 9) }
        #expect(build(d, hold: hold)?.lines.count == 4)
    }

    @Test("the picture has these weeks, the earlier ones up to their race, and the race")
    func picture() throws {
        let p = try #require(line(build(twoRaces()), .descent)?.picture)
        #expect(p.slots == 14 && p.now.map(\.slot) == Array(0...5) && p.now.last?.soFar == true)
        #expect(p.race == 1_900 && p.top == 1_900)
        // The earlier race itself is not one of its build's weeks.
        #expect(p.then.flatMap { $0 }.map(\.value).max() == 1_400 && p.then.last?.last?.slot == 13)
    }

    @Test("an earlier build with weeks off says so, and they are weeks with no run, not unknown")
    func gap() throws {
        var d = twoRaces()
        // The earlier window is days -196 of today's: three of its weeks go, one of these goes.
        d.runs.removeAll { r in
            let n = Dates.dayNumber(String(r.startedAt.prefix(10)))! - day0
            return (-196 - 29 ..< -196 - 8).contains(n) || (-22 ..< -15).contains(n)
        }
        let m = try #require(build(d)), time = try #require(line(m, .time))
        #expect(time.standing == .ahead)
        #expect(time.detail == "1 of the last 6 full weeks had no run; 3 in your last build", "\(time.detail ?? "")")
        #expect(line(m, .longRun)?.picture?.then.first?.contains { $0.value == 0 } == true)
    }

    @Test("an earlier build from before the first recorded run is not used")
    func notRecorded() {
        var d = twoRaces()
        d.runs.removeAll { $0.startedAt < day(-196 - 30) }
        let m = build(d)
        #expect(m?.options.isEmpty == true && m?.context.contains("Mill 50") == false)
    }

    @Test("a run with no height known never makes a comparison")
    func unknown() throws {
        var d = twoRaces()
        d.runs.append(run(-4, 170, km: 22, sport: "trail_run"))
        let down = try #require(line(build(d), .descent))
        #expect(down.standing == nil && down.beside == nil && down.detail?.contains("1 run with no height known") == true)
        // A treadmill has no hill to know about.
        d.runs[d.runs.count - 1].sport = "treadmill_run"
        #expect(line(build(d), .descent)?.standing == .behind)
        // None known at all: no line, never a zero.
        d.runs = d.runs.map { var r = $0; r.descentM = nil; r.ascentM = nil; return r }
        #expect(line(build(d), .descent) == nil)
    }

    // MARK: when

    @Test("three days before: days, and the earlier taper beside this one")
    func threeDays() throws {
        let m = try #require(build(twoRaces(ahead: 3)))
        #expect(m.title == "3 days to Pine 50" && m.context.contains("Mill 50"))
        #expect(line(m, .descent)?.picture?.slots == 6)
        // With nothing but own weeks, fewer hours are not "behind".
        let alone = try #require(build(twoRaces(ahead: 3), choice: OnTrack.ownWeeks))
        #expect(alone.lines.allSatisfy { $0.standing == nil } && alone.note?.contains("normal in the last 3 weeks") == true)
        #expect(!alone.headline.contains("Behind"))
        #expect(build(twoRaces(ahead: 0))?.title == "Pine 50 is today")
        #expect(build(twoRaces(ahead: 1))?.title == "1 day to Pine 50")
    }

    @Test("a year before: own weeks only, and nothing on Today")
    func aYear() throws {
        let m = try #require(build(BuildUpData(runs: weeks(-100, -2, long: 120, km: 16, down: 300), races: [race(365)])))
        #expect(m.title == "Your last 6 weeks" && !m.isForToday && m.raceId == nil && m.invite == nil)
        #expect(m.lines.isEmpty && m.headline == "About the same as your 6 weeks before.")
        #expect(m.note?.hasPrefix("Pine 50 is 52 weeks away.") == true)
    }

    @Test("the next A race before a nearer C, the page's own race before both, a past one never")
    func which() {
        var d = twoRaces()
        d.races.append(race(20, km: 10, down: nil, name: "Park 10", priority: "C"))
        #expect(build(d)?.raceId == "race56" && build(d, raceId: "race20")?.raceId == "race20")
        #expect(build(d, raceId: "race-140")?.raceId == nil)
    }

    @Test("the weeks follow the chosen start, the comparison does not move")
    func weekStart() throws {
        // A run on Sunday 6 December and none in the two weeks before it.
        var d = twoRaces()
        d.runs.removeAll { r in (-16 ..< 0).contains(Dates.dayNumber(String(r.startedAt.prefix(10)))! - day0) }
        d.runs.append(run(-2, 180, km: 24, down: 900))
        let monday = try #require(build(d, weekStartsOn: 1)), sunday = try #require(build(d, weekStartsOn: 0))
        #expect(line(monday, .longRun)?.beside == line(sunday, .longRun)?.beside)
        // Sunday's run closes a full week that starts on Monday, and opens one that starts on Sunday.
        #expect(line(monday, .time)?.detail?.hasPrefix("1 of") == true, "\(line(monday, .time)?.detail ?? "")")
        #expect(line(sunday, .time)?.detail?.hasPrefix("2 of") == true, "\(line(sunday, .time)?.detail ?? "")")
    }

    @Test("a day with no run yet is not counted, one with a run is")
    func unfinishedDay() {
        var d = twoRaces()
        #expect(build(d)?.context.contains("to Mon 7 Dec") == true)
        d.runs.append(run(0, 30, km: 5, down: 0))
        #expect(build(d)?.context.contains("to Tue 8 Dec") == true)
    }

    // MARK: no race entered behind

    @Test("a long effort nobody entered is offered, used once chosen, and can be left again")
    func offered() throws {
        var d = twoRaces()
        d.races.removeFirst()
        let m = try #require(build(d)), offer = try #require(m.offer)
        #expect(offer.offer == "Compare with your 50 km class run of 21 Jul 2026?" && offer.id == "old")
        #expect(m.context.hasSuffix("beside the 6 weeks before them.") && m.chosen == OnTrack.ownWeeks)
        let chosen = try #require(build(d, choice: "old"))
        #expect(chosen.offer == nil && chosen.headline.hasPrefix("Behind your last build") && chosen.chosen == "old")
        #expect(build(d, choice: OnTrack.ownWeeks)?.offer == nil)
        // A choice that is gone, or another account's, is the app's own again.
        #expect(build(d, choice: "gone")?.context == m.context)
    }

    @Test("runs that do not stand out are not offered")
    func notOffered() {
        let d = BuildUpData(runs: weeks(-300, -2, long: 180, km: 30, down: 900), races: [race(56)])
        #expect(build(d)?.options.isEmpty == true && build(d)?.offer == nil)
    }

    // MARK: a plan

    @Test("the plan comes first where it speaks")
    func plan() throws {
        var d = twoRaces()
        d.planned = [planned(-37, 180), planned(-30, 190), planned(-9, 230), planned(5, 240)]
        let m = try #require(build(d)), long = try #require(line(m, .longRun))
        #expect(long.beside == "Behind the plan: 3 h 50 min.", "\(long.beside ?? "")")
        #expect(m.headline.contains("Behind the plan on long run.") && m.headline.contains("Behind your last build on downhill."))
        #expect(m.context.contains("beside the plan and the same weeks before Mill 50"))
        #expect(m.next == "Next: Sun 13 Dec, Long run, 4:00.")
        #expect(m.key == "Bars: your weeks, line: the plan or your last build, ring: the race.", "\(m.key ?? "")")
    }

    @Test("the longest run before the plan began is not the plan's")
    func sincePlan() {
        var d = twoRaces()
        d.runs.append(run(-35, 300, km: 40, down: 900))
        d.planned = [planned(-20, 240), planned(-9, 230)]
        #expect(line(build(d), .longRun)?.beside == "Behind the plan: 4 h; you did 3 h since Wed 18 Nov.", "\(line(build(d), .longRun)?.beside ?? "")")
    }

    @Test("uphill only where downhill does not say it")
    func uphill() {
        var d = twoRaces()
        d.races[1].ascentM = 2_000
        #expect(line(build(d), .climb) == nil && line(build(d), .descent) != nil)
        d.races[1].ascentM = 3_000
        #expect(line(build(d), .climb)?.ask == "The race goes up 3,000 m." && line(build(d), .descent) != nil)
    }

    @Test("a plan of a few days, or one without lengths, is not compared; an unread day never makes one ahead")
    func thinPlan() {
        var d = twoRaces()
        d.planned = [planned(-3, 300), planned(4, 200)]
        #expect(line(build(d), .longRun)?.beside?.contains("last build") == true)
        d.planned = [planned(-20, 300), planned(-10, nil)]
        #expect(line(build(d), .longRun)?.beside?.contains("last build") == true)
        d.planned = [planned(-20, 100), planned(-10, 100)]
        #expect(line(build(d), .longRun)?.standing == .ahead)
        d.planUnread = [day(-8)]
        #expect(line(build(d), .longRun)?.beside?.contains("last build") == true)
    }

    @Test("a phase's sessions and its long run")
    func phases() throws {
        var d = BuildUpData(runs: weeks(-100, -2, long: 120, km: 16, down: 300))
        d.lifts = stride(from: -100, through: -2, by: 7).map { "\(day($0))T17:00:00+00:00" }
        d.phases = [PlanPhase(id: "p", position: 0, name: "Build", kind: "build", modality: "both", startsOn: day(-20), endsOn: day(20), focus: nil, sessionsPerWeek: 3,
                              exitGates: ExitGates(all: [GateDefinition(gate: "long_run_reached", distanceKm: 20)]))]
        let m = try #require(build(d))
        #expect(line(m, .strength)?.beside == "Behind the plan: 3 a week; you did 1.1 since Wed 18 Nov.", "\(line(m, .strength)?.beside ?? "")")
        #expect(line(m, .longRun)?.ask == "Build asks for one run of 20 km by Mon 28 Dec.")
        d.phases[0].exitGates = ExitGates(all: [GateDefinition(gate: "long_run_reached", distanceKm: 16)])
        #expect(line(build(d), .longRun) == nil)
    }

    // MARK: neither

    @Test("no race and no plan: own weeks, and one line to add a race")
    func neither() throws {
        let d = BuildUpData(runs: weeks(-100, -44, long: 100, km: 14, down: 300) + weeks(-37, -2, long: 150, km: 20, down: 320))
        let m = try #require(build(d))
        #expect(m.title == "Your last 6 weeks" && m.headline == "Ahead of your 6 weeks before on long run and running time.")
        #expect(line(m, .longRun)?.beside == "Ahead of your 6 weeks before: 1 h 40 min, 14.0 km." && line(m, .longRun)?.ask == nil)
        #expect(m.invite != nil && m.note == nil && m.options.isEmpty && m.chosen.isEmpty && !m.isForToday)
    }

    @Test("a first month has nothing to stand beside, and no run at all has no card")
    func young() throws {
        let m = try #require(build(BuildUpData(runs: weeks(-20, -2, long: 60, km: 9, down: 90))))
        #expect(m.lines.isEmpty && m.headline == "No earlier weeks to set these beside yet." && m.key == nil)
        #expect(build(BuildUpData(races: [race(30)])) == nil)
    }

    @Test("six weeks off are a fact, not a gap in what is known")
    func off() throws {
        let m = try #require(build(BuildUpData(runs: weeks(-200, -50, long: 120, km: 16, down: 300), races: [race(56)]), choice: OnTrack.ownWeeks))
        #expect(line(m, .longRun)?.now == "No run" && line(m, .longRun)?.standing == .behind)
    }

    // MARK: taken from elsewhere

    @Test("holding on is a fact beside a fact, only of three runs or more, and only when it moved as far as the status asks")
    func hold() throws {
        func some(_ days: [Int], _ slower: [Double]) -> [OnTrackHold] { zip(days, slower).map { OnTrackHold(day: day($0), slowerLatePct: $1) } }
        let then = some([-205, -212, -219], [4, 3, 6]), now = [-9, -16, -23]
        let m = build(twoRaces(), hold: then + some(now, [9.4, 12, 8]))
        let held = try #require(line(m, .hold))
        #expect(held.now == "9% slower late" && held.beside == "Your last build: 4% slower late." && held.standing == nil && held.picture == nil)
        #expect(held.detail == "Middle of 3 long runs" && m?.headline.contains("holding") == false)
        #expect(line(build(twoRaces(), hold: then + some(now, [7, 7.5, 6])), .hold) == nil)
        #expect(line(build(twoRaces(), hold: then + some([-9, -16], [14, 14])), .hold) == nil, "two runs say little")
        #expect(line(build(twoRaces(), hold: some(now, [9, 9, 9])), .hold) == nil)
    }

    private struct Held: OnTrackReads {
        let asked = Asked()
        actor Asked { var ids: [String] = []; func set(_ x: [String]) { ids = x } }
        func buildUp(today: String) async -> Cached<BuildUpData>? { nil }
        func held(_ ids: [String]) async -> Cached<[HeldRun]>? {
            await asked.set(ids)
            return Cached(value: ids.dropFirst().map { HeldRun(activityId: $0, latePct: $0.hasPrefix("r-1") ? -3 : -10) }, fetchedAt: Date(timeIntervalSince1970: 0), stale: nil)
        }
    }

    @Test("the server is asked about the long runs of both stretches, no race, no treadmill, and only where the race is decided late")
    func asksHeld() async throws {
        var d = twoRaces()
        d.runs.append(run(-5, 200, sport: "treadmill_run"))
        d.runs.append(run(-4, 200, id: "raced"))
        d.races.append(race(-4, name: "Small", run: "raced"))
        func facts(_ d: BuildUpData) -> OnTrackFacts { OnTrackFacts(data: d, today: today, timeZone: zone, choice: "old") }
        let reads = Held(), more = try #require(await OnTrack.held(facts(d), reads)), ids = await reads.asked.ids
        #expect(!ids.contains("raced") && !ids.contains { $0.contains("treadmill") } && ids.count >= 8, "\(ids)")
        #expect(more.hold.count == ids.count - 1 && more.hold.allSatisfy { $0.slowerLatePct > 0 })
        d.races[1].distanceKm = 10
        #expect(await OnTrack.held(facts(d), reads) == nil)
    }

    /// The agent's `race_readiness` is held to the same file (scripts/run-status.test.mjs).
    @Test("the weeks before a race are the agent's: longest run, downhill, uphill, and what they stand beside")
    func sameAsAgent() throws {
        struct Case: Decodable {
            struct Race: Decodable { var `in`: Int?; var ago: Int?; var km: Double?; var up: Double?; var down: Double?; var run: Int? }
            struct Run: Decodable { var ago: Int; var sport: String?; var elapsed: Double; var moving: Double; var km: Double; var up: Double?; var down: Double? }
            struct Long: Decodable { var now: Double?; var now_km: Double?; var own: Double?; var own_km: Double? }
            struct Height: Decodable { var now: Double?; var own: Double? }
            var tag: String, race: Race, races: [Race], runs: [Run], long: Long, descent: Height, ascent: Height?
        }
        struct File: Decodable { var cases: [Case] }
        let cases = try JSONDecoder().decode(File.self, from: ServerVectors.data("race_build")).cases
        #expect(cases.count == 4)
        for x in cases {
            let runs = x.runs.enumerated().map { i, r in
                BuildUpRun(id: "v\(i)", sport: r.sport ?? "trail_run", startedAt: "\(day(-r.ago))T07:00:00+00:00", elapsedS: r.elapsed * 60, movingS: r.moving * 60,
                           distanceM: r.km * 1000, ascentM: r.up, descentM: r.down)
            }.sorted { $0.startedAt < $1.startedAt }
            let races = x.races.map { race(-$0.ago!, km: $0.km, priority: "B", run: $0.run.map { "v\($0)" }) } + [race(x.race.in!, km: x.race.km, down: x.race.down, up: x.race.up)]
            let work = try #require(OnTrackWork(OnTrackFacts(data: BuildUpData(runs: runs, races: races), today: today, timeZone: zone)))
            let beside = work.beside(work.earlier)
            func now(_ k: OnTrack.Kind) -> OnTrackWork.Amount? { work.amount(k, work.start, work.end) }
            func own(_ k: OnTrack.Kind) -> OnTrackWork.Amount? { beside.flatMap { work.amount(k, work.start - $0.shift, work.end - $0.shift) } }
            #expect(now(.longRun)?.value == x.long.now && now(.longRun)?.run?.metres == x.long.now_km.map { $0 * 1000 }, "\(x.tag)")
            #expect(own(.longRun)?.value == x.long.own && own(.longRun)?.run?.metres == x.long.own_km.map { $0 * 1000 }, "\(x.tag)")
            #expect(now(.descent)?.value == x.descent.now && own(.descent)?.value == x.descent.own, "\(x.tag)")
            if let up = x.ascent { #expect(now(.climb)?.value == up.now && own(.climb)?.value == up.own, "\(x.tag)") }
        }
    }

    @Test("eating on long runs, without the race's own")
    func fuel() throws {
        var d = twoRaces()
        d.fuel = [BuildUpFuel(localDate: day(-210), carbsGPerH: 60), BuildUpFuel(localDate: day(-205), carbsGPerH: 50),
                  BuildUpFuel(localDate: day(-23), carbsGPerH: 30), BuildUpFuel(localDate: day(-9), race: true, carbsGPerH: 90)]
        #expect(line(build(d), .fuel)?.beside == "Behind your last build: 55 g.")
    }

    @Test("what differs by no more than the tolerance is about the same")
    func tolerance() {
        typealias T = OnTrack.Tolerance
        #expect(T.standing(108, 120, .longRun) == .same && T.standing(107, 120, .longRun) == .behind && T.standing(133, 120, .longRun) == .ahead)
        #expect(T.standing(50, 60, .longRun) == .same) // Never less than ten minutes.
        #expect(T.standing(860, 1_000, .descent) == .same && T.standing(840, 1_000, .descent) == .behind && T.standing(200, 290, .descent) == .same)
        #expect(T.standing(1.5, 2, .strength) == .same && T.standing(1.4, 2, .strength) == .behind)
    }

    @Test("the demo's two states say something")
    func demo() throws {
        let raced = try #require(build(FixtureReads.buildUp(today: today, race: true, plan: false)))
        #expect(raced.title == "8 weeks to Pine Ridge 50" && raced.context.contains("Old Mill 50") && !raced.lines.isEmpty)
        let plan = try #require(build(FixtureReads.buildUp(today: today, race: true, plan: true)))
        #expect(plan.context.contains("beside the plan") && plan.next != nil)
        #expect(build(FixtureReads.buildUp(today: today, race: false, plan: false))?.invite != nil)
    }
}

@Suite("Is this week big?")
struct BigWeekTests {
    private let monday = "2026-12-07", last = "2026-11-30"
    private func facts(_ runs: [BuildUpRun], monday: String? = nil) -> BigWeek.Facts {
        BigWeek.Facts(monday: monday ?? self.monday, today: today, timeZone: zone, data: BuildUpData(runs: runs))
    }
    /// An hour on each Monday (-1 is Monday 7 December) and two on each Saturday.
    private let usual: [BuildUpRun] = {
        var out: [BuildUpRun] = []
        for w in 0...7 {
            out.append(run(-1 - 7 * w, 60, km: 10, down: 100, id: "m\(w)"))
            if w > 0 { out.append(run(4 - 7 * w, 120 + Double(w), km: 16, down: 400, id: "s\(w)")) }
        }
        return out
    }()

    @Test("a week still running is set beside the same days of the ones before")
    func soFar() throws {
        #expect(BigWeek.build(facts(usual)) == BigWeek(title: "Is this week big?", answer: "No, about your usual so far.", lines: []))
        let more = try #require(BigWeek.build(facts(usual + [run(0, 90, km: 14, down: 500, id: "x")])))
        #expect(more.answer == "Yes, bigger than usual so far.")
        #expect(more.lines.first == "Running time 2 h 30 min: more than in any of the 6 weeks before by this day (1 h).")
        #expect(more.lines.count == 2)
    }

    @Test("a full week, smaller")
    func smaller() throws {
        let w = try #require(BigWeek.build(facts(usual.filter { $0.id != "s1" }, monday: last)))
        #expect(w.title == "Was this week big?" && w.answer == "No, smaller than usual." && w.lines[0].hasPrefix("Running time 1 h: less than in any of the 6 weeks before ("))
        // A run with no figures may be what is missing.
        #expect(BigWeek.build(facts(usual.filter { $0.id != "s1" } + [run(-4, nil, id: "u")], monday: last))?.answer == "No, about your usual.")
    }

    @Test("the server's range, its cap and its hold are used, in their own words")
    func rules() throws {
        var f = facts(usual)
        let window = TrendWindow.ending(today, weeks: 12)
        func load(_ au: Double) -> LoadTrendData {
            LoadTrendData(window: window, weeks: [LoadWeek(weekStart: monday, inProgress: true, sessions: 2, ratedSessions: 2, estimatedSessions: 0, withheldSessions: 0,
                loadAu: au, loadAuEst: nil, coverageMet: true, usualWeeks: 6, usualMinAu: 900, usualMedianAu: 1_000, usualMaxAu: 1_200)], sides: [], days: [])
        }
        f.load = load(200)
        #expect(BigWeek.build(f)?.lines == [])
        f.load = load(1_300)
        #expect(BigWeek.build(f)?.lines == ["Training load 1,300, lifting and running: already above your usual week (900 to 1,200)."])
        f.hold = "Calf pain. Keep runs easy."
        #expect(BigWeek.build(f)?.lines.first == "Calf pain. Keep runs easy.")
        // A week that is over is not held by today.
        f.monday = last
        #expect(BigWeek.build(f)?.lines.contains("Calf pain. Keep runs easy.") == false)
    }

    @Test("beside the plan so far, only when apart")
    func plan() throws {
        var f = facts(usual)
        f.data.planned = [planned(-1, 60), planned(3, 200)]
        #expect(BigWeek.build(f)?.lines == [])
        f.data.planned = [planned(-1, 120), planned(3, 200)]
        #expect(BigWeek.build(f)?.lines == ["Behind the plan so far: it had 2 h of running, you ran 1 h."])
    }

    @Test("a week to come and a first month say nothing")
    func nothing() {
        #expect(BigWeek.build(facts(usual, monday: day(6))) == nil)
        #expect(BigWeek.build(facts(Array(usual.prefix(3)))) == nil)
    }

    @Test("the demo's week answers")
    func demo() async throws {
        let w = try #require(await BigWeek.read(FixtureReads(), monday: "2026-12-07", today: today, timeZone: zone, saysHold: true))
        #expect(!w.value.answer.isEmpty)
    }
}
