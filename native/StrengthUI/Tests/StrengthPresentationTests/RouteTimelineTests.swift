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

    @Test("the lines under the heights are the ones recorded, under the names of the figures")
    func tracks() async throws {
        let line = try #require(try Self.timeline(try await Self.run()))
        #expect(line.tracks.map(\.label) == ["Pace", "Heart rate"])
        #expect(line.tracks.allSatisfy { t in line.moment(at: 0).facts.contains { $0.label == t.label } })
        let bare = try #require(try Self.timeline(try await Self.run { d in d.streams.removeAll { $0.channel == "heart_rate" } }))
        #expect(bare.tracks.map(\.label) == ["Pace"])
    }

    @Test("an arrow key moves the playhead along the route and never past its ends")
    func steps() async throws {
        let line = try #require(try Self.timeline(try await Self.run()))
        #expect(line.step(from: nil, back: false, far: false) == 0 && line.step(from: nil, back: true, far: false) == 2_400)
        #expect(line.step(from: 100, back: false, far: false) == 124 && line.step(from: 1_000, back: true, far: true) == 760)
        #expect(line.step(from: 10, back: true, far: false) == 0 && line.step(from: 2_390, back: false, far: true) == 2_400)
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

    @Test("highlights are the moments they say, on the map, and off the lifts")
    func highlights() async throws {
        let line = try #require(try Self.timeline(try await Self.run { d in
            // One quick minute at 25:00, and one bad sample that is no minute.
            d.streams[2].samples = d.streams[0].samples.map { t in t.map { $0 * 2.5 + (min(max($0 - 1_470, 0), 60)) * 0.5 } }
            d.activity?.distanceM = 6_030
        }))
        let by = Dictionary(uniqueKeysWithValues: line.highlights.map { ($0.label, $0) })
        #expect(line.highlights.map(\.label) == ["Fastest minute", "Steepest climb", "Biggest climb", "Highest heart rate", "Highest point"])
        #expect(by["Fastest minute"]?.at == 1_500 && by["Fastest minute"]?.value == "5:33 /km")
        #expect(by["Steepest climb"]?.value == "5% up" && by["Highest point"]?.value == "250 m")
        #expect(line.highlights.allSatisfy { line.place(at: $0.at) != nil })

        let day = try #require(await FixtureReads().activity(id: "a-ski")).value
        let ski = try #require(try Self.timeline(day))
        #expect(ski.highlights.map(\.label).starts(with: ["Fastest", "Steepest", "Biggest run"]))
        for h in ski.highlights { #expect(ski.leg(at: h.at)?.kind != .lift, "\(h.label)") }
    }

    @Test("the route is coloured where a figure is known, in five steps that say their range")
    func tints() async throws {
        let d = try await Self.run { d in
            d.streams[1].samples = d.streams[0].samples.map { ($0 ?? 0) < 1_200 ? 2 : 3 }
            d.hrZones = nil
        }
        let model = try #require(ActivityDetailModel.build(d, timeZone: utc)), route = try #require(model.route)
        #expect(route.tints.map(\.kind) == TintKind.allCases && route.tints.allSatisfy { $0.bands.count == 5 })
        let pace = route.tints[1], heart = route.tints[2]
        #expect(pace.lines.first?.band == 0 && pace.lines.last?.band == 4 && Set(pace.lines.map(\.band)).count <= 5)
        #expect(pace.bands[0].range.hasPrefix("over ") && pace.bands[4].range.hasPrefix("under "))
        // No heart rate for 200 s of it, which is 500 m left plain.
        func metres(_ t: RouteTint) -> Double { t.lines.reduce(0) { $0 + route.metres($1.line) } }
        #expect(abs(metres(pace) - 5_600) < 30 && metres(heart) < 5_200 && metres(heart) > 4_900, "\(metres(pace)) \(metres(heart))")
        #expect(heart.lines.map(\.band) == heart.lines.map(\.band).sorted(), "it only rises")
    }

    @Test("a lift is never coloured, and speed on snow has the same steps every day")
    func skiTints() async throws {
        let d = try #require(await FixtureReads().activity(id: "a-ski")).value
        let m = try #require(ActivityDetailModel.build(d, timeZone: utc)), route = try #require(m.route)
        let speed = try #require(route.tints.first { $0.kind == .speed }), all = route.lines.reduce(0) { $0 + route.metres($1) }
        let runs = route.legs.filter { $0.kind != .lift }.flatMap(\.lines).reduce(0) { $0 + route.metres($1) }
        let drawn = speed.lines.reduce(0) { $0 + route.metres($1.line) }
        #expect(drawn <= runs * 1.05 && drawn > runs * 0.8 && drawn < all * 0.9, "\(drawn) of \(runs), \(all)")
        #expect(speed.bands.map(\.range) == ["under 15 km/h", "15 to 30", "30 to 45", "45 to 60", "over 60"])
    }

    @Test("the steps from little to much go on in lightness and stand out from the line's edge")
    func heat() {
        for dark in [false, true] {
            let edge = GradeBand.edge(dark: dark), steps = TintBand.heat.map { GradeTests.contrast(dark ? $0.dark : $0.light, edge) }
            #expect(steps == steps.sorted() && steps.allSatisfy { $0 >= 2.8 }, "\(steps)")
        }
    }

    @Test("the demo's run and ski day offer what the screens are tested with", arguments: ["a-trail", "a-ski"])
    func demo(id: String) async throws {
        let d = try #require(await FixtureReads().activity(id: id)).value
        let m = try #require(ActivityDetailModel.build(d, timeZone: utc)), route = try #require(m.route), line = try #require(m.timeline)
        // The demo's ski day has no heart rate, so it is not offered.
        #expect(route.tints.map(\.kind) == (id == "a-ski" ? [.steepness, .speed] : TintKind.allCases))
        #expect(line.highlights.contains { $0.label == (id == "a-ski" ? "Fastest" : "Fastest minute") }, "\(line.highlights.map { "\($0.label) \($0.value)" })")
    }
}
