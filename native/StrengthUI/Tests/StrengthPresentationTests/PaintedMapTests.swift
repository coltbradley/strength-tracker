// The painted trail map (docs/decisions.md, 2026-12-28), on a made-up hill:
// what is a lift and what is a run, what a hill hides, and which resort is drawn.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("The painted trail map")
struct PaintedMapTests {
    private static let lat = 47.0, lon = 11.0

    /// A round hill 700 m high in a plain, its middle a little north of the resort's.
    private static func height(_ east: Double, _ north: Double) -> Double {
        1_200 + 700 * exp(-(east * east + north * north) / (2 * 900 * 900))
    }

    private static func place(_ east: Double, _ north: Double) -> SIMD2<Double> {
        let metres = Mercator.around * cos(lat * .pi / 180)
        return SIMD2(Mercator.x(lon) + east / metres, Mercator.y(lat) - north / metres)
    }

    /// A map folder with that hill, two lifts and three runs on it, and another resort 6 km off.
    private static func folder() throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let box = try #require(TerrainBox(south: lat - 0.03, west: lon - 0.1, north: lat + 0.03, east: lon + 0.1)), area = MapArea(box)
        var ski = VectorTiles(area)
        func add(_ layer: String, _ line: [(Double, Double)], _ tags: [String: String]) {
            ski.add(layer, lines: [line.map { place($0.0, $0.1) }], tags.mapValues { .text($0) }, zooms: 10...14)
        }
        add("lifts", [(0, -1_800), (0, -100)], ["name": "Sunny Express", "kind": "chair_lift"])
        add("lifts", [(-900, -900), (-100, -200)], ["name": "Wood Gondola", "kind": "gondola"])
        add("pistes", [(100, -150), (600, -600), (700, -1_200), (300, -1_800)], ["name": "Long Way", "difficulty": "easy"])
        add("pistes", [(-50, -150), (-300, -900), (-100, -1_700)], ["name": "Plunge", "difficulty": "advanced"])
        add("pistes", [(6_000, 0), (6_000, -900)], ["name": "Elsewhere", "difficulty": "easy"])
        try #require(try ski.archive()).write(to: out.appendingPathComponent("ski.pmtiles"))
        // The tile's own numbers stand in for its picture.
        let tiles = Dictionary(uniqueKeysWithValues: (0...12).flatMap(area.tiles).map { ($0, Data("\($0.z) \($0.x) \($0.y)".utf8)) })
        try PMTiles.archive(tiles, .webp, zipped: false, bbox: area.bbox).write(to: out.appendingPathComponent("terrain.pmtiles"))
        return out
    }

    private static func pixels(_ data: Data) throws -> TilePixels {
        let n = String(decoding: data, as: UTF8.self).split(separator: " ").compactMap { Double($0) }, world = pow(2, n[0]) * 512
        let metres = Mercator.around * cos(lat * .pi / 180)
        var out = [UInt8](repeating: 0, count: 512 * 512 * 4)
        for y in 0..<512 {
            for x in 0..<512 {
                let east = ((n[1] * 512 + Double(x) + 0.5) / world - Mercator.x(lon)) * metres, north = (Mercator.y(lat) - (n[2] * 512 + Double(y) + 0.5) / world) * metres
                let h = height(east, north) + 32_768, i = (y * 512 + x) * 4
                out[i] = UInt8(h / 256)
                out[i + 1] = UInt8(h.truncatingRemainder(dividingBy: 256))
                out[i + 2] = UInt8((h - h.rounded(.down)) * 255)
            }
        }
        return TilePixels(side: 512, rgba: out)
    }

    /// Made once: reading it is most of a test's time.
    private static let made = Result { try make() }
    private static func ground() throws -> PaintedGround { try made.get() }

    private static func make() throws -> PaintedGround {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let box = try #require(TerrainBox(south: lat - 0.012, west: lon - 0.006, north: lat, east: lon + 0.006))
        return try #require(try PaintedGround(box, day: [place(0, -900)], folder: folder, decode: pixels))
    }

    private static func words(_ map: PaintedMap) -> [(text: String, colour: String, halo: Float)] {
        map.marks.compactMap { mark in
            guard case .word(let letters, _, let colour, let halo) = mark.ink else { return nil }
            return (letters.map(\.text).joined(), colour, halo)
        }
    }

    @Test("only the resort of the day is drawn, each lift and run whole")
    func resort() throws {
        let g = try Self.ground()
        #expect(Set(g.pistes.compactMap(\.name)) == ["Long Way", "Plunge"])
        #expect(g.pistes.count == 2 && g.lifts.count == 2, "tiles cut them, and they are joined again")
        #expect(abs(g.near.read(g.spot(Self.place(0, 0).x, Self.place(0, 0).y).x, g.spot(Self.place(0, 0).x, Self.place(0, 0).y).y) - 1_900) < 15)
        #expect(g.timberline > 1_900 && g.woods == nil, "nobody drew a wood, so height tells")
    }

    @Test("it is seen from the foot, larger than half the picture, and lifts never look like runs")
    func drawn() throws {
        let g = try Self.ground(), run = try #require(g.pistes.first { $0.name == "Long Way" })
        let scene = PaintedScene(g, legs: [(3, .run, [run.line]), (4, .lift, [g.lifts[0].line])], width: 900, height: 635)
        #expect(abs(sin(scene.view.turn)) < 0.6, "square on to the southern slope, which `hidden` finds in front")
        let map = scene.map(.golden, signs: .northAmerica, heights: { "\(Int($0)) m" }, advance: { _ in 0.6 })
        #expect(map.pixels.count == 900 * 635 * 4)
        let words = Self.words(map), lift = try #require(words.first { $0.text == "SUNNY" }), way = try #require(words.first { $0.text == "Long Way" })
        #expect(lift.colour == SkiSign.edge && lift.halo == 0, "a lift's name is white on its plate")
        #expect(way.colour == SkiSign.green && way.halo > 0, "a run's is its sign's colour on snow")
        #expect(map.day.keys.sorted() == [3], "a lift ride is not a run")
        let xs = map.day[3]!.flatMap { $0 }.map(\.y)
        #expect(xs.max()! - xs.min()! > 635 * 0.4)
        // The snow of the run stands out from the wood beside it.
        func light(_ p: SIMD2<Float>) -> Float {
            let i = (Int(p.y) * map.width + Int(p.x)) * 4
            return Float(map.pixels[i]) + Float(map.pixels[i + 1]) + Float(map.pixels[i + 2])
        }
        let on = map.day[3]![0], middle = on[on.count / 2]
        let beside = [Float](stride(from: 36, through: 60, by: 3)).map { light(middle + SIMD2($0, 0)) }
        #expect(light(middle) > 1.4 * beside.reduce(0, +) / Float(beside.count))
    }

    @Test("every part can be turned off by itself, and what goes with the lifts goes with them")
    func parts() throws {
        let g = try Self.ground(), run = try #require(g.pistes.first { $0.name == "Long Way" })
        let map = PaintedScene(g, legs: [(3, .run, [run.line])], width: 900, height: 635).map(.golden, signs: .northAmerica, heights: { "\(Int($0)) m" }, advance: { _ in 0.6 })
        func names(_ part: PaintedPart) -> [String] {
            Self.words(PaintedMap(width: 0, height: 0, pixels: [], marks: map.marks.filter { $0.part == part }, day: [:], way: map.way)).map(\.text)
        }
        #expect(names(.dayNames) == ["Long Way"] && names(.runNames) == ["Plunge"], "the run skied is told from the one beside it")
        #expect(names(.liftNames).contains("SUNNY") && Set(map.marks.map(\.part)).isSuperset(of: [.day, .lifts, .chairs]))
        #expect(!PaintedPart.shows(.chairs, off: [.lifts]) && !PaintedPart.shows(.liftNames, off: [.lifts]) && PaintedPart.shows(.runNames, off: [.lifts]))
        #expect(PaintedPart.read(PaintedPart.write([.chairs, .runNames])) == [.chairs, .runNames] && PaintedPart.read("chairs,moon") == [.chairs])
        #expect(try JSONDecoder().decode([PaintedMark].self, from: JSONEncoder().encode(map.marks)) == map.marks, "kept with the picture")
    }

    @Test("a point of the route is found in the picture, between two others too, and nowhere else")
    func way() throws {
        func stop(_ x: Double, _ px: Float, _ isSeen: Bool) -> PaintedWay.Stop { .init(x: x, y: 0.5, at: SIMD2(px, 40), isSeen: isSeen) }
        let way = PaintedWay(lines: [[stop(0.1, 100, true), stop(0.2, 200, true), stop(0.3, 260, false)]])
        let a = try #require(way.place(.init(x: 0.15, y: 0.5))), b = try #require(way.place(.init(x: 0.29, y: 0.501)))
        #expect(abs(a.at.x - 150) < 0.01 && a.isSeen && abs(b.at.x - 254) < 0.01 && !b.isSeen)
        #expect(way.place(.init(x: 0.6, y: 0.5)) == nil)
    }

    @Test("a hill hides what is behind it")
    func hidden() throws {
        let g = try Self.ground(), scene = PaintedScene(g, legs: [], width: 900, height: 635), view = scene.view, far = view.distances(g)
        func isSeen(_ east: Double, _ north: Double) -> Bool {
            let m = Self.place(east, north), p = g.spot(m.x, m.y), at = view.seen(p), q = view.pixel(at.u, at.d, g.height(p.x, p.y))
            return far[Int(q.y) * view.width + Int(q.x)] >= at.d - 40
        }
        #expect(isSeen(0, -900) && !isSeen(0, 900))
    }

    @Test("the same day is the same picture")
    func same() throws {
        let g = try Self.ground()
        func one() -> [UInt8] { PaintedPicture(g, PaintedView(g, turn: 0, width: 400, height: 282), .frost).pixels }
        #expect(one() == one())
    }
}

