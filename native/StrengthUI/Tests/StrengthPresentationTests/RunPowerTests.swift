import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"

/// Watts at a heart rate for a made-up runner: 88 W to a metre a second on the level, 88 bpm at rest and 62 more at `pace`.
private func truth(_ bpm: Double, pace: Double) -> Double { (bpm - 88) / 62 * pace * 88 }

/// `uphill` is how much too high the watch reads on a climb; `gain` a day's error of the whole.
private func run(_ id: String, _ day: String, _ made: MadeUpRun, sport: String = "run", uphill: Double = 0, downhill: Double = 0, gain: Double = 1) -> LongRun {
    var r = longRun(made, sport: sport)
    (r.id, r.startedAt, r.hrSource) = (id, "\(day)T07:00:00+00:00", "chest_strap")
    let height = r.streams.first { $0.channel == "altitude" }!.samples.map { $0 ?? 0 }
    let i = r.streams.firstIndex { $0.channel == "power" }!, back = max(1, 30 / made.every)
    for k in height.indices {
        guard let w = r.streams[i].samples[k] else { continue }
        let rise = height[k] - height[max(0, k - back)], hill = 0.025 * made.pace * 30
        r.streams[i].samples[k] = (w * gain * (rise > hill ? 1 + uphill : rise < -hill ? 1 + downhill : 1)).rounded()
    }
    return r
}
private let flat: MadeUpRun.Ground = (0..<10).map { ($0 % 2 == 0 ? 700 : 300, $0 % 2 == 0 ? 0 : 0.01) }
private func day(_ ago: Int) -> String { Dates.day(fromNumber: Dates.dayNumber(today)! - ago) }
private func at(_ bpm: Double?, _ runs: [LongRun]) -> RunPower.AtHeart? {
    RunPower.atHeart(bpm, runs.map { RunFitness.digest($0, nil) }, runs: runs, timeZone: utc)
}

@Suite("Running power: one run")
struct RunPowerRunTests {
    @Test("watts at a heart rate are the runner's own, on the level and over hills")
    func value() throws {
        for (seed, ground) in [flat, MadeUpRun.hills(12_000, steep: 0.08, seed: 4), MadeUpRun.hills(12_000, steep: 0.12, seed: 9)].enumerated() {
            var runs: [LongRun] = []
            // A watch a fifth too high downhill, as the heart comes out of each descent.
            for k in 0..<6 { runs.append(run("\(k)", day(k * 6), MadeUpRun(ground: ground, pace: 2.8, every: 1, seed: UInt64(seed * 10 + k + 1)), downhill: 0.2)) }
            let got = try #require(at(150, runs)), now = try #require(got.now(Dates.dayNumber(today)!)), want = truth(150, pace: 2.8)
            print("POWER ground \(seed): \(got.points.map { Int($0.watts) }) against \(Int(want)), uphill \(got.uphill ?? -99)")
            #expect(got.points.count >= 4)
            #expect(abs(now / want - 1) < 0.05, "\(now) against \(want)")
        }
    }

    @Test("the best average over a time is the best there is, and stops count as nothing")
    func bests() throws {
        var c = MadeUpRun.Chance(state: 7)
        let t = (0..<2_400).map { Double($0) }
        var w: [Double?] = []
        for x in t {
            let v = 200 + 60 * sin(x / 300) + 20 * c.bell()
            w.append(x > 900 && x < 960 ? 0 : v)
        }
        let got = RunPower.bests(t, w, 15)
        #expect(got.map(\.seconds) == [300, 600, 1_800])
        for b in got {
            let n = Int(b.seconds)
            var slow = 0.0
            for i in 0..<(t.count - n) {
                var sum = 0.0
                for k in (i + 1)...(i + n) { sum += w[k] ?? 0 }
                slow = max(slow, sum / Double(n))
            }
            #expect(abs(b.watts - slow) <= 1)
        }
        // Ten minutes lost out of the middle are ten minutes of nothing.
        let holed = zip(t, w).filter { $0.0 < 600 || $0.0 > 1_200 }
        #expect(RunPower.bests(holed.map(\.0), holed.map(\.1), 15).first { $0.seconds == 1_800 }!.watts < got[2].watts * 0.75)
    }

    @Test("no power, a treadmill, or a heart nobody measured: nothing is made up")
    func none() {
        var r = run("a", today, MadeUpRun(ground: flat, every: 5))
        r.streams.removeAll { $0.channel == "power" }
        #expect(RunFitness.digest(r, nil).power == nil)
        #expect(RunFitness.digest(run("a", today, MadeUpRun(ground: flat, every: 5), sport: "treadmill_run"), nil).power == nil)
        var made = MadeUpRun(ground: flat, every: 5)
        made.hasHeart = false
        let p = RunFitness.digest(run("a", today, made), nil).power
        #expect(p?.hearts.isEmpty == true && p?.bests.isEmpty == false)
    }
}

