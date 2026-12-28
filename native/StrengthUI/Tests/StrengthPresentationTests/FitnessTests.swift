import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"

/// The demo's digests, made once.
private actor Made {
    static let one = Made()
    private var task: Task<(runs: [LongRun], digests: [FitnessDigest], routes: [RecordedRoute]), Never>?
    func get() async -> (runs: [LongRun], digests: [FitnessDigest], routes: [RecordedRoute]) {
        if task == nil {
            task = Task {
                let reads = FixtureReads(), runs = await reads.fitnessRuns(since: nil)?.value ?? []
                let digests = await reads.fitnessDigests(of: runs, digest: RunFitness.digest) { _, _ in }.digests
                return (runs, digests, await reads.fitnessRoutes()?.value ?? [])
            }
        }
        return await task!.value
    }
}

private func flat(_ metres: [Double], every: Double = 10, heights: [Double?]? = nil, heart: Double = 140) -> LongRun {
    var run = LongRun(id: "r", sport: "run", startedAt: "2026-12-01T07:00:00Z")
    run.streams = [ActivityStream(channel: "time", samples: metres.indices.map { Double($0) * every }), ActivityStream(channel: "distance", samples: metres),
                   ActivityStream(channel: "heart_rate", samples: metres.map { _ in heart }), ActivityStream(channel: "altitude", samples: heights ?? metres.map { _ in 100 })]
    run.elapsedS = Double(metres.count - 1) * every
    run.distanceM = metres.last
    run.hrSource = "chest_strap"
    return run
}

@Suite("Fitness: one run worked down")
struct RunFitnessTests {
    @Test("a best effort is the quickest stretch, stops and all")
    func efforts() throws {
        // 2 m/s, with 1 km at 4 m/s in the middle, and three minutes stood still after it.
        var m = [0.0]
        for i in 1...400 { m.append(m[i - 1] + (150..<175 ~= i ? 40 : 175..<193 ~= i ? 0 : 20)) }
        let d = RunFitness.digest(flat(m), nil)
        let one = try #require(d.efforts.first { $0.metres == 1_000 && !$0.isByTime })
        #expect(one.seconds == 250)
        let ten = try #require(d.efforts.first { $0.isByTime && $0.seconds == 600 })
        #expect(abs(ten.metres - 1_700) <= 1)
        #expect(!d.efforts.contains { $0.metres == 10_000 && !$0.isByTime })
    }

    @Test("a stretch run downhill is no best, and unknown heights are said, never taken for level")
    func downhill() throws {
        let m = (0...300).map { Double($0) * 30 }, fall = m.map { Optional(500 - $0 * 0.05) }
        #expect(RunFitness.digest(flat(m, heights: fall), nil).efforts.isEmpty)
        let unknown = RunFitness.digest(flat(m, heights: m.map { _ in nil }), nil).efforts
        #expect(!unknown.isEmpty && unknown.allSatisfy { !$0.knowsHeight })
    }

    @Test("a jump of the GPS is no best")
    func jump() {
        var m = (0...300).map { Double($0) * 30 }
        for i in 150...300 { m[i] += 900 }
        let one = RunFitness.digest(flat(m), nil).efforts.first { $0.metres == 1_000 && !$0.isByTime }
        #expect(one.map { $0.seconds > 1_000 / RunFitness.fastest } ?? true)
    }

    @Test("a treadmill gives no effort, no climb and no speed at a heart rate")
    func treadmill() {
        var r = flat((0...300).map { Double($0) * 30 })
        r.sport = "treadmill_run"
        #expect(RunFitness.digest(r, nil) == FitnessDigest(id: "r"))
    }

    @Test("nothing in a digest is a place")
    func noPlaces() async throws {
        let d = await Made.one.get().digests, text = String(decoding: try JSONEncoder().encode(d), as: UTF8.self)
        #expect(d.contains { $0.line != nil })
        #expect(!text.contains("lat") && !text.contains("45.0") && !text.contains("-30.0"))
        #expect(text.count / d.count < 6_000)
    }

