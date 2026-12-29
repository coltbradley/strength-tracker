// The 3D view's scene and the film made of it, on the demo run over made-up
// hills: what is asserted is what a person would see go wrong.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let mapPack = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../UITests/MapPack").standardizedFileURL

private func advance(_ i: WordItem) -> Float { Float(i.text.count) * i.size * 0.6 }

private struct Scene {
    var model: TerrainModel
    var cover: LandCover
    var line: SceneLine

    init(_ height: (Double, Double) -> Float = { x, y in Float(400 + 250 * sin(x * 5) * cos(y * 4)) }, hideEnds: Bool = false, route given: RouteDrawing? = nil) throws {
        let route = try given ?? #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: FixtureReads.demoKm, trimRadiusM: 200)))
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        var heights: [Float] = []
        for r in 0..<box.rows { for c in 0..<box.columns { heights.append(height(Double(c) / Double(box.columns - 1), Double(r) / Double(box.rows - 1))) } }
        let peaks = try Peak.inside(box, streets: PMTiles(file: mapPack.appendingPathComponent("streets.pmtiles")))
        model = try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights), peaks: peaks))
        cover = try LandCover(model: model, streets: PMTiles(file: mapPack.appendingPathComponent("streets.pmtiles")),
                              trails: PMTiles(file: mapPack.appendingPathComponent("trails.pmtiles")))
        line = try #require(SceneLine(model, hideEnds: hideEnds))
    }

    func film(_ seconds: Float = FilmPlan.seconds, sources: [MapSource] = MapSource.ground) -> FilmPlan {
        FilmPlan(model: model, line: line, card: RunCard(activity: "a", title: "Long trail run", day: "Sat 5 Dec", metres: 24_300, climbed: 1_221), sources: sources, seconds: seconds)
    }
}

private func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }

@Suite("Land cover")
struct LandCoverTests {
    @Test("an area is filled inside its edges and not in its holes")
    func fill() {
        var m = Mask(20, 20)
        func square(_ a: Float, _ b: Float) -> [SIMD2<Float>] { [SIMD2(a, a), SIMD2(b, a), SIMD2(b, b), SIMD2(a, b)] }
        m.fill([square(2, 18), square(8, 12)], 255)
        let filled = m.values.filter { $0 > 0 }.count
        #expect(filled == 240)
        #expect(m.values[0] == 0 && m.values[3 * 20 + 3] == 255 && m.values[10 * 20 + 10] == 0)
        // Wholly beside the picture is no reason to stop.
        m.fill([square(-50, -20)], 9)
        m.stroke([SIMD2(-50, -50), SIMD2(-20, -30)], 4, 9)
        #expect(!m.values.contains(9))
        #expect(LandCover.isHole(square(0, 1).reversed()) && !LandCover.isHole(square(0, 1)))
    }

    @Test("a line is as wide as asked")
    func stroke() {
        var m = Mask(40, 40)
        m.stroke([SIMD2(20, -5), SIMD2(20, 45)], 6, 1)
        for r in 0..<40 {
            let wide = m.values[(r * 40)..<(r * 40 + 40)].filter { $0 > 0 }.count
            #expect(wide == 6)
        }
        #expect(m.softened(1).values.count == 1_600)
    }

    @Test("the real map has woods, clearings and named trails, and none that is closed")
    func real() throws {
        let c = try Scene().cover
        let wooded = Double(c.wood.values.filter { $0 > 150 }.count) / Double(c.wood.values.count)
        #expect(wooded > 0.3 && wooded < 0.98)
        #expect(c.trails.contains { $0.name == "Bootjack Trail" } && c.trails.contains(where: \.isTrack))
        #expect(c.pixels.count == c.columns * c.rows * 4 && max(c.columns, c.rows) == LandCover.longSide)
    }

    @Test("without the map's files there is still ground to draw")
    func bare() throws {
        let s = try Scene(), none = try LandCover(model: s.model, streets: nil, trails: nil)
        #expect(none.trails.isEmpty && !none.wood.values.contains { $0 > 0 })
    }
}

@Suite("Scene ground")
struct SceneGroundTests {
    @Test("numbers survive being cut to two bytes")
    func halves() {
        #expect(SceneGround.half(0) == 0 && SceneGround.half(1) == 0x3c00 && SceneGround.half(-2) == 0xc000 && SceneGround.half(0.5) == 0x3800)
        #expect(SceneGround.half(1e9) == 0x7bff && SceneGround.half(1e-9) == 0)
        #expect(SceneGround.half(1.99999) == 0x4000)
    }

    @Test("a ridge throws its shadow away from the sun, not toward it")
    func shade() throws {
        // A wall from north to south down the middle; the sun is in the north-west.
        let s = try Scene { x, y in abs(x - 0.5) < 0.03 ? 900 : Float(100 + 100 * y) }
        let none = try LandCover(model: s.model, streets: nil, trails: nil)
        let out = SceneGround.shade(s.model, none, .golden), columns = s.model.box.columns, row = s.model.box.rows / 2
        func at(_ share: Double) -> Int { (row * columns + Int(share * Double(columns - 1))) * 4 }
        #expect(out[at(0.6)] > out[at(0.6) + 1], "east of the wall lies in its shadow")
        #expect(out[at(0.4)] < out[at(0.4) + 1], "west of it is lit")
        #expect(out.count == columns * s.model.box.rows * 4)
    }

    @Test("a valley is darker, a crest lighter, and an even slope neither, however steep")
    func open() throws {
        func middle(_ height: @escaping (Double, Double) -> Float) throws -> (ways: [Int], all: [UInt8]) {
            let m = try Scene(height).model, open = SceneGround.open(m), columns = m.box.columns
            #expect(open.count == columns * m.box.rows)
            // Across the middle row, from its middle to a place well up the side.
            return ([0, columns / 4].map { Int(open[m.box.rows / 2 * columns + columns / 2 + $0]) }, open)
        }
        let level = Int(SceneGround.level)
        #expect(try middle { x, y in Float(300 + 500 * x + 200 * y) }.all.allSatisfy { abs(Int($0) - level) <= 3 })
        let valley = try middle { x, _ in Float(300 + 900 * abs(x - 0.5)) }.ways, crest = try middle { x, _ in Float(900 - 900 * abs(x - 0.5)) }.ways
        #expect(valley[0] < level - 15 && abs(valley[1] - level) < 12)
        #expect(crest[0] > level + 5 && abs(crest[1] - level) < 12)
        #expect(level - valley[0] > crest[0] - level)
    }