@Suite("Running power: months")
struct RunPowerMonthsTests {
    private func months(_ n: Int = 12, _ change: (Int, inout LongRun) -> Void = { _, _ in }) -> [LongRun] {
        (0..<n).map { k in
            var r = run("r\(k)", day((n - 1 - k) * 12), MadeUpRun(ground: flat, pace: 2.7, every: 5, seed: UInt64(k + 40)))
            change(k, &r)
            return r
        }
    }
    private func page(_ runs: [LongRun], anchors: [RunAnchor] = [], zones: AthleteZones? = nil) -> Fitness {
        Fitness.build(runs.map { RunFitness.digest($0, nil) }, runs: runs, anchors: anchors, zones: zones, range: .year, today: today, timeZone: utc)
    }
    private func anchor(_ name: String, _ method: String, _ value: Double) -> RunAnchor {
        RunAnchor(anchor: name, method: method, confidence: "low", value: value, powerSource: name == "critical_power" ? "native" : nil, inUse: true, measuredOn: "2026-12-01", stale: false, staleReason: nil)
    }

    @Test("another source, another watch, a wrist: none is mixed in")
    func mixed() throws {
        func double(_ r: inout LongRun) { let i = r.streams.firstIndex { $0.channel == "power" }!; r.streams[i].samples = r.streams[i].samples.map { $0.map { $0 * 1.3 } } }
        let source = months { k, r in if k < 6 { double(&r); r.streams[r.streams.firstIndex { $0.channel == "power" }!].powerSource = "developer" } }
        let watch = months { k, r in if k < 6 { double(&r) }; r.device = k < 6 ? "old" : "new" }
        let wrist = months { k, r in if k < 6 { double(&r); r.hrSource = "wrist_optical" } }
        for runs in [source, watch, wrist] {
            let got = try #require(at(150, runs))
            #expect(got.points.map(\.id) == (6..<12).map { "r\($0)" })
        }
        // Bests are of one watch too.
        #expect(try #require(page(watch).power).bests.allSatisfy { b in (6..<12).contains { b.activityId == "r\($0)" } })
    }

    @Test("hills the watch reads too high, run only lately, are no gain")
    func biased() throws {
        let hills = MadeUpRun.hills(10_000, steep: 0.08, seed: 3)
        var runs: [LongRun] = []
        for k in 0..<16 {
            let isHilly = k >= 10 || k % 4 == 3
            let made = MadeUpRun(ground: isHilly ? hills : flat, pace: 2.7, every: 5, seed: UInt64(k + 90))
            runs.append(run("r\(k)", day((15 - k) * 10), made, uphill: 0.12))
        }
        let got = try #require(at(150, runs)), up = try #require(got.uphill)
        #expect(up > 8 && page(runs).power?.trend?.levels.isEmpty == true, "\(page(runs).power?.trend?.sentence ?? "none")")
    }

    @Test("another weight in the watch is found, and is no gain; a real gain is no change of the watch")
    func scale() throws {
        func half(_ step: Double, _ gain: Double) -> Fitness {
            var runs: [LongRun] = []
            for k in 0..<18 {
                let pace = 2.7 * (1 + gain * Double(k) / 17)
                let ground = k % 3 == 0 ? MadeUpRun.hills(9_000, steep: 0.08, seed: 6) : flat
                runs.append(run("r\(k)", day((17 - k) * 10), MadeUpRun(ground: ground, pace: pace, every: 5, seed: UInt64(k + 300)), gain: k < 9 ? 1 : 1 + step))
            }
            return page(runs)
        }
        let moved = try #require(half(0.06, 0).power?.trend), better = try #require(half(0, 0.12).power?.trend)
        #expect(moved.levels.isEmpty && moved.sentence.contains("% more for the same level running"), "\(moved.sentence)")
        #expect(better.levels.count == 2 && better.sentence.contains(" W more than at the start"), "\(better.sentence)")
        #expect(better.sentence.hasSuffix("How warm it was is not known for 18 of these 18 runs, so heat may be part of it.") && !better.sentence.contains("fitter"), "\(better.sentence)")
    }

