// The playhead's moment on a route: the right place and figures, and a dash
// where the watch had nothing. Routes and samples are made up.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("One moment of a route")
struct RouteTimelineTests {
    private static let k = ActivityDetailTests.km

    /// 6 km north at 2.5 m/s, 5% up for the first half and level after it, a sample every 10 s.
    private static func run(_ change: (inout ActivityDetail) -> Void = { _ in }) async throws -> ActivityDetail {
        var d = try #require(await FixtureReads().activity(id: "a-trail")).value
        d.activity?.distanceM = 6_000
        d.activity?.startedAt = "2026-12-05T08:00:00Z"
        let time = stride(from: 0.0, through: 2_400, by: 10).map { $0 }
        func stream(_ name: String, _ value: (Double) -> Double?) -> ActivityStream { ActivityStream(channel: name, samples: time.map(value)) }
        d.streams = [stream("time") { $0 }, stream("speed") { _ in 2.5 }, stream("distance") { $0 * 2.5 },
                     stream("heart_rate") { (1_000...1_200).contains($0) ? nil : 140 + $0 / 100 }, stream("altitude") { 100 + min($0, 1_200) * 2.5 * 0.05 }]
        d.route = ActivityRoute(segments: [ActivityDetailTests.encode([(0.2 * k, 0), (5.8 * k, 0)])], kmMarkers: (1...5).map { [Double($0), Double($0) * k, 0] }, trimRadiusM: 200)
        change(&d)
        return d
    }

    private static func timeline(_ d: ActivityDetail) throws -> RouteTimeline? {
        try #require(ActivityDetailModel.build(d, timeZone: utc)).timeline
    }

    private func value(_ m: RouteMoment, _ label: String) -> String? { m.facts.first { $0.label == label }?.value }

    @Test("the place moves with the clock between samples, and every figure is of that moment")
    func moving() async throws {
        let line = try #require(try Self.timeline(try await Self.run())), m = line.moment(at: 604)
        #expect(m.elapsed == "10:04" && m.clock == "08:10")
        #expect(m.facts.map(\.label) == ["Distance", "Pace", "Heart rate", "Height", "Steepness"])
        #expect(value(m, "Distance") == "1.5 km" && value(m, "Pace") == "6:40 /km" && value(m, "Steepness") == "5% up")
        #expect(value(m, "Heart rate") == "146 bpm" && value(line.moment(at: 640), "Height") == "180 m")
        #expect(value(line.moment(at: 2_000), "Steepness") == "Flat")
        // 1,510 m of a line from 200 to 5,800 m; north is up.
        #expect(abs(try #require(m.place).y - (1 - 1_310.0 / 5_600)) < 0.002)
        let a = try #require(line.place(at: 602)), b = try #require(line.place(at: 607))
        #expect(a.y > b.y, "it does not wait for the next sample")
        #expect(m.spoken.hasPrefix("10:04, at 08:10, Distance 1.5 km, Pace 6:40 /km"))
    }

    @Test("a gap is a dash and the same figures stay in the same places")
    func gaps() async throws {
        let line = try #require(try Self.timeline(try await Self.run())), m = line.moment(at: 1_100)
        #expect(value(m, "Heart rate") == "–" && value(m, "Distance") == "2.8 km")
        #expect(m.facts.map(\.label) == line.moment(at: 0).facts.map(\.label))
        #expect(m.spoken.contains("Heart rate unknown"))
        // Inside the trimmed ends there are figures and no place.
        let start = line.moment(at: 20)
        #expect(start.place == nil && value(start, "Distance") == "0.1 km")
        #expect(line.moment(at: -5) == line.moment(at: 0) && line.moment(at: 9_999).elapsed == "40:00")
    }

    @Test("standing still has no pace, and a watch without a sensor has no line for it")
    func still() async throws {
        let d = try await Self.run { d in
            d.streams[1].samples = d.streams[0].samples.map { ($0 ?? 0) > 2_300 ? 0 : 2.5 }
            d.streams.removeAll { $0.channel == "heart_rate" }
        }
        let line = try #require(try Self.timeline(d))
        #expect(value(line.moment(at: 2_380), "Pace") == "Stopped")
        #expect(!line.moment(at: 0).facts.contains { $0.label == "Heart rate" })
    }

    @Test("no route, no times or no way to place anyone: no playhead")
    func none() async throws {
        #expect(try Self.timeline(try await Self.run { $0.route = nil }) == nil)
        #expect(try Self.timeline(try await Self.run { d in d.streams.removeAll { $0.channel == "time" } }) == nil)
        #expect(try Self.timeline(try await Self.run { d in d.streams.removeAll { ["speed", "distance"].contains($0.channel) } }) == nil)
    }

    @Test("a ski day says which run or lift it is, and speed in place of pace")
    func ski() async throws {
        let d = try #require(await FixtureReads().activity(id: "a-ski")).value
        let m = try #require(ActivityDetailModel.build(d, timeZone: utc)), day = try #require(m.ski)
        var line = try #require(m.timeline)
        let run = try #require(line.legs.first { $0.kind == .run }), lift = try #require(line.legs.first { $0.kind == .lift })
        func middle(_ l: RouteTimeline.Leg) -> RouteMoment { line.moment(at: (l.span.lowerBound + l.span.upperBound) / 2) }
        #expect(middle(run).title?.hasPrefix("Run 1") == true && middle(run).place != nil)
        #expect(value(middle(run), "Speed")?.hasSuffix("km/h") == true && value(middle(run), "Pace") == nil && value(middle(run), "Distance") == nil)
        #expect(value(middle(lift), "Steepness") == "–", "a lift is not a slope anyone skied")
        line = line.named(day, [run.id: SkiPlace(name: "Iron Horse", difficulty: .advanced)])
        #expect(middle(run).title?.contains("Iron Horse") == true)
    }
}