    @Test("clouds and fog keep clear of a circle that holds the whole run and little more")
    func around() throws {
        let m = try Scene().model, far = m.line.joined().map { length(SIMD3($0.x - m.around.x, 0, $0.z - m.around.y)) }
        #expect(abs((far.max() ?? 0) - m.around.z) < 1e-3)
        #expect(m.around.z < TerrainModel.size * 0.75)
        #expect(TerrainModel.around([]) == nil)
    }

    @Test("no tree stands on a trail, on the run or in water, and the same wood grows every time")
    func trees() throws {
        let s = try Scene(), names = PaintedName.choose(s.cover, s.model, followed: [], line: s.line, paths: true, tracks: true, advance: advance)
        let clear = SceneClearing(s.cover, line: s.line, names: names)
        let trees = SceneGround.plants(s.model, s.cover, .golden, clear: clear, most: 4_000)
        #expect(trees.count == 4_000 * 8 && !trees.contains { $0.isNaN })
        #expect(trees == SceneGround.plants(s.model, s.cover, .golden, clear: clear, most: 4_000))
        // Fewer trees are the first of the many: the live view's wood is the film's.
        #expect(Array(trees.prefix(800)) == SceneGround.plants(s.model, s.cover, .golden, clear: clear, most: 100))
        let run = s.line.pieces.flatMap { $0 }
        for i in stride(from: 0, to: trees.count, by: 8 * 40) {
            let near = run.map { TerrainModel.flat($0, SIMD3(trees[i], 0, trees[i + 2])) }.min()!
            #expect(near > 0.03)
            #expect(s.cover.water.values[s.cover.index(trees[i], trees[i + 2])] < 60)
        }
    }

    @Test("the grain repeats without a seam and is not flat")
    func grain() {
        let g = SceneGround.grain(), n = SceneGround.grainSide
        #expect(g.count == n * n * n * 2)
        func at(_ i: Int, _ j: Int, _ k: Int) -> Int { Int(g[((k * n + j) * n + i) * 2]) }
        var seam = 0, inside = 0
        for k in 0..<n { for j in 0..<n {
            seam += abs(at(n - 1, j, k) - at(0, j, k))
            inside += abs(at(n / 2, j, k) - at(n / 2 + 1, j, k))
        } }
        #expect(Double(seam) < Double(inside) * 1.5)
        #expect(Int(g.max()!) - Int(g.min()!) > 100)
    }
}

