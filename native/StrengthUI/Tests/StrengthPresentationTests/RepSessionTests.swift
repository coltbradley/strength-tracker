#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

/// Pieces of a run: metres at metres a second.
private func run(_ parts: [(Double, Double)], sport: String = "track", laps: [ActivityLap] = []) -> ActivityDetail {
    var v: [Double] = []
    for (metres, pace) in parts { v += Array(repeating: pace, count: Int((metres / pace).rounded())) }
    return ActivityDetail(activity: Activity(id: "x", sport: sport, startedAt: "2030-01-01T00:00:00Z"), laps: laps, streams: [
        ActivityStream(channel: "time", samples: v.indices.map { Double($0) }), ActivityStream(channel: "speed", samples: v),
    ])
}

@Suite("A run read as the workout it was")
struct RepSessionTests {
    private func track(_ id: String) async throws -> ActivityDetail { try #require(await FixtureReads().activity(id: id)).value }

    @Test("the demo's session, without a lap press: strides, two sets, and how it was read")
    func demo() async throws {
        let d = try await track("a-track"), s = try #require(RepSession.build(d))
        #expect(s.title == "2 × 800 m, 4 × 400 m")
        #expect(s.strides.count == 3 && s.groups.map(\.reps.count) == [2, 4] && !s.basis.isEmpty)
        #expect(s.groups[1].reps.allSatisfy { ($0.peakHr ?? 0) > 140 } && s.groups[1].reps.dropLast().allSatisfy { ($0.rest ?? 0) > 60 })
        let older = try await track("a-track-before"), before = try #require(RepSession.build(older))
        #expect(RepSession.before("400 m", in: [("24 Nov", before)])?.contains("24 Nov") == true)
        let model = try #require(ActivityDetailModel.build(d, timeZone: .gmt))
        #expect(model.isTrack && model.reps?.title == s.title)
    }

    @Test("sets that repeat are said once")
    func sets() throws {
        let round: [(Double, Double)] = [(300, 5.1), (150, 1.8), (600, 4.7), (300, 1.8)]
        let s = try #require(RepSession.build(run([(2_000, 2.8)] + (0..<3).flatMap { _ in round } + [(1_000, 2.8)])))
        #expect(s.title == "3 × (300 m, 600 m)")
    }

    @Test("reps by the clock are told by how far they went, and do not race")
    func timed() throws {
        let hard = [5.2, 5.0, 4.9, 4.7, 4.6, 4.5]
        func lap(_ i: Int, _ metres: Double, _ seconds: Double, _ intensity: String) -> ActivityLap {
            var l = ActivityLap(lapIndex: i, elapsedS: seconds, movingS: seconds, distanceM: metres, ascentM: nil, descentM: nil, avgHr: nil, avgSpeedMps: nil)
            (l.lapTrigger, l.intensity) = ("time", intensity)
            return l
        }
        var parts: [(Double, Double)] = [(1_680, 2.8)], laps = [lap(0, 1_680, 600, "warmup")]
        for v in hard {
            parts += [(v * 60, v), (108, 1.8)]
            laps.append(lap(laps.count, v * 60, 60, "active"))
            laps.append(lap(laps.count, 108, 60, "rest"))
        }
        parts.append((840, 2.8))
        let s = try #require(RepSession.build(run(parts, laps: laps)))
        #expect(s.title == "6 × 1 min" && s.reps.allSatisfy { $0.isTimed && $0.shownSeconds == 60 })
        #expect(s.reps.first?.metres == 312)
        #expect(TrackRace.build(s.groups[0]) == nil)
    }

    @Test("an even run, a run with one quick bit, and a ride are no workout")
    func nothing() {
        #expect(RepSession.build(run([(8_000, 3)], sport: "run")) == nil)
        #expect(RepSession.build(run([(3_000, 3), (400, 4.6), (3_000, 3)], sport: "run")) == nil)
        #expect(RepSession.build(run([(2_000, 2.8), (400, 5), (200, 1.8), (400, 5), (1_000, 2.8)], sport: "ride")) == nil)
    }

    @Test("the reps race: all start together, the fastest is home first, and the gaps are in metres")
    func race() async throws {
        let d = try await track("a-track"), s = try #require(RepSession.build(d))
        let older = try await track("a-track-before"), before = try #require(RepSession.build(older))
        let race = try #require(TrackRace.build(s.groups[1], before: ("24 Nov", before)))
        #expect(race.runners.map(\.name) == ["1", "2", "3", "4", "24 Nov"] && race.best.name == "4")
        for r in race.runners {
            #expect(race.done(r, at: 0) == 0 && race.done(r, at: r.seconds) == 400 && race.place(400) == 400)
            var last = -1.0
            for t in stride(from: 0.0, through: race.length, by: 1) {
                #expect(race.done(r, at: t) >= last)
                last = race.done(r, at: t)
            }
        }
        #expect(race.done(race.runners[0], at: race.best.seconds) < 390)
        #expect(race.words(at: race.best.seconds, of: s.groups[1].reps[0].id).contains("Rep 1 is"))
        #expect(race.words(at: race.best.seconds, of: -1).contains("Your best on 24 Nov"))
        #expect(race.words(at: 0) == "All of them from one start. Drag, or press play.")
        #expect(race.lost(race.best.id) == nil)
        // A 200 ends at the line too, so it starts on the far side.
        #expect(TrackRace(metres: 200, runners: race.runners).place(0) == 200 && TrackRace(metres: 800, runners: race.runners).place(0) == 0)
    }

    @Test("a rep that faded says where")
    func faded() throws {
        func rep(_ id: Int, _ speeds: [Double]) -> RepSession.Rep {
            let s = speeds.map { 100 / $0 }.reduce(0, +)
            return RepSession.Rep(id: id, start: Double(id) * 200, seconds: s, metres: 400, nominal: 400, isExact: true, isStride: false, speeds: speeds)
        }
        let g = RepSession.group("400 m", [rep(0, [5, 5, 5, 5]), rep(1, [5, 5, 5, 4])], isTimed: false)
        let race = try #require(TrackRace.build(g))
        #expect(race.lost(1) == "Most of the 5 s went in the last 100 m." && race.lost(0) == nil)
        // Named 400 m but measured longer: shown as the time for 400 m, everywhere.
        let long = RepSession.Rep(id: 0, start: 0, seconds: 86, metres: 430, nominal: 400, isExact: false, isStride: false, speeds: [])
        #expect(abs(long.shownSeconds - 80) < 1e-9)
    }

    @Test("the lap closes, runs anticlockwise and stays in its box")
    func lap() {
        let size = CGSize(width: 350, height: 200), shape = TrackShape(size, width: 20)
        func at(_ m: Double) -> CGPoint { shape.point(m, out: 10) }
        for m in stride(from: 0.0, to: 400, by: 2) {
            let a = at(m), b = at(m + 2)
            #expect(hypot(a.x - b.x, a.y - b.y) < 6 && a.x > 0 && a.x < 350 && a.y > 0 && a.y < 200)
        }
        // From the line at the lower right, up the right side, back along the top.
        #expect(at(0).y > at(60).y && at(60).x > at(0).x && at(150).y < 100 && at(350).y > 100 && at(350).x < at(390).x)
    }
}
