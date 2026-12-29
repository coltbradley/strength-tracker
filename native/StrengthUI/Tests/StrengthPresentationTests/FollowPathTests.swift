// The camera that goes along with the dot, on made-up ground that is hard on
// it: on every picture the dot must be in sight and the movement one that
// nobody feels. The way it went before is measured beside it.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private typealias P = SIMD2<Double>

/// Made-up ground and a run on it, in metres east and north.
private struct Shape {
    var name: String
    var model: TerrainModel
    var line: SceneLine
    var sight: SceneSight
    var length: Float
    var route: RouteDrawing

    init(_ name: String, _ way: [P], legs: [(SkiKind, Int, Int)] = [], blocks: Bool = false, water: ((P) -> Bool)? = nil, _ height: (P) -> Double) throws {
        self.name = name
        var text = "", last = (0, 0)
        func put(_ v: Int) {
            var n = v < 0 ? ~(v << 1) : v << 1
            while n >= 32 {
                text.unicodeScalars.append(UnicodeScalar(UInt8((n & 31 | 32) + 63)))
                n >>= 5
            }
            text.unicodeScalars.append(UnicodeScalar(UInt8(n + 63)))
        }
        for p in way {
            let q = (Int((p.y / 111_320 * 1e5).rounded()), Int((p.x / 111_320 * 1e5).rounded()))
            put(q.0 - last.0)
            put(q.1 - last.1)
            last = q
        }
        var route = try #require(RouteDrawing(ActivityRoute(segments: [text], kmMarkers: [], trimRadiusM: 200)))
        if !legs.isEmpty {
            let points = route.lines[0], share = points.count == way.count
            #expect(share, "a point was dropped")
            var far = [0.0]
            for (a, b) in zip(points, points.dropFirst()) { far.append(far[far.count - 1] + hypot(a.x - b.x, a.y - b.y) * route.metresPerUnit) }
            route.legs = legs.enumerated().map { RouteLeg(id: $0, kind: $1.0, lines: [Array(points[$1.1...$1.2])], on: [RouteSpan(line: 0, from: far[$1.1], to: far[$1.2])]) }
        }
        route.strands = route.passes()
        length = Float(route.filmLength)
        self.route = route
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        var heights: [Float] = []
        for r in 0..<box.rows {
            for c in 0..<box.columns { heights.append(Float(height(P((box.west + Double(c) * box.cell) * 360 - 180, Mercator.lat(box.north + Double(r) * box.cell)) * 111_320))) }
        }
        model = try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights)))
        line = try #require(SceneLine(model))
        var corners: [Float] = [], triangles: [UInt32] = []
        if blocks {
            // Houses as SceneCity draws them: low beside the run, higher away from it.
            let far = SceneCity.Distance(line, model), reach = model.reach
            for x in stride(from: -reach.x + 0.1, to: reach.x - 0.2, by: 0.16) {
                for z in stride(from: -reach.z + 0.1, to: reach.z - 0.2, by: 0.16) {
                    let away = far.at(SIMD2(x + 0.05, z + 0.05)) - 0.05
                    guard away > 0.01 else { continue }
                    let y = (model.height(x: x, z: z) ?? 0) + min(0.5, SceneCity.low + max(0, away - SceneCity.free) * SceneCity.rise), n = UInt32(corners.count / 4)
                    for (a, b) in [(0, 0), (1, 0), (1, 1), (0, 1)] as [(Float, Float)] { corners += [x + a * 0.1, y, z + b * 0.1, 0] }
                    triangles += [n, n + 1, n + 2, n, n + 2, n + 3]
                }
            }
        }
        sight = SceneSight(model, plants: [], shapes: [(corners, triangles, 4)], look: nil, water: water.map { wet in
            var mask = Mask(200, 200)
            for r in 0..<200 {
                for c in 0..<200 {
                    let u: Double = (Double(c) + 0.5) / 200 * Double(box.columns - 1)
                    let v: Double = (Double(r) + 0.5) / 200 * Double(box.rows - 1)
                    let lon: Double = (box.west + u * box.cell) * 360 - 180
                    let lat: Double = Mercator.lat(box.north + v * box.cell)
                    if wet(P(lon, lat) * 111_320) { mask.values[r * 200 + c] = 255 }
                }
            }
            return mask
        })
    }

    func film() -> FilmPlan {
        FilmPlan(model: model, line: line, card: RunCard(activity: "a", title: name, day: nil, metres: 10_000, climbed: 100), sight: sight, seconds: length)
    }

    static func ring(_ x: Double, _ y: Double, _ n: Int = 240, _ times: Double = 1) -> [P] { (0...n).map { let a = Double($0) / Double(n) * 2 * .pi * times; return P(x * cos(a), y * sin(a)) } }
    static func bend(_ marks: [P], _ step: Double = 25) -> [P] {
        var out = [marks[0]]
        for (a, b) in zip(marks, marks.dropFirst()) {
            let d = b - a, n = max(1, Int((d * d).sum().squareRoot() / step))
            for i in 1...n { out.append(a + d * (Double(i) / Double(n))) }
        }
        return out
    }

    static func all() throws -> [Shape] {
        func bump(_ v: Double, _ wide: Double) -> Double { exp(-v * v / wide / wide) }
        // Up a slope to and fro.
        let zig = bend((0..<14).map { P($0 % 2 == 0 ? -500 : 500, Double($0) * 130 - 900) }), river = (0...200).map { i -> P in let y = Double(i) * 40 - 4_000; return P(500 * sin(y / 700), y) }
        func day(_ laps: Int) -> (way: [P], legs: [(SkiKind, Int, Int)]) {
            var day: [P] = [], legs: [(SkiKind, Int, Int)] = []
            for lap in 0..<laps {
                let side = Double(lap % 3 - 1) * 260, from = day.count
                day += bend([P(-300 + side * 0.2, -1_100), P(side, 1_100)], 60)
                legs.append((.lift, from, day.count - 1))
                let top = day.count - 1
                day += (1...50).map { i in let u = Double(i) / 50; return P(side + (500 + side * 0.4) * sin(u * .pi) + 60 * sin(u * 40), 1_100 - 2_200 * u) }
                legs.append((.run, top, day.count - 1))
            }
            return (day, legs)
        }
        let long = day(18)
        // Six runs, two on each of three parts of a wide mountain; no run goes over all of it.
        var way: [P] = [], parts: [(SkiKind, Int, Int)] = []
        for lap in 0..<6 {
            let x = Double(lap / 2 - 1) * 1_300, from = way.count
            way += bend([P(x - 150, -550), P(x, 550)], 60)
            parts.append((.lift, from, way.count - 1))
            let top = way.count - 1, out = lap % 2 == 0 ? 320.0 : -320
            way += (1...50).map { i in let u = Double(i) / 50; return P(x + out * sin(u * .pi) + 30 * sin(u * 30), 550 - 1_100 * u) }
            parts.append((.run, top, way.count - 1))
        }
        let slope: (P) -> Double = { 900 + $0.y * 0.32 + 60 * sin($0.x / 300) }
        return [
            try Shape("ridge", bend([P(-3_000, -400), P(3_000, -400), P(3_400, 0), P(3_000, 400), P(-3_000, 400)])) { 300 + 700 * bump($0.y, 260) * (1 + 0.2 * sin($0.x / 500)) },
            try Shape("bowl", ring(1_800, 1_500)) { 300 + 600 * (1 - bump(($0 * $0).sum().squareRoot(), 2_000)) },
            try Shape("canyon", river) { 700 - 450 * bump($0.x - 500 * sin($0.y / 700), 240) },
            try Shape("peak", ring(1_400, 1_400)) { 200 + 1_100 * bump(($0 * $0).sum().squareRoot(), 900) },
            try Shape("switchbacks", zig) { 400 + $0.y * 0.4 + 150 * sin($0.x / 600) },
            try Shape("out and back", bend([P(-2_500, -300), P(0, 200), P(2_600, 500), P(0, 200), P(-2_500, -300)])) { 400 + 300 * sin($0.x / 700) * cos($0.y / 500) },
            try Shape("loop", ring(4_000, 2_600)) { 400 + 200 * sin($0.x / 900) + 160 * cos($0.y / 800) },
            try Shape("laps", ring(75, 45, 1_200, 25)) { _ in 20 },
            try Shape("tiny", ring(220, 160)) { 100 + $0.x * 0.05 },
            try Shape("ski day", long.way, legs: long.legs, slope),
            try Shape("wide ski day", way, legs: parts, slope),
            try Shape("city", bend([P(-1_500, -1_500), P(-1_500, 300), P(200, 300), P(200, -900), P(1_500, -900), P(1_500, 1_500), P(-400, 1_500), P(-400, 300)]), blocks: true) { 30 + 40 * sin($0.x / 900) },
            try Shape("flat", bend([P(-4_000, 0), P(-1_000, 1_800), P(2_000, 900), P(4_000, -1_500)])) { _ in 10 },
            try Shape("very long", bend((0..<40).map { P(Double($0) * 1_000 - 20_000, 3_500 * sin(Double($0) * 1.1)) }, 80)) { 600 + 500 * sin($0.x / 2_500) * cos($0.y / 2_100) },
        ]
    }
}

