import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("Our own VO2 max")
struct OwnVO2MaxTests {
    private func heart(rest: Double = 50, top: [Double] = [190, 188, 187], nights: Int = 30, source: String? = "chest_strap") -> FitnessHeart {
        let peaks = top.enumerated().map { i, bpm -> LongRun in
            var r = LongRun(id: "\(i)", sport: "run", startedAt: "2026-10-01T06:00:00Z")
            r.maxHr = bpm
            r.hrSource = source
            return r
        }
        return FitnessHeart(resting: [Double](repeating: rest, count: nights), peaks: peaks)
    }
    private func steady(_ speed: Double, bpm: Double = 150, runs: Int = 20) -> OwnVO2Max.Steady {
        .init(bpm: bpm, runs: (0..<runs).map { .init(day: 20_000 + $0 * 7, speed: speed) })
    }

    @Test("the published figures: oxygen at 12 km/h, and what share a share of the reserve is")
    func published() {
        #expect(abs(OwnVO2Max.cost(12 / 3.6) - 41.07) < 0.01)
        #expect(abs(OwnVO2Max.share(ofReserve: 0.7) - 0.655) < 0.001)
    }

    @Test("a range around a known athlete, from the second highest heart rate")
    func level() throws {
        let o = try #require(OwnVO2Max(steady(3), heart()))
        // (150 - 50) / (188 - 50) of the reserve is 68.2% of VO2 max; 3 m/s costs 37.0.
        let v = OwnVO2Max.cost(3) / OwnVO2Max.share(ofReserve: 100.0 / 138)
        #expect(abs(o.dots[0].value - v) < 1e-9 && abs(v - 54.3) < 0.1, "\(v)")
        #expect(o.low == 50 && o.high == 65 && o.runs == 20, "\(o.low) \(o.high)")
    }

    @Test("without a resting or a highest heart rate it says nothing; neither is guessed")
    func missing() {
        #expect(OwnVO2Max(steady(3), heart(nights: 13)) == nil)
        #expect(OwnVO2Max(steady(3), heart(top: [190])) == nil)
        #expect(OwnVO2Max(steady(3), heart(source: "wrist")) == nil && OwnVO2Max(steady(3), heart(source: nil)) == nil)
        #expect(OwnVO2Max(steady(3), heart(top: [156, 155])) == nil, "no harder than the easy runs is no highest")
        let r = [VO2MaxReading(day: "2026-12-01", value: 50)]
        #expect(WatchVO2Max.build(r, pace: nil, steady: steady(3), heart: nil, range: .year, today: "2026-12-08")?.ours.contains("resting heart rate") == true)
        #expect(WatchVO2Max.build(r, pace: nil, range: .year, today: "2026-12-08")?.ours.contains("road runs with a chest strap") == true)
    }

    @Test("it goes the way the speed goes, whatever the two heart rates are")
    func sameWay() throws {
        for (rest, top) in [(45.0, 200.0), (60, 175)] {
            let s = OwnVO2Max.Steady(bpm: 150, runs: [2.8, 3.1, 2.9, 3.3].enumerated().map { .init(day: $0, speed: $1) })
            let o = try #require(OwnVO2Max(s, heart(rest: rest, top: [top, top])))
            #expect(o.dots[0].value < o.dots[2].value && o.dots[2].value < o.dots[1].value && o.dots[1].value < o.dots[3].value)
        }
    }

    @Test("its line and its level are the page's own trend, so the two never differ")
    func trend() throws {
        let runs = (0..<20).map { OwnVO2Max.Steady.Run(day: $0 * 7, speed: 3) }
        let o = try #require(OwnVO2Max(.init(bpm: 150, runs: runs, lines: [[.init(day: 0, speed: 2.8), .init(day: 133, speed: 3.2)]]), heart()))
        let share = OwnVO2Max.share(ofReserve: 100.0 / 138)
        #expect(o.lines[0].map(\.value) == [OwnVO2Max.cost(2.8) / share, OwnVO2Max.cost(3.2) / share])
        #expect(o.high == Int((OwnVO2Max.cost(3.2) / share * 1.2).rounded()))
    }

