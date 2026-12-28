// The same ground run again: found from the lines, timed over the stretch all
// share. Routes and samples are made up.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("The same ground, run before")
struct RaceTests {
    private static let k = ActivityDetailTests.km
    private typealias Point = (Double, Double)

    /// A bending way north, `wander` metres to one side, from `from` to `to` km.
    private static func way(_ from: Double, _ to: Double, wander: Double = 0) -> [Point] {
        var out: [Point] = []
        for km in stride(from: from, through: to + 1e-9, by: 0.05) {
            let east: Double = 0.3 * sin(km * 2) + wander / 1000
            out.append((km * k, east * k))
        }
        return out
    }

    private static func routed(_ id: String, _ day: String, _ points: [Point], sport: String = "trail_run") -> RecordedRoute {
        RecordedRoute(id: id, sport: sport, startedAt: "\(day)T08:00:00Z", derivedAt: "x", segments: [ActivityDetailTests.encode(points)])
    }

    /// That way at a steady speed, a sample every 5 s.
    private static func timeline(_ points: [Point], _ speed: Double, day: String) async throws -> RouteTimeline {
        var d = try #require(await FixtureReads().activity(id: "a-trail")).value
        var walked = [0.0]
        for (a, b) in zip(points, points.dropFirst()) { walked.append(walked.last! + GroundTrack.metres((a.0, a.1), (b.0, b.1))) }
        let metres = walked.last!, time = stride(from: 0.0, through: metres / speed, by: 5).map { $0 }
        d.activity?.distanceM = metres
        d.activity?.startedAt = "\(day)T08:00:00Z"
        d.streams = [ActivityStream(channel: "time", samples: time), ActivityStream(channel: "distance", samples: time.map { $0 * speed })]
        var markers: [[Double]] = []
        for km in 1...max(1, Int(metres / 1000)) where Double(km) * 1000 < metres {
            let i = walked.firstIndex { $0 >= Double(km) * 1000 }!, a = points[i - 1], b = points[i]
            let f: Double = (Double(km) * 1000 - walked[i - 1]) / (walked[i] - walked[i - 1])
            let lat: Double = a.0 + (b.0 - a.0) * f, lon: Double = a.1 + (b.1 - a.1) * f
            markers.append([Double(km), lat, lon])
        }
        d.route = ActivityRoute(segments: [ActivityDetailTests.encode(points)], kmMarkers: markers, trimRadiusM: 0)
        let model = try #require(ActivityDetailModel.build(d, timeZone: utc))
        return try #require(model.timeline)
    }

    @Test("older runs of the same way are found by themselves: not the way back, another trail, a ski day or a later run")
    func finding() {
        let this = Self.routed("this", "2026-12-05", Self.way(0, 6))
        let routes = [
            this, Self.routed("before", "2026-11-12", Self.way(0, 6, wander: 12)), Self.routed("longer", "2026-10-01", Self.way(-3, 7)),
            Self.routed("back", "2026-11-01", Self.way(0, 6).reversed()), Self.routed("beside", "2026-11-02", Self.way(0, 6, wander: 400)),
            Self.routed("ski", "2026-11-03", Self.way(0, 6), sport: "ski"), Self.routed("later", "2026-12-20", Self.way(0, 6)),
            Self.routed("start", "2026-11-04", Self.way(0, 1.5)),
        ]
        #expect(SameGround.candidates(for: "this", among: routes).map(\.id) == ["before", "longer"])
        #expect(SameGround.candidates(for: "none", among: routes).isEmpty)
    }

    @Test("times are of the stretch all of them share, and the older run keeps its own pace beside this one")
    func racing() async throws {
        // This one at 3 m/s; one before at 2.5 m/s that began a kilometre earlier, one at 3.2.
        let this = try await Self.timeline(Self.way(0, 6), 3, day: "2026-12-05")
        let slow = try await Self.timeline(Self.way(-1, 6, wander: 5), 2.5, day: "2026-11-12"), fast = try await Self.timeline(Self.way(0, 6), 3.2, day: "2025-10-01")
        let ground = try #require(SameGround.build(this, others: [("slow", "2026-11-12T08:00:00Z", slow), ("fast", "2025-10-01T08:00:00Z", fast)], today: "2026-12-28", timeZone: utc))
        #expect(ground.rows.map(\.title) == ["This run", "Thu 12 Nov", "Wed 1 Oct 2025"])
        #expect(ground.rows.map(\.isFastest) == [false, false, true] && ground.title.hasSuffix(", 3 times"))
        let own = this.end, rival = ground.rivals[0]
        // What either lost of the ends is lost for both: the difference is of the same ground.
        for (r, speed) in zip(ground.rivals, [2.5, 3.2]) {
            let long = r.mine.upperBound - r.mine.lowerBound
            #expect(long > own - 40)
            #expect(abs(r.later - (long * 3 / speed - long)) < 10)
        }
        // Halfway this one is ahead of the slow one by the fifth of the time gone.
        let ahead = try #require(rival.ahead(at: own / 2))
        #expect(abs(ahead - own / 2 * 0.2) < 10)
        let raced = this.racing(rival), fact = try #require(raced.moment(at: own / 2).facts.last)
        #expect(fact.label == "Of Thu 12 Nov" && fact.value.hasSuffix(" ahead"))
        #expect(this.moment(at: own / 2).facts.last?.label != fact.label && this.rivalPlace(at: 10) == nil)
        // It is behind on the same way: further south.
        let there = try #require(raced.rivalPlace(at: own / 2)), point = try #require(this.place(at: own / 2)), here = this.route.place(point)
        #expect(there.lat < here.lat && there.lat > 0)
    }

    @Test("the demo's long run finds the one before it")
    func demo() async throws {
        let reads = FixtureReads(), routes = try #require(await reads.recordedRoutes()).value
        #expect(SameGround.candidates(for: "a-trail", among: routes).map(\.id) == ["r-1", "r-2", "r-3"])
        var lines: [RouteTimeline] = []
        for id in ["a-trail", "r-1"] {
            let detail = try #require(await reads.activity(id: id)).value
            lines.append(try #require(ActivityDetailModel.build(detail, timeZone: utc)?.timeline))
        }
        let ground = try #require(SameGround.build(lines[0], others: [("r-1", "2026-10-18T07:30:00Z", lines[1])], today: "2026-12-08", timeZone: utc))
        #expect(ground.rows.map(\.title) == ["This run", "Sun 18 Oct"])
    }

    @Test("a stretch under a kilometre is not a race")
    func short() async throws {
        let this = try await Self.timeline(Self.way(0, 6), 3, day: "2026-12-05"), start = try await Self.timeline(Self.way(5.2, 7), 3, day: "2026-11-12")
        #expect(SameGround.build(this, others: [("a", "2026-11-12T08:00:00Z", start)], today: "2026-12-28", timeZone: utc) == nil)
        #expect(SameGround.against(0.2) == "The same time" && SameGround.against(-65) == "1:05 faster")
    }
}
