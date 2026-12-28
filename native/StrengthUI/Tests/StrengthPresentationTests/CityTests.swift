// A town in the 3D view, on a made-up one: in every tile houses stand in the
// west and a park with one lone shed lies in the east. Then the landmarks, whose
// places are public, with made-up runs.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

/// Writes vector tiles (Mapbox Vector Tile 2.1), as far as these tests need.
private enum Tile {
    typealias Ring = [(Int, Int)]

    static func varint(_ n: Int) -> [UInt8] { n < 128 ? [UInt8(n)] : [UInt8(n & 127) | 128] + varint(n >> 7) }
    static func part(_ field: Int, _ bytes: [UInt8]) -> [UInt8] { varint(field << 3 | 2) + varint(bytes.count) + bytes }

    static func layer(_ name: String, area: Bool, _ things: [(tags: [(String, String)], points: Ring)]) -> [UInt8] {
        var keys: [String] = [], values: [String] = [], features: [UInt8] = []
        for thing in things {
            var tags: [UInt8] = [], at = (0, 0), shape: [UInt8] = []
            for (k, v) in thing.tags {
                if !keys.contains(k) { keys.append(k) }
                if !values.contains(v) { values.append(v) }
                tags += varint(keys.firstIndex(of: k)!) + varint(values.firstIndex(of: v)!)
            }
            for (i, p) in thing.points.enumerated() {
                if i == 0 { shape += varint(1 << 3 | 1) }
                if i == 1 { shape += varint((thing.points.count - 1) << 3 | 2) }
                for d in [p.0 - at.0, p.1 - at.1] { shape += varint(d < 0 ? -d * 2 - 1 : d * 2) }
                at = p
            }
            if area { shape += varint(1 << 3 | 7) }
            features += part(2, part(2, tags) + varint(3 << 3) + varint(area ? 3 : 2) + part(4, shape))
        }
        let written = values.map { v -> [UInt8] in
            // A number is written as one.
            guard let n = Int(v) else { return part(4, part(1, Array(v.utf8))) }
            return part(4, varint(4 << 3) + varint(n))
        }
        var out = part(1, Array(name.utf8)) + features
        for key in keys { out += part(3, Array(key.utf8)) }
        for value in written { out += value }
        out += varint(5 << 3) + varint(4_096) + varint(15 << 3) + varint(2)
        return part(3, out)
    }

    static func box(_ x: Int, _ y: Int, _ wide: Int, _ deep: Int) -> Ring { [(x, y), (x + wide, y), (x + wide, y + deep), (x, y + deep)] }

    static let town: [UInt8] = {
        var houses: [(tags: [(String, String)], points: Ring)] = []
        for x in 0..<10 { for y in 0..<20 { houses.append(([("kind", "building"), ("height", y == 9 ? "120" : "10")], box(x * 200 + 20, y * 200 + 20, 130, 130))) } }
        houses.append(([("kind", "building"), ("height", "5")], box(3_600, 2_000, 30, 30)))
        houses.append(([("kind", "building_part"), ("height", "300")], box(420, 420, 60, 60)))
        let roads: [(tags: [(String, String)], points: Ring)] = [
            ([("kind", "major_road"), ("kind_detail", "primary"), ("name", "High Street")], [(1_000, 0), (1_000, 4_096)]),
            ([("kind", "minor_road"), ("kind_detail", "residential")], [(0, 1_000), (2_000, 1_000)]),
            ([("kind", "minor_road"), ("kind_detail", "service")], [(0, 1_100), (2_000, 1_100)]),
            ([("kind", "path"), ("kind_detail", "footway")], [(0, 1_200), (2_000, 1_200)]),
        ]
        return layer("buildings", area: true, houses) + layer("landuse", area: true, [([("kind", "park")], box(2_050, 0, 2_000, 600)), ([("kind", "park")], box(1_300, 2_000, 260, 260))]) + layer("roads", area: false, roads)
    }()