    /// `OWN_CASES=4000 swift test -c release --filter OwnVO2Max` for figures as close as those in docs/decisions.md.
    @Test("summer heat is not taken for fitness, and a real gain is found")
    func heat() {
        let cases = ProcessInfo.processInfo.environment["OWN_CASES"].flatMap(Int.init) ?? 60
        /// Told of a change, and told of a gain. `beats`: what a day 10 degrees over 15 adds.
        func told(_ beats: Double, gain: Double, runs: Int = 44, air: Bool = true) -> (any: Double, up: Double) {
            var any = 0, up = 0
            for i in 0..<cases {
                var c = MadeUpRun.Chance(state: UInt64(i + 1) &* 7_919)
                let v = Double.random(in: 35..<65, using: &c), economy: Double = 1 + 0.06 * c.bell(), own: Double = 10.43 + 4 * c.bell()
                let top: Double = 187 + 9 * c.bell(), rest: Double = 52 + 7 * c.bell(), phase = Double.random(in: 0..<2 * .pi, using: &c)
                var points: [HeldTrend.Point] = []
                for k in 0..<runs {
                    let d: Double = k == 0 ? 399 : Double.random(in: 0..<400, using: &c)
                    let warm: Double = 14 + 11 * sin(2 * .pi * d / 365 + phase) + 3 * c.bell(), extra: Double = beats * max(0, warm - 15) / 10
                    let truth: Double = v + gain * min(1, max(0, (d - 218) / 182))
                    let share: Double = (68 - 100 * extra / (top - rest) - own) / 90.95, oxygen: Double = max(5, truth * share) / economy
                    var a = 0.5, b = 9.0
                    for _ in 0..<40 { if OwnVO2Max.cost((a + b) / 2) < oxygen { a = (a + b) / 2 } else { b = (a + b) / 2 } }
                    // On the wrist it reads about 3 high.
                    let speed: Double = a * exp(0.03 * c.bell())
                    let watch: Double? = air ? (warm + 3 + 2 * c.bell()).rounded() : nil
                    let heat: Double? = RunHeat.share(nil, watch: watch)
                    points.append(HeldTrend.Point(id: "\(k)", day: 19_600 + Int(d), speed: speed, seconds: 1_800, heat: heat, off: 0, minute: 30))
                }
                let clear = HeldTrend(points, today: 20_000)?.changes.compactMap { $0 }.filter(\.isClear) ?? []
                any += clear.isEmpty ? 0 : 1
                up += clear.contains { $0.by > 0 } ? 1 : 0
            }
            return (Double(any) / Double(cases), Double(up) / Double(cases))
        }
        for (beats, runs, air, most) in [(0.0, 44, true, 0.01), (5, 44, true, 0.01), (5, 44, false, 0.02), (10, 44, true, 0.03), (5, 110, true, 0.02)] {
            let r = told(beats, gain: 0, runs: runs, air: air)
            print("RATES own, \(beats) beats, \(runs) runs, air \(air): \(r.any)")
            #expect(r.any <= max(most, 2 / Double(cases)), "\(beats) \(runs) \(r.any)")
        }
        let gain = told(5, gain: 4, runs: 110)
        print("RATES own, four points more: \(gain.up)")
        #expect(gain.up >= 0.75, "\(gain.up)")
    }

    @Test("the range holds the truth for 8 in 10 made-up athletes")
    func covers() throws {
        var seed: UInt64 = 5
        func unit() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
        func normal() -> Double { (-2 * log(max(1e-12, unit()))).squareRoot() * cos(2 * .pi * unit()) }
        var held = 0
        for _ in 0..<1_000 {
            let truth: Double = 35 + 30 * unit(), economy: Double = 1 + 0.06 * normal(), own: Double = 10.43 + 4 * normal()
            let top: Double = 187 + 9 * normal(), rest: Double = 52 + 7 * normal(), bpm: Double = rest + 0.68 * (top - rest)
            let share: Double = (68 - own) / 90.95, oxygen: Double = truth * share / economy
            var a = 0.5, b = 9.0
            for _ in 0..<40 { if OwnVO2Max.cost((a + b) / 2) < oxygen { a = (a + b) / 2 } else { b = (a + b) / 2 } }
            // The highest seen lies under the highest there is.
            let seen: Double = top + 4 * log(max(1e-9, unit()))
            guard let o = OwnVO2Max(steady(a, bpm: bpm), heart(rest: rest + 2 * normal(), top: [seen, seen])) else { continue }
            if Double(o.low) <= truth, truth <= Double(o.high) { held += 1 }
        }
        #expect((740...880).contains(held), "\(held)")
    }
}
