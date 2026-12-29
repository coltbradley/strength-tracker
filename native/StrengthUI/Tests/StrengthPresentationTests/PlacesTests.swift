// Which place a run is drawn as, and what may stand there, on made-up hills and
// made-up ground. The numbers of the known places were read once from the real
// ground file.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let mapPack = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../UITests/MapPack").standardizedFileURL

private let sonoran = Ecoregion(name: "Sonoran desert", biome: 13), sierra = Ecoregion(name: "Sierra Nevada forests", biome: 5)
private let chaparral = Ecoregion(name: "California interior chaparral and woodlands", biome: 12), mojave = Ecoregion(name: "Mojave desert", biome: 13)

/// One class west of the middle and one east of it, in one region.
private struct Halves: GroundSource {
    var west: UInt8
    var east: UInt8
    var region: Ecoregion
    var tint: [UInt8] = [142, 115, 97]

    func ground(_ box: TerrainBox, columns: Int, rows: Int) throws -> GroundData? {
        let count = columns * rows
        let classes = (0..<count).map { $0 % columns < columns / 2 ? west : east }
        let tints = (0..<(count * 3)).map { tint[$0 % 3] }
        return GroundData(columns: columns, rows: rows, classes: classes, regions: [UInt8](repeating: 1, count: count), tint: tints, names: [1: region])
    }
}

private func model(_ height: (Double) -> Float) throws -> TerrainModel {
    let route = try #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: FixtureReads.demoKm, trimRadiusM: 200)))
    let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
    var heights: [Float] = []
    for _ in 0..<box.rows { for c in 0..<box.columns { heights.append(height(Double(c) / Double(box.columns - 1))) } }
    return try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: heights)))
}

private func rolling(_ x: Double) -> Float { Float(400 + 40 * sin(x * 9)) }

private struct Standing {
    var x: Float
    var shape: PlantShape?

    static func all(_ model: TerrainModel, _ cover: LandCover, _ setting: Setting, most: Int = 6_000) throws -> [Standing] {
        let look = SceneLook.of(.standard, dark: false, setting), line = try #require(SceneLine(model, hideEnds: true))
        let p = SceneGround.plants(model, cover, look, clear: SceneClearing(cover, line: line, names: []), most: most)
        return stride(from: 0, to: p.count, by: 8).map { Standing(x: p[$0], shape: PlantShape(rawValue: Int(p[$0 + 7]))) }
    }
}

@Suite("Places")
struct PlacesTests {
    private func near(trees: Float = 0, scrub: Float = 0, grass: Float = 0, bare: Float = 0, moss: Float = 0, region: Ecoregion?, redness: Float = 0, brightness: Float = 0) -> Setting {
        var p = PlaceNearby()
        p.trees = trees
        p.scrub = scrub
        p.grass = grass
        p.bare = bare
        p.moss = moss
        p.region = region
        p.redness = redness
        p.brightness = brightness
        return p.setting
    }

    @Test("woods and moors are Forest")
    func forest() {
        let coast = Ecoregion(name: "Northern California coastal forests", biome: 5)
        #expect(near(trees: 0.84, scrub: 0.02, grass: 0.14, region: coast) == Setting(.forest), "Mount Tamalpais")
        #expect(near(trees: 0.10, grass: 0.90, region: Ecoregion(name: "Celtic broadleaf forests", biome: 4)) == Setting(.forest), "Kinder Scout")
        #expect(near(region: nil) == Setting(.forest), "nothing known")
    }

    @Test("grass and scrub under dry summers are Dry hills")
    func dryHills() {
        #expect(near(trees: 0.55, scrub: 0.05, grass: 0.40, region: chaparral) == Setting(.dryHills), "oaks on grass")
    }

    @Test("bare ground above the woods is High mountain")
    func highMountain() {
        #expect(near(trees: 0.40, grass: 0.18, bare: 0.42, region: sierra, redness: 1.27, brightness: 0.22) == Setting(.highMountain), "Lake Aloha")
        let rockies = Ecoregion(name: "Colorado Rockies forests", biome: 5)
        #expect(near(trees: 0.25, grass: 0.14, bare: 0.30, moss: 0.30, region: rockies, redness: 1.25, brightness: 0.19) == Setting(.highMountain), "Handies Peak")
    }