@Suite("Scene line and names")
struct SceneLineTests {
    @Test("strands come together round a tight bend and never turn back on themselves there")
    func tightBend() throws {
        let m = try Scene { _, _ in 300 }.model, half = max(0.010, Float(RouteStrands.open * 2.8) * m.unitsPerMetre), step = half * 0.4
        // Straight on, round within half the width of the line, and back beside it.
        var way = (0..<60).map { SIMD3<Float>(Float($0 - 60) * step, 0, 0) }
        way += (0...6).map { let a = Float($0) / 6 * .pi; return SIMD3(sine(a) * half / 2, 0, (1 - cosine(a)) * half / 2) }
        way += (1...60).map { SIMD3(-Float($0) * step, 0, half) }
        func worst(_ line: [SceneLine.Drawn]) -> Float {
            let at = line.indices.map { i -> SIMD2<Float> in
                let d = line[min(i + 1, line.count - 1)].at - line[max(i - 1, 0)].at, n = max(1e-9, flatLength(SIMD2(d.x, d.z)))
                return SIMD2(line[i].at.x, line[i].at.z) + SIMD2(-d.z, d.x) / n * line[i].lane * 2 * half
            }
            return line.indices.dropFirst().map { i in
                let d = line[i].at - line[i - 1].at, by = at[i] - at[i - 1]
                return (d.x * by.x + d.z * by.y) / max(1e-9, flatLength(SIMD2(d.x, d.z)))
            }.min() ?? 0
        }
        for lane in [Float(1), -1] {
            let line = way.map { SceneLine.Drawn(at: $0, lane: lane, wide: 0.64) }, calm = SceneLine.smooth(line, m)
            if lane > 0 { #expect(worst(line) < -half * 0.3) }
            #expect(worst(calm) > -half * 0.1)
            #expect(calm.count == line.count && calm.first?.at.x == line.first?.at.x && calm.last?.at.x == line.last?.at.x)
            // Away from the bend nothing changes.
            #expect(abs(calm[20].lane - lane) < 1e-3 && abs(calm[20].at.x - line[20].at.x) < 1e-3)
        }
        let once = way.map { SceneLine.Drawn(at: $0) }
        #expect(SceneLine.smooth(once, m) == once)
    }

    #if DEBUG
    @Test("the city run by hand is a run that ends on ground it began on")
    func cityRun() throws {
        let detail = FixtureReads.cityDetail, route = try #require(detail.route.flatMap(RouteDrawing.init))
        #expect(abs(route.lengths.compactMap(\.last).reduce(0, +) - (detail.activity?.distanceM ?? 0)) < 200)
        #expect(route.passes() != nil && !FixtureReads.hasCity)
    }
    #endif

    @Test("the band lies on the ground and faces outward")
    func band() throws {
        let s = try Scene()
        for p in s.line.pieces.flatMap({ $0 }) { #expect(abs((s.model.height(x: p.x, z: p.z) ?? -9) - p.y) < 1e-3) }
        let b = s.line.band(SIMD3(1, 0, 0), on: s.model)
        #expect(b.corners.count % 16 == 0 && !b.corners.contains { $0.isNaN })
        #expect(b.triangles.max()! < UInt32(b.corners.count / 16))
        // Blown up to a real thickness, each triangle looks away from the middle.
        func corner(_ i: UInt32) -> (SIMD3<Float>, SIMD3<Float>) {
            let c = Array(b.corners[(Int(i) * 16)..<(Int(i) * 16 + 16)]), middle = SIMD3(c[0], c[1], c[2])
            let out = SIMD3(c[4], c[5], c[6]) * cosine(c[11]) + SIMD3(c[8], c[9], c[10]) * sine(c[11])
            return (middle + out * (0.004 * min(1, c[15])), out)
        }
        var wrong = 0, seen = 0
        for i in stride(from: 0, to: b.triangles.count, by: 3) {
            let v = (0..<3).map { corner(b.triangles[i + $0]) }, n = TerrainModel.cross(v[1].0 - v[0].0, v[2].0 - v[0].0)
            guard length(n) > 1e-7 else { continue }
            seen += 1
            if (n * (v[0].1 + v[1].1 + v[2].1)).sum() < 0 { wrong += 1 }
        }
        #expect(seen > 10_000 && Double(wrong) < Double(seen) * 0.02)
    }

    @Test("a film leaves more of both ends off, but never most of the run")
    func ends() throws {
        let whole = try Scene(), cut = try Scene(hideEnds: true), hidden = SceneLine.hiddenM * whole.model.unitsPerMetre
        let start = whole.line.pieces[0][0], finish = whole.line.pieces.last!.last!
        #expect(TerrainModel.flat(cut.line.pieces[0][0], start) >= hidden * 0.99)
        #expect(TerrainModel.flat(cut.line.pieces.last!.last!, finish) >= hidden * 0.99)
        #expect(cut.line.metres < whole.line.metres - 800 && cut.line.metres > whole.line.metres * 0.5)
        // A lap of a small field never gets far from its start.
        let lap = (0...100).map { i -> SIMD3<Float> in
            let a = Double(i) / 100 * 2 * .pi
            return SIMD3(Float(cos(a)) * 0.02, 0, Float(sin(a)) * 0.02)
        }
        let small = SceneLine(pieces: [lap], unitsPerMetre: whole.model.unitsPerMetre), less = small.withoutEnds(whole.model)
        #expect(abs(less.metres / small.metres - Double(SceneLine.leastShare)) < 0.05)
    }

    @Test("a picture without the ends of the way has no sign that says where they are")
    func endSigns() throws {
        let whole = try Scene(), cut = try Scene(hideEnds: true), hidden = SceneLine.hiddenM * whole.model.unitsPerMetre
        let ends = [whole.model.line.first!.first!, whole.model.line.last!.last!]
        var kinds: Set<String> = []
        for turn in 0..<8 {
            var c = TerrainCamera.opening(whole.model, width: 360, height: 450)
            c.turn += Float(turn) * .pi / 4
            func signs(_ line: SceneLine) -> [SceneSigns.Shown] {
                SceneSigns.standing(whole.model, camera: c, width: 360, height: 450, names: true, line: line, scale: 1, advance: advance)
            }
            kinds.formUnion(signs(whole.line).flatMap(\.lines).map(\.text))
            for sign in signs(cut.line) {
                let said = sign.lines.map(\.text).joined()
                #expect(!said.contains("Start") && !said.contains("Finish"))
                if said.allSatisfy(\.isNumber) { #expect(ends.allSatisfy { TerrainModel.flat($0, sign.at) >= hidden }) }
            }
        }
        #expect(kinds.contains { $0.contains("Start") || $0.contains("Finish") })
    }

    @Test("paint leaves the ends off with the line, and no more than that")
    func paintedEnds() async throws {
        let run = try #require(await FixtureReads().activity(id: "a-trail")).value, route = ActivityDetailModel.build(run, timeZone: .gmt)?.route
        let whole = try Scene(route: route), cut = try Scene(hideEnds: true, route: route), m = whole.model, near = SceneLine.hiddenM * m.unitsPerMetre * 1.05
        #expect(!m.tints.isEmpty)
        func metres(_ parts: [SceneLine.Part]) -> Float {
            parts.flatMap(\.lines).reduce(0) { $0 + zip($1, $1.dropFirst()).reduce(0) { $0 + TerrainModel.flat($1.0.at, $1.1.at) } }
        }
        for kind in m.tints.keys {
            let paint: (TintBand) -> SceneLook.Colour = { SceneLook.colour($0.hex(dark: false)) }
            let all = whole.line.parts(m, kind, paint), some = cut.line.parts(m, kind, paint), kept = cut.line.pieces.flatMap { $0 }
            #expect(metres(all) == metres(SceneLine.parts(m, kind, paint)))
            #expect(metres(some) < metres(all) && metres(some) > metres(all) - near * 4)
            for p in some.flatMap(\.lines).flatMap({ $0 }) {
                #expect(kept.contains { TerrainModel.flat($0, p.at) < 40 * m.unitsPerMetre }, "\(kind) is painted where the line was left off")
            }
        }
    }

    @Test("a view given to a smaller window shows the same ground, above its words")
    func given() throws {
        let s = try Scene(), old = (width: Float(393), height: Float(700), covered: Float(0)), new = (width: Float(300), height: Float(375), covered: Float(0.4))
        let c = TerrainCamera.opening(s.model, width: old.width, height: old.height), small = c.placed(in: new, from: old)
        let middle = try #require(SceneView(small).place(c.target, new.width / new.height))
        #expect(abs(middle.x - 0.5) < 0.02 && abs(middle.y - 0.3) < 0.03)
        let side = c.target + SIMD3(cos(c.turn), 0, -sin(c.turn)) * 0.5
        let a = try #require(SceneView(c).place(side, old.width / old.height)), b = try #require(SceneView(small).place(side, new.width / new.height))
        #expect(abs(a.x - b.x) < 0.03)
        let back = small.placed(in: new, from: new)
        #expect(TerrainModel.flat(back.target, small.target) < 1e-4 && abs(back.distance - small.distance) < 1e-4)
    }

    @Test("over words at the foot, the whole run opens in the part that is seen")
    func covered() throws {
        let s = try Scene(), wide: Float = 400
        for (high, covered) in [(Float(500), Float(0.45)), (400, 0.4), (711, 0.35)] {
            let view = SceneView(TerrainCamera.opening(s.model, width: wide, height: high, covered: covered))
            let seen = s.line.pieces.flatMap { $0 }.compactMap { view.place($0, wide / high) }
            #expect(seen.allSatisfy { $0.x > 0 && $0.x < 1 && $0.y > 0 && $0.y < 1 - covered }, "\(high)")
            let top = seen.map(\.y).min()!, foot = seen.map(\.y).max()!, across = seen.map(\.x).max()! - seen.map(\.x).min()!
            #expect(foot - top > (1 - covered) * 0.45 || across > 0.6, "\(high): too small")
        }
    }

    @Test("names lie beside gentle trails, and nothing runs through them")
    func names() throws {
        let s = try Scene { _, _ in 100 }
        let names = PaintedName.choose(s.cover, s.model, followed: ["Bootjack Trail"], line: s.line, paths: true, tracks: true, advance: advance)
        #expect(names.first?.text == "Bootjack Trail")
        #expect(names.count > 2 && names.count <= NameSight.most && Set(names.map(\.text)).count <= PaintedName.most)
        #expect(PaintedName.choose(s.cover, s.model, followed: [], line: s.line, paths: false, tracks: false, advance: advance).isEmpty)
        let run = s.line.pieces.flatMap { $0 }.map { SIMD2($0.x, $0.z) }
        for name in names {
            for i in stride(from: 2, to: 39, by: 6) {
                let d = name.spine[i + 1] - name.spine[i - 1], ahead = d / flatLength(d), up = SIMD2(ahead.y, -ahead.x)
                let middle = name.spine[i] + up * (name.lift + name.size * 0.36)
                let near = run.map { flatLength($0 - middle) }.min() ?? 9
                #expect(near > name.size * 0.36, "\(name.text) \(name.size)")
            }
        }
        let words = SceneWords(names.flatMap { $0.text.map(PaintedName.letter) }, advance: advance)
        #expect(PaintedName.letters([names[0]], words: words).count % 36 == 0)
    }

    @Test("a name shows only whole, upright and large enough, each once")
    func sight() throws {
        let s = try Scene { _, _ in 100 }
        let names = PaintedName.choose(s.cover, s.model, followed: ["Bootjack Trail"], line: s.line, paths: true, tracks: true, advance: advance)
        let name = names[0], middle = name.spine[20], d = name.spine[40] - name.spine[0]
        let turn = Float(atan2(Double(-d.y), Double(d.x)))
        func shown(_ turn: Float, _ tilt: Float, _ distance: Float, taken: [NameSight.Taken] = []) -> [Float] {
            let camera = TerrainCamera(target: SIMD3(middle.x, name.sheet.middle, middle.y), turn: turn, tilt: tilt, distance: distance)
            return NameSight(SceneView(camera), width: 390, height: 700).strengths(names, s.model, route: [], radius: 0.01, taken: taken)
        }
        #expect(shown(turn, 1.2, 6)[0] > 0.9)
        #expect(shown(turn + .pi, 1.2, 6)[0] == 0, "upside down")
        #expect(shown(turn, 1.2, 40).allSatisfy { $0 == 0 }, "too small")
        #expect(shown(turn, 0.1, 6).allSatisfy { $0 < 0.5 }, "edge-on")
        #expect(shown(turn, 1.2, 1.5)[0] == 0, "cut by the screen")
        #expect(shown(turn, 1.2, 6, taken: [.init(low: SIMD2(180, 300), top: SIMD2(210, 400))])[0] < 0.1, "written over")
        for tilt in stride(from: Float(0.4), to: 1.4, by: 0.2) {
            var sums: [String: Float] = [:]
            for (n, k) in zip(names, shown(turn, tilt, 7)) { sums[n.text, default: 0] += NameFade.film(k) }
            #expect(sums.values.allSatisfy { $0 < 1.3 })
        }
        // A small step never makes one pop.
        var before = shown(turn, 0.4, 6)
        for i in 1...100 {
            let now = shown(turn, 0.4 + Float(i) * 0.008, 6)
            #expect(zip(before, now).allSatisfy { abs($0 - $1) < 0.35 })
            before = now
        }
    }

    @Test("a name that shows comes whole and stays")
    func fade() {
        var fade = NameFade()
        fade.wanted = [0.5, 0.7]
        fade.step(0.1, atOnce: false)
        #expect(fade.isMoving && fade.shown[0] == 0 && fade.shown[1] > 0.3 && fade.shown[1] < 0.5)
        fade.step(1, atOnce: false)
        fade.wanted = [0.5, 0.5]
        fade.step(1, atOnce: false)
        #expect(!fade.isMoving && fade.shown == [0, 1])
    }

    @Test("under the whole run no trail is drawn, and before it is drawn every trail is")
    func followed() throws {
        let s = try Scene(), all = SceneStrip.trails(s.cover, paths: true, tracks: true)
        let route = SceneDressing.thin(s.line), rest = SceneStrip.trails(s.cover, paths: true, tracks: true, without: route)
        #expect(rest.triangles.count < all.triangles.count && rest.triangles.count > all.triangles.count / 3)
    }

    @Test("no two words share a place in the picture of words")
    func words() {
        let items = (0..<200).map { WordItem("word \($0)", size: Float(20 + $0 % 7 * 18), weight: 700, edge: 5) }
        let w = SceneWords(items + items, advance: advance), places = Array(w.places.values)
        #expect(places.count == 200)
        for (i, a) in places.enumerated() {
            #expect(a.x >= 0 && a.x + a.width <= Float(SceneWords.width) && a.y + a.height <= Float(w.height))
            for b in places[(i + 1)...] {
                #expect(a.x + a.width <= b.x || b.x + b.width <= a.x || a.y + a.height <= b.y || b.y + b.height <= a.y)
            }
        }
    }
}

@Suite("Words that stand in the scene")
struct SceneSignsTests {
    @Test("a plate at the run's start is never cut at the edge of the picture")
    func plates() throws {
        let s = try Scene(), width: Float = 393, height: Float = 700, home = TerrainCamera.opening(s.model, width: width, height: height)
        var moved = 0, seen = 0
        for turn in 0..<24 {
            for far in [0.35, 0.6, 1] as [Float] {
                var c = home
                c.turn += Float(turn) * .pi / 12
                c.distance *= far
                for sign in SceneSigns.standing(s.model, camera: c, width: width, height: height, names: true, scale: 0.32 * 3, advance: advance) where sign.lines[0].plate {
                    let x = try #require(c.screen(sign.at, width: width, height: height)).x, half = advance(sign.lines[0]) * sign.scale / 2
                    guard x >= 0, x <= width else { continue }
                    seen += 1
                    if sign.aside != 0 { moved += 1 }
                    #expect(x + sign.aside - half >= 0 && x + sign.aside + half <= width)
                }
            }
        }
        #expect(seen > 20 && moved > 0)
    }

    @Test("a peak's name is whole in the picture or not in it")
    func peaks() throws {
        let s = try Scene(), width: Float = 360, height: Float = 450, home = TerrainCamera.opening(s.model, width: width, height: height)
        var seen = 0
        for turn in 0..<12 {
            for far in [0.3, 0.5, 0.75, 1] as [Float] {
                var c = home
                c.turn += Float(turn) * .pi / 6
                c.distance *= far
                for sign in SceneSigns.standing(s.model, camera: c, width: width, height: height, names: true, scale: 1, advance: advance)
                where s.model.labels.contains(where: { $0.kind == .summit && $0.at == sign.at }) {
                    let at = try #require(c.screen(sign.at, width: width, height: height))
                    seen += 1
                    #expect(at.y - sign.post - sign.lines.reduce(0) { $0 + $1.size * 1.2 } * sign.scale >= 0)
                }
            }
        }
        #expect(seen > 0)
    }

    @Test("on a model and on paper the plates are quiet: only their rim is the line's colour")
    func quiet() throws {
        let s = try Scene(), item = WordItem("Start", size: 40, weight: 700, edge: 5, plate: true), words = SceneWords([item], advance: advance)
        let sign = SceneSigns.Shown(at: s.line.pieces[0][0], strength: 1, lines: [item], post: 9, scale: 0.32)
        for look in [SceneLook.golden, .model, .ink, .summer] {
            let corners = SceneSigns.corners([sign], words: words, look: look), last = Array(corners.suffix(16))
            #expect(corners.count == 16 * 6 * (look.isLight ? 2 : 3))
            #expect((last[13] == look.line.y) == look.isLight)
        }
    }
}

@Suite("Scene in paint")
struct ScenePaintTests {
    @Test("the ground's own picture has all strokes from afar; close to it others are made, only where they are seen, and never too many")
    func tiles() throws {
        let s = try Scene()
        func frame(_ c: TerrainCamera) -> SceneFrame { SceneFrame(view: SceneView(c.above(s.model)), width: 786, height: 1_400, pixelsPerPoint: 2) }
        let home = TerrainCamera.opening(s.model, width: 393, height: 700)
        #expect(ScenePaint.tiles(frame(home), s.model).isEmpty)
        for turn in 0..<6 {
            for tilt in [TerrainCamera.lowest, 0.6, TerrainCamera.highest] {
                var c = home
                c.target = s.line.point(0.4)
                c.distance = TerrainCamera.closest
                c.turn += Float(turn)
                c.tilt = tilt
                let f = frame(c), tiles = ScenePaint.tiles(f, s.model), kept = Set(stride(from: 0, to: tiles.count, by: 4).map { SIMD3(tiles[$0], tiles[$0 + 1], tiles[$0 + 2]) })
                #expect(kept.count > 0 && kept.count == tiles.count / 4 && kept.count < 900, "\(kept.count)")
                // No place in the picture that is near enough goes without.
                let point = 2 * tangent(f.view.angle / 2) / f.height * f.pixelsPerPoint
                for size in ScenePaint.sizes {
                    let long = Float(exp2(Double(size))), side = ScenePaint.tile * ScenePaint.gap * long
                    for i in -30...30 {
                        for j in -30...30 {
                            let x = Float(i) / 30 * s.model.reach.x * 0.92, z = Float(j) / 30 * s.model.reach.z * 0.92
                            guard let y = s.model.height(x: x, z: z), let at = f.view.place(SIMD3(x, y, z), f.width / f.height), at.x >= 0, at.x <= 1, at.y >= 0, at.y <= 1 else { continue }
                            guard long / (length(SIMD3(x, y, z) - f.view.eye) * point) > ScenePaint.grows.lowerBound else { continue }
                            #expect(kept.contains(SIMD3((x / side).rounded(.down), (z / side).rounded(.down), size)))
                        }
                    }
                }
            }
        }
    }

    @Test("a plant says how far it stands from the run, but for a few, and keeps its shape")
    func beside() throws {
        let s = try Scene(), p = s.line.pieces[0][s.line.pieces[0].count / 2]
        func plant(_ away: Float) -> [Float] { [p.x, p.y, p.z + away, 0.1, 0, 0, 0, 2] }
        // The first stands as tall as it is.
        let out = ScenePaint.beside(plant(0) + plant(0) + plant(0.02) + plant(5), s.line), kinds = (0..<4).map { out[$0 * 8 + 7] }
        #expect(kinds[0] == 2.48 && kinds[1] < 2.01 && kinds[2] < 2.03 && kinds[3] == 2.48)
        let was: [[Float]] = [plant(0), plant(0), plant(0.02), plant(5)]
        for (i, one) in was.enumerated() {
            let from: Int = i * 8
            let now: [Float] = Array(out[from..<(from + 7)]), then: [Float] = Array(one[0..<7])
            #expect(now == then)
        }
    }

    @Test("strokes come and go a few at a time: fewer in motion or on a warm phone, all of them at rest")
    func count() {
        var c = StrokeCount(), steps = 0
        #expect(!c.step(1, to: StrokeCount.wanted(isMoving: false, isSpent: false)) && c.now == 1)
        while c.step(1.0 / 60, to: StrokeCount.wanted(isMoving: true, isSpent: false)) { steps += 1 }
        #expect(steps > 10 && steps < 20 && c.now == 0.4)
        #expect(StrokeCount.wanted(isMoving: true, isSpent: true) < 0.4 && StrokeCount.wanted(isMoving: false, isSpent: true) < 1)
        #expect(SceneFrame.baking(width: 9, height: 9).strokes == 1, "a film and a still have all")
    }

    @Test("every level of the ground's picture large enough for a stroke is covered by them")
    func levels() {
        #expect(ScenePaint.count(width: 2_048, height: 1_500) > 0 && ScenePaint.count(width: 16, height: 16) == 0)
        for (w, h) in [(2_048, 1_500), (1_024, 750), (64, 47)] {
            let strokes: Float = Float(ScenePaint.count(width: w, height: h) / ScenePaint.coats)
            let side: Float = ScenePaint.stroke * ScenePaint.gap
            let covered: Float = strokes * side * side, screen: Float = Float(w * h)
            #expect(covered >= screen)
        }
    }
}

@Suite("Scene picture")
struct SceneFrameTests {
    @Test("the shader's camera agrees with the one the labels are placed by")
    func camera() throws {
        let c = TerrainCamera(target: SIMD3(0.4, 0.2, -1), turn: 0.8, tilt: 0.7, distance: 14), view = SceneView(c)
        for p in [SIMD3<Float>(0, 0, 0), SIMD3(3, 1, -2), SIMD3(-4, 0, 3)] {
            let a = try #require(c.screen(p, width: 390, height: 700)), b = try #require(view.place(p, 390 / 700))
            #expect(abs(a.x - b.x * 390) < 0.05 && abs(a.y - b.y * 700) < 0.05)
        }
        // Depth runs from 0 near to 1 far.
        let m = view.clip(1), ahead = TerrainModel.unit(view.target - view.eye)
        for (d, z) in [(SceneView.near, Float(0)), (SceneView.far, 1)] {
            let p = view.eye + ahead * d, q = m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3]
            #expect(abs(q.z / q.w - z) < 1e-3)
        }
    }

    @Test("the line keeps its width on the screen, near and far")
    func thickness() throws {
        let s = try Scene()
        for distance in stride(from: Float(4), to: 60, by: 3) {
            let f = SceneFrame(view: SceneView(TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 1, distance: distance)), width: 1_179, height: 2_100, pixelsPerPoint: 3)
            let size = f.fields(s.model, .golden).first { $0.0 == "size" }!.1
            #expect(abs(size.z * 2 / (distance * size.w) / 3 - f.linePoints) < 0.01)
        }
    }

    @Test("a drawing and a model are lit from the left of the view that opens, wherever the run lies; light keeps its own sun")
    func leftSun() throws {
        let model = try Scene().model
        #expect(SceneLook.golden.lit(for: model) == .golden)
        for look in [SceneLook.ink, .model, .paint, .summer] {
            let sun = look.lit(for: model).sunward, camera = TerrainCamera.opening(model, width: 393, height: 760)
            let ahead = TerrainModel.unit(camera.target - camera.position), left = TerrainModel.unit(TerrainModel.cross(SIMD3(0, 1, 0), ahead))
            #expect((sun * left).sum() > 0.7 && sun.y > 0.3 && sun.y < 0.5)
        }
    }

    @Test("every look of the map has a light of its own, whole colours, and a line that stands out")
    func looks() {
        let all = [SceneLook.of(.standard, dark: false), .of(.standard, dark: true), .of(.tabletop, dark: false), .of(.ink, dark: false), .of(.painted, dark: false), .of(.summer, dark: false), .of(.paper, dark: false)]
        for (i, look) in all.enumerated() {
            #expect(look.back.count == SceneLook.heights.count)
            #expect(!all[(i + 1)...].contains(look))
            func bright(_ c: SceneLook.Colour) -> Float { c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
            let a = bright(look.line) + 0.05, b = bright(look.lineEdge) + 0.05
            #expect(max(a, b) / min(a, b) > 3)
        }
        #expect(SceneLook.heights == SceneLook.heights.sorted())
        for land in Scenery.all {
            for ground in [land.ground(.standard), land.ground(.tabletop), land.ground(.ink), land.ground(.painted), land.ground(.summer), land.ground(.paper)] {
                let counts = [ground.open.count, ground.wood.count, ground.rock.count, ground.scrub.count, ground.sand.count, ground.plants.count]
                #expect(counts == [2, 2, 2, 2, 2, 8])
                // A colour that could not be read shows as pink.
                let every: [[SceneLook.Colour]] = [ground.open, ground.wood, ground.rock, ground.scrub, ground.sand, ground.plants, [ground.water]]
                #expect(!every.joined().contains(SIMD3(1, 0, 1)))
            }
        }
        #expect(SceneLook.colour("#ffffff") == SIMD3(1, 1, 1) && SceneLook.colour("#000000") == SIMD3(0, 0, 0))
    }
}

@Suite("Scene on a summer's day")
struct SceneGroveTests {
    /// A wood on the whole block, planted without a plan.
    private static func wood(_ count: Int, _ model: TerrainModel) -> [Float] {
        var dice = Dice(5), out: [Float] = []
        for i in 0..<count {
            let across: Float = dice.next() * 1.8 - 0.9, along: Float = dice.next() * 1.8 - 0.9
            let x: Float = across * model.reach.x, z: Float = along * model.reach.z, y: Float = model.height(x: x, z: z) ?? 0
            let kind: Float = i % 3 == 0 ? 0 : 1
            out += [x, y, z, 0.06, 1, Float(i % 4), 0.5, kind]
        }
        return out
    }

    @Test("trees stand apart, as far as each says, and a film's wood begins with the view's largest gaps")
    func apart() throws {
        let s = try Scene(), cover = try LandCover(model: s.model, streets: nil, trails: nil), look = SceneLook.summer
        let out = SceneGrove.grown(Self.wood(6_000, s.model), s.model, cover, look)
        let firsts = Array(stride(from: 0, to: out.count, by: 8)), apart: [Float] = firsts.map { out[$0 + 6] }, tall: [Float] = firsts.map { out[$0 + 3] }
        let places: [SIMD2<Float>] = firsts.map { SIMD2(out[$0], out[$0 + 2]) }
        #expect(places.count > 300 && places.count < 6_000)
        #expect(apart == apart.sorted(by: >) && Set(apart).isSubset(of: SceneGrove.spacings))
        #expect(tall.allSatisfy { $0 > 0.2 && $0 < 2.2 })
        // No wood on this ground, so none is drawn into a clump.
        var tooNear = 0
        for i in places.indices { for k in 0..<i where flatLength(places[i] - places[k]) < apart[i] { tooNear += 1 } }
        #expect(tooNear == 0)
        let film = SceneGrove.grown(Self.wood(12_000, s.model), s.model, cover, look)
        func widest(_ all: [Float]) -> Set<SIMD2<Float>> {
            var found: Set<SIMD2<Float>> = []
            for i in stride(from: 0, to: all.count, by: 8) where all[i + 6] == SceneGrove.spacings[0] { found.insert(SIMD2(all[i], all[i + 2])) }
            return found
        }
        #expect(widest(out).isSubset(of: widest(film)))
    }

    @Test("a summer wood says how far each tree is from the run, and none is spared: the shader makes them lower by that, not by where the camera is")
    func beside() throws {
        let s = try Scene(), cover = try LandCover(model: s.model, streets: nil, trails: nil)
        let wood = SceneGrove.grown(Self.wood(3_000, s.model), s.model, cover, .summer), out = ScenePaint.beside(wood, s.line, few: 0)
        let line: [SIMD2<Float>] = s.line.pieces.joined().map { SIMD2($0.x, $0.z) }
        var near = 0
        for i in stride(from: 0, to: out.count, by: 8) {
            let said: Float = out[i + 7] - out[i + 7].rounded(.down), at = SIMD2<Float>(out[i], out[i + 2])
            var away: Float = 9
            for p in line { away = min(away, flatLength(p - at)) }
            let off: Float = abs(said - min(0.48, away))
            #expect(off < 0.03)
            if away < 0.1 { near += 1 }
        }
        #expect(near > 0)
    }

    @Test("the pictures every map shares are asked for in their own size")
    func shared() throws {
        let fields = SceneFrame.baking(width: 10, height: 10).fields(try Scene().model, .summer)
        #expect(fields[SceneFrame.sizeAt].0 == "size")
        let plain = SceneFrame.plain(width: 40, height: 30)
        #expect(plain.count == SceneFrame.sizeAt + 1 && plain[SceneFrame.sizeAt] == SIMD4(40, 30, 0, 0))
    }
}

@Suite("Paper relief")
struct ScenePaperTests {
    @Test("every land has twenty sheets or more, high ground the most, and the block shows their edges")
    func sheets() {
        func count(_ s: Setting) -> Float { SceneLook.of(.paper, dark: false, s).variety }
        #expect(Place.allCases.allSatisfy { count(Setting($0)) >= 20 && count(Setting($0)) <= count(Setting(.highMountain)) })
        #expect(count(Setting(.forest, isSnowy: true)) == count(Setting(.highMountain)))
        let look = SceneLook.of(.paper, dark: false)
        #expect(look.hasSides && !look.hasAir && !look.isPainted)
    }

    @Test("three trees in ten stand, each as it was")
    func few() {
        let plants = (0..<100).flatMap { n in (0..<8).map { Float(n * 8 + $0) } }, some = SceneDressing.few(plants)
        #expect(some.count == 30 * 8)
        for i in stride(from: 0, to: some.count, by: 8) {
            let was: Int = Int(some[i])
            let now: [Float] = Array(some[i..<(i + 8)]), then: [Float] = Array(plants[was..<(was + 8)])
            #expect(was % 8 == 0)
            #expect(now == then)
        }
        #expect(SceneDressing.few([]).isEmpty)
    }
}

@Suite("Film")
struct FilmTests {
    @Test("twenty-one seconds that open and close on the whole line and its numbers")
    func story() throws {
        let film = try Scene().film()
        #expect(film.frames.count == 630)
        let first = film.frames[0], last = film.frames[film.frames.count - 1]
        #expect(first.drawn == 1 && first.totals == 1 && first.title == 1 && first.running == 0)
        #expect(last.drawn == 1 && last.totals == 1 && last.running == 0 && last.head == nil)
        let middle = film.frames[250]
        #expect(middle.drawn > 0.2 && middle.drawn < 0.8 && middle.running == 1 && middle.totals == 0 && middle.head != nil)
        // Once it draws itself it never goes back.
        let drawn = film.frames.dropFirst(70).map(\.drawn)
        #expect(zip(drawn, drawn.dropFirst()).allSatisfy { $0 <= $1 })
        for w in zip(drawn, drawn.dropFirst()) { #expect(w.1 - w.0 < 0.006) }
    }

    @Test("the camera never jerks, never dives into a hill, and shows the whole line at both ends")
    func calm() throws {
        for ground in [{ x, y in Float(400 + 250 * sin(x * 5) * cos(y * 4)) }, { x, y in Float(500 + 400 * sin(x * 17) * sin(y * 13)) }] as [(Double, Double) -> Float] {
            let s = try Scene(ground), film = s.film(), eyes = film.frames.map(\.view.eye), looks = film.frames.map(\.view.target)
            for v in [eyes, looks] {
                for i in 2..<v.count {
                    let step = length(v[i] - v[i - 1]), turn = length(v[i] - v[i - 1] * 2 + v[i - 2])
                    #expect(step < 0.25 && turn < 0.004, "picture \(i)")
                }
            }
            for eye in eyes { if let h = s.model.height(x: eye.x, z: eye.z) { #expect(eye.y > h + 0.1) } }
            for f in [film.frames[0], film.frames[film.frames.count - 1]] {
                for p in s.line.pieces.flatMap({ $0 }) {
                    let at = try #require(f.view.place(p, FilmPlan.width / FilmPlan.height))
                    #expect(at.x > 0 && at.x < 1 && at.y > 0.165 && at.y < 0.71)
                }
            }
        }
    }

    @Test("the end of the line stays in sight while it is drawn")
    func head() throws {
        let film = try Scene().film()
        for (k, f) in film.frames.enumerated().dropFirst(90).prefix(350) {
            guard let head = f.head else { continue }
            let at = try #require(f.view.place(head, FilmPlan.width / FilmPlan.height))
            #expect(at.x > 0.02 && at.x < 0.98 && at.y > 0.02 && at.y < 0.98, "picture \(k): \(at)")
        }
    }

    @Test("a short film tells the same story, and any picture can be made on its own")
    func short() throws {
        let s = try Scene(), film = s.film(3)
        #expect(film.frames.count == 90 && film.frames[0].drawn == 1 && film.frames[89].totals == 1)
        #expect(film.frames.contains { $0.running == 1 })
        let again = s.film(3)
        #expect(again.frames == film.frames)
        let words = SceneWords(film.items, advance: advance)
        #expect(film.cards(40, words: words, look: .golden) == again.cards(40, words: words, look: .golden))
        #expect(film.cards(40, words: words, look: .golden).count % 10 == 0)
    }

    @Test("the film names its map's makers, and every word it writes has a place")
    func words() throws {
        let film = try Scene().film(3)
        #expect(MapSource.credit(MapSource.ground) == ["Map © OpenStreetMap contributors (ODbL), Protomaps, Mapterhorn"])
        #expect(MapSource.credit(MapSource.ground + [.overture]) == ["Map © OpenStreetMap contributors (ODbL), Protomaps, Mapterhorn, Overture"])
        let whole = MapSource.credit(MapSource.ground + [.worldCover, .ecoregions])
        #expect(whole.count == 3 && whole[1].contains("ESA WorldCover") && whole[1].contains("RESOLVE") && whole[2].contains("Copernicus"))
        // On every picture, at full strength and inside it.
        for (own, lines) in [(film, MapSource.credit(MapSource.ground)), (try Scene().film(3, sources: MapSource.ground + [.worldCover, .ecoregions]), whole)] {
            let words = SceneWords(own.items, advance: advance)
            for line in lines {
                let place = try #require(words.places[FilmPlan.credit(line)])
                for k in own.frames.indices {
                    let cards = own.cards(k, words: words, look: .golden)
                    // Six corners a piece; its first is the top left one.
                    let at = stride(from: 0, to: cards.count, by: 60).filter { i in
                        cards[i + 8] == 0 && abs(cards[i + 2] * Float(SceneWords.width) - place.x) < 0.01 && abs(cards[i + 3] * Float(words.height) - place.y) < 0.01
                    }
                    #expect(at.count == 1, "picture \(k)")
                    for i in at { #expect(cards[i + 7] == 1 && cards[i] >= 0 && cards[i + 20] <= FilmPlan.width && cards[i + 20] - cards[i] > 200) }
                }
            }
        }
        #expect(FilmPlan.kilometres(24_349) == "24.3" && FilmPlan.kilometres(960) == "1.0")
        #expect(FilmPlan.metres(1_221.4) == "1,221" && FilmPlan.metres(1_005) == "1,005" && FilmPlan.metres(87) == "87")
        for c in "24.3" + "1,221" { #expect(film.items.contains(FilmPlan.big(String(c))) && film.items.contains(FilmPlan.total(String(c)))) }
    }

    @Test("a run without a climb or a distance still makes a film")
    func unknown() throws {
        let s = try Scene(), film = FilmPlan(model: s.model, line: s.line, card: RunCard(activity: "a", title: "Run", day: nil, metres: nil, climbed: nil), seconds: 2)
        let words = SceneWords(film.items, advance: advance)
        for k in [0, 30, 59] { #expect(!film.cards(k, words: words, look: .golden).contains { $0.isNaN }) }
    }
}

@Suite("Run scene")
struct RunSceneTests {
    @Test("a map without heights has no 3D view, and says so", arguments: ["nowhere"])
    func noGround(folder: String) throws {
        let route = try #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: [], trimRadiusM: 200)))
        #expect(throws: RunScene.Failure.self) {
            _ = try RunScene(route, folder: URL(fileURLWithPath: "/\(folder)")) { _ in TilePixels(side: 0, rgba: []) }
        }
    }

    @Test("parts turned off are not drawn, and the run's facts mark its film")
    func parts() async throws {
        let detail = try #require(await FixtureReads().activity(id: "a-trail")?.value)
        let route = try #require(ActivityDetailModel.build(detail, timeZone: .gmt)?.route), card = try #require(route.card)
        #expect(card.activity == "a-trail" && card.title == "Long trail run" && card.figures.map(\.kind) == [.distance, .climbed] && card.day != nil)
        var other = route
        other.card?.title = "Another name"
        #expect(RunScene.content(route, map: "a") != RunScene.content(other, map: "a"))
        #expect(RunScene.content(route, map: "a") != RunScene.content(route, map: "b"))
        let s = try Scene()
        #expect(SceneStrip.trails(s.cover, paths: false, tracks: false).triangles.isEmpty)
        #expect(SceneStrip.trails(s.cover, paths: true, tracks: false).triangles.count < SceneStrip.trails(s.cover, paths: true, tracks: true).triangles.count)
    }
}