/// What a viewer goes through.
struct Ride {
    var seconds: Float = 0, hidden: Float = 0, longest: Float = 0, outside: Float = 0, strayed: Float = 0
    /// In degrees a second, and a second for that.
    var turn: Float = 0, turnChange: Float = 0, tilt: Float = 0
    var zoom: Float = 0
    /// Of the ground in the picture, in its heights a second: half of it and nearly all of it moves slower.
    var middle: Float = 0, most: Float = 0
    var turned: Float = 0
    var reversals = 0
    /// How near and how far, and how low and how high, on the way.
    var near: ClosedRange<Float> = 0...0, high: ClosedRange<Float> = 0...0

    /// The share of the time along with it that the dot is about the middle of the
    /// picture, and how wide the line looks there in points, lying on the ground:
    /// at its thinnest 5 % of the time, and at half of it.
    var centred: Float = 1, thin: Float = 0, wide: Float = 0

    static let names = "              secs hidden% longest outside%  turn/s turn/s2 tilt/s zoom/s ground p50  p95  turned back   distance    height  centred  line thin, half"

    func row(_ name: String) -> String {
        func f(_ v: Float, _ d: Int, _ w: Int) -> String { let t = String(format: "%.\(d)f", Double(v)); return String(repeating: " ", count: max(0, w - t.count)) + t }
        return name.padding(toLength: 14, withPad: " ", startingAt: 0) + f(seconds, 0, 4) + f(hidden * 100, 1, 8) + f(longest, 2, 8) + f(outside * 100, 1, 9) + f(turn, 1, 8) + f(turnChange, 1, 8)
            + f(tilt, 1, 7) + f(zoom, 2, 7) + f(middle, 2, 11) + f(most, 2, 5) + f(turned, 0, 8) + f(Float(reversals), 0, 5) + f(near.lowerBound, 1, 10) + f(near.upperBound, 1, 5) + f(high.lowerBound, 0, 6) + f(high.upperBound, 0, 3) + f(centred * 100, 1, 8) + f(thin, 1, 6) + f(wide, 1, 6)
    }