@Suite("Lifts in the 3D view")
struct SceneLiftTests {
    @Test("the colours take the place of the day's line, under the names, and stop at a hill")
    func colours() throws {
        func stop(_ x: Double, _ isSeen: Bool) -> PaintedWay.Stop { .init(x: x, y: 0.5, at: SIMD2(Float(x) * 1_000, 50), isSeen: isSeen) }
        let way = PaintedWay(lines: [[stop(0.1, true), stop(0.2, true), stop(0.3, true), stop(0.4, false), stop(0.5, false)]])
        func mark(_ part: PaintedPart, _ width: Float) -> PaintedMark { PaintedMark(part: part, ink: .line([], width: width, colour: "#000000", strength: 1)) }
        let marks = [mark(.runs, 1), mark(.day, 20), mark(.day, 13), mark(.lifts, 2), mark(.dayNames, 3)]
        #expect(way.shown(marks, off: [.lifts], tint: nil) == [marks[0], marks[1], marks[2], marks[4]])
        let line = [0.1, 0.2, 0.3, 0.4, 0.5].map { RouteDrawing.Point(x: $0, y: 0.5) }
        let tint = try #require(RouteTint(RouteGrades(lines: [GradeLine(band: .up, line: line)], notes: [])))
        for off in [Set<PaintedPart>(), [.day]] {
            let all = way.shown(marks, off: off, tint: tint)
            #expect(all.map(\.part) == [.runs] + (off.isEmpty ? [.day, .day] : []) + [.day, .day, .lifts, .dayNames])
            let colour = all[all.count - 3]
            #expect(colour.ink == .line([SIMD2(100, 50), SIMD2(200, 50), SIMD2(300, 50)], width: 13.6, colour: GradeBand.up.hex(dark: false), strength: 1))
        }
    }

