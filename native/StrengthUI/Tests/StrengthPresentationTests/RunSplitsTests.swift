// Splits by the kilometre or mile from a run's own samples. Made-up runs only.

import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

/// Seconds, and metres a second; a sample every `every` seconds.
private func run(_ parts: [(seconds: Double, speed: Double)], sport: String = "run", every: Double = 1, moving: Double? = nil, distance: Double? = nil,
                 laps: [ActivityLap] = [], height: ((Double) -> Double?)? = nil, heart: Double? = nil, without: ClosedRange<Double>? = nil) -> ActivityDetail {
    var time = [0.0], metres = [0.0]
    for p in parts {
        for _ in 0..<Int(p.seconds / every) {
            time.append(time[time.count - 1] + every)
            metres.append(metres[metres.count - 1] + p.speed * every)
        }
    }
    let whole = metres[metres.count - 1], end = time[time.count - 1]
    let kept = time.indices.filter { i in without.map { !$0.contains(time[i]) } ?? true }
    var streams = [ActivityStream(channel: "time", samples: kept.map { time[$0] }), ActivityStream(channel: "distance", samples: kept.map { metres[$0] })]
    if let height { streams.append(ActivityStream(channel: "altitude", samples: kept.map { height(metres[$0]) })) }
    if let heart { streams.append(ActivityStream(channel: "heart_rate", samples: kept.map { _ in heart })) }
    return ActivityDetail(activity: Activity(id: "x", sport: sport, startedAt: "2030-01-01T00:00:00Z", elapsedS: end, movingS: moving, distanceM: distance ?? whole),
                          laps: laps, streams: streams)
}

private func lap(_ i: Int, _ metres: Double?, _ trigger: String? = nil, _ intensity: String? = nil) -> ActivityLap {
    ActivityLap(lapIndex: i, elapsedS: 300, movingS: 300, distanceM: metres, ascentM: nil, descentM: nil, avgHr: nil, avgSpeedMps: 3, lapTrigger: trigger, intensity: intensity)
}

private func miles<T>(_ work: () throws -> T) rethrows -> T { try DistanceUnit.$override.withValue(.mi, operation: work) }

@Suite("Splits")
struct RunSplitsTests {
    @Test("a split ends at its exact distance, between two samples, and the last part has its own length")
    func exact() throws {
        // 1,000 m falls between samples: 301 s at 3.1, then 4.
        let s = try #require(RunSplits.build(run([(301, 3.1), (450, 4)], heart: 150)))
        #expect(s.rows.map(\.label) == ["1", "2", "0.73"])
        #expect(abs(s.rows[1].start - 317.725) < 0.01 && abs(s.rows[2].start - 567.725) < 0.01)
        #expect(s.rows.map(\.pace) == ["5:18", "4:10", "4:10"])
        #expect(s.rows.allSatisfy { $0.detail == "150 bpm" }, "no height was recorded, and no word of climbs")
        #expect(s.heads == ["km", "/km"] && s.basis == "Stops are counted. A longer bar is slower.")
        #expect(s.rows.last?.spoken == "The last 0.73 km, 4:10 /km, 150 bpm")
    }

    @Test("in miles there are fewer, each a mile long")
    func inMiles() throws {
        let d = run([(3_000, 3)], height: { $0 / 100 })
        let s = try #require(miles { RunSplits.build(d) })
        #expect(s.rows.map(\.label) == ["1", "2", "3", "4", "5", "0.59"] && s.rows[0].pace == "8:56" && s.heads == ["mi", "/mi"])
        #expect(abs(s.rows[1].start - 1_609.344 / 3) < 0.01)
        #expect(s.rows[1].detail == "↑53 ↓0 ft" && s.rows[1].spoken == "Mile 2, 8:56 /mi, up 53 ft, down 0 ft")
    }

