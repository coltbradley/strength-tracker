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
            #expect(abs(a.lane - b.lane) < 0.35 && hypot(a.at.x - b.at.x, a.at.y - b.at.y) * route.metresPerUnit < b.along - a.along + 10)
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
            // Each knows which time it is.
            #expect(passes.map { $0.pass?.time } == Array(1...times) && passes.allSatisfy { $0.pass?.times == times && $0.pass?.ground == passes[0].pass?.ground })
        }
    }

    @Test("a denser recording gives the same strands, on one line between them")
    func dense() throws {
        // The same way with a point every 2 m, as every point that carries shape is kept.
        var fine: [(Double, Double)] = []
        for (a, b) in zip(Self.down, Self.down.dropFirst()) {
            for i in 0..<10 {
                let f = Double(i) / 10
                fine.append((a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f))
            }
        }
        fine.append(Self.down[75])
        let route = try Self.route([fine + Self.up + fine + Self.up + fine], noise: 1.5), s = try #require(RouteStrands(route)), knots = s.lines[0]
        for time in 1...3 { #expect(knots.contains { $0.pass == RoutePass(ground: 1, time: time, times: 3) }) }
        #expect(!knots.contains { ($0.pass?.times ?? 0) > 3 } && Set(knots.compactMap { $0.pass?.ground }).count <= 2)
        // Well inside, every time over lies on the very same line.
        let middle = fine[375], start = fine[0], first = route.lines[0][0]
        let x = first.x + (middle.0 - start.0) / route.metresPerUnit, y = first.y - (middle.1 - start.1) / route.metresPerUnit
        var near = [Double](repeating: .infinity, count: 3)
        for (a, b) in zip(knots, knots.dropFirst()) {
            guard let time = a.pass?.time else { continue }
            let dx = b.at.x - a.at.x, dy = b.at.y - a.at.y, long = max(dx * dx + dy * dy, 1e-18)
            let f = min(1, max(0, ((x - a.at.x) * dx + (y - a.at.y) * dy) / long))
            near[time - 1] = min(near[time - 1], hypot(a.at.x + dx * f - x, a.at.y + dy * f - y) * route.metresPerUnit)
        }
        #expect(abs(near[0] - near[1]) < 0.3 && abs(near[0] - near[2]) < 0.3 && near[0] < 6)
        for (a, b) in zip(knots, knots.dropFirst()) { #expect(b.along >= a.along - 1e-6) }
    }

    @Test("a later time may begin before the first one did, and end after it")
    func longer() throws {
        let straight = (0...60).map { (Double($0) * 5, 0.0) }
        for more in 1...14 {
            let wide = [(-Double(more), 0.0)] + straight + [(300 + Double(more), 0.0)]
            for lines in [[straight, wide], [straight, wide.reversed()], [wide, straight]] {
                let s = try #require(RouteStrands(try Self.route(lines)))
                #expect(s.lines.allSatisfy { line in zip(line, line.dropFirst()).allSatisfy { $0.along <= $1.along + 1e-6 } && line.allSatisfy { $0.at.x.isFinite && $0.at.y.isFinite } })
            }
        }
    }

    @Test("a pass that leaves the track for a moment is still counted there")
    func gap() throws {
        // The second time swings 60 m wide of the track for some 60 m.
        let swing = Self.down.enumerated().map { i, p in (p.0, p.1 + (i == 37 || i == 38 ? 60.0 : 0)) }
        let s = try #require(RouteStrands(try Self.route([Self.down + Self.up + swing + Self.up + Self.down])))
        let first = s.lines[0].filter { $0.along > 500 && $0.along < 1_000 }
        #expect(!first.isEmpty && first.allSatisfy { $0.pass?.times == 3 && $0.pass?.ground == 1 })
    }

    @Test("the words of a pass")
    func words() {
        func say(_ time: Int, _ times: Int) -> String { RoutePass(ground: 1, time: time, times: times).words }
        #expect([say(1, 2), say(2, 4), say(3, 3), say(4, 4), say(11, 25), say(21, 25)] == ["1st of 2 times here", "2nd of 4 times here", "3rd of 3 times here",
                                                                                      "4th of 4 times here", "11th of 25 times here", "21st of 25 times here"])
        let moment = RouteMoment(elapsed: "1:12:00", clock: "08:24", title: "Run 5", pass: RoutePass(ground: 1, time: 2, times: 3), facts: [])
        #expect(moment.line == "Run 5 · 2nd of 3 times here" && moment.spoken == "Run 5, 2nd of 3 times here, 1:12:00, at 08:24")
        #expect(RouteMoment(elapsed: "0:10", facts: []).line == nil)
    }

    @Test("one line from afar, side by side from close by, and never a jump or a bulge between")
    func opens() {
        #expect(RouteStrands.opened(metresPerPoint: 12) == 0 && RouteStrands.opened(metresPerPoint: 1) == 1)
        for n in 1...4 {
            let m = RouteStrands.measure(Double(n)), shut = RouteStrands.shutWidth(m.wide), apart = Double(n - 1) * m.pitch + m.wide
            // Once is as it was, and each time more is wider.
            #expect(n == 1 ? abs(shut - 1) < 1e-9 : shut > RouteStrands.shutWidth(RouteStrands.measure(Double(n - 1)).wide) + 0.15)
            #expect(shut < 2)
            var last = shut
            for i in 0...100 {
                let open = Double(i) / 100, wide = shut + (m.wide - shut) * min(1, 2 * open), whole = Double(n - 1) * m.pitch * open + wide
                #expect(abs(whole - last) < 0.06 && whole > shut - 0.35 && whole < max(shut, apart) + 0.15)
                last = whole
            }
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
        let latitude = 40.0, worn = RouteStrands.worn([layer("route-edge", 3.4), layer("route", 1.4), layer("ski-day-edge", 7), layer("ski-day", 4), ["id": "km", "type": "symbol", "source": "km"]], latitude: latitude)
        /// What a layer's expression gives for a feature at a zoom, as the map works it out.
        func value(_ any: Any?, _ zoom: Double, _ f: [String: Any]) throws -> Double {
            if let n = any as? NSNumber { return n.doubleValue }
            let e = try #require(any as? [Any])
            func of(_ i: Int) throws -> Double { try value(e[i], zoom, f) }
            func both() throws -> (Double, Double) { (try of(1), try of(2)) }
            switch e[0] as? String {
            case "interpolate":
                let a = try of(3), b = try of(5), t = min(1, max(0, (zoom - a) / (b - a)))
                #expect(b > a && e.count == 7)
                let from = try of(4), to = try of(6)
                return from + (to - from) * t
            case "number", "get": return try value(e[0] as? String == "get" ? f[e[1] as! String] : e[1], zoom, f)
            case "+": let v = try both(); return v.0 + v.1
            case "-": let v = try both(); return v.0 - v.1
            case "*": let v = try both(); return v.0 * v.1
            case "case":
                let test = try #require(e[1] as? [Any])
                func holds(_ t: [Any]) throws -> Bool {
                    let kind = t[0] as? String
                    if kind == "all" { return try t.dropFirst().allSatisfy { try holds($0 as! [Any]) } }
                    let a = try value(t[1], zoom, f), b = try value(t[2], zoom, f)
                    return kind == "==" ? a == b : kind == "!=" ? a != b : a > b
                }
                return try of(holds(test) ? 2 : 3)
            default: Issue.record("unknown \(e)"); return 0
            }
        }
        func paint(_ i: Int, _ key: String, _ zoom: Double, _ piece: RouteStrands.Piece) throws -> Double { try value((worn[i]["paint"] as? [String: Any])?[key], zoom, piece.properties) }
        let twice = try #require(pieces.max { abs($0.lane) < abs($1.lane) }), once = RouteStrands.Piece(line: [], lane: 0, wide: 1)
        /// Within a hair of what it should be.
        func check(_ i: Int, _ key: String, _ zoom: Double, _ piece: RouteStrands.Piece, _ is: Double, line: Int = #line) throws {
            let got = try paint(i, key, zoom, piece)
            #expect(abs(got - `is`) < 1e-9, "layer \(i) \(key) at \(zoom), line \(line)")
        }
        for i in 0..<4 {
            try check(i, "line-offset", 12, twice, 0)
            try check(i, "line-offset", 17, once, 0)
            try check(i, "line-offset", 17, twice, twice.lane * 4)
        }
        // A lift's thin line keeps its width; gone over once every line has its own.
        for zoom in [11.0, 14.5, 17] {
            try check(1, "line-width", zoom, twice, 1.4)
            try check(2, "line-width", zoom, once, 7)
            try check(3, "line-width", zoom, once, 4)
            try check(2, "line-width", zoom, twice, paint(3, "line-width", zoom, twice) + 3)
        }
        try check(3, "line-width", 12, twice, 4 * RouteStrands.shutWidth(twice.wide))
        try check(3, "line-width", 17, twice, 4 * twice.wide)
        #expect(worn[4]["paint"] == nil)

        // The playhead's own time stays; the others over that ground stand back, nothing else does.
        let faded = RouteStrands.faded(RoutePass(ground: 1, time: 2, times: 3))
        let shown = try [(1, 2), (1, 1), (2, 1), (0, 0)].map { try value(faded, 12, ["ground": $0.0, "time": $0.1]) }
        #expect(shown == [1, 0.3, 1, 1])
        let nothing = try value(RouteStrands.faded(nil), 12, [:])
        #expect(nothing == 1)
        let behind = try [(12.0, 0), (12, 1), (12, 2), (17, 1), (17, 2)].map { try value(RouteStrands.behind(latitude: latitude), $0.0, ["time": $0.1]) }
        #expect(behind == [0.35, 0.35, 0, 0.35, 0.35])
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