    @Test("metres along the line and metres run are each other's way back")
    func line() async throws {
        let d = try #require(await Made.one.get().digests.first { $0.line != nil }?.line)
        for m in stride(from: 1_500.0, to: 6_000, by: 700) {
            let along = try #require(d.along(at: m)), back = try #require(d.run(at: along))
            #expect(abs(back - m) < 2)
        }
        // The first 200 m are cut off.
        #expect(abs((d.run(at: 0) ?? 0) - 200) < 40)
    }
}

@Suite("Fitness: the page")
struct FitnessTests {
    private func page(_ change: (inout [LongRun], inout [FitnessDigest]) -> Void = { _, _ in }, range: LookBack = .year) async -> Fitness {
        var (runs, digests, _) = await Made.one.get()
        change(&runs, &digests)
        return Fitness.build(digests, runs: runs, range: range, today: today, timeZone: utc)
    }

    @Test("the demo has gained, and says by how much")
    func demo() async throws {
        let f = await page(), s = try #require(f.speed), d = try #require(f.drift)
        #expect(s.sentence.contains("quicker than at the start of this time"))
        #expect(s.levels.count == 2 && s.levels[0].value > s.levels[1].value)
        #expect(d.sentence.contains("Your heart worked about") || d.sentence.contains("your heart worked about"))
        #expect(f.distances.map(\.id).contains("5 km") && f.times.map(\.id).contains("30 min"))
        #expect(f.hearts.contains("with a chest strap"))
    }

    @Test("long runs say it as effort for the same speed, never as metres to a beat")
    func drift() async throws {
        let d = try #require(await page().drift)
        #expect(d.sentence.contains("for the same speed late on") && d.rows.allSatisfy { $0.text.contains("hard") } && !(d.sentence + d.key).contains("heartbeat"), "\(d.sentence)")
        #expect(Fitness.harder(0.04) == "4% harder" && Fitness.harder(-0.02) == "2% less hard" && Fitness.harder(0.001) == "as hard")
    }

    @Test("heart rate only from runs with evidence of a strap")
    func strap() async {
        let none = await page { r, _ in for i in r.indices { r[i].hrSource = "wrist_optical"; r[i].beats = nil; r[i].hasBalance = false } }
        #expect(none.speed == nil && none.drift == nil)
        #expect(none.speedMissing.contains("shows a chest strap"))
        #expect(!none.distances.isEmpty)
    }

    @Test("road and trail are never one line")
    func kinds() async throws {
        let f = await page(), runs = await Made.one.get().runs, trail = Set(runs.filter { $0.sport == "trail_run" }.map(\.id))
        #expect(try #require(f.speed).dots.allSatisfy { !trail.contains($0.id) })
    }

    @Test("few runs are drawn, and nothing is said to have changed")
    func few() async throws {
        let f = await page { r, _ in r = Array(r.filter { $0.sport == "run" }.prefix(5)) }
        let s = try #require(f.speed)
        #expect(s.levels.isEmpty && s.sentence.contains("Too few runs yet"))
        let none = await page { r, _ in r = Array(r.filter { $0.sport == "run" }.prefix(1)) }
        #expect(none.speed == nil && !none.speedMissing.isEmpty)
    }

    @Test("a shorter time leaves out what was before it")
    func range() async throws {
        let f = await page(range: .quarter), since = try #require(Dates.dayNumber(LookBack.quarter.since(today)!))
        #expect(try #require(f.speed).dots.allSatisfy { $0.day >= since })
    }

    @Test("in miles the paces are to the mile, and races keep their names")
    func miles() async throws {
        await DistanceUnit.$override.withValue(.mi) {
            let f = await page()
            #expect(f.speed?.sentence.contains("/mi") == true)
            #expect(f.distances.map(\.id).contains("1 mile") && f.distances.map(\.id).contains("5 km") && !f.distances.map(\.id).contains("1 km"))
        }
    }

