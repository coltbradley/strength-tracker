import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

/// Made-up runs at 2.5 m/s with a sample every 2 seconds, so one every 5 m.
@Suite("Steepness")
struct GradeTests {
    /// `height` gives the altitude at a distance run, nil for unknown.
    static func run(_ metres: Double, distance: Bool = true, _ height: (Double) -> Double?) -> [ActivityStream] {
        let m = Array(stride(from: 0, through: metres, by: 5))
        return [ActivityStream(channel: "time", samples: m.map { $0 / 2.5 }),
                distance ? ActivityStream(channel: "distance", samples: m.map { $0 }) : ActivityStream(channel: "speed", samples: m.map { _ in 2.5 }),
                ActivityStream(channel: "altitude", samples: m.map(height))]
    }

    static func profile(_ metres: Double, distance: Bool = true, _ height: (Double) -> Double?) -> GradeProfile {
        GradeProfile(run(metres, distance: distance, height), distanceM: metres)
    }

    @Test("5% and 15% are the lines between the bands")
    func bands() {
        #expect([-0.2, -0.1, -0.05, 0, 0.05, 0.06, 0.15, 0.16].map(GradeBand.of)
            == [.steepDown, .down, .flat, .flat, .flat, .up, .up, .steepUp])
        #expect(Set(GradeBand.allCases.map(\.label)).count == 5)
    }

    @Test("a hill is one stretch up and one down, however noisy the altitude", arguments: [true, false])
    func noise(distance: Bool) {
        // 1 km up at 10%, 1 km down at 20%, with up to 3 m of noise.
        var seed: UInt64 = 7
        let p = Self.profile(2_000, distance: distance) { m in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = Double(seed >> 40) / Double(1 << 24) * 6 - 3
            return (m < 1_000 ? m * 0.1 : 100 - (m - 1_000) * 0.2) + noise
        }
        let long = p.stretches().filter { $0.length > 150 }
        #expect(long.map(\.band) == [.up, .steepDown])
        #expect(p.stretches().allSatisfy { $0.length >= GradeProfile.reach || $0.band == nil })
        #expect(p.stretches().count <= 5)
    }

    @Test("unknown altitude or distance has no band, and is never flat")
    func unknown() {
        #expect(Self.profile(1_000) { _ in nil }.steps.isEmpty)
        #expect(GradeProfile([], distanceM: 1_000).steps.isEmpty)
        #expect(GradeProfile(Self.run(1_000) { $0 * 0.1 }, distanceM: nil).steps.isEmpty)
        // Half the distance the activity says: these samples are not all of it.
        #expect(GradeProfile(Self.run(1_000) { $0 * 0.1 }, distanceM: 2_000).steps.isEmpty)
        // 300 m unknown in the middle, on an even climb.
        let gap = Self.profile(1_300) { (500...800).contains($0) ? nil : $0 * 0.1 }.stretches()
        #expect(gap.allSatisfy { $0.band == .up || $0.band == nil })
        #expect(!gap.contains { $0.from < 790 && $0.to > 510 })
        // A jump no hill makes is a fault in the altitude.
        let jump = Self.profile(1_000) { $0 < 500 ? 100 : 400 }.stretches()
        #expect(jump.contains { $0.band == nil && $0.from < 500 && $0.to > 500 })
    }

    @Test("a pause has no distance that can be added up from speed")
    func pause() {
        let time: [Double?] = [0, 10, 20, 30, 40, 640, 650, 660, 670, 680]
        let speed: [Double?] = time.map { _ in 1 }
        let p = GradeProfile([ActivityStream(channel: "time", samples: time), ActivityStream(channel: "speed", samples: speed),
                              ActivityStream(channel: "altitude", samples: time.map { _ in 10 })], distanceM: 680)
        #expect(Set(p.steps.map(\.part)) == [0, 1])
    }

    @Test("climbs: the biggest three in the order run, without the flat before them, over small dips")
    func climbs() {
        // Flat 2 km; 300 m up in 3 km with a 10 m dip; down; 100 up; down; 60 up; down; 40 up.
        let turns: [(Double, Double)] = [(0, 100), (2_000, 100), (3_400, 250), (3_500, 240), (5_000, 400), (7_000, 200), (8_000, 300),
                                         (9_000, 200), (9_600, 260), (10_200, 200), (10_600, 240), (11_000, 240)]
        let p = Self.profile(11_000) { m in
            let i = turns.lastIndex { $0.0 <= m && $0.0 < 11_000 }!
            let (a, b) = (turns[i], turns[i + 1])
            return a.1 + (b.1 - a.1) * (m - a.0) / (b.0 - a.0)
        }
        #expect(p.climbs().count == 4)
        let facts = p.biggestClimbs()
        #expect(facts.map(\.label) == ["From km 2.0", "From km 7.0", "From km 9.0"])
        #expect(facts[0].value.hasSuffix("m up in 3.0 km") && facts[0].detail == "10% on average")
        // Smoothing takes a metre or two off the top.
        #expect(abs(p.climbs()[0].gain - 300) < 6)
    }

    @Test("flat ground, a drift and an indoor run have no climbs")
    func noClimbs() {
        #expect(Self.profile(5_000) { 100 + 5 * sin($0 / 100) }.climbs().isEmpty)
        #expect(Self.profile(10_000) { $0 * 0.01 }.climbs().isEmpty)
        #expect(Self.profile(5_000) { _ in nil }.climbs().isEmpty)
    }

    @Test("the bands lie on the route, stop at its gaps, and an out and back says which pass shows")
    func route() throws {
        let k = ActivityDetailTests.km
        // 4 km out and up at 10%, and back, with the first and last 500 m left off.
        let d = try #require(RouteDrawing(ActivityRoute(
            segments: [ActivityDetailTests.encode([(0.5 * k, 0), (4 * k, 0), (0.5 * k, 0)])],
            kmMarkers: (1...7).map { [Double($0), (4 - abs(4 - Double($0))) * k, 0] }, trimRadiusM: 500)))
        let g = try #require(RouteGrades.build(d, Self.profile(8_000) { (4_000 - abs(4_000 - $0)) * 0.1 }))
        #expect(g.lines.first?.band == .up && g.lines.last?.band == .down)
        // The first piece starts at the bottom of the drawing, the turn is the top.
        #expect(abs(try #require(g.lines.first?.line.first).y - 1) < 0.02)
        #expect(abs(try #require(g.lines.first?.line.last).y - 0) < 0.03)
        #expect(g.notes == [RouteGrades.smoothed, RouteGrades.twice])
        // One way, and half of it unknown.
        let one = try #require(RouteDrawing(ActivityRoute(segments: [ActivityDetailTests.encode([(0, 0), (4 * k, 0)])],
                                                          kmMarkers: (1...3).map { [Double($0), Double($0) * k, 0] }, trimRadiusM: 200)))
        let half = try #require(RouteGrades.build(one, Self.profile(4_000) { $0 < 2_000 ? $0 * 0.2 : nil }))
        #expect(half.lines.map(\.band) == [.steepUp])
        #expect(half.notes == [RouteGrades.smoothed, RouteGrades.partly])
        #expect(RouteGrades.build(one, Self.profile(4_000) { _ in nil }) == nil)
    }

    @Test("the demo run has every band and its two climbs")
    func demo() async throws {
        let detail = try #require(await FixtureReads().activity(id: "a-trail")).value
        let m = try #require(ActivityDetailModel.build(detail, timeZone: utc))
        let g = try #require(m.route?.grades)
        #expect(Set(g.lines.map(\.band)) == Set(GradeBand.allCases))
        #expect(!g.notes.contains(RouteGrades.partly))
        #expect(m.climbs.map(\.label) == ["From km 2.7", "From km 15.1"])
    }

    // MARK: colours

    static func linear(_ hex: String) -> [Double] {
        let v = Int(hex.dropFirst(), radix: 16)!
        return [v >> 16, v >> 8 & 255, v & 255].map { c in
            let x = Double(c) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
    }

    static func contrast(_ a: String, _ b: String) -> Double {
        func y(_ h: String) -> Double { zip([0.2126, 0.7152, 0.0722], linear(h)).reduce(0) { $0 + $1.0 * $1.1 } }
        return (max(y(a), y(b)) + 0.05) / (min(y(a), y(b)) + 0.05)
    }

    static func oklab(_ rgb: [Double]) -> [Double] {
        func by(_ m: [[Double]], _ v: [Double]) -> [Double] { m.map { r in zip(r, v).reduce(0) { $0 + $1.0 * $1.1 } } }
        let lms = by([[0.4122214708, 0.5363325363, 0.0514459929], [0.2119034982, 0.6806995451, 0.1073969566],
                      [0.0883024619, 0.2817188376, 0.6299787005]], rgb).map { cbrt(max(0, $0)) }
        return by([[0.2104542553, 0.793617785, -0.0040720468], [1.9779984951, -2.428592205, 0.4505937099],
                   [0.0259040371, 0.7827717662, -0.808675766]], lms)
    }

    /// Machado, Oliveira and Fernandes (2009), complete protanopia and deuteranopia.
    static let blindness: [[[Double]]] = [
        [[1, 0, 0], [0, 1, 0], [0, 0, 1]],
        [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]],
        [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.01182, 0.04294, 0.968881]],
    ]

    @Test("colours: clear of the line's edge, unlike in lightness, and told apart from each other, the plain line and the trails by colour-blind eyes", arguments: [true, false])
    func colours(dark: Bool) throws {
        let bands = GradeBand.allCases.map { $0.hex(dark: dark) }
        // The map's own colours, from the style the app ships.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Map/topo-\(dark ? "dark" : "light").json")
        let style = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let layers = try #require(style["layers"] as? [[String: Any]])
        func color(_ id: String) throws -> String {
            let paint = layers.first { $0["id"] as? String == id }?["paint"] as? [String: Any]
            return try #require(paint?["line-color"] as? String, "\(id)")
        }
        let edge = try color("route-edge")
        let under = try ["route", "trail-path", "trail-foot", "trail-track"].map(color)
        for b in bands { #expect(Self.contrast(b, edge) >= 3, "\(b)") }
        for (i, a) in bands.enumerated() {
            for b in bands[(i + 1)...] + under {
                for eyes in Self.blindness {
                    let seen = [a, b].map { h in
                        Self.oklab(eyes.map { r in min(1, max(0, zip(r, Self.linear(h)).reduce(0) { $0 + $1.0 * $1.1 })) })
                    }
                    #expect(sqrt(zip(seen[0], seen[1]).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }) > 0.1, "\(a) \(b)")
                }
                if !under.contains(b) { #expect(abs(Self.oklab(Self.linear(a))[0] - Self.oklab(Self.linear(b))[0]) >= 0.05, "\(a) \(b)") }
            }
        }
    }
}
