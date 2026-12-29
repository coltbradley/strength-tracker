import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"

/// A made-up year of someone whose fitness is known.
struct Athlete: Sendable {
    /// Share faster by today, over the last `over` days.
    var gain = 0.0, over = 182.0
    /// How one run differs from the next.
    var noise = 0.03
    var perWeek = 3.0, strap = 0.7
    /// Slower for each degree over 15, and how far summer is from winter.
    var heat = 0.003, summer = 9.0
    /// Spells of form that pass in three weeks.
    var spells = 0.0
    /// Whether the watch has a thermometer.
    var hasAir = true
    /// Beats the runs of summer lie from those of winter.
    var shift = 0.0
    /// Slower still for each degree of dew point over 14, and a third less of all of it once summer is there.
    var humid = 0.0
    /// Whether a weather service knows the hours of the runs.
    var hasWeather = false
    /// Share of the runs at 2,300 m, a tenth slower there.
    var high = 0.0

    /// `heat_slower(wbgt_c(...))`, the server's.
    static func cost(_ temp: Double, _ dew: Double, sun: Double) -> Double {
        func damp(_ t: Double) -> Double { exp(17.625 * t / (243.04 + t)) }
        let rh = 100 * damp(min(dew, temp)) / damp(temp)
        let globe = 0.735 * temp + 0.0374 * rh + 0.00292 * temp * rh + 7.619 * sun - 4.557 * sun * sun - 0.0572 * 2 - 4.064
        return 0.004 * max(0, globe - 13)
    }

    /// The runs, their digests and the zone edge at 145.
    func made(_ seed: Int, days: Int = 400) -> (runs: [LongRun], digests: [FitnessDigest]) {
        var c = MadeUpRun.Chance(state: UInt64(seed + 1) &* 7_919), runs: [LongRun] = [], digests: [FitnessDigest] = []
        let end = Dates.dayNumber(today)!, phase = Double.random(in: 0..<2 * .pi, using: &c), turn = Double.random(in: 0..<2 * .pi, using: &c)
        // Within a run a beat more is about 1% more speed, though not for everyone.
        let beat = Double.random(in: 0.008..<0.0125, using: &c), drift = Double.random(in: 0.0002..<0.001, using: &c)
        let newest = Int.random(in: 0..<5, using: &c)
        var spell = 0.0, before = 0
        // Its own draws, so the other athletes stay who they were.
        var sky = MadeUpRun.Chance(state: UInt64(seed + 1) &* 104_729)
        for d in 0..<days {
            let ago = days - 1 - d
            guard ago == newest || Double.random(in: 0..<1, using: &c) < perWeek / 7 * strap else { continue }
            let year = 2 * Double.pi * Double(d) / 365, air = 14 + summer * sin(year + phase) + 4 * c.bell()
            let keep = exp(-Double(d - before) / 21)
            spell = spell * keep + spells * (1 - keep * keep).squareRoot() * c.bell()
            before = d
            let dew = min(air - 1, air - 8 + 4 * sky.bell()), used = humid > 0 ? 1 - 0.33 * max(0, sin(year + phase)) : 1
            let isHigh = Double.random(in: 0..<1, using: &sky) < high && ago < 120
            let warmth = used * (heat * max(0, air - 15) + humid * max(0, dew - 14))
            // Now and then a bad day is a very bad one.
            let odd = Double.random(in: 0..<1, using: &c) < 0.08 ? 2.2 : 0.9
            let form = gain * min(1, max(0, (over - Double(ago)) / over)) + spell + noise * odd * c.bell() - warmth - (isHigh ? 0.11 : 0)
            let mean = 138 + 4 * c.bell() + shift * sin(year + turn), minute = Double.random(in: 18...42, using: &c), id = "\(seed)-\(d)"
            let level = [-7.5, -2.5, 2.5, 7.5].map { off -> FitnessDigest.Level in
                let bpm = mean + off, s = abs(off) < 5 ? 900.0 : 420, at = minute + off
                return .init(bpm: bpm, seconds: s, metres: s * 2.8 * exp(form + beat * (bpm - 145) - drift * (at - 30)), minute: at)
            }
            var run = LongRun(id: id, sport: "run", startedAt: "\(Dates.day(fromNumber: end - ago))T07:00:00Z"), digest = FitnessDigest(id: id, level: level)
            run.hrSource = "chest_strap"
            // On the wrist it reads about 3 high.
            if hasAir { digest.air = (air + 3 + 2 * c.bell()).rounded() }
            if hasWeather {
                let shown = air + sky.bell()
                run.heat = RunHeatCost(slower: Self.cost(shown, dew + sky.bell(), sun: Double.random(in: 0.1...0.6, using: &sky)), height: isHigh ? 2_300 : 120)
            }
            runs.append(run)
            digests.append(digest)
        }
        return (runs, digests)
    }