    @Test("with colours on the line, a run's name and its sign stand above it together")
    func namesAside() throws {
        let way = PaintedWay(lines: [[.init(x: 0, y: 0.5, at: SIMD2(0, 50), isSeen: true), .init(x: 1, y: 0.5, at: SIMD2(1_000, 50), isSeen: true)]])
        let marks = [PaintedMark(part: .day, ink: .line([], width: 20, colour: "#ffffff", strength: 1)),
                     PaintedMark(part: .dayNames, ink: .shape([SIMD2(80, 50)], colour: "#000000", strength: 1)),
                     PaintedMark(part: .dayNames, ink: .word([.init(text: "A", at: SIMD2(100, 50), turn: 0)], size: 20, colour: "#000000", halo: 1))]
        let tint = try #require(RouteTint(RouteGrades(lines: [GradeLine(band: .up, line: [.init(x: 0, y: 0.5), .init(x: 1, y: 0.5)])], notes: [])))
        let all = way.shown(marks, off: [], tint: tint).suffix(2).map(\.ink)
        #expect(all.first == .shape([SIMD2(80, 25)], colour: "#000000", strength: 1))
        #expect(all.last == .word([.init(text: "A", at: SIMD2(100, 25), turn: 0)], size: 20, colour: "#000000", halo: 1))
        #expect(way.shown(marks, off: [], tint: nil) == marks)
    }

    @Test("a lift stands over the ground on its whole way, and a stub is left out")
    func stands() throws {
        let route = try #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: [], trimRadiusM: 200))), (sw, ne) = route.corners
        let box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        // A ridge across the middle, which a straight cable would go through.
        var heights: [Float] = []
        for row in 0..<box.rows {
            let off = Float(row) / Float(box.rows) - 0.5, high = 100 + 300 * exp(-off * off * 200)
            heights += [Float](repeating: high, count: box.columns)
        }
        let model = try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights)))
        let reach = model.reach.z * 0.7
        func build(_ kind: String, _ z: Float) -> (corners: [Float], triangles: [UInt32]) { SceneLift.build([LandCover.Lift(kind: kind, line: [SIMD2(0, -z), SIMD2(0, z)])], model) }
        let chair = build("chair_lift", reach)
        #expect(chair.triangles.count > 1_000 && chair.corners.count % 9 == 0 && chair.triangles.allSatisfy { Int($0) * 9 < chair.corners.count })
        // Every chair hangs clear of the ground: the red things that are not a house.
        for i in stride(from: 0, to: chair.corners.count, by: 9) where chair.corners[i + 6] == SceneLift.red.x && abs(chair.corners[i + 2]) < reach - 0.2 {
            let ground = try #require(model.height(x: chair.corners[i], z: chair.corners[i + 2]))
            #expect(chair.corners[i + 1] > ground)
        }
        #expect(build("gondola", reach).triangles.count != chair.triangles.count && !build("magic_carpet", reach).triangles.isEmpty)
        #expect(build("chair_lift", 0.02).triangles.isEmpty)
    }
}