    init(_ views: [SceneView], dots: [SIMD3<Float>?], along: [Bool], model: TerrainModel, sight: SceneSight, lens: FollowLens, fps: Float = 30) {
        seconds = Float(views.count) / fps
        var run = 0, shown = 0, close = 0, gone = 0, out = 0, amid = 0, widths: [Float] = []
        let turns = views.map { v -> Float in let d = v.eye - v.target; return Float(atan2(Double(d.x), Double(d.z))) }
        let tilts = views.map { v -> Float in let d = v.eye - v.target; return Float(asin(Double(d.y / (d * d).sum().squareRoot()))) }
        let fars = views.map { v -> Float in let d = v.eye - v.target; return (d * d).sum().squareRoot() }
        for (k, v) in views.enumerated() {
            guard let dot = dots[k] else { continue }
            shown += 1
            if sight.isClear(dot, from: v.eye) { run = 0 } else {
                run += 1
                gone += 1
                longest = max(longest, Float(run) / fps)
            }
            if along[k] {
                close += 1
                if let p = v.place(dot, lens.shape), p.x >= 0.25, p.x <= 0.75, p.y >= 0.35, p.y <= 0.60 { amid += 1 }
                let d = v.eye - dot, whole = v.eye - v.target
                // Which way it runs there, and how that lies in the view.
                let a = dots[max(0, k - 8)] ?? dot, b = dots[min(dots.count - 1, k + 8)] ?? dot, way = SIMD2(b.x - a.x, b.z - a.z), far = (d * d).sum().squareRoot(), long = flatLength(way)
                if long > 0.0001 {
                    let down = d.y / far, across = (way.y * d.x - way.x * d.z) / long / far
                    let flat = down * down, side = across * across, part = ((flat + 0.3 * side) / (flat + side)).squareRoot()
                    widths.append(7.5 * part * (whole * whole).sum().squareRoot() / far)
                }
                if !lens.holds(v.place(dot, lens.shape), slack: 0.015) { out += 1 }
                if let p = v.place(dot, lens.shape) { strayed = max(strayed, max(max(lens.low.x - p.x, p.x - lens.top.x), max(lens.low.y - p.y, p.y - lens.top.y))) }
            }
        }
        let on = views.indices.filter { along[$0] }
        if !on.isEmpty { (near, high) = (on.map { fars[$0] }.min()!...on.map { fars[$0] }.max()!, on.map { tilts[$0] * 57.3 }.min()!...on.map { tilts[$0] * 57.3 }.max()!) }
        hidden = Float(gone) / Float(max(1, shown))
        outside = Float(out) / Float(max(1, close))
        centred = close == 0 ? 1 : Float(amid) / Float(close)
        widths.sort()
        if !widths.isEmpty { (thin, wide) = (widths[widths.count / 20], widths[widths.count / 2]) }
        let unit = 180 / Float.pi, round = 2 * Float.pi
        let speeds = zip(turns, turns.dropFirst()).map { a, b in ((b - a) - ((b - a) / round).rounded() * round) * fps * unit }
        turn = speeds.map(abs).max() ?? 0
        turnChange = zip(speeds, speeds.dropFirst()).map { abs($1 - $0) * fps }.max() ?? 0
        turned = speeds.reduce(0, +) / fps
        tilt = zip(tilts, tilts.dropFirst()).map { abs($1 - $0) * fps * unit }.max() ?? 0
        zoom = zip(fars, fars.dropFirst()).map { abs($1 / $0 - 1) * fps }.max() ?? 0
        var way: Float = 0
        for s in speeds where abs(s) > 0.7 {
            if way * s < 0 { reversals += 1 }
            way = s
        }
        var flow: [Float] = []
        for k in stride(from: 0, to: views.count - 1, by: 5) {
            for x in stride(from: Float(0.1), to: 1, by: 0.2) {
                for y in stride(from: Float(0.15), to: 0.8, by: 0.13) {
                    // Where the middle of the ground lies under this place of the picture.
                    let v = views[k], w = v.window(lens.shape), d = w.middle + w.right * (x * 2 - 1) + w.up * (1 - y * 2), high = v.target.y
                    guard d.y < -0.02 else { continue }
                    let p = v.eye + d * ((high - v.eye.y) / d.y)
                    guard abs(p.x) < model.reach.x, abs(p.z) < model.reach.z, let a = v.place(p, lens.shape), let b = views[k + 1].place(p, lens.shape) else { continue }
                    flow.append(flatLength(SIMD2((b.x - a.x) * lens.shape, b.y - a.y)) * fps)
                }
            }
        }
        flow.sort()
        if !flow.isEmpty { (middle, most) = (flow[flow.count / 2], flow[flow.count * 95 / 100]) }
    }
}