    func held(_ seed: Int) -> Fitness.Held? {
        let (runs, digests) = made(seed)
        return Fitness.build(digests, runs: runs, zones: FitnessHeldTests.zones, range: .year, today: today, timeZone: utc).held.first
    }
}

@Suite("Pace at the top of zone 2")
struct FitnessHeldTests {
    /// Zone 3 starts at 145, threshold is 165.
    static let zones = AthleteZones(powerSource: nil, hr: FixtureZones.bands([0, 130, 145, 157, 165]), speed: nil, power: nil, noise: nil)

    private func page(_ a: Athlete, _ seed: Int = 3, zones: AthleteZones? = zones, range: LookBack = .year, today day: String = today,
                      change: (inout [LongRun], inout [FitnessDigest]) -> Void = { _, _ in }) -> Fitness {
        var (runs, digests) = a.made(seed)
        change(&runs, &digests)
        return Fitness.build(digests, runs: runs, zones: zones, range: range, today: day, timeZone: utc)
    }

    @Test("a gain is said at the zone's own heart rate, in seconds, against a month by name")
    func gain() throws {
        let h = try #require(page(Athlete(gain: 0.1)).held.first)
        #expect(h.title == Fitness.heldTitle && h.saysChange)
        #expect(h.sentence.hasPrefix("At 144 bpm you now run ") && h.sentence.contains(" s faster than a year ago."), "\(h.sentence)")
        #expect(h.steps.contains { $0.when == "6 months ago" && $0.isClear && $0.change.hasSuffix("s faster now") })
        #expect(!h.lines.isEmpty && h.lines[0].levels.allSatisfy { $0.quick < $0.value && $0.value < $0.slow })
        #expect(h.dots.count == h.rows.count)
    }

    @Test("a loss is said as plainly")
    func loss() throws {
        let h = try #require(page(Athlete(gain: -0.1)).held.first)
        #expect(h.sentence.contains("s slower than"), "\(h.sentence)")
    }

    @Test("no change is said with what would not show yet")
    func none() throws {
        let h = try #require(page(Athlete(noise: 0.02)).held.first)
        #expect(h.sentence.contains("No clear change since a year ago.") && h.note?.contains("would not show yet") == true, "\(h.sentence)")
        #expect(h.steps.allSatisfy { !$0.isClear && $0.change == "no clear change" })
    }

    @Test("up over the year and down since the summer are both said")
    func both() throws {
        let points = (0..<130).map { i -> HeldTrend.Point in
            let ago = 390 - i * 3, up = 0.14 * min(1, Double(390 - ago) / 200), down = 0.09 * max(0, 1 - Double(ago) / 120)
            return .init(id: "\(i)", day: 20_000 - ago, speed: 2.8 * exp(up - down + (i % 2 == 0 ? 0.006 : -0.006)), seconds: 2_000, heat: 0, off: 0, minute: 30)
        }
        let t = try #require(HeldTrend(points, today: 20_000))
        #expect(t.changes[3].map { $0.isClear && $0.by > 0 } == true && t.changes[1].map { $0.isClear && $0.by < 0 } == true)
    }

    @Test("the newest run long ago: where it is now is not known")
    func old() throws {
        let h = try #require(page(Athlete(), today: "2027-03-01").held.first)
        #expect(h.sentence.contains("where you are now is not known") && h.steps.isEmpty && !h.saysChange, "\(h.sentence)")
    }

    @Test("without zones, or with few runs near the edge, it is the heart rate run most at, and says so")
    func elsewhere() throws {
        let without = try #require(page(Athlete(), zones: nil).held.first)
        #expect(without.title == Fitness.heldTitleElse && without.sentence.hasPrefix("At 140 bpm") && without.note?.contains("Few of your runs") != true)
        let low = AthleteZones(powerSource: nil, hr: FixtureZones.bands([0, 100, 112, 157, 165]), speed: nil, power: nil, noise: nil)
        let far = try #require(page(Athlete(), zones: low).held.first)
        #expect(far.title == Fitness.heldTitleElse && far.note?.contains("top of your zone 2, 111 bpm") == true)
    }

    @Test("only zones that enough recent runs come near have a pace, and a harder one is never slower")
    func zonePaces() {
        func paces(_ day: String = today, _ zones: AthleteZones = FitnessHeldTests.zones) -> [Fitness.ZonePace] {
            let (runs, digests) = Athlete().made(3)
            return Fitness.inZones(digests, runs: runs, zones: zones, since: 0, today: day, timeZone: utc).paces
        }
        let now = paces()
        #expect(now.contains { $0.zone == 2 && $0.bpm == 144 } && !now.contains { $0.zone >= 4 }, "\(now)")
        #expect(zip(now, now.dropFirst()).allSatisfy { $0.speed < $1.speed })
        #expect(paces("2027-03-01").isEmpty)
        // Zone 2 far below what is run: nothing is said of it.
        #expect(!paces(today, AthleteZones(powerSource: nil, hr: FixtureZones.bands([0, 100, 112, 157, 165]), speed: nil, power: nil, noise: nil)).contains { $0.zone <= 2 })
    }