    @Test("no score, no ratio, no advice in its words")
    func words() async throws {
        let f = await page(), all = ([f.speed?.sentence, f.drift?.sentence, f.speed?.key, f.drift?.key, f.hearts, Fitness.effortsNote].compactMap { $0 } + Fitness.meaning).joined(separator: " ").lowercased()
        for w in ["score", "ready", "you should", "because", "ratio", "improv", "fitter"] { #expect(!all.contains(w), "\(w)") }
    }

    @Test("months are few enough to read, however long the time")
    func axis() {
        for days in [20, 90, 182, 365, 1_200, 4_000] {
            let a = MonthAxis([20_000, 20_000 + days])
            for letter in [8.4, 20] {
                let shown = AxisLabels.fit(a.ticks.map { AxisName(at: Double($0.day), label: $0.label) }, in: a.domain, width: 280, letter: letter)
                #expect(shown.count <= 7 && (days < 60 || !shown.isEmpty), "\(days) \(letter) \(shown)")
            }
        }
        #expect(!MonthAxis([20_000, 20_090]).ticks.isEmpty)
    }
}

@Suite("Climbs")
struct ClimbsTests {
    private func climbs(_ change: (inout [LongRun], inout [FitnessDigest], inout [RecordedRoute]) -> Void = { _, _, _ in }) async -> Climbs {
        var (runs, digests, routes) = await Made.one.get()
        change(&runs, &digests, &routes)
        return Climbs.build(digests, runs: runs, routes: routes, range: .year, today: today, timeZone: utc)
    }

    @Test("two climbs, each found on every run that went up it and on no other")
    func found() async throws {
        let c = await climbs().climbs
        #expect(c.count == 2)
        let long = try #require(c.first), short = try #require(c.last)
        #expect(long.passes.count == 12)
        #expect(short.passes.count == 8)
        #expect(long.latest.day >= long.best.day)
        #expect(long.passes.filter(\.isBest).count == 1)
        #expect(long.passes.map(\.seconds).min() == long.best.seconds)
    }

    @Test("timed as the watch did: the same length at its own speed")
    func times() async throws {
        let c = try #require(await climbs().climbs.first), runs = await Made.one.get().runs, digests = await Made.one.get().digests
        for p in c.passes {
            let d = try #require(digests.first { $0.id == p.activityId }), own = try #require(d.climbs.first), run = try #require(runs.first { $0.id == p.activityId })
            // Its own climb, found alone on its own heights, has other ends: near is right.
            let alone = try #require(d.seconds(at: own.to)) - d.seconds(at: own.from)!
            #expect(abs(alone - p.seconds) < alone * 0.12, "\(run.id)")
        }
    }

    @Test("down is not up, once is not again, and a run without a line has none")
    func not() async {
        #expect(await climbs { r, _, _ in r = r.filter { $0.id == "fit-hill-3" } }.climbs.isEmpty)
        #expect(await climbs { _, _, l in l = [] }.climbs.isEmpty)
        // The same line run the other way.
        let back = await climbs { r, _, l in
            r = r.filter { ["fit-hill-3", "fit-hill-4"].contains($0.id) }
            l = l.map { x in
                guard x.id == "fit-hill-4", let p = x.segments.first.map({ RouteDrawing.decode($0) }) else { return x }
                var x = x
                x.segments = [encodedLine(p.reversed())]
                return x
            }
        }
        #expect(back.climbs.isEmpty)
    }

    @Test("twice in one run is two times on one day")
    func twice() async throws {
        let one = try #require(await climbs().climbs.first)
        #expect(one.count == "12 times")
    }
}

func encodedLine(_ points: [(Double, Double)]) -> String {
    var out = "", before = (0, 0)
    for p in points {
        let now = (Int((p.0 * 1e5).rounded()), Int((p.1 * 1e5).rounded()))
        for n in [now.0 - before.0, now.1 - before.1] {
            var v = n < 0 ? ~(n << 1) : n << 1
            while v >= 0x20 {
                out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63)))
                v >>= 5
            }
            out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
        }
        before = now
    }
    return out
}

/// How often a change is said where there is none, and found where there is one.
@Suite("Fitness: how often a sentence is wrong")
struct FitnessRates {
    /// `FITNESS_CASES=20000 swift test --filter FitnessRates` for the figures in docs/decisions.md.
    static let cases = ProcessInfo.processInfo.environment["FITNESS_CASES"].flatMap(Int.init) ?? 2_000