    @Test("dry country and red rock are Desert, pale on gypsum")
    func desert() {
        let arizona = Ecoregion(name: "Arizona Mountains forests", biome: 5), chihuahuan = Ecoregion(name: "Chihuahuan desert", biome: 13)
        #expect(near(trees: 0.45, scrub: 0.41, grass: 0.11, bare: 0.03, region: arizona, redness: 2.25, brightness: 0.20) == Setting(.desert), "Sedona")
        #expect(near(bare: 1, region: chihuahuan, redness: 1.24, brightness: 0.65) == Setting(.desert, isPale: true), "White Sands")
        #expect(near(trees: 0.12, scrub: 0.80, grass: 0.06, region: sonoran, redness: 1.72, brightness: 0.21) == Setting(.desert), "McDowell Sonoran Preserve")
    }

    @Test("a ski day has snow on the ground and in the air, a drawing and a model have it only on the ground, and a frame can leave it out")
    func skiSnow() throws {
        let look = SceneLook.of(.standard, dark: false, Setting(.forest, isSnowy: true))
        #expect(look.land.snow == 1 && look.flakes == .snow)
        #expect(SceneLook.of(.standard, dark: false, Setting(.desert)).flakes == .dust)
        for look in [MapLook.ink, .tabletop, .painted, .summer, .paper] {
            let made = SceneLook.of(look, dark: false, Setting(.forest, isSnowy: true))
            #expect(made.land.snow == 1 && made.flakes.much == 0 && !made.isLight)
            // The same on a dark phone: a sheet of paper stays white there too.
            #expect(made == SceneLook.of(look, dark: true, Setting(.forest, isSnowy: true)))
        }
        var frame = SceneFrame.baking(width: 10, height: 10)
        frame.flakes = false
        #expect(frame.fields(try model(rolling), look).first { $0.0 == "flakes" }?.1.x == 0)
    }

    @Test("what lies beside the run is counted, and a town by a lake says nothing")
    func beside() throws {
        let m = try model(rolling)
        let data = try #require(try Halves(west: CoverClass.bare, east: CoverClass.bare, region: mojave).ground(m.box, columns: 300, rows: 300))
        let p = PlaceNearby(data, m)
        #expect(p.bare == 1 && p.region == mojave)
        // 142 and 97 as light.
        #expect(abs(p.redness - 2.25) < 0.1 && p.brightness < PlaceNearby.pale)
        let town = try #require(try Halves(west: CoverClass.water, east: 50, region: mojave).ground(m.box, columns: 300, rows: 300))
        #expect(PlaceNearby(town, m).setting == Setting(.forest))
    }

    @Test("no tree stands above the woods in any place, chosen or not")
    func woods() throws {
        // West low and wooded, east high and bare; the streets' woods lie over both.
        let m = try model { x in Float(x < 0.5 ? 500 : 500 + 1_500 * (x - 0.5)) }
        let cover = try LandCover(model: m, streets: PMTiles(file: mapPack.appendingPathComponent("streets.pmtiles")), trails: nil,
                                  ground: Halves(west: CoverClass.trees, east: CoverClass.bare, region: sierra))
        for place in Place.allCases {
            let all = try Standing.all(m, cover, Setting(place)), tall = all.filter { $0.shape != .boulder && $0.shape != .tuft }
            // The masks' edges are a few pixels soft.
            #expect(!tall.isEmpty && !tall.contains { $0.x > m.reach.x * 0.03 }, "\(place)")
            #expect(all.contains { $0.x > m.reach.x * 0.1 && $0.shape == .boulder }, "\(place)")
        }
    }

    @Test("saguaros stand in the Sonoran desert and nowhere else, whatever was chosen")
    func saguaro() throws {
        let m = try model(rolling)
        for (region, wanted) in [(sonoran, true), (mojave, false), (chaparral, false)] {
            let cover = try LandCover(model: m, streets: nil, trails: nil, ground: Halves(west: CoverClass.scrub, east: CoverClass.scrub, region: region))
            for place in Place.allCases {
                let columns = try Standing.all(m, cover, Setting(place)).filter { $0.shape == .column }
                #expect(columns.isEmpty != wanted, "\(place) in \(region.name)")
            }
        }
    }