    @Test("threshold stands beside it only where runs were held there")
    func threshold() throws {
        #expect(page(Athlete()).held.count == 1)
        let some = page(Athlete(gain: 0.1)) { _, d in
            for i in d.indices where i % 3 == 0 {
                let v = d[i].level[1].metres / d[i].level[1].seconds * 1.25
                d[i].level.append(.init(bpm: 165, seconds: 900, metres: 900 * v, minute: 30))
            }
        }
        let hard = try #require(some.held.last)
        #expect(some.held.count == 2 && hard.kind == .threshold && hard.sentence.hasPrefix("At 165 bpm"))
    }

    @Test("a shorter range changes what is drawn, never what is said")
    func range() throws {
        let year = try #require(page(Athlete(gain: 0.08)).held.first), quarter = try #require(page(Athlete(gain: 0.08), range: .quarter).held.first)
        #expect(year.sentence == quarter.sentence && year.steps == quarter.steps && quarter.dots.count < year.dots.count)
        let since = Dates.dayNumber(LookBack.quarter.since(today)!)!
        #expect(quarter.dots.allSatisfy { $0.day >= since } && quarter.lines.allSatisfy { $0.levels.allSatisfy { $0.day >= since } })
    }

    @Test("a slipped strap is left out")
    func slipped() throws {
        let clean = try #require(page(Athlete(noise: 0.02)).held.first)
        let odd = try #require(page(Athlete(noise: 0.02)) { _, d in for i in d[40].level.indices { d[40].level[i].metres *= 1.5 } }.held.first)
        #expect(odd.dots.count == clean.dots.count - 1)
    }

    @Test("in miles the seconds are a mile's")
    func miles() throws {
        try DistanceUnit.$override.withValue(.mi) {
            let h = try #require(page(Athlete(gain: 0.1)).held.first)
            #expect(h.sentence.contains("/mi") && h.rows.allSatisfy { $0.text.hasSuffix("/mi") })
        }
    }

    @Test("degrees on the watch are the middle ones after ten minutes")
    func air() {
        var run = LongRun(id: "r", sport: "run", startedAt: "2026-12-01T07:00:00Z")
        let time = (0..<300).map { Double($0) * 10 }
        run.streams = [ActivityStream(channel: "time", samples: time), ActivityStream(channel: "temperature", samples: time.map { $0 < 600 ? 28 : 11 })]
        #expect(RunFitness.air(run) == 11)
        run.streams.removeLast()
        #expect(RunFitness.air(run) == nil)
    }
}

/// How often a change is said where there is none, and found where there is one.
@Suite("Pace at the top of zone 2: how often a sentence is wrong")
struct HeldRates {
    /// `HELD_CASES=1000 swift test -c release --filter HeldRates` for the figures in docs/decisions.md.
    static let cases = ProcessInfo.processInfo.environment["HELD_CASES"].flatMap(Int.init) ?? 60

    /// Share of athletes told of a change; and for 1, 3, 6 and 12 months, the share told of it the right way round.
    static func told(_ a: Athlete, _ cases: Int = cases) async -> (any: Double, right: [Double], wrong: Double) {
        await withTaskGroup(of: (Bool, [Bool], Bool).self) { group in
            for i in 0..<cases {
                group.addTask {
                    let clear = a.held(i)?.steps.filter(\.isClear) ?? []
                    let right = clear.filter { $0.change.contains(a.gain < 0 ? "slower" : "faster") }
                    return (!clear.isEmpty, HeldTrend.asked.map { ago in right.contains { $0.id == ago } }, right.count < clear.count)
                }
            }
            var any = 0.0, right = [0.0, 0, 0, 0], wrong = 0.0
            for await r in group {
                any += r.0 ? 1 : 0
                wrong += r.2 ? 1 : 0
                for k in 0..<4 { right[k] += r.1[k] ? 1 : 0 }
            }
            let n = Double(cases)
            return (any / n, right.map { $0 / n }, wrong / n)
        }
    }