    /// Share of made-up half years in which something is said. `wander` is a slow drift of form with no direction,
    /// as a share of the scatter; `gain` the true change from start to end, in scatters.
    static func said(_ runs: Int, wander: Double = 0, gain: Double = 0, days: Int = 182, heavy: Bool = false, least: Double = 0) -> Double {
        var n = 0
        for i in 0..<cases {
            var c = MadeUpRun.Chance(state: UInt64(i + 1) &* 6_151 &+ UInt64(runs))
            var slow = c.bell() * wander, at = 0
            let when = (0..<runs).map { _ in Int.random(in: 0...days, using: &c) }.sorted()
            let points = when.map { d -> MonthsChange.Point in
                // Six weeks is how long good and bad spells last.
                let keep = exp(-Double(d - at) / 42)
                slow = slow * keep + c.bell() * wander * (1 - keep * keep).squareRoot()
                at = d
                let odd = heavy && Double.random(in: 0..<1, using: &c) < 0.1 ? 3.0 : 1
                return .init(day: d, value: 100 + slow + c.bell() * odd + gain * Double(d) / Double(days))
            }
            if MonthsChange.of(points, least: least)?.isClear == true { n += 1 }
        }
        return Double(n) / Double(cases)
    }

    @Test("nothing changing is seldom called a change")
    func rates() {
        var worst = 0.0, worstWander = 0.0
        for runs in [10, 14, 25, 60] {
            let plain = Self.said(runs), odd = Self.said(runs, heavy: true), slow = Self.said(runs, wander: 0.5), found = Self.said(runs, gain: 3)
            print("RATES \(runs) runs: none \(plain), odd ones \(odd), slow wander \(slow), a true change of three scatters found \(found)")
            worst = max(worst, plain, odd)
            worstWander = max(worstWander, slow)
        }
        #expect(worst <= 0.02)
        #expect(worstWander <= 0.07)
        #expect(Self.said(25, gain: 3) > 0.6)
    }

    /// The whole way from samples: even runs through half a year, some hot, none getting better.
    @Test("from samples up: months of the same runner say nothing")
    func whole() {
        let years = max(6, Self.cases / 500)
        var speed = 0, drift = 0, told = 0
        for y in 0..<years {
            var runs: [LongRun] = []
            for k in 0..<18 {
                var c = MadeUpRun.Chance(state: UInt64(y * 100 + k + 5)), day = "2026-0\(6 + k / 6)-\(String(format: "%02d", 1 + (k % 6) * 5))"
                if k / 6 > 3 { day = "2026-10-01" }
                let form = 1 + 0.035 * c.bell(), isLong = k % 3 == 0
                var r = longRun(MadeUpRun(ground: isLong ? MadeUpRun.hills(15_000, steep: 0.1, seed: UInt64(k + 1)) : (0..<10).map { ($0 % 2 == 0 ? 700 : 300, $0 % 2 == 0 ? 0 : 0.03) },
                                          pace: 2.7 * form, fadeUp: 0.05, fadeFlat: 0.05, fadeDown: 0.05, heartDrift: 4 + 3 * c.bell(), every: 5, seed: UInt64(y * 1_000 + k)), sport: "run")
                r.id = "\(y)-\(k)"
                r.startedAt = "\(day)T07:00:00+00:00"
                r.hrSource = "chest_strap"
                runs.append(r)
            }
            let f = Fitness.build(runs.map { RunFitness.digest($0, nil) }, runs: runs, range: .year, today: "2026-09-15", timeZone: utc)
            if f.speed != nil { told += 1 }
            if f.speed?.levels.isEmpty == false { speed += 1 }
            if f.drift?.levels.isEmpty == false { drift += 1 }
        }
        print("RATES whole: \(years) half years, \(told) with a line, speed said \(speed), long runs said \(drift)")
        #expect(told == years)
        #expect(speed <= max(1, years / 20) && drift <= max(1, years / 20))
    }
}
