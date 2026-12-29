import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let today = "2026-12-08"

/// A reading every three days for a year, wobbling half a point.
private func readings(from a: Double, to b: Double, every: Int = 3, days: Int = 360, wobble: Double = 0.5, ending: Int = 1) -> [VO2MaxReading] {
    let last = Dates.dayNumber(today)! - ending
    var out: [VO2MaxReading] = []
    for d in stride(from: 0, through: days, by: every) {
        let at: Double = Double(d) / Double(days), off: Double = (d / every) % 2 == 0 ? wobble : -wobble
        out.append(VO2MaxReading(day: Dates.day(fromNumber: last - days + d), value: a + (b - a) * at + off))
    }
    return out
}

/// The page's own answer over the same year; three runs cannot say.
private func pace(from a: Int, to b: Int, runs: Int = 40) -> Fitness.Held {
    let steps = runs < 10 ? [] : [Fitness.Held.Step(id: 365, when: "A year ago", pace: "", change: "", isClear: a != b, by: b - a)]
    return Fitness.Held(kind: .easy, title: "", sentence: "", steps: steps, dots: [], lines: [], axis: MonthAxis([1, 2]), rows: [], key: "", spoken: "",
                        saysChange: a != b, isAtEdge: true, bpm: 150, isTrail: false, heat: OwnHeat(times: 1, error: 0.5))
}

@Suite("VO2 max from the watch")
struct WatchVO2MaxTests {
    private func build(_ r: [VO2MaxReading], _ s: Fitness.Held?, _ range: LookBack = .year) throws -> WatchVO2Max {
        try #require(WatchVO2Max.build(r, pace: s, range: range, today: today))
    }

