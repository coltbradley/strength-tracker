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

    @Test("an even run, a run with one quick bit, and a ride are no workout")
    func nothing() {
        #expect(RepSession.build(run([(8_000, 3)], sport: "run")) == nil)
        #expect(RepSession.build(run([(3_000, 3), (400, 4.6), (3_000, 3)], sport: "run")) == nil)
        #expect(RepSession.build(run([(2_000, 2.8), (400, 5), (200, 1.8), (400, 5), (1_000, 2.8)], sport: "ride")) == nil)
    }

    @Test("an oval has a lane for each lap, all ending at the line")
    func oval() async throws {
        let d = try await track("a-track"), s = try #require(RepSession.build(d))
        let long = try #require(TrackOval.build(s.groups[0].reps)), short = try #require(TrackOval.build(s.groups[1].reps))
        #expect(long.lanes == 4 && short.lanes == 4)
        for oval in [long, short] {
            #expect(oval.pieces.allSatisfy { $0.from >= 0 && $0.to <= 400 + 1e-6 && $0.from < $0.to && (0..<oval.lanes).contains($0.lane) })
            #expect(Set(oval.pieces.compactMap(\.band)).count >= 2 && oval.slowest != oval.fastest)
            for lane in 0..<oval.lanes { #expect(abs((oval.pieces.filter { $0.lane == lane }.map(\.to).max() ?? 0) - 400) < 1e-6) }
        }
        #expect(TrackOval.build([]) == nil)
        // A 200 is half a lap, and ends at the line too.
        let half = RepSession.Rep(id: 0, start: 0, seconds: 40, metres: 200, nominal: 200, isExact: true, isStride: false, speeds: Array(repeating: 5, count: 8))
        let one = try #require(TrackOval.build([half]))
        #expect(one.lanes == 1 && one.pieces.map(\.from).min() == 200 && one.pieces.map(\.to).max() == 400 && Set(one.pieces.map(\.band)).count == 1)
    }

    @Test("the lap closes, runs anticlockwise and stays in its box")
    func lap() {
        let size = CGSize(width: 350, height: 200)
        func at(_ m: Double) -> CGPoint { TrackOval.point(m, out: 10, in: size, width: 20) }
        for m in stride(from: 0.0, to: 400, by: 2) {
            let a = at(m), b = at(m + 2)
            #expect(hypot(a.x - b.x, a.y - b.y) < 6 && a.x > 0 && a.x < 350 && a.y > 0 && a.y < 200)
        }
        // From the line at the lower right, up the right side, back along the top.
        #expect(at(0).y > at(60).y && at(60).x > at(0).x && at(150).y < 100 && at(350).y > 100 && at(350).x < at(390).x)
    }
}
