import Foundation
@testable import StrengthPresentation
@testable import StrengthReads
import Testing

@Suite("Going over the same ground again")
struct RouteStrandsTests {
    /// Metres east and north of a made-up place, as a watch would record them.
    private static func route(_ lines: [[(Double, Double)]], noise: Double = 0) throws -> RouteDrawing {
        var seed: UInt64 = 7
        func off() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(seed >> 40) / Double(1 << 24) - 0.5) * 2 * noise
        }
        let segments = lines.map { line -> String in
            var text = "", last = (0, 0)
            func put(_ v: Int) {
                var n = v < 0 ? ~(v << 1) : v << 1
                while n >= 32 { text.unicodeScalars.append(UnicodeScalar(UInt8((n & 31 | 32) + 63))); n >>= 5 }
                text.unicodeScalars.append(UnicodeScalar(UInt8(n + 63)))
            }
            for (x, y) in line {
                let lat = 40 + (y + off()) / 111_195, lon = -100 + (x + off()) / (111_195 * cos(40 * Double.pi / 180))
                let at = (Int((lat * 1e5).rounded()), Int((lon * 1e5).rounded()))
                put(at.0 - last.0)
                put(at.1 - last.1)
                last = at
            }
            return text
        }
        return try #require(RouteDrawing(ActivityRoute(segments: segments, kmMarkers: [], trimRadiusM: 0)))
    }

    /// A bent way 1,500 m long, a point every 20 m, and a way back up far from it.
    private static let down = (0...75).map { i -> (Double, Double) in (Double(i) * 20, 120 * sin(Double(i) / 12)) }
    private static let up = (0...15).map { i -> (Double, Double) in (1_500 - Double(i) * 100, 700.0) }

    private static func middle(_ s: RouteStrands, _ share: Double) -> RouteStrands.Knot { RouteStrands.knot(s.lines[0], s.lines[0].last!.along * share) }

    @Test("ground gone over once is drawn as before")
    func once() throws {
        #expect(RouteStrands(try Self.route([Self.down], noise: 4)) == nil)
        // A crossing, and a road beside it 60 m off.
        #expect(RouteStrands(try Self.route([Self.down, [(700, -400), (700, 400)], Self.down.map { ($0.0, $0.1 + 60) }])) == nil)
        // Switchbacks near each other are one time down.
        var bends: [(Double, Double)] = []
        for i in 0...12 {
            let y = Double(i) * -30
            bends += i % 2 == 0 ? [(0, y), (100, y)] : [(100, y), (0, y)]
        }
        #expect(RouteStrands(try Self.route([bends])) == nil)
    }

    @Test("out and back keeps to its own side, without a jump at the turn")
    func back() throws {
        let route = try Self.route([Self.down + Self.down.reversed().dropFirst()], noise: 4), s = try #require(RouteStrands(route))
        let out = Self.middle(s, 0.25), back = Self.middle(s, 0.75)
        let slot = RouteStrands.measure(2)
        #expect(abs(out.lane - back.lane) < 0.01 && abs(abs(out.lane) - slot.pitch / 2) < 0.01 && abs(out.wide - slot.wide) < 0.01)
        // The way back lies on the way out.
        #expect(hypot(out.at.x - back.at.x, out.at.y - back.at.y) * route.metresPerUnit < 30)
        for (a, b) in zip(s.lines[0], s.lines[0].dropFirst()) {
            #expect(abs(a.lane - b.lane) < 0.35 && hypot(a.at.x - b.at.x, a.at.y - b.at.y) * route.metresPerUnit < 25)
        }
    }

    @Test("a run skied again lies beside the first, on its line")
    func again() throws {
        for times in 2...6 {
            let route = try Self.route([(0..<times).flatMap { _ in Self.down + Self.up }], noise: 5), s = try #require(RouteStrands(route))
            // Where each time passes the middle of the way down.
            let knots = s.lines[0], middle = Self.down[37], start = Self.down[0]
            let place = route.lines[0][37], first = route.lines[0][0]
            #expect(hypot(place.x - first.x, place.y - first.y) * route.metresPerUnit > hypot(middle.0 - start.0, middle.1 - start.1) - 20)
            var passes: [RouteStrands.Knot] = []
            for k in knots where hypot(k.at.x - place.x, k.at.y - place.y) * route.metresPerUnit < 30 {
                if let last = passes.last, k.along - last.along < 200 { continue }
                passes.append(k)
            }
            #expect(passes.count == times)
            let lanes = Set(passes.map { ($0.lane * 100).rounded() }).sorted(), n = min(times, RouteStrands.most), pitch = RouteStrands.measure(Double(n)).pitch
            // Beyond four the band is full.
            #expect(lanes.count == n)
            for (a, b) in zip(lanes, lanes.dropFirst()) { #expect(abs((b - a) / 100 - pitch) < 0.03) }
            #expect(abs(lanes.reduce(0, +)) < 3)
            // Nothing of the route itself moves, and it is the same each time.
            #expect(abs(knots.last!.along - route.metres(route.lines[0])) < 1e-6)
            #expect(RouteStrands(route) == s)
        }
    }

    @Test("laps of a track are strands, and a run under a lift is not a second run")
    func laps() throws {
        let lap = (0..<40).map { i -> (Double, Double) in
            let a = Double(i) / 40 * 2 * Double.pi
            return (64 * cos(a), 64 * sin(a))
        }
        let track = try #require(RouteStrands(try Self.route([lap + lap + lap + [lap[0]]], noise: 2)))
        let lanes = Set([0.17, 0.5, 0.83].map { (Self.middle(track, $0).lane * 20).rounded() })
        #expect(lanes.count == 3)

        let both = try Self.route([Self.down + Self.down.reversed().dropFirst()]), half = both.metres(both.lines[0]) / 2
        #expect(RouteStrands(both, kinds: [(RouteSpan(line: 0, from: 0, to: half), 1), (RouteSpan(line: 0, from: half, to: half * 2), 2)]) == nil)
    }

    @Test("parts join, and the map's layers move together")
    func parts() throws {
        let route = try Self.route([Self.down + Self.up + Self.down + Self.up], noise: 4), s = try #require(RouteStrands(route))
        let pieces = s.pieces
        #expect(pieces.count > 2 && pieces.count < 120)
        for (a, b) in zip(pieces, pieces.dropFirst()) { #expect(a.line.last == b.line.first && abs(a.lane - b.lane) < 0.5) }
        let part = s.knots(RouteSpan(line: 0, from: 105, to: 333))
        #expect(part.first?.along == 105 && part.last?.along == 333)

        func layer(_ id: String, _ width: Double) -> [String: Any] { ["id": id, "type": "line", "source": "route", "paint": ["line-width": width]] }
        let worn = RouteStrands.worn([layer("route-edge", 3.4), layer("route", 1.4), layer("ski-day-edge", 7), layer("ski-day", 4), ["id": "km", "type": "symbol", "source": "km"]])
        let offsets = worn.prefix(4).map { (($0["paint"] as? [String: Any])?["line-offset"] as? [Any])?.last as? Double }
        #expect(offsets == [4, 4, 4, 4])
        #expect((worn[1]["paint"] as? [String: Any])?["line-width"] as? Double == 1.4)
        #expect(((worn[2]["paint"] as? [String: Any])?["line-width"] as? [Any])?.last as? Double == 3)
        #expect(worn[4]["paint"] == nil)
    }

    @Test("a ski day's repeated run and lift are told apart")
    func day() async throws {
        let reads = FixtureReads(), detail = try #require(await reads.activity(id: reads.skiEffort.id)).value
        let route = try #require(ActivityDetailModel.build(detail, timeZone: .gmt)?.route), s = try #require(route.strands)
        func most(_ kind: SkiKind) -> Double { route.legs.filter { $0.kind == kind }.flatMap { $0.on.flatMap(s.knots) }.map { abs($0.lane) }.max() ?? 0 }
        #expect(most(.run) > 0.5 && most(.lift) > 0.9)
        // Drawn within the watch's error of where it was.
        for (line, knots) in zip(route.lines, s.lines) {
            for k in stride(from: 0, to: knots.count, by: 7).map({ knots[$0] }) {
                let near = zip(line, line.dropFirst()).map { a, b -> Double in
                    let dx = b.x - a.x, dy = b.y - a.y, long = max(dx * dx + dy * dy, 1e-18)
                    let f = min(1, max(0, ((k.at.x - a.x) * dx + (k.at.y - a.y) * dy) / long))
                    return hypot(a.x + dx * f - k.at.x, a.y + dy * f - k.at.y)
                }.min()! * route.metresPerUnit
                #expect(near < RouteStrands.stray)
            }
        }
    }
}