    @Test("a stop is in the pace only when the page's own pace has it")
    func pauses() throws {
        // Five minutes at a crossing in the second kilometre, the watch running.
        let parts: [(Double, Double)] = [(500, 2.5), (300, 0), (700, 2.5)]
        let moving = try #require(RunSplits.build(run(parts, moving: 1_200)))
        #expect(moving.rows.map(\.pace) == ["6:40", "6:40", "6:40"] && moving.basis.hasPrefix("Moving time"))
        #expect(abs(moving.rows[2].start - 1_100) < 3, "on the playhead's clock the stop counts")
        // The source counted it: so does its pace, and so do these.
        let timer = try #require(RunSplits.build(run(parts, moving: 1_500)))
        #expect(timer.rows.map(\.pace) == ["6:40", "11:40", "6:40"])
        #expect(RunSplits.build(run(parts))?.rows[1].pace == "11:40")
        // The watch paused: nothing was recorded, and nothing was run.
        let paused = try #require(RunSplits.build(run(parts, moving: 1_200, without: 501...799)))
        #expect(paused.rows.map(\.pace) == ["6:40", "6:40", "6:40"])
    }

    @Test("a distance written twice and then made up for is not a stop")
    func stutter() throws {
        var d = run([(1_200, 2.5)], moving: 1_200)
        for i in stride(from: 15, to: 1_190, by: 10) { d.streams[1].samples[i] = d.streams[1].samples[i - 1] }
        #expect(try #require(RunSplits.build(d)).rows.map(\.pace) == ["6:40", "6:40", "6:40"])
    }

    @Test("a kilometre that was not all recorded has no pace, and says so")
    func gap() throws {
        let s = try #require(RunSplits.build(run([(1_800, 2.5)], moving: 1_800, height: { _ in 20 }, heart: 140, without: 500...700)))
        #expect(s.rows.map(\.pace) == ["6:40", nil, "6:40", "6:40", "6:40"])
        #expect(s.rows[1].detail == "Part of it was not recorded" && s.rows[1].fill == nil && s.rows[1].spoken == "Km 2, part of it was not recorded")
        // Over an edge, neither side of it is known.
        let edge = try #require(RunSplits.build(run([(1_800, 2.5)], without: 300...500)))
        #expect(edge.rows.map { $0.pace == nil } == [true, true, false, false, false])
        // The start was not recorded.
        #expect(RunSplits.build(run([(1_800, 2.5)], without: 0...100))?.rows.map { $0.pace == nil } == [true, false, false, false, false])
    }

    @Test("climb and descent, and a height that is not known is never flat")
    func hills() throws {
        // Up 50 m in the first kilometre, down 30 m in the second; the third's heights are missing.
        let height: (Double) -> Double? = { $0 <= 1_000 ? $0 * 0.05 : $0 <= 2_000 ? 50 - ($0 - 1_000) * 0.03 : nil }
        let s = try #require(RunSplits.build(run([(1_200, 2.5)], height: height)))
        #expect(s.rows.map(\.detail) == ["↑50 ↓0 m", "↑0 ↓30 m", "climb unknown"])
        #expect(s.rows[2].spoken.hasSuffix("climb unknown"))
        // A treadmill has none, whatever its watch wrote.
        #expect(RunSplits.build(run([(1_200, 2.5)], sport: "treadmill_run", height: height))?.rows[0].detail == "")
    }

    @Test("the splits' climbs add up to the page's smoothed one")
    func climbsAddUp() async throws {
        let d = try #require(await FixtureReads().activity(id: "a-trail")).value
        let s = try #require(RunSplits.build(d)), heights = try #require(d.streams.first { $0.channel == "altitude" }).samples.compactMap { $0 }
        // As v_activity_descent does it.
        let smooth = heights.indices.map { i in let a = heights[max(0, i - 2)...min(heights.count - 1, i + 2)]; return a.reduce(0, +) / Double(a.count) }
        let up = zip(smooth, smooth.dropFirst()).reduce(0) { $0 + max(0, $1.1 - $1.0) }
        let ups = s.rows.compactMap { r in Double(r.detail.dropFirst().prefix { $0 != " " }) }
        #expect(ups.count == 25 && abs(ups.reduce(0, +) - up) < 13)
        #expect(s.rows.count == 25 && s.visible(all: false).count == 10 && s.visible(all: true).count == 25)
    }