    /// Thirty runs over six months, the newest `last` days ago, by a runner who stays the same; `heat` is the share of speed it takes from run `k` of 0 to 1.
    private func unchanged(last: Int = 0, heat: (Double) -> Double, byWatch: Bool = false) -> [LongRun] {
        var runs: [LongRun] = []
        for k in 0..<30 {
            let share = heat(Double(k) / 29)
            var r = run("r\(k)", day(last + (29 - k) * 6), MadeUpRun(ground: flat, pace: 2.7 * (1 - share), every: 5, seed: UInt64(k + 500)))
            if byWatch {
                let n = r.streams.first { $0.channel == "time" }!.samples.count
                r.streams.removeAll { $0.channel == "temperature" }
                r.streams.append(ActivityStream(channel: "temperature", samples: Array(repeating: 18 + share / 0.003, count: n)))
            } else {
                r.heat = RunHeatCost(slower: share, height: 120)
            }
            runs.append(r)
        }
        return runs
    }

    @Test("a summer that comes or goes is no loss and no gain, as for the pace beside it", arguments: [false, true])
    func heat(byWatch: Bool) throws {
        for (name, share) in [("rising", { 0.05 * $0 }), ("falling", { 0.05 * (1 - $0) })] as [(String, (Double) -> Double)] {
            let f = page(unchanged(heat: share, byWatch: byWatch)), said = try #require(f.power?.trend), pace = try #require(f.held.first)
            print("POWER heat \(name), by the watch \(byWatch): \(said.sentence) | \(pace.sentence)")
            #expect(!pace.saysChange && pace.sentence.contains("No clear change since June"), "\(pace.sentence)")
            #expect(said.levels.isEmpty && said.sentence.contains("no clear change"), "\(name): \(said.sentence)")
            // Evened out, they are those of a cool day.
            #expect(said.dots.allSatisfy { abs($0.value / truth(150, pace: 2.7) - 1) < 0.05 } || pace.bpm != 150)
        }
    }

    @Test("runs far from the usual height are left out, as they are for the pace, whatever range is shown")
    func height() throws {
        // A last month in the mountains, a tenth slower there.
        var runs = unchanged { _ in 0 }
        for k in 24..<30 {
            runs[k] = run("r\(k)", day((29 - k) * 6), MadeUpRun(ground: flat, pace: 2.43, every: 5, seed: UInt64(k + 500)))
            runs[k].heat = RunHeatCost(slower: 0, height: 2_300)
        }
        for range in [LookBack.year, .quarter] {
            let digests = runs.map { RunFitness.digest($0, nil) }
            let f = Fitness.build(digests, runs: runs, range: range, today: today, timeZone: utc)
            let pace = try #require(f.held.first), power = try #require(f.power?.trend)
            #expect(power.dots.map(\.id) == pace.dots.map(\.id) && !power.dots.contains { $0.id == "r27" }, "\(range): \(power.dots.map(\.id))")
            #expect(power.levels.isEmpty)
        }
    }

    @Test("the last run that can say was in June: nothing is called now, and nothing advised")
    func old() throws {
        let june = Dates.dayNumber(today)! - Dates.dayNumber("2026-06-21")!
        var runs = unchanged(last: june) { 0.05 * $0 }
        // Since then only the wrist was worn.
        for k in 0..<4 {
            var r = run("w\(k)", day(40 - k * 10), MadeUpRun(ground: flat, pace: 2.7, every: 5, seed: UInt64(k + 700)))
            r.hrSource = "wrist_optical"
            runs.append(r)
        }
        for anchors in [[], [anchor("aet_hr", "lab", 149)]] {
            let f = page(runs, anchors: anchors, zones: AthleteZones(powerSource: nil, hr: FixtureZones.bands([0, 134, 149, 160, 168]), speed: nil, power: nil, noise: nil))
            let p = try #require(f.power), said = try #require(p.trend), pace = try #require(f.held.first)
            #expect(said.sentence == pace.sentence && said.sentence.contains("so where you are now is not known"), "\(said.sentence) | \(pace.sentence)")
            #expect(p.act == nil && said.levels.isEmpty, "\(p.act ?? "")")
        }
    }

    @Test("what to do is said only from a threshold the athlete confirmed")
    func act() throws {
        var hills: [LongRun] = []
        for k in 0..<8 {
            let made = MadeUpRun(ground: MadeUpRun.hills(10_000, steep: 0.07, seed: 3), pace: 2.7, every: 5, seed: UInt64(k + 1))
            hills.append(run("r\(k)", day(k * 10), made))
        }
        let zones = AthleteZones(powerSource: nil, hr: FixtureZones.bands([0, 134, 149, 160, 168]), speed: nil, power: nil, noise: nil)
        let whole = page(hills, anchors: [anchor("aet_hr", "lab", 149)], zones: zones), known = try #require(whole.power)
        // The pace beside it is of the same heart rate, or there is none.
        #expect(whole.held.first.map { $0.bpm == 148 } ?? true, "\(whole.held.first?.sentence ?? "")")
        #expect(known.trend?.sentence.hasPrefix("At 148 bpm, the top of your zone 2, ") == true)
        #expect(known.act?.hasPrefix("On an easy climb, stay under about ") == true)
        let unknown = try #require(page(hills).power)
        #expect(unknown.act == "The top of your zone 2 is still an estimate. Set it under Your zones, and this can say what watts to stay under on an easy climb.")
        #expect(unknown.criticalAct?.hasPrefix("To find your critical power") == true)
        let floor = page(hills, anchors: [anchor("critical_power", "cp_floor", 268.9)])
        #expect(floor.power?.critical?.value == "269 W" && floor.power?.critical?.detail?.hasPrefix("Probably a little low") == true)
        #expect(floor.power?.criticalAct?.hasPrefix("To make it surer") == true)
        #expect(page(hills, anchors: [anchor("critical_power", "cp_efforts", 280)]).power?.criticalAct == nil)
    }

