// A town in the 3D view, on a made-up one: in every tile houses stand in the
// west and a park with one lone shed lies in the east.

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
        // A tall part is inside its building; the shed alone in the open is no town.
        #expect(!city.buildings.contains { $0.metres == 300 || $0.metres == 5 } && city.buildings.contains { $0.metres == 120 })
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