    /// The same tile everywhere.
    static func pack(_ tile: [UInt8]) throws -> PMTiles {
        let root = varint(1) + varint(Int(PMTiles.id(z: 13, x: 0, y: 0)!)) + varint(1 << 30) + varint(tile.count) + varint(1)
        var head = Array("PMTiles".utf8) + [3]
        for n in [127, root.count, 0, 0, 0, 0, 127 + root.count, tile.count, 0, 0, 0] { head += (0..<8).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
        head += [1, 1, 1, 1, 0, 14]
        head += [UInt8](repeating: 0, count: 127 - head.count)
        let file = Data(head + root + tile)
        return try PMTiles { offset, length in Data(file.dropFirst(Int(offset)).prefix(length)) }
    }
}

@Suite("A town in 3D")
struct CityTests {
    private struct Town {
        var model: TerrainModel
        var cover: LandCover
        var line: SceneLine
        var city: CityGround { cover.city }

        init(_ streets: PMTiles?) throws {
            let route = try #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: FixtureReads.demoKm, trimRadiusM: 200)))
            let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
            let heights = (0..<(box.rows * box.columns)).map { Float(80 + 40 * sin(Double($0 % box.columns) / 30)) }
            model = try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights)))
            cover = try LandCover(model: model, streets: streets, trails: nil)
            line = try #require(SceneLine(model))
        }
    }

    @Test("a town is built-up between its houses, and the land beside it is not")
    func places() throws {
        let town = try Town(Tile.pack(Tile.town)), city = town.city
        let built = city.built.values.filter { $0 > 200 }.count, open = city.built.values.filter { $0 == 0 }.count
        #expect(built > city.built.values.count / 4 && open > city.built.values.count / 4)
        // A tall part is inside its building.
        #expect(!city.buildings.contains { $0.metres == 300 } && city.buildings.contains { $0.metres == 120 && !$0.isLone })
        // The shed alone in the open is drawn too, large enough to be seen, and makes no town.
        let sheds = city.buildings.filter { $0.metres == 5 }
        #expect(!sheds.isEmpty && sheds.allSatisfy { $0.isLone && abs(SceneCity.size($0.ring)).squareRoot() > 0.029 && city.built.values[town.cover.index(CityGround.middle($0.ring).x, CityGround.middle($0.ring).y)] < 100 })
        // Yards and footways are no streets, and the wide one is wider.
        #expect(Set(city.streets.map(\.wide)) == [25, 13])
        #expect(city.streets.allSatisfy { $0.line.count == $0.strength.count && $0.strength.allSatisfy { (0...1).contains($0) } })
        #expect(city.lawn.values.contains(255))
    }

    @Test("without houses everything is as it was")
    func country() throws {
        let bare = try Town(nil), only = try Town(Tile.pack(Tile.layer("roads", area: false, [([("kind", "major_road")], [(0, 0), (4_096, 4_096)])])))
        for one in [bare, only] {
            #expect(one.city.isEmpty && SceneCity.blocks(one.city, one.model, line: one.line).triangles.isEmpty)
            #expect(SceneCity.streets(one.city, one.model).triangles.isEmpty)
            let more = one.cover.more
            #expect(!stride(from: 2, to: more.count, by: 4).contains { more[$0] > 0 || more[$0 + 1] > 0 })
        }
        let town = try Town(Tile.pack(Tile.town)).cover.withoutCity
        #expect(town.city.isEmpty && town.more.allSatisfy { $0 == 0 })
    }

    @Test("a hut in the hills is drawn, and nothing else of a town is")
    func huts() throws {
        // A farm: a barn, two sheds beside it, a road and a park.
        let farm: [(tags: [(String, String)], points: Tile.Ring)] = [(1_000, 120), (1_130, 25), (1_170, 25)].map { ([("kind", "building"), ("height", "6")], Tile.box($0.0, 1_000, $0.1, $0.1)) }
        let tile = Tile.layer("buildings", area: true, farm) + Tile.layer("landuse", area: true, [([("kind", "park")], Tile.box(0, 0, 900, 900))])
            + Tile.layer("roads", area: false, [([("kind", "major_road")], [(0, 1_100), (4_096, 1_100)])])
        let town = try Town(Tile.pack(tile)), city = town.city
        #expect(!city.isEmpty && !city.isTown && city.buildings.allSatisfy(\.isLone))
        #expect([city.built, city.near, city.lawn].allSatisfy { $0.values.allSatisfy { $0 == 0 } })
        #expect(town.cover.more == town.cover.withoutCity.more && SceneCity.streets(city, town.model).triangles.isEmpty)
        let at = city.buildings.map { CityGround.middle($0.ring) }
        let close = at.enumerated().contains { i, p in at[..<i].contains { flatLength($0 - p) < 0.054 } }
        #expect(!close)
        // High enough to be seen, and no tree in front of it.
        let (corners, _) = SceneCity.blocks(city, town.model, line: town.line), clear = SceneClearing(town.cover, line: town.line, names: [])
        let high = stride(from: 0, to: corners.count, by: 4).filter { corners[$0 + 3] >= 4_096 }.map { corners[$0 + 1] - (town.model.height(x: corners[$0], z: corners[$0 + 2]) ?? 0) }
        #expect(!high.isEmpty && high.allSatisfy { $0 > 0.008 })
        let grown = at.contains { p in abs(p.x) < town.cover.reach.x * 0.9 && abs(p.y) < town.cover.reach.y * 0.9 && clear.mask.values[town.cover.index(p.x, p.y)] < 255 }
        #expect(!grown)
    }

    @Test("a ski day has the village's houses, without its streets, and none where a lift ends")
    func snow() throws {
        let town = try Town(nil), pack = try Tile.pack(Tile.town), all = try CityGround(model: town.model, streets: pack, columns: 90, rows: 90, isSnowy: true)
        #expect(!all.buildings.isEmpty && !all.isTown && all.built.values.allSatisfy { $0 == 0 } && all.lawn.values.allSatisfy { $0 == 0 })
        let end = CityGround.middle(all.buildings[0].ring), some = try CityGround(model: town.model, streets: pack, columns: 90, rows: 90, isSnowy: true, stations: [end])
        #expect(!some.isEmpty && some.buildings.count < all.buildings.count && !some.buildings.contains { flatLength(CityGround.middle($0.ring) - end) < 0.069 })
    }

    @Test("blocks stand on the ground, face outwards, and are low beside the run")
    func blocks() throws {
        let town = try Town(Tile.pack(Tile.town)), (corners, triangles) = SceneCity.blocks(town.city, town.model, line: town.line)
        #expect(!triangles.isEmpty && triangles.count / 3 <= SceneCity.most && corners.allSatisfy(\.isFinite))
        #expect(triangles.allSatisfy { $0 < corners.count / 4 })
        let run = SceneDressing.thin(town.line)
        var tallest: Float = 0, bent = 0, high = 0
        for i in stride(from: 0, to: corners.count, by: 4) where corners[i + 3] >= 4_096 {
            let p = SIMD3(corners[i], corners[i + 1], corners[i + 2]), ground = try #require(town.model.height(x: p.x, z: p.z))
            let near = run.map { TerrainModel.flat($0, p) }.min()!
            tallest = max(tallest, p.y - ground)
            // Not higher than the slope from the run, give or take the grid it is measured on.
            if p.y - ground > SceneCity.low + near * SceneCity.rise + 0.06 { high += 1 }
        }
        #expect(high == 0 && tallest > 0.05)
        for t in stride(from: 0, to: triangles.count, by: 3) {
            let (a, b, c) = (Int(triangles[t]) * 4, Int(triangles[t + 1]) * 4, Int(triangles[t + 2]) * 4), code = corners[a + 3].truncatingRemainder(dividingBy: 512)
            guard code < 256 else { continue }
            let u = SIMD2(corners[b] - corners[a], corners[b + 2] - corners[a + 2]), v = SIMD2(corners[c] - corners[a], corners[c + 2] - corners[a + 2]), along = flatLength(u) > flatLength(v) ? u : v
            let turn = Double(code) / 256 * 2 * .pi, out = SIMD2(Float(cos(turn)), Float(sin(turn)))
            if abs((along / flatLength(along) * out).sum()) > 0.05 { bent += 1 }
        }
        #expect(bent == 0)
    }

    @Test("an outline becomes triangles that cover it, bends and all")
    func outlines() {
        let corner: [SIMD2<Float>] = [[0, 0], [4, 0], [4, 1], [1, 1], [1, 4], [0, 4]]
        for ring in [corner, corner.reversed()] {
            let ears = SceneCity.ears(ring)
            var sum: Float = 0
            for i in stride(from: 0, to: ears.count, by: 3) { sum += abs(SceneCity.size([ring[ears[i]], ring[ears[i + 1]], ring[ears[i + 2]]])) }
            #expect(ears.count == 12 && abs(sum - 7) < 0.001)
        }
        // A step smaller than asked for goes, a corner stays.
        let stepped: [SIMD2<Float>] = [[0, 0], [2, 0], [2, 0.05], [4, 0.05], [4, 3], [0, 3]]
        #expect(SceneCity.simple(stepped, 0.2).count == 4 && SceneCity.simple(stepped, 0.01).count == 6)
        // Lines that cross themselves end too.
        #expect(SceneCity.ears([[0, 0], [2, 2], [2, 0], [0, 2], [1, 3]]).count == 9)
    }

    @Test("a building over a tile's edge is cut there, so its two parts meet")
    func edges() {
        let f = VectorTile.Feature(tags: [:], lines: [], isArea: true, west: 0, north: 0, side: 1)
        let ring = CityGround.cut([[0.9, 0.2], [1.1, 0.2], [1.1, 0.4], [0.9, 0.4], [0.9, 0.2]], f)
        #expect(ring.count == 4 && ring.allSatisfy { $0.x <= 1 } && ring.contains([1, 0.2]))
        #expect(CityGround.cut([[1.1, 0.2], [1.2, 0.2], [1.2, 0.4]], f).isEmpty)
    }

    @Test("few trees stand between houses, none in a street or on a roof")
    func trees() throws {
        let town = try Town(Tile.pack(Tile.town)), look = SceneLook.of(.standard, dark: false)
        let clear = SceneClearing(town.cover, line: town.line, names: [])
        func inTown(_ cover: LandCover, _ clear: SceneClearing) -> Int {
            let plants = SceneGround.plants(town.model, cover, look, clear: clear, most: 12_000)
            return stride(from: 0, to: plants.count, by: 8).filter { town.city.built.values[town.cover.index(plants[$0], plants[$0 + 2])] > 200 }.count
        }
        let before = inTown(town.cover.withoutCity, SceneClearing(town.cover.withoutCity, line: town.line, names: []))
        #expect(before > 100 && inTown(town.cover, clear) * 4 < before)
        for b in town.city.buildings.prefix(200) {
            let p = CityGround.middle(b.ring)
            guard abs(p.x) < town.cover.reach.x * 0.95, abs(p.y) < town.cover.reach.y * 0.95 else { continue }
            #expect(clear.mask.values[town.cover.index(p.x, p.y)] == 255)
        }
    }

    @Test("the switch is only offered in 3D, and is remembered with the others")
    func part() {
        #expect(!MapPart.offered(ski: false).contains(.buildings) && MapPart.offered(ski: false, solid: true).contains(.buildings))
        #expect(MapPart.read(MapPart.write([.buildings])) == [.buildings])
    }
}