/// Before the drawing begins the line winds back, all of it in sight: nothing is followed yet.
private func ride(_ film: FilmPlan, _ s: Shape) -> Ride {
    let pace = FilmPace(s.line, seconds: Float(film.frames.count) / 30)
    return Ride(film.frames.map(\.view), dots: film.frames.map { $0.seconds > 2.21 ? $0.head : nil }, along: film.frames.map { pace.near($0.seconds) > 0.98 }, model: s.model, sight: s.sight, lens: FilmPlan.lens)
}

@Suite("The camera goes along")
struct FollowPathTests {
    @Test("on every kind of ground the dot is in sight and the movement calm")
    func shapes() throws {
        var table = [Ride.names]
        for s in try Shape.all() {
            let clock = ContinuousClock(), start = clock.now, film = s.film(), took = clock.now - start, r = ride(film, s)
            table.append(OldPath.ride(s.model, s.line, s.sight).row(s.name) + "  before")
            table.append(r.row("") + "  now, planned in \(took)")
            #expect(r.hidden < 0.01 && r.longest <= 0.34, "\(s.name): hidden")
            // A picture or two where a lap of a second turns back, and never by much.
            #expect(r.outside < (s.name == "ski day" ? 0.015 : 0.0001) && r.strayed < 0.05, "\(s.name): outside")
            #expect(r.turn <= Calm.turn * 57.3 + 0.1 && r.turnChange <= Calm.turnChange * 57.3 && r.tilt <= Calm.tilt * 57.3 && r.zoom <= Calm.zoom, "\(s.name): too quick")
            #expect(r.reversals <= 2, "\(s.name): to and fro")
            // The dot is about the middle of the picture (laps over all of a mountain are too quick for that), and the line there never thin for long.
            if ["ridge", "peak", "city", "wide ski day"].contains(s.name) {
                #expect(r.centred >= 0.95, "\(s.name): the dot is at the edge")
                // Small turns on a slope point every way, so a little less is asked there.
                #expect(r.thin >= (s.name == "wide ski day" ? 0.70 : 0.75) * r.wide, "\(s.name): the line is thin")
            }
            if ["flat", "laps", "tiny", "loop", "ski day", "wide ski day"].contains(s.name) { #expect(abs(r.turned) > 40, "\(s.name): it goes round a little where nothing asks for it") }
        }
        print(table.joined(separator: "\n"))
    }
}

@Suite("Ski film")
struct SkiFilmTests {
    private func day() throws -> (shape: Shape, film: FilmPlan) {
        let s = try #require(try Shape.all().first { $0.name == "ski day" })
        let card = RunCard(activity: "a", title: "Ski day", day: nil, figures: [.init(.descended, 12_000), .init(.runs, 18)])
        return (s, FilmPlan(model: s.model, line: s.line, card: card, sight: s.sight, seconds: s.length))
    }

    @Test("lifts pass quickly, runs get the time, and a long day still fits")
    func pace() throws {
        let (s, film) = try day(), pace = FilmPace(s.line, seconds: s.length), legs = s.line.legs
        #expect(film.frames.count == 900 && legs.count == 36)
        /// How long the dot is on it, and it is on every one.
        func shown(_ leg: SceneLine.Leg) -> Float { Float(film.frames.filter { $0.head != nil && $0.seconds > 2.21 && leg.from <= $0.drawn && $0.drawn < leg.to }.count) / 30 }
        let lifts = legs.filter { $0.kind == .lift }.map(shown), runs = legs.filter { $0.kind == .run }.map(shown)
        // The first and the last leg are where it sets out and comes to rest.
        #expect(lifts.dropFirst().allSatisfy { $0 > 0.3 && $0 < 0.9 } && runs.allSatisfy { $0 > 0.6 && $0 < 3.2 }, "\(lifts) \(runs)")
        #expect(runs.reduce(0, +) > lifts.reduce(0, +) * 1.5)
        // Three runs, each skied six times: the first time takes longer.
        #expect(runs[..<3].allSatisfy { $0 > runs[3..<17].max()! })
        let all = film.frames.dropFirst(70).map { pace.pace($0.seconds) }
        #expect(zip(all, all.dropFirst()).allSatisfy { $0 <= $1 } && pace.pace(s.length) > 0.9999)
        // It holds the slope and does not go up and down with every lap.
        let ups = film.frames.filter { pace.near($0.seconds) == 1 }.map { $0.view.target.y }, whole = s.line.pieces[0].map(\.y)
        #expect(ups.max()! - ups.min()! < (whole.max()! - whole.min()!) * 0.35)
    }