    @Test("it never gives a second answer: agreeing, differing or alone, it says how it stands to the first")
    func besides() throws {
        let up = readings(from: 47, to: 53), down = readings(from: 53, to: 47), flat = readings(from: 50, to: 50)
        let quicker = pace(from: 330, to: 300), slower = pace(from: 300, to: 330), same = pace(from: 315, to: 315)

        let both = try build(up, quicker)
        #expect(both.sentence == "Your watch says up about 4: around 48 then, 52 now.", "\(both.sentence)")
        #expect(both.beside == "Your runs say the same." && both.next == "Time to test your threshold again.")
        let fell = try build(down, slower)
        #expect(fell.sentence.hasPrefix("Your watch says down about 4") && fell.beside == both.beside && fell.next == nil)

        for (r, s) in [(up, slower), (down, quicker)] {
            let m = try build(r, s)
            #expect(m.beside == "Your runs don't show it: go by the pace at the top of zone 2.")
            #expect(m.next == nil, "no advice from the one not to go by")
        }
        for r in [up, down] { #expect(try build(r, same).beside == "Your runs don't show it: go by the pace at the top of zone 2.") }
        for s in [nil, pace(from: 330, to: 300, runs: 3)] { #expect(try build(up, s).beside?.contains("Too few runs with a chest strap to check") == true) }
        #expect(try build(flat, quicker).beside == "Your runs show a gain: go by the pace at the top of zone 2.")
        #expect(try build(flat, slower).beside?.hasPrefix("Your runs show a loss") == true)
        let quiet = try build(flat, same)
        #expect(quiet.sentence == "Your watch says no clear change: around 50." && quiet.beside == "Your runs say the same." && quiet.next == nil)
    }

    @Test("a year's gain is not held against a quarter's readings")
    func sameTime() throws {
        #expect(try build(readings(from: 50, to: 50, days: 85), pace(from: 330, to: 300), .quarter).beside == nil)
    }

    @Test("a change the pace card is only sure of over a longer time bears the watch out, if the shorter one leans that way")
    func longer() throws {
        func held(_ year: Int, _ half: Int) -> Fitness.Held {
            var h = pace(from: 330, to: 330 + year)
            h.steps.insert(.init(id: 182, when: "", pace: "", change: "", isClear: false, by: half), at: 0)
            return h
        }
        let up = readings(from: 47, to: 54, days: 176), flat = readings(from: 50, to: 50, days: 176)
        #expect(try build(up, held(-23, -16)).beside == "Your runs say the same.")
        for h in [held(-23, 4), held(23, 4), held(0, -16)] { #expect(try build(up, h).beside?.hasPrefix("Your runs don't show it") == true) }
        #expect(try build(flat, held(-23, -16)).beside == nil && build(flat, held(0, -16)).beside == "Your runs say the same.")
    }

    @Test("our own line stands without the watch's, and says nothing of a change")
    func alone() throws {
        let runs = (0..<30).map { OwnVO2Max.Steady.Run(day: 20_000 + $0 * 7, speed: 3) }
        let peaks = [190.0, 188].map { bpm -> LongRun in
            var r = LongRun(id: "\(bpm)", sport: "run", startedAt: "2026-10-01T06:00:00Z")
            r.maxHr = bpm
            r.hrSource = "chest_strap"
            return r
        }
        func card(_ n: Int, _ heart: FitnessHeart?) -> WatchVO2Max? {
            let r = Array(runs.prefix(n))
            return WatchVO2Max.build([], pace: pace(from: 330, to: 300), steady: .init(bpm: 150, runs: r, lines: [r]), heart: heart, range: .year, today: today)
        }
        let heart = FitnessHeart(resting: [Double](repeating: 50, count: 20), peaks: peaks)
        let c = try #require(card(30, heart))
        #expect(c.sentence == "Probably 50 to 65, from 30 runs." && c.ours.contains("not a lab test") && c.own.count == 1 && c.beside == nil && c.next == nil, "\(c.sentence)")
        #expect(c.key == "The line is ours, from your runs.")
        #expect(card(7, heart) == nil && card(30, nil) == nil)
    }

    @Test("old readings are not held against runs of today")
    func oldReadings() throws {
        let m = try build(readings(from: 47, to: 53, ending: 60), pace(from: 330, to: 300))
        #expect(m.beside == nil && m.next == nil && m.last != nil)
    }

    @Test("a move inside the usual wobble, or under two points, is not said")
    func wobble() throws {
        #expect(try build(readings(from: 49, to: 51.5, wobble: 0.2), nil).sentence.hasPrefix("Your watch says no clear change"))
        #expect(try build(readings(from: 48, to: 52, wobble: 2), nil).sentence.hasPrefix("Your watch says no clear change"))
    }

    @Test("a threshold tested since it rose is not asked for again; the watch's own is no test")
    func tested() throws {
        func next(_ method: String, _ day: String) -> String? {
            let a = RunAnchor(anchor: "lthr", method: method, confidence: "high", value: 168, inUse: true, measuredOn: day, stale: false)
            return WatchVO2Max.build(readings(from: 47, to: 53), pace: pace(from: 330, to: 300), anchors: [a], range: .year, today: today)?.next
        }
        #expect(next("tt_30min", "2026-11-20") == nil)
        #expect(next("tt_30min", "2026-03-01") != nil && next("watch_estimate", "2026-11-20") != nil)
    }

    @Test("under nine months it asks for three points")
    func soon() throws {
        // Thirds differ by two thirds of the whole.
        #expect(try build(readings(from: 48, to: 51.9, days: 85), nil, .quarter).sentence.hasPrefix("Your watch says no clear change"))
        #expect(try build(readings(from: 48, to: 51.9), nil).sentence.hasPrefix("Your watch says up about"))
        let m = try build(readings(from: 47, to: 52.4, days: 85), nil, .quarter)
        #expect(m.sentence.hasPrefix("Your watch says up about") && !m.line.isEmpty, "\(m.sentence)")
    }

    @Test("few readings are one number and no picture; none is no card")
    func few() throws {
        let m = try build(readings(from: 50, to: 50, days: 30), pace(from: 330, to: 300))
        #expect(m.sentence == "Your watch says around 50. Too few readings yet to say whether it changes." && m.line.isEmpty && m.beside == nil && m.next == nil)
        #expect(WatchVO2Max.build([], pace: nil, range: .all, today: today) == nil)
        #expect(WatchVO2Max.build([VO2MaxReading(day: "2024-01-01", value: 50)], pace: nil, range: .quarter, today: today) == nil)
    }

    @Test("the band holds the usual reading, and is never narrower than the point a watch shows")
    func band() throws {
        let calm = try build(readings(from: 50, to: 50, wobble: 0.1), nil), wild = try build(readings(from: 50, to: 50, wobble: 1.5), nil)
        #expect(calm.line.allSatisfy { abs($0.high - $0.low - 2) < 1e-9 })
        #expect(wild.line.allSatisfy { $0.high - $0.low > 2.9 && $0.low < $0.mean && $0.mean < $0.high })
    }

    @Test("an old newest reading is dated")
    func old() throws {
        #expect(try build(readings(from: 50, to: 50, ending: 60), nil).last == "The newest estimate is from Fri 9 Oct 2026.")
        #expect(try build(readings(from: 50, to: 50, ending: 5), nil).last == nil)
    }

    @Test("on the page: the demo's agrees with its speed, and an unreadable one costs the page nothing")
    func page() async throws {
        let f = try #require(await FitnessLoad.fitness(FixtureReads(), range: .year, today: today, timeZone: TimeZone(identifier: "UTC")!)).value.model
        let v = try #require(f.watch)
        #expect(v.sentence.hasPrefix("Your watch says up about") && v.beside == "Your runs say the same." && !v.own.isEmpty && v.ours.contains("not a lab test"), "\(v.sentence) \(v.beside ?? "")")
        #expect(!Fitness.meaning.joined().contains("VO2 max is not here"))
        let said = ([v.sentence, v.beside, v.next, v.spoken, v.key].compactMap { $0 } + WatchVO2Max.meaning).joined(separator: " ").lowercased()
        for word in ["score", "readiness", "fitness age", "excellent", "poor", "superior"] { #expect(!said.contains(word), "\(word)") }
    }

    @Test("how often a change is said when there is none", .timeLimit(.minutes(2)))
    func rates() {
        // An estimate that drifts and comes back over three weeks, one point wide, as docs/decisions.md says.
        var seed: UInt64 = 11
        func unit() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
        func normal() -> Double { (-2 * log(max(1e-12, unit()))).squareRoot() * cos(2 * .pi * unit()) }
        let end = Dates.dayNumber(today)!, keep = exp(-1.0 / 21)
        func said(_ change: Double, _ days: Int = 364) -> Double {
            var n = 0
            for _ in 0..<300 {
                var x = normal(), r: [VO2MaxReading] = []
                for d in 0..<days {
                    x = keep * x + (1 - keep * keep).squareRoot() * normal()
                    if unit() < 3.0 / 7 {
                        let v: Double = 50 + x + change * Double(d) / Double(days - 1)
                        r.append(VO2MaxReading(day: Dates.day(fromNumber: end - days + 1 + d), value: (v * 10).rounded() / 10))
                    }
                }
                if let s = WatchVO2Max.build(r, pace: nil, range: .year, today: today)?.sentence, !s.contains("no clear") { n += 1 }
            }
            return Double(n) / 300
        }
        let none = said(0), five = said(5), quarter = said(0, 91)
        #expect(none <= 0.03 && quarter <= 0.03, "\(none) \(quarter)")
        #expect(five >= 0.8, "\(five)")
    }
}