@Suite("Landmarks in 3D")
struct LandmarkTests {
    /// A straight run between two places, on ground 50 m high with the sea in the strait.
    private static func model(_ a: (Double, Double), _ b: (Double, Double)) throws -> TerrainModel {
        let line: [(Double, Double)] = (0...200).map { i in
            let t = Double(i) / 200
            return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)
        }
        let route = try #require(RouteDrawing(ActivityRoute(segments: [ActivityDetailTests.encode(line)], kmMarkers: [], trimRadiusM: 0)))
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        let sea = Mercator.y(37.8285)...Mercator.y(37.8105)
        let heights = (0..<(box.rows * box.columns)).map { i -> Float in
            let share = Double(i / box.columns) / Double(box.rows - 1)
            return sea.contains(box.north + box.height * share) ? 0 : 50
        }
        return try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights)))
    }

    private static func over() throws -> TerrainModel { try model((37.8040, -122.4760), (37.8355, -122.4805)) }

    @Test("a run over the bridge is on its road, from land to land")
    func crossing() throws {
        let m = try Self.over(), deck = try #require(m.decks.first), line = try #require(SceneLine(m)), up = m.unitsPerMetre * TerrainModel.exaggeration
        #expect(m.decks.count == 1 && deck.isCrossed)
        let above = m.line.joined().filter { m.isUp($0) }
        #expect(above.count > 80 && above.allSatisfy { deck.near(SIMD2($0.x, $0.z)).off <= deck.half * 0.56 })
        // In the middle of the strait it is about 80 m over the water, and no step in it is a jump.
        let middle = m.spot(Mercator.x(-122.47856), Mercator.y(37.81976)), there = try #require(line.pieces.joined().min { TerrainModel.flat($0, SIMD3(middle.x, 0, middle.y)) < TerrainModel.flat($1, SIMD3(middle.x, 0, middle.y)) })
        #expect(abs(there.y - 80 * up) < 6 * up)
        let jumps = line.pieces.contains { piece in zip(piece, piece.dropFirst()).contains { abs($0.y - $1.y) > 0.05 } }
        #expect(!jumps)
        // Its ends lie on the ground.
        for end in [deck.points[0], deck.points[deck.points.count - 1]] { #expect(abs(end.y - (m.height(x: end.x, z: end.z) ?? 9)) < 0.01) }
        // The mark of where one is goes over it too.
        let here = try #require(m.ground(at: .init(lat: 37.81976, lon: -122.47856)))
        #expect(here.y > 60 * up)
        #expect(!line.touch(on: m).triangles.isEmpty && line.touch(on: m).triangles.count < SceneStrip.build(line.pieces.map { ($0.map { SIMD2($0.x, $0.z) }, 0, $0.map { _ in Float(0) }) }).triangles.count)
    }

    @Test("a run that goes under the bridge stays below")
    func under() throws {
        let m = try Self.model((37.8060, -122.4640), (37.8100, -122.4900)), deck = try #require(m.decks.first)
        #expect(!deck.isCrossed && !m.line.joined().contains { m.isUp($0) })
        // The paths on the bridge are not drawn on the water below it.
        let path = (0...20).map { i -> SIMD2<Float> in let p = deck.at(deck.along[deck.along.count - 1] * Float(i) / 20); return SIMD2(p.x, p.z) }
        let left = m.clear(path)
        #expect(!left.joined().contains { m.isUnderBridge($0) } && left.joined().count < path.count * 4)
    }

    @Test("landmarks stand where they are, as few triangles, and nowhere else")
    func shapes() throws {
        let look = SceneLook.of(.standard, dark: false), town = try Self.model((37.7850, -122.4100), (37.8060, -122.3960))
        let names = Set(town.landmarks.map(\.landmark.name))
        #expect(names.isSuperset(of: ["Transamerica Pyramid", "Salesforce Tower", "Coit Tower", "Ferry Building"]) && !names.contains("Sutro Tower"))
        let (corners, triangles) = SceneLandmarks.build(town, look, all: true)
        #expect(!triangles.isEmpty && triangles.count / 3 < 14_000 && triangles.allSatisfy { Int($0) < corners.count / 9 } && corners.allSatisfy(\.isFinite))
        let bent = stride(from: 0, to: corners.count, by: 9).filter { i in
            let n = SIMD3(corners[i + 3], corners[i + 4], corners[i + 5])
            return abs((n * n).sum() - 1) > 0.01
        }
        #expect(bent.isEmpty)
        #expect(SceneLandmarks.build(town, look, all: false).triangles.isEmpty)
        // A bridge that is run over is there whatever is turned off.
        let over = try Self.over()
        #expect(!SceneLandmarks.build(over, look, all: false).triangles.isEmpty)
        // Anywhere else there is nothing to build.
        let far = try Self.model((46.0000, 7.0000), (46.0200, 7.0200))
        #expect(far.landmarks.isEmpty && far.decks.isEmpty && SceneLandmarks.build(far, look, all: true).triangles.isEmpty)
        #expect(!far.labels.contains { $0.kind == .landmark })
    }

    @Test("a landmark's walls face outwards, and the map's own blocks under it are gone")
    func outwards() throws {
        let look = SceneLook.of(.standard, dark: false), m = try Self.model((37.7980, -122.4560), (37.8070, -122.4400)), city = try CityGround(model: m, streets: Tile.pack(Tile.town), columns: 200, rows: 200)
        #expect(Set(m.landmarks.map(\.landmark.name)) == ["Palace of Fine Arts"] && m.labels.filter { $0.kind == .landmark }.count == 1 && !city.isEmpty)
        let hall = try #require(m.landmarks.first { !$0.landmark.isNamed }), middle = SIMD2(hall.at.x, hall.at.z), clear = hall.landmark.clears * m.unitsPerMetre
        #expect(!city.buildings.contains { flatLength(CityGround.middle($0.ring) - middle) < clear })
        // No tree grows through it.
        let cover = try LandCover(model: m, streets: nil, trails: nil), line = try #require(SceneLine(m))
        func grown(_ model: TerrainModel?) -> UInt8 { SceneClearing(cover, line: line, names: [], around: model).mask.values[cover.index(middle.x, middle.y)] }
        #expect(grown(nil) == 0 && grown(m) == 255)
        // Every triangle lies flat to its normal, and none is a sliver of nothing.
        let (corners, triangles) = SceneLandmarks.build(m, look, all: true)
        func at(_ i: Int, _ k: Int) -> SIMD3<Float> { SIMD3(corners[i * 9 + k], corners[i * 9 + k + 1], corners[i * 9 + k + 2]) }
        var bent = 0, below = 0
        for t in stride(from: 0, to: triangles.count, by: 3) {
            let (a, b, c) = (Int(triangles[t]), Int(triangles[t + 1]), Int(triangles[t + 2])), n = TerrainModel.unit(TerrainModel.cross(at(b, 0) - at(a, 0), at(c, 0) - at(a, 0)))
            if abs((n * at(a, 3)).sum()) < 0.98 { bent += 1 }
            // Nothing hangs above the ground: the lowest corner of each part is on or under it.
            if at(a, 0).y < hall.at.y { below += 1 }
        }
        #expect(bent == 0 && below > 100)
    }

    @Test("they are named with the hills, and go with the switch")
    func names() throws {
        let m = try Self.over(), camera = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 1, distance: 7)
        #expect(m.labels.contains { $0.kind == .landmark && $0.text == "Golden Gate Bridge" })
        func shown(_ names: Bool, _ landmarks: Bool) -> Bool {
            SceneSigns.standing(m, camera: camera, width: 400, height: 700, names: names, landmarks: landmarks, scale: 1) { Float($0.text.count) * $0.size * 0.6 }.contains { $0.lines.first?.text == "Golden Gate Bridge" }
        }
        #expect(shown(true, true) && !shown(true, false) && !shown(false, true))
    }

    /// A straight run east over a valley 60 m deep and about 180 m wide, with banks 100 and 90 m high.
    private static func valley(_ bridges: [[(Double, Double)]], deep: Float = 60) throws -> TerrainModel {
        let line = (0...200).map { (46.0, 7.0 + 0.012 * Double($0) / 200) }, route = try #require(RouteDrawing(ActivityRoute(segments: [ActivityDetailTests.encode(line)], kmMarkers: [], trimRadiusM: 0)))
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        let heights = (0..<(box.rows * box.columns)).map { i -> Float in
            let lon = Mercator.lon(box.west + box.cell * Double(i % box.columns))
            return lon < 7.0050 ? 100 : lon > 7.0073 ? 90 : 95 - deep
        }
        return try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights), bridges: bridges.map { $0.map { SIMD2(Mercator.x($0.1), Mercator.y($0.0)) } }))
    }

    @Test("a run over any other bridge the map knows is held between its two ends")
    func held() throws {
        // In two parts, as tiles cut it.
        let over = [[(46.00005, 7.0050), (46.00005, 7.0060)], [(46.00005, 7.0060), (46.00005, 7.0073)]]
        let m = try Self.valley(over), up = m.unitsPerMetre * TerrainModel.exaggeration, deck = try #require(m.decks.first)
        #expect(m.decks.count == 1 && deck.isCrossed && !deck.bridge.isNamed && !m.labels.contains { $0.kind == .landmark })
        let ys = m.line.joined().map(\.y)
        #expect((ys.min() ?? 0) > 53 * up && (ys.max() ?? 9) < 66 * up)
        #expect(!SceneLandmarks.build(m, SceneLook.of(.standard, dark: false), all: false).triangles.isEmpty)
        // Without a bridge the run went down there; so it did where one only crosses above it or is elsewhere.
        for none in [[], [[(45.9990, 7.0062), (46.0010, 7.0062)]], [[(46.0010, 7.0050), (46.0010, 7.0073)]]] {
            let low = try Self.valley(none)
            #expect(low.decks.isEmpty && (low.line.joined().map(\.y).min() ?? 9) < 1 * up)
        }
        // Over a ditch the ground is right as it is.
        #expect(try Self.valley(over, deep: -3).decks.isEmpty)
    }

    @Test("a hill's name is not written across a tower")
    func across() throws {
        let m = try Self.over(), camera = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 0.3, distance: 7)
        let tower = TerrainLabel(kind: .landmark, text: "Tower", at: SIMD3(0, 1.5, 0), foot: 0, half: 0.1)
        func isShown(_ x: Float) -> Bool {
            let labels = [tower, TerrainLabel(kind: .summit, text: "Hill", at: SIMD3(x, 0.4, 0))]
            return TerrainLabels.layout(labels, sizes: [(60, 15), (60, 30)], camera: camera, model: m, width: 400, height: 700)[1] != nil
        }
        #expect(!isShown(0) && isShown(1.2))
        // A landmark's own name gives way only to a nearer one.
        func other(_ z: Float) -> Bool {
            let labels = [tower, TerrainLabel(kind: .landmark, text: "Hall", at: SIMD3(0, 0.6, z), foot: 0, half: 0.1)]
            return TerrainLabels.layout(labels, sizes: [(60, 15), (60, 15)], camera: camera, model: m, width: 400, height: 700)[1] != nil
        }
        #expect(!other(-1.5) && other(1.5))
    }

    @Test("every row of the table can be drawn")
    func table() {
        for l in Landmark.all { #expect(!l.parts.isEmpty && l.larger >= 1 && l.larger < 3 && l.taller >= 1 && l.taller < 2 && l.tall > 0 && !l.name.isEmpty) }
        // Each is named once, however many pieces it is made of.
        let named = Landmark.all.filter(\.isNamed).map(\.name)
        #expect(Set(named).count == named.count && Set(named).isSuperset(of: ["Palace of Fine Arts", "Painted Ladies", "City Hall", "Oracle Park", "de Young", "Legion of Honor"]))
        // Its name stands on its highest point (a windmill's stands among its sails).
        for l in Landmark.all where l.isNamed && !l.name.hasSuffix("Windmill") {
            let top = l.parts.map { part -> Float in
                switch part {
                case .prism(_, _, let to, _, _, _, _): to
                case .bar(let a, let b, let thick, _): max(a.y, b.y) + (a.y == b.y ? thick : 0)
                case .loft(let a, let b, _, _): (a + b).map(\.y).max() ?? 0
                case .arch(_, _, let to, _, _): to
                }
            }.max() ?? 0
            #expect(abs(top - l.tall) < 1.1, "\(l.name)")
        }
        for b in Bridge.all {
            #expect(b.road.count > 2 && b.road.first?.metres == nil && b.road.last?.metres == nil && b.road.dropFirst().dropLast().allSatisfy { $0.metres != nil })
            #expect(b.spans.allSatisfy { $0.ends.count == 2 && !$0.towers.isEmpty })
        }
    }
}