    @Test("it counts only while skiing, and ends on the day's own figures")
    func counts() throws {
        let (s, film) = try day(), down = RunCard.Figure(.descended, 12_000), runs = RunCard.Figure(.runs, 18)
        for leg in s.line.legs where leg.kind == .lift && leg.from > 0 {
            #expect(film.reached(down, leg.to - 0.003) - film.reached(down, leg.from + 0.003) < 60)
        }
        let counted = film.frames.dropFirst(70).map { (film.reached(down, $0.drawn), film.reached(runs, $0.drawn)) }
        #expect(zip(counted, counted.dropFirst()).allSatisfy { $0.0 <= $1.0 + 1e-6 && $0.1 <= $1.1 })
        #expect(counted.first!.1 == 0 && Set(counted.map(\.1)) == Set((0...18).map(Double.init)))
        #expect(film.reached(down, 1) == 12_000 && film.reached(runs, 1) == 18)
        let one = FilmPlan.words(.runs, 1, .km), many = FilmPlan.words(.runs, 18, .km), feet = FilmPlan.words(.descended, 1_000, .mi)
        #expect(one.name == "run" && many.number == "18" && many.counting == "runs" && many.symbol == nil && feet.number == "3,281" && feet.counting == "ft down")
        let words = SceneWords(film.items) { Float($0.text.count) * $0.size * 0.55 }
        for text in [FilmPlan.small("runs"), FilmPlan.small("run"), FilmPlan.small("m down"), FilmPlan.small("descent"), FilmPlan.total("m")] { #expect(words.places[text] != nil, "\(text.text)") }
        for k in [0, 200, 450, 899] { #expect(!film.cards(k, words: words, look: .golden).contains { $0.isNaN }) }
    }

    @Test("a lift does not look like a run, on the ground and in the height profile")
    func looks() throws {
        let (s, film) = try day(), look = SceneLook.golden, band = s.line.band(look.line, lift: look.lift, on: s.model).corners
        var sizes: [SceneLook.Colour: Set<Float>] = [:]
        for i in stride(from: 0, to: band.count, by: 16) where band[i + 15] > 0 { sizes[SIMD3(band[i + 12], band[i + 13], band[i + 14]), default: []].insert(band[i + 15]) }
        #expect(Set(sizes.keys) == [look.line, look.lift] && sizes[look.lift]! == [4 + SceneLine.thin])
        #expect(film.frames.filter { $0.head != nil }.allSatisfy { $0.scene(steps: 1).spark == 0.6 }, "the dot is larger: it is seen from far")
        #expect(film.ridden.contains(true) && film.ridden.contains(false))
        #expect(!s.line.band(look.line, on: s.model).corners.isEmpty)
        // With its ends hidden a day keeps its legs, in the right places.
        let short = try #require(SceneLine(s.model, hideEnds: true))
        #expect(short.legs.count >= 34 && short.legs.allSatisfy { $0.from >= 0 && $0.to <= 1.0001 && $0.from < $0.to })
        #expect(short.legs.last!.seconds < s.line.legs.last!.seconds)
    }

    @Test("a lift ridden ten times is one thin cable, and the run beside it still opens")
    func again() throws {
        var way: [P] = [], legs: [(SkiKind, Int, Int)] = []
        for _ in 0..<10 {
            let from = way.count
            way += Shape.bend([P(0, -1_000), P(0, 1_000)], 60)
            legs.append((.lift, from, way.count - 1))
            let top = way.count - 1
            way += (1...50).map { let u = Double($0) / 50; return P(500 * sin(u * .pi), 1_000 - 2_000 * u) }
            legs.append((.run, top, way.count - 1))
        }
        let s = try Shape("one lift", way, legs: legs) { 900 + $0.y * 0.3 }, look = SceneLook.golden
        #expect(s.line.legs.count == 20 && s.line.drawn.flatMap { $0 }.contains { $0.wide < 0.6 })
        let band = s.line.band(look.line, lift: look.lift, on: s.model).corners
        var lifts: Set<Float> = [], runs: Set<Float> = []
        for i in stride(from: 0, to: band.count, by: 16) where band[i + 15] > 0 {
            if SIMD3(band[i + 12], band[i + 13], band[i + 14]) == look.lift { lifts.insert(band[i + 15]) } else { runs.insert(band[i + 15]) }
        }
        // The shader reads 4 and more as a lift of just this width; a run's strand says how many lie there.
        #expect(lifts == [4 + SceneLine.thin])
        #expect(runs.allSatisfy { $0 <= 1 } && runs.contains { $0 < 0.6 })
    }

    @Test("both kinds of film are told apart in the note, and say how long they are")
    func specs() throws {
        let (s, _) = try day()
        var ski = s.route, run = s.route
        ski.card = RunCard(activity: "a", title: "Day", day: nil, figures: [.init(.descended, 900), .init(.runs, 6)])
        run.card = RunCard(activity: "a", title: "Day", day: nil, metres: 900, climbed: 6)
        #expect(RunScene.content(ski, map: "m") != RunScene.content(run, map: "m"))
        #expect(FilmText.about(30, skis: true).hasPrefix("A film of this ski day, 30 seconds long") && FilmText.about(19, skis: false).hasPrefix("A film of this run, 19 seconds long"))
        #expect(s.route.filmLength == 30)
    }
}

@Suite("The ends of a film")
struct FilmEndTests {
    @Test("the whole route stands in the middle of the first and the last picture")
    func middle() throws {
        for s in try Shape.all() {
            let film = s.film(), way = (0...300).map { s.line.point(Float($0) / 300) }
            for k in [0, film.frames.count - 1] {
                let x = film.frames[k].view.places(way, FilmPlan.width / FilmPlan.height).map(\.x), low = x.min()!, top = x.max()!
                #expect(low > 0.03 && top < 0.97 && abs(low + (top - low) / 2 - 0.5) < 0.12 && abs(x.reduce(0, +) / Float(x.count) - 0.5) < 0.12, "\(s.name) \(k): \(low) \(top) \(x.reduce(0, +) / Float(x.count))")
            }
        }
    }

    @Test("a route of six thousand points is planned as quickly as any")
    func dense() throws {
        let s = try Shape("dense", Shape.ring(4_000, 2_600, 6_000)) { 400 + 200 * sin($0.x / 900) + 160 * cos($0.y / 800) }, few = try #require(try Shape.all().first { $0.name == "loop" })
        #expect(s.line.pieces[0].count > 5_000)
        let clock = ContinuousClock(), many = clock.measure { _ = s.film() }, usual = clock.measure { _ = few.film() }
        print("6,000 points \(many), usual \(usual)")
        #expect(many < usual * 3 + .seconds(1))
    }
}

@Suite("A film by the water")
struct FilmShoreTests {
    /// Out along a straight coast and back further inland; the sea lies that way.
    private func coast(_ sea: P, _ name: String, water: Bool = true) throws -> Shape {
        let along = P(-sea.y, sea.x)
        func at(_ u: Double, _ inland: Double) -> P { along * u - sea * inland }
        let way = Shape.bend([at(-2_400, 100), at(2_400, 100), at(2_400, 1_300), at(-2_400, 1_300)])
        return try Shape(name, way, water: water ? { ($0 * sea).sum() > 60 } : nil) { p in
            let inland: Double = -(p * sea).sum(), wave: Double = sin((p * along).sum() / 500)
            guard inland >= 0 else { return 0 }
            return min(60, inland * 0.04) + 5 * wave
        }
    }

    @Test("along a straight coast on any side it looks from over the water, as calmly as ever")
    func coasts() throws {
        for (name, sea) in [("north", P(0, 1)), ("east", P(1, 0)), ("south", P(0, -1)), ("west", P(-1, 0))] {
            let clock = ContinuousClock(), dry = try coast(sea, name, water: false), wet = try coast(sea, name)
            var before: FilmPlan?, after: FilmPlan?
            let usual = clock.measure { before = dry.film() }, longer = clock.measure { after = wet.film() }
            let film = try #require(after), old = try #require(before), r = ride(film, wet)
            let times = film.frames.indices.filter { film.frames[$0].head != nil && film.frames[$0].seconds > 5.5 && $0 < film.frames.count / 2 }
            func share(_ f: FilmPlan) -> Float {
                var sum: Float = 0
                for k in times { sum += FilmShore.water(f.frames[k].view, wet.sight) }
                return sum / Float(times.count)
            }
            // North is where z is least.
            var seaward: Float = 0
            for k in times {
                let v = film.frames[k].view, d = v.eye - v.target
                let out: Float = d.x * Float(sea.x) - d.z * Float(sea.y)
                seaward += out / flatLength(SIMD2(d.x, d.z)) / Float(times.count)
            }
            print("coast \(name): water \(share(old)) before, \(share(film)) now, planned in \(usual) and \(longer)")
            print(r.row(name))
            #expect(share(film) > 0.12 && share(film) >= share(old), "\(name)")
            #expect(seaward > 0.3, "\(name): it stands on the land side")
            #expect(r.hidden < 0.01 && r.outside == 0 && r.centred >= 0.95 && r.thin >= 0.7 * r.wide, "\(name): \(r)")
            #expect(r.turn <= Calm.turn * 57.3 + 0.1 && r.turnChange <= Calm.turnChange * 57.3 && r.tilt <= Calm.tilt * 57.3 && r.zoom <= Calm.zoom && r.reversals <= 2, "\(name): \(r)")
        }
    }

    @Test("where the water is in sight already a film stays as it is")
    func enough() throws {
        // All of it is water: as much from every side, and more than enough.
        let s = try #require(try Shape.all().first { $0.name == "loop" }), before = s.film()
        var mask = Mask(100, 100), wet = s
        for i in mask.values.indices { mask.values[i] = 255 }
        wet.sight = SceneSight(s.model, plants: [], shapes: [], look: nil, water: mask)
        #expect(FilmShore.water(before.frames[before.frames.count / 3].view, wet.sight) > FilmShore.enough)
        #expect(wet.film().frames == before.frames)
    }

    @Test("without a clear gain in water nothing changes, on a ridge, round a peak and on ski days")
    func unchanged() throws {
        let some = try Shape.all().filter { ["ridge", "peak", "ski day", "wide ski day"].contains($0.name) }
        #expect(some.count == 4)
        for s in some {
            let before = s.film()
            // A lake in a corner, beside the run: enough to be looked at, too little to go round for.
            var mask = Mask(100, 100)
            for r in 0..<16 { for c in 0..<16 { mask.values[r * 100 + c] = 255 } }
            var wet = s
            wet.sight = SceneSight(s.model, plants: [], shapes: [], look: nil, water: mask)
            #expect(wet.sight.hasWater && !s.sight.hasWater)
            #expect(wet.film().frames == before.frames, "\(s.name)")
        }
    }
}

private func size(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }

@Suite("The 3D view goes along")
struct FollowLiveTests {
    /// The playhead playing over the whole of a line, and the dot at a time.
    private func played(_ s: Shape) throws -> (play: RoutePlay, dot: (Float) -> SIMD3<Float>) {
        let whole = s.route.lines[0], n = FollowShot.count(30)
        func place(_ share: Float) -> RouteDrawing.Place {
            let q = Double(min(1, max(0, share))) * Double(whole.count - 1), i = min(whole.count - 2, Int(q)), a = whole[i], b = whole[i + 1], u = q - Double(i)
            return s.route.place(RouteDrawing.Point(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u))
        }
        return (RoutePlay(places: (0..<n).map { place(Float($0) / Float(n - 1)) }, seconds: 30, started: .now), { s.model.ground(at: place($0 / 30))! })
    }

    @Test("played, it sets out from the view that is there and always sees the dot, upright and sideways")
    func plays() throws {
        for s in try Shape.all() where ["ridge", "canyon", "peak", "out and back", "loop", "city", "flat"].contains(s.name) {
            let (play, dot) = try played(s)
            for (width, height, gone) in [(393, 700, 0), (852, 300, 9.6)] as [(Float, Float, Double)] {
                let first = TerrainCamera.opening(s.model, width: width, height: height)
                let path = try #require(FollowLive.path(play, s.model, s.sight, from: first, gone: gone, width: width, height: height)), lens = FollowLive.lens(width, height)
                let start = path.camera(at: 0)
                #expect(size(start.target - first.target) < 0.05 && abs(start.turn - first.turn) < 0.03 && abs(start.distance / first.distance - 1) < 0.01, "\(s.name): it leaps")
                let times = (0..<Int((30 - gone) * 30)).map { Float($0) / 30 }, views = times.map { lens.view(path.camera(at: $0)) }
                let r = Ride(views, dots: times.map { $0 > 3 ? dot($0 + Float(gone)) : nil }, along: times.map { $0 > 3.2 }, model: s.model, sight: s.sight, lens: lens)
                #expect(r.hidden < 0.01 && r.longest <= 0.34 && r.outside < 0.01 && r.strayed < 0.05, "\(s.name) \(width): \(r)")
                #expect(r.turn <= Calm.turn * 57.3 + 0.1 && r.turnChange <= Calm.turnChange * 57.3 && r.reversals <= 2, "\(s.name) \(width): \(r)")
            }
        }
    }

    @Test("dragged by hand it moves only when the dot would not be seen, and then slowly")
    func dragged() throws {
        let s = try #require(try Shape.all().first { $0.name == "ridge" }), width: Float = 393, height: Float = 700, lens = FollowLive.lens(width, height)
        let first = TerrainCamera.opening(s.model, width: width, height: height)
        var seen = 0, moved = 0
        for k in 0...20 {
            let dot = s.line.point(Float(k) / 20), goal = FollowLive.seeing(dot, from: first, s.sight, width: width, height: height)
            guard let goal else {
                seen += 1
                #expect(lens.sees(dot, first, s.sight))
                continue
            }
            moved += 1
            #expect(lens.sees(dot, goal, s.sight), "\(k)")
            #expect(FollowLive.seeing(dot, from: goal, s.sight, width: width, height: height) == nil, "it is content with what it chose")
            var slow = SlowCamera(first), last = first, most: Float = 0, time: Float = 0
            while !slow.isStill, time < 30 {
                slow.step(to: goal, 1 / 60)
                most = max(most, abs(slow.camera.turn - last.turn) * 60)
                last = slow.camera
                time += 1 / 60
            }
            #expect(time < 30 && most <= Calm.turn + 0.001 && lens.sees(dot, slow.camera, s.sight), "\(k): \(time) s")
        }
        #expect(seen > 0 && moved > 0)
    }

    @Test("a day that is nearly over is not planned, and playing again is another play")
    func ends() async throws {
        let s = try #require(try Shape.all().first { $0.name == "flat" }), (play, _) = try played(s), first = TerrainCamera.opening(s.model, width: 393, height: 700)
        #expect(FollowLive.path(play, s.model, s.sight, from: first, gone: 29, width: 393, height: 700) == nil)
        let detail = try #require(await FixtureReads().activity(id: "a-trail")?.value), timeline = try #require(ActivityDetailModel.build(detail, timeZone: .gmt)?.timeline)
        let now = ContinuousClock.now, half = RoutePlay(timeline, from: timeline.end / 2, started: now)
        #expect(abs(half.seconds - 15) < 0.01 && half.places.count == FollowShot.count(15))
        #expect(half == RoutePlay(timeline, from: timeline.end / 2, started: now) && half != RoutePlay(timeline, from: timeline.end / 2, started: now + .seconds(1)))
    }
}

/// The way films went until the dot was looked for: a fixed small turn, and a hill in the way only raised it.
private enum OldPath {
    static func ride(_ model: TerrainModel, _ line: SceneLine, _ sight: SceneSight) -> Ride {
        let bare = SceneLine(pieces: line.pieces, drawn: line.drawn, unitsPerMetre: model.unitsPerMetre), pace = FilmPace(bare, seconds: 14.8 + FilmPlan.closing), times = (0..<570).map { Float($0) / 30 }
        let views = path(model, bare, times)
        return Ride(views, dots: times.map { t in let p = pace.drawn(t); return t > 2.21 && p < 1 ? line.tip(p, radius: 0.017) : nil }, along: times.map { near($0) > 0.98 }, model: model, sight: sight, lens: FilmPlan.lens)
    }

    static func near(_ t: Float) -> Float { FilmPlan.ease((t - 0.9) / 3.4) * (1 - FilmPlan.ease((t - (19 - 4.2 - 0.6)) / 3.4)) }

    static func path(_ model: TerrainModel, _ line: SceneLine, _ times: [Float]) -> [SceneView] {
        let even = FilmPace(line, seconds: 14.8 + FilmPlan.closing), lift = FilmPlan.lift, shape = FilmPlan.width / FilmPlan.height
        func outward(_ turn: Float, _ tilt: Float) -> SIMD3<Float> { SIMD3(sine(turn) * cosine(tilt), sine(tilt), cosine(turn) * cosine(tilt)) }
        let points = line.pieces.flatMap { $0 }, sample = stride(from: 0, to: points.count, by: max(1, points.count / 160)).map { points[$0] }
        let far: Float = 0.30, close: Float = 0.31, turns: [Float] = [0.74, 0.64, 0.84], sweep: Float = -0.36
        func fitting(_ turn: Float) -> (target: SIMD3<Float>, distance: Float) {
            var target = sample.reduce(SIMD3<Float>(0, 0, 0), +) / Float(max(1, sample.count)), distance: Float = 12
            for _ in 0..<8 {
                let view = SceneView(eye: target + outward(turn, far) * distance, target: target, angle: FilmPlan.view, lift: lift), at = view.places(sample, shape)
                guard let left = at.map(\.x).min(), let right = at.map(\.x).max(), let top = at.map(\.y).min(), let foot = at.map(\.y).max() else { break }
                let window = view.window(shape)
                target += window.right * ((left + right - 1) * distance) - window.up * ((top + foot - 0.86) * distance)
                distance = min(17, max(7, distance * max((right - left) / 0.88, (foot - top) / 0.27)))
            }
            return (target, distance)
        }
        var best = (turn: turns[0], from: fitting(turns[0]), to: fitting(turns[0] + sweep))
        for turn in turns.dropFirst() {
            let from = fitting(turn), to = fitting(turn + sweep)
            if from.distance + to.distance < best.from.distance + best.to.distance - 1.5 { best = (turn, from, to) }
        }
        let last: Float = 19, steps = times.count
        let wanted = times.map { t -> (SIMD3<Float>, SIMD3<Float>) in
            var soft = SIMD3<Float>(0, 0, 0), weight: Float = 0
            for j in -20...20 {
                let w = Float(exp(-Double(j * j) / 120))
                soft += line.point(even.pace(t + Float(j) / 20 * 1.4)) * w
                weight += w
            }
            soft /= weight
            let z = near(t), turn = best.turn + sweep * FilmPlan.ease(t / last)
            let distance = FilmPlan.mix(FilmPlan.mix(best.from.distance, best.to.distance, FilmPlan.ease(t / last)), 5.6, z), tilt = FilmPlan.mix(far, close, z)
            let beside = SIMD3(soft.x * 0.97, soft.y * 0.85 + 0.15, soft.z * 0.97)
            let home = best.from.target + (best.to.target - best.from.target) * FilmPlan.ease(t / last), target = home + (beside - home) * z
            return (target + outward(turn, tilt) * distance, target)
        }
        let wide = max(1, Float(steps) * 0.6 / last), reach = Int((wide * 3).rounded(.up))
        func smooth(_ v: [SIMD3<Float>]) -> [SIMD3<Float>] {
            let weights = (-reach...reach).map { Float(exp(-Double($0 * $0) / Double(2 * wide * wide))) }, whole = weights.reduce(0, +)
            return v.indices.map { k in
                var sum = SIMD3<Float>(0, 0, 0)
                for j in -reach...reach { sum += v[min(v.count - 1, max(0, k + j))] * weights[j + reach] }
                return sum / whole
            }
        }
        var eyes = smooth(wanted.map(\.0))
        let targets = smooth(wanted.map(\.1))
        for _ in 0..<4 {
            let short = zip(eyes, targets).map { eye, target -> Float in
                var most: Float = 0
                for q in 0...12 {
                    let a = Float(q) / 12 * 0.55, p = eye + (target - eye) * a
                    if let ground = model.height(x: p.x, z: p.z) { most = max(most, (ground + 0.35 - p.y) / (1 - a)) }
                }
                return most
            }
            guard short.contains(where: { $0 > 0 }) else { break }
            let span = max(1, Int(Float(steps) * 1.6 / last))
            let raise = short.indices.map { k -> SIMD3<Float> in
                var most: Float = 0
                for j in max(0, k - span)...min(steps - 1, k + span) { most = max(most, short[j]) }
                return SIMD3(0, most * 1.05, 0)
            }
            eyes = zip(eyes, smooth(raise)).map { $0 + $1 }
        }
        return zip(eyes, targets).map { SceneView(eye: $0, target: $1, angle: FilmPlan.view, lift: lift) }
    }
}