    @Test("no place brings snow, ice or water of its own")
    func nothingAdded() throws {
        for place in Place.allCases { #expect(place.scenery.snow == 0) }
        let m = try model(rolling), cover = try LandCover(model: m, streets: nil, trails: nil, ground: Halves(west: CoverClass.grass, east: CoverClass.trees, region: chaparral))
        #expect(!cover.water.values.contains { $0 > 0 } && !cover.snow.values.contains { $0 > 0 })
    }

    @Test("snow that was seen is drawn, and nothing stands on it")
    func snow() throws {
        let m = try model(rolling), cover = try LandCover(model: m, streets: nil, trails: nil, ground: Halves(west: CoverClass.snow, east: CoverClass.trees, region: sierra))
        #expect(cover.snow.values.contains(255))
        let on = try Standing.all(m, cover, Setting(.forest)).filter { $0.x < -m.reach.x * 0.03 }
        #expect(on.isEmpty)
    }

    @Test("bare ground in dry country is sand where it is smooth and rock beside a cliff")
    func sand() throws {
        let flat = try model(rolling), wall = try model { x in x < 0.5 ? 400 : 1_400 }, bare = Halves(west: CoverClass.bare, east: CoverClass.bare, region: mojave)
        let dunes = try LandCover(model: flat, streets: nil, trails: nil, ground: bare), cliff = try LandCover(model: wall, streets: nil, trails: nil, ground: bare)
        #expect(dunes.sand.values.allSatisfy { $0 == 255 } && !dunes.bare.values.contains { $0 > 0 })
        let middle = cliff.columns / 2 + cliff.rows / 2 * cliff.columns
        #expect(cliff.sand.values[middle] == 0 && cliff.bare.values[middle] == 255)
        // Bare ground elsewhere is scree, however flat.
        let high = try LandCover(model: flat, streets: nil, trails: nil, ground: Halves(west: CoverClass.bare, east: CoverClass.bare, region: sierra))
        #expect(!high.sand.values.contains { $0 > 0 })
    }

    @Test("the sea is level, and land below it is not raised")
    func sea() throws {
        let b = try model(rolling).box
        var heights = [Float](repeating: 0, count: b.columns * b.rows)
        (heights[0], heights[1], heights[2], heights[3]) = (-1.5, -80, 0.4, .nan)
        let level = TerrainGrid(box: b, heights: heights).withLevelSea.heights
        #expect(level[0] == 0 && level[1] == -80 && level[2] == 0.4 && level[3].isNaN)
    }

    @Test("every shape together keeps to one limit, and has a colour and a size")
    func limit() throws {
        let m = try model(rolling), cover = try LandCover(model: m, streets: nil, trails: nil, ground: Halves(west: CoverClass.scrub, east: CoverClass.trees, region: sonoran))
        let line = try #require(SceneLine(m, hideEnds: true)), look = SceneLook.of(.standard, dark: false)
        for most in [40, 1_000, SceneDressing.livePlants] {
            let p = SceneGround.plants(m, cover, look, clear: SceneClearing(cover, line: line, names: []), most: most)
            #expect(p.count <= most * 8 && p.count % 8 == 0 && !p.isEmpty)
            for i in stride(from: 0, to: p.count, by: 8) {
                let size = p[i + 3], colour = Int(p[i + 5]), shape = PlantShape(rawValue: Int(p[i + 7]))
                try #require(size > 0 && colour >= 0 && colour < 8 && shape != nil)
            }
        }
    }
}

@Suite("Ground file")
struct GroundPackTests {
    private var file: PMTiles { get throws { try PMTiles(file: mapPack.appendingPathComponent("ground.pmtiles")) } }

    @Test("both pictures are read, and the regions by their number")
    func read() throws {
        // WebP is Apple's to decode, so every tile is one made-up colour here.
        var tiles = 0
        let pack = try GroundPack(file) { _ in
            tiles += 1
            var p = [UInt8](repeating: 0, count: 512 * 512 * 4)
            for i in stride(from: 0, to: p.count, by: 4) { (p[i], p[i + 1], p[i + 2]) = (30, 1, 7) }
            return TilePixels(side: 512, rgba: p)
        }
        let g = try #require(try pack.ground(model(rolling).box, columns: 64, rows: 48))
        #expect(tiles >= 2 && g.classes.allSatisfy { $0 == 30 } && g.regions.allSatisfy { $0 == 1 })
        #expect(Array(g.tint.prefix(3)) == [30, 1, 7] && g.region(0) != nil)
    }

    @Test("a damaged picture is an error, an empty one is nothing known, and another map's file is refused")
    func damaged() throws {
        let b = try model(rolling).box
        let small = try GroundPack(file) { _ in TilePixels(side: 2, rgba: [UInt8](repeating: 0, count: 16)) }
        #expect(throws: (any Error).self) { try small.ground(b, columns: 8, rows: 8) }
        let blank = try GroundPack(file) { _ in TilePixels(side: 512, rgba: [UInt8](repeating: 0, count: 512 * 512 * 4)) }
        let none = try blank.ground(b, columns: 8, rows: 8) == nil
        #expect(none)
        let trails = try PMTiles(file: mapPack.appendingPathComponent("trails.pmtiles"))
        #expect(throws: (any Error).self) { try GroundPack(trails) { _ in throw CancellationError() } }
    }
}