    @Test("someone who does not change is hardly ever told of one")
    func still() async {
        let all: [(String, Athlete, Double)] = [
            ("as usual", Athlete(), 0.02), ("even runs", Athlete(noise: 0.02), 0.02), ("uneven runs", Athlete(noise: 0.045), 0.02),
            ("five a week", Athlete(perWeek: 5, strap: 0.9), 0.02), ("two a week", Athlete(perWeek: 2, strap: 0.6), 0.02),
            ("heat costs nothing", Athlete(heat: 0), 0.02), ("heat costs double, hot summers", Athlete(heat: 0.006, summer: 13), 0.05),
            ("hot humid summers, by the watch", Athlete(heat: 0.005, summer: 13, humid: 0.003), 0.05),
            ("hot humid summers, by the weather", Athlete(heat: 0.005, summer: 13, humid: 0.003, hasWeather: true), 0.02),
            ("mild summers, by the weather", Athlete(hasWeather: true), 0.02), ("heat costs nothing, by the weather", Athlete(heat: 0, summer: 13, hasWeather: true), 0.02),
            ("a third of the last months in the mountains", Athlete(hasWeather: true, high: 0.35), 0.02),
            ("no thermometer", Athlete(hasAir: false), 0.05), ("harder in summer", Athlete(shift: 5), 0.02),
            ("spells of 1%", Athlete(spells: 0.01), 0.02), ("spells of 1.5%", Athlete(spells: 0.015), 0.02), ("spells of 2%", Athlete(spells: 0.02), 0.03),
            ("spells of 2%, five a week", Athlete(perWeek: 5, strap: 0.9, spells: 0.02), 0.03),
        ]
        for (name, a, most) in all {
            let r = await Self.told(a)
            print("RATES held still, \(name): \(r.any)")
            #expect(r.any <= max(most, 2 / Double(Self.cases)), "\(name)")
        }
    }

    @Test("a real change is found, and never the wrong way round")
    func real() async {
        let all: [(String, Athlete, Int, Double)] = [
            ("3% in 6 months", Athlete(gain: 0.03), 2, 0), ("5% in 6 months", Athlete(gain: 0.05), 2, 0.1), ("8% in 6 months", Athlete(gain: 0.08), 2, 0.75),
            ("5% in 3 months", Athlete(gain: 0.05, over: 91), 1, 0), ("5% in a year", Athlete(gain: 0.05, over: 365), 3, 0.35), ("8% in 6 months, spells of 1.5%", Athlete(gain: 0.08, spells: 0.015), 2, 0.6),
            ("8% in 6 months, two a week", Athlete(gain: 0.08, perWeek: 2, strap: 0.6), 2, 0.6), ("8% in 6 months, hot humid summers, by the watch", Athlete(gain: 0.08, heat: 0.005, summer: 13, humid: 0.003), 2, 0.6),
            ("8% in 6 months, hot humid summers, by the weather", Athlete(gain: 0.08, heat: 0.005, summer: 13, humid: 0.003, hasWeather: true), 2, 0.6),
            ("8% lost in 6 months", Athlete(gain: -0.08), 2, 0.75),
        ]
        for (name, a, at, least) in all {
            let r = await Self.told(a)
            print("RATES held real, \(name): 1, 3, 6, 12 months \(r.right), wrong way \(r.wrong)")
            #expect(r.right[at] >= least && r.wrong <= 0.02, "\(name)")
        }
    }

    /// The whole way from samples, with hills, stops and a heart that drifts.
    @Test("from samples up: nothing where nothing changes, and 8% in half a year found")
    func whole() {
        let years = max(4, Self.cases / 40)
        func held(_ y: Int, gain: Double) -> Fitness.Held? {
            var runs: [LongRun] = [], digests: [FitnessDigest] = []
            for k in 0..<100 {
                var c = MadeUpRun.Chance(state: UInt64(y * 1_000 + k + 5))
                let ago = 398 - k * 4, form = 0.03 * c.bell() + gain * min(1, max(0, (182 - Double(ago)) / 182))
                var r = longRun(MadeUpRun(ground: (0..<10).map { ($0 % 2 == 0 ? 800 : 300, $0 % 4 == 1 ? 0.03 : $0 % 4 == 3 ? -0.03 : 0.003) }, pace: 2.7 * exp(form),
                                          heartDrift: 4 + 3 * c.bell(), every: 5, seed: UInt64(y * 1_000 + k)), sport: "run")
                r.id = "\(y)-\(k)"
                r.startedAt = "\(Dates.day(fromNumber: Dates.dayNumber(today)! - ago))T07:00:00Z"
                r.hrSource = "chest_strap"
                digests.append(RunFitness.digest(r, nil))
                r.streams = []
                runs.append(r)
            }
            return Fitness.build(digests, runs: runs, range: .year, today: today, timeZone: utc).held.first
        }
        var still = 0, found = 0
        for y in 0..<years {
            if held(y, gain: 0)?.saysChange == true { still += 1 }
            if let h = held(y, gain: 0.08), h.saysChange, h.sentence.contains("faster") { found += 1 }
        }
        print("RATES held whole: \(years) athletes, said of nothing \(still), of 8% \(found)")
        #expect(still <= max(1, years / 25) && found * 4 >= years * 3)
    }
}