    @Test("bars: longer is slower, and a steady run looks steady")
    func bars() throws {
        let s = try #require(RunSplits.build(run([(400, 2.5), (250, 4), (500, 2)])))
        let fills = s.rows.compactMap(\.fill)
        #expect(s.rows.map(\.mark) == [nil, .fastest, .slowest] && fills[2] == 1 && fills[0] > fills[1] && fills[1] >= 0.25)
        let steady = try #require(RunSplits.build(run([(400, 2.5), (398, 1_000 / 398.0), (402, 1_000 / 402.0)])))
        #expect(steady.rows.allSatisfy { ($0.fill ?? 0) > 0.9 })
        let same = try #require(RunSplits.build(run([(1_600, 2.5)])))
        #expect(same.rows.allSatisfy { $0.mark == nil && $0.fill == 1 })
    }

    @Test("no splits where a pace would be made up")
    func none() {
        #expect(RunSplits.build(run([(1_800, 2.5)], sport: "ski")) == nil)
        #expect(RunSplits.build(run([(300, 2.5)])) == nil, "not one full kilometre")
        #expect(RunSplits.build(run([(1_800, 2.5)], distance: 5_000)) == nil, "the samples are not of this distance")
        #expect(RunSplits.build(run([(1_800, 2.5)], sport: "treadmill_run", distance: 5_000))?.rows.count == 5, "a treadmill's is put right afterwards")
        // From speed alone, what came after a gap is not known.
        var d = run([(1_800, 2.5)], without: 500...700)
        d.streams[1] = ActivityStream(channel: "speed", samples: d.streams[0].samples.map { _ in 2.5 })
        d.activity?.distanceM = 4_500
        #expect(RunSplits.build(d) == nil)
    }

    @Test("a few steps past the last kilometre are no split, and just short of one is not one")
    func ends() throws {
        #expect(RunSplits.build(run([(1_612, 2.5)]))?.rows.count == 4)
        #expect(try #require(RunSplits.build(run([(1_599, 2.5)]))).rows.last?.label == "0.99")
        #expect(try #require(RunSplits.build(run([(1_600, 2.5)], distance: 3_999.6))).rows.last?.label == "4")
    }

    @Test("automatic laps give way; the athlete's own stay")
    func laps() throws {
        func kept(_ laps: [ActivityLap], sport: String = "run") throws -> Bool {
            let m = try #require(ActivityDetailModel.build(run([(1_400, 2.5)], sport: sport, laps: laps), timeZone: utc))
            #expect(m.splits != nil)
            return !m.laps.isEmpty
        }
        #expect(try !kept([]) && !kept([lap(0, 3_500, "sessionEnd")]))
        #expect(try !kept([lap(0, 1_000, "distance"), lap(1, 1_000, "distance"), lap(2, 1_000, "distance"), lap(3, 500, "sessionEnd")]))
        #expect(try !kept([lap(0, 1_609.3), lap(1, 1_609.4), lap(2, 281)]), "miles, whatever is shown")
        #expect(try !kept([lap(0, 1_000, "Distance"), lap(1, 1_000, "Distance"), lap(2, 1_000, "Distance"), lap(3, 500)]))
        #expect(try kept([lap(0, 1_000, "manual"), lap(1, 1_000, "manual"), lap(2, 1_500, "sessionEnd")]))
        #expect(try kept([lap(0, 1_000, "distance", "active"), lap(1, 1_000, "distance", "rest"), lap(2, 1_000, "distance", "active")]))
        #expect(try kept([lap(0, 800), lap(1, 400), lap(2, 2_300)]))
        // Without splits the laps are all there is.
        let short = try #require(ActivityDetailModel.build(run([(300, 2.5)], laps: [lap(0, 750)]), timeZone: utc))
        #expect(short.splits == nil && short.laps.count == 1)
    }

    @Test("a track session shown as reps stays as it is")
    func track() async throws {
        let d = try #require(await FixtureReads().activity(id: "a-track")).value
        let m = try #require(ActivityDetailModel.build(d, timeZone: utc))
        #expect(m.reps != nil && m.splits == nil)
    }

    @Test("six hours of samples are split in a moment")
    func speed() throws {
        let d = run([(3_000, 2.8), (120, 0), (18_480, 2.4)], every: 1.08, moving: 21_480, height: { 200 + 80 * sin($0 / 900) }, heart: 140)
        #expect(d.streams[0].samples.count > 19_990)
        var s: RunSplits?
        let took = ContinuousClock().measure { s = RunSplits.build(d) }
        #expect(s?.rows.count == 53 || s?.rows.count == 52)
        #expect(took < .seconds(2), "\(took)")
    }
}