    @Test("no score, no fitter, and nothing about a runner without power")
    func words() throws {
        let p = try #require(page(months()).power)
        let all = ([p.trend?.sentence, p.trend?.key, p.act, p.criticalAct, PowerTrend.bestsNote].compactMap { $0 } + PowerTrend.meaning).joined(separator: " ").lowercased()
        for w in ["score", "ready", "you should", "fitter", "improv"] { #expect(!all.contains(w), "\(w)") }
        #expect(page(months { _, r in r.streams.removeAll { $0.channel == "power" } }).power == nil)
    }

    /// Half years of a runner who does not change, or who does. The watch is 4% off from day to day, the heart 2%,
    /// and it reads climbs 8% too high; flat runs and hilly ones come as they come. In the hot ones summer is 13 degrees warmer than
    /// the middle of the year and winter as much colder, it is humid, and heat costs each runner their own multiple of the usual.
    /// `FITNESS_CASES=50000` for the figures in docs/decisions.md.
    @Test("from samples up: the same runner is seldom said to have changed", arguments: [false, true])
    func rates(isHot: Bool) {
        let years = max(24, FitnessRates.cases / 250)
        var found: [Double: Int] = [:], wrong = 0, off: [Double] = []
        for gain in [0, 0.08, 0.15] {
            for y in 0..<years {
                var runs: [LongRun] = [], sky = MadeUpRun.Chance(state: UInt64(y + 1) &* 104_729)
                let phase = Double.random(in: 0..<2 * .pi, using: &sky), own = max(0, 1 + 0.5 * sky.bell())
                for k in 0..<20 {
                    var c = MadeUpRun.Chance(state: UInt64(y * 1_000 + k + 3))
                    let share = Double(k) / 19, isHilly = Double.random(in: 0..<1, using: &c) < 0.4
                    let ground = isHilly ? MadeUpRun.hills(9_000, steep: 0.08, seed: UInt64(y * 50 + k + 1)) : flat
                    let air = 14 + 13 * sin(phase + 2 * .pi * Double(k * 9) / 365) + 4 * sky.bell(), dew = min(air - 1, air - 6 + 3 * sky.bell())
                    let cost = Athlete.cost(air, dew, sun: 0.35), told = Athlete.cost(air + sky.bell(), dew + sky.bell(), sun: 0.35)
                    let pace = 2.7 * (1 + gain * share) * (1 + 0.02 * c.bell()) * (isHot ? exp(-own * cost) : 1)
                    let made = MadeUpRun(ground: ground, pace: pace, every: 5, seed: UInt64(y * 777 + k))
                    var r = run("\(y)-\(k)", day((19 - k) * 9), made, uphill: 0.08, gain: 1 + 0.04 * c.bell())
                    if isHot { r.heat = RunHeatCost(slower: told, height: 120) }
                    runs.append(r)
                }
                let f = page(runs), levels = f.power?.trend?.levels ?? []
                if levels.count == 2 {
                    if gain == 0 || levels[1].value > levels[0].value { found[gain, default: 0] += 1 } else { wrong += 1 }
                }
                if gain == 0, let now = at(150, runs)?.now(Dates.dayNumber(today)!) { off.append(now / truth(150, pace: 2.7) - 1) }
            }
        }
        off.sort { abs($0) < abs($1) }
        let far = off[Int(Double(off.count) * 0.95)]
        print("RATES power, hot summers \(isHot): of \(years) half years, said with no change \(found[0] ?? 0), 8% \(found[0.08] ?? 0), 15% \(found[0.15] ?? 0), a gain called a loss \(wrong); off by up to \((far * 1_000).rounded() / 10)% 95 times in 100")
        #expect((found[0] ?? 0) <= max(1, years / 20) && wrong == 0)
        #expect((found[0.15] ?? 0) >= years * 2 / 5 && abs(far) < (isHot ? 0.08 : 0.06))
    }
}
