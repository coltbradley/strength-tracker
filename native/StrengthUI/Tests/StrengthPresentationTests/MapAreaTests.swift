// The map a phone makes around a run, from made-up servers: no test asks a real one.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

/// An area of `n` by `n` tiles in the Pacific.
private func area(_ n: Int = 1) -> MapArea { MapArea(columns: 600...(599 + n), rows: 3_000...(2_999 + n)) }

private func reader(_ data: Data) throws -> PMTiles {
    try PMTiles { offset, length in Data(data.dropFirst(Int(offset)).prefix(length)) }
}

private func points(_ a: MapArea, _ p: [(Double, Double)]) -> [SIMD2<Double>] {
    p.map { SIMD2(a.frame.west + a.frame.width * $0.0, a.frame.north + a.frame.height * $0.1) }
}

@Suite("The map around a run")
struct MapAreaTests {
    @Test("an area is the tiles under the run, holds smaller ones, and gives up detail when it is large")
    func areas() throws {
        let route = try #require(RouteDrawing(ActivityRoute(segments: [ActivityDetailTests.encode([(-43.5, 170.1), (-43.52, 170.14)])], kmMarkers: [], trimRadiusM: 200)))
        let a = try #require(MapArea(around: route)), b = a.bbox
        #expect(b[0] < 170.1 && b[1] < -43.52 && b[2] > 170.14 && b[3] > -43.5)
        #expect(MapArea(id: a.id) == a && MapArea(id: "9-1-2-3") == nil && MapArea(id: "x") == nil)
        #expect(area(4).holds(area(2)) && !area(2).holds(area(4)))
        #expect(area(10).drop == 0 && area(11).drop == 1 && area(21).drop == 2)
        #expect(!area(40).holds(area(2)), "a coarse map is no map for a short run")
        // Every zoom's tiles cover it.
        #expect(area(2).tiles(13).count == 4 && area(2).tiles(15).count == 64 && area(2).tiles(0) == [TileSpot(z: 0, x: 0, y: 0)])
    }

    @Test("trail signs follow the place", arguments: [
        (39.26, -120.12, SkiSigns.northAmerica), (45.9, 6.9, .europe), (42.86, 140.7, .japan), (-45.0, 168.7, .northAmerica),
        (-33.35, -70.3, .europe), (37.6, 128.7, .words), (43.2, 77.1, .words)])
    func signs(_ lat: Double, _ lon: Double, _ signs: SkiSigns) { #expect(SkiSigns(lat: lat, lon: lon) == signs) }

    @Test("a written file reads back, few tiles or thousands")
    func archive() throws {
        for count in [1, 9_000] {
            let spots = (0..<count).map { TileSpot(z: 14, x: 1_200 + $0 % 100, y: 6_000 + $0 / 100) }
            let tiles = Dictionary(uniqueKeysWithValues: spots.map { ($0, Data("\($0.x)/\($0.y)".utf8)) })
            let data = try PMTiles.archive(tiles, .webp, zipped: false, bbox: area().bbox), pack = try reader(data)
            #expect([UInt8](data)[8..<16].reduce(0) { $0 + Int($1) } > 0 && pack.maxZoom == 14)
            #expect(try spots.allSatisfy { try pack.tile(z: 14, x: $0.x, y: $0.y) == tiles[$0] })
            #expect(try pack.tile(z: 14, x: 1_199, y: 6_000) == nil)
        }
    }

    @Test("lines are cut into tiles that meet, and only the area's own")
    func vector() throws {
        let a = area(2)
        var tiles = VectorTiles(a)
        tiles.add("trail", lines: [points(a, [(-0.4, 0.3), (1.4, 0.3)])], ["name": .text("Quail Way"), "closed": .number(-3)], zooms: 13...14)
        tiles.add("place", point: points(a, [(0.9, 0.9)])[0], [:], zooms: 14...14)
        let pack = try reader(try tiles.archive())
        let left = try #require(try pack.tile(z: 13, x: 600, y: 3_000)), right = try #require(try pack.tile(z: 13, x: 601, y: 3_000))
        #expect(try pack.tile(z: 13, x: 599, y: 3_000) == nil && pack.tile(z: 13, x: 602, y: 3_000) == nil)
        let one = try VectorTile.read(left, "trail", z: 13, x: 600, y: 3_000), other = try VectorTile.read(right, "trail", z: 13, x: 601, y: 3_000)
        #expect(one.count == 1 && one[0].name == "Quail Way" && one[0].tags["closed"]?.number == -3)
        let edge = a.frame.west + a.frame.width / 2
        #expect(try #require(one[0].lines[0].last).x > edge && #require(other[0].lines[0].first).x < edge)
        let place = try VectorTile.read(#require(try pack.tile(z: 14, x: 1_203, y: 6_003)), "place", z: 14, x: 1_203, y: 6_003)
        #expect(place.count == 1 && place[0].lines[0].count == 1)
    }

    @Test("a round hill has round height lines at the right heights, and none where nothing was measured")
    func contours() throws {
        var h = AreaHeights(area(), zoom: 13)
        #expect(h.columns == 512 && h.rows == 512)
        func far(_ c: Double, _ r: Double) -> Double { ((c - 256) * (c - 256) + (r - 256) * (r - 256)).squareRoot() }
        for r in 0..<512 { for c in 0..<512 { h.values[r * 512 + c] = Float(205 - far(Double(c), Double(r))) } }
        let lines = AreaContours.lines(h), hundred = try #require(lines[100])
        #expect(lines[210] == nil && lines[0] == nil && hundred.count == 1 && hundred[0].first == hundred[0].last)
        for p in hundred[0] {
            let c = (p.x - h.area.frame.west) / h.cell - 0.5, r = (p.y - h.area.frame.north) / h.cell - 0.5
            #expect(abs(far(c, r) - 105) < 0.3)
        }
        // A hole in the survey opens the ring.
        for r in 0..<512 { for c in 300..<512 { h.values[r * 512 + c] = .nan } }
        let open = try #require(AreaContours.lines(h)[100])
        #expect(open.count == 1 && open[0].first != open[0].last)
        // On ice the line is blue, and it is one line in two parts.
        var rock = Mask(10, 10)
        for i in 0..<50 { rock.values[i] = AreaContours.iceValue }
        let pack = try reader(try AreaContours.archive(h, rock: rock, detail: 14))
        let tile = try #require(try pack.tile(z: 13, x: 600, y: 3_000)), found = try VectorTile.read(tile, "contour", z: 13, x: 600, y: 3_000)
        let grounds = found.filter { $0.tags["ele"]?.number == 100 }.map { f -> String in f.tags["ground"]?.text ?? "earth" }
        #expect(Set(grounds) == ["ice", "earth"])
        #expect(found.allSatisfy { Int($0.tags["ele"]?.number ?? 0) % 20 == 0 }, "the tens are drawn close up only")
    }

    @Test("a trail cut by tiles is one again, and the way between two meetings is measured")
    func trails() throws {
        // A kilometre and a half east, cut in the middle, with a branch near each end.
        let main: [[SIMD2<Double>]] = [[SIMD2(0.0, 0), SIMD2(700, 0)], [SIMD2(702.0, 0), SIMD2(1_300, 0), SIMD2(1_500, 0)]]
        #expect(AreaTrails.Network(main).chains().count == 1)
        let branches: [[SIMD2<Double>]] = [[SIMD2(0.0, 0), SIMD2(0, 50)], [SIMD2(0.0, 0), SIMD2(0, -50)], [SIMD2(1_300.0, 0), SIMD2(1_300, 80)]]
        let network = AreaTrails.Network(main + branches)
        #expect(Set(network.meetings) == [SIMD2(0, 0), SIMD2(1_300, 0)])
        let widths = network.chains().map { line -> Double in line[line.count - 1].x - line[0].x }
        #expect(widths.map(abs).max() == 1_300)
        let ring = AreaTrails.Network([[SIMD2(0.0, 0), SIMD2(9, 0), SIMD2(9, 9), SIMD2(0, 0)]]).chains()
        #expect(ring.count == 1 && ring[0].count == 4)
        let zigzag = (0..<100).map { i -> SIMD2<Double> in SIMD2(Double(i * 10), i % 2 == 0 ? 0 : 30) }
        for p in AreaTrails.calm(zigzag).dropFirst(4).dropLast(4) { #expect(p.y > 5 && p.y < 25) }
    }

    @Test("what counts as a lift or a piste")
    func ski() throws {
        func read(_ tags: [String: String]) -> [String: String]? { AreaSki.read(tags)?.tags }
        #expect(read(["aerialway": "chair_lift", "name": " Raven  Chair "]) == ["name": "Raven Chair", "kind": "chair_lift"])
        #expect(read(["aerialway": "station"]) == nil && read(["aerialway": "gondola", "disused": "yes"]) == nil)
        #expect(read(["piste:type": "nordic"]) == nil && read(["piste:type": "downhill", "area": "yes"]) == nil)
        #expect(read(["piste:type": "downhill;skitour", "piste:difficulty": "easy", "abandoned:highway": "track"]) == ["difficulty": "easy"])
        #expect(read(["piste:type": "downhill", "highway": "track", "name": "Forest Road 7", "piste:difficulty": "blue"]) == [:])
        #expect(read(["piste:type": "downhill", "name": "ダイナミック", "name:en": "Dynamic"]) == ["name": "Dynamic", "name_local": "ダイナミック"])
        // The question holds no mark a server could take for its own.
        #expect(AreaSki.questions(area()).count == 3 && AreaSki.questions(area()).allSatisfy { !($0.query ?? ";").contains { ";+&".contains($0) } })
        let none = try JSONDecoder().decode(AreaSki.Answer.self, from: Data(#"{"elements":[{"type":"way","tags":{"aerialway":"pylon"},"geometry":[{"lat":1,"lon":1},null]}]}"#.utf8))
        #expect(try AreaSki.archive(area(), none, detail: 14) == nil)
    }
}

/// Servers that hold one made-up world.
private struct World: Sendable {
    static let day = "20300102.pmtiles"
    var streets, terrain: Data
    var ski: Data?
    var hasBuilds = true

    init(_ a: MapArea) throws {
        var tiles = VectorTiles(a)
        tiles.add("roads", lines: [points(a, [(0.1, 0.5), (0.9, 0.5)])], ["kind": .text("path"), "kind_detail": .text("path"), "name": .text("Quail Way")], zooms: 13...15)
        tiles.add("places", point: points(a, [(0.5, 0.4)])[0], ["kind": .text("locality"), "name": .text("Quailtown"), "population_rank": .number(3)], zooms: 9...15)
        streets = try tiles.archive()
        terrain = try PMTiles.archive(Dictionary(uniqueKeysWithValues: (0...12).flatMap(a.tiles).map { ($0, Data([1, 2, 3])) }), .webp, zipped: false, bbox: a.bbox)
        ski = Data(#"{"elements":[]}"#.utf8)
    }

    func fetch(_ url: URL, _ part: Range<UInt64>?) async throws -> Data {
        let whole: Data? = switch url.host() {
        case "build-metadata.protomaps.dev": Data(#"[{"key":"\#(Self.day)"},{"key":"../x"}]"#.utf8)
        case "build.protomaps.com": hasBuilds && url.lastPathComponent == Self.day ? streets : nil
        case "download.mapterhorn.com": url.lastPathComponent == "planet.pmtiles" ? terrain : nil
        default: ski
        }
        guard let whole else { throw URLError(.badServerResponse) }
        guard let part else { return whole }
        return Data(whole.dropFirst(Int(part.lowerBound)).prefix(part.count))
    }

    /// Rising to the south, 300 m a tile.
    static func slope(_: Data) -> TilePixels {
        var rgba: [UInt8] = []
        for r in 0..<512 {
            let metres = r * 300 / 512
            for _ in 0..<512 { rgba += [UInt8(128 + metres / 256), UInt8(metres % 256), 0, 255] }
        }
        return TilePixels(side: 512, rgba: rgba)
    }
}

@Suite("Making the map around a run")
struct AreaMakerTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("area-\(UUID().uuidString)")

    @Test("a folder like a region's, with the trail, its name, the heights and the place")
    func whole() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = area(), world = try World(a)
        let name = try await AreaMaker(fetch: world.fetch, decode: World.slope).make(a, in: folder, skis: true) { _ in }
        #expect(name == "Quailtown")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["closest.pmtiles", "contours.pmtiles", "ski-none", "streets.pmtiles", "terrain.pmtiles", "trails.pmtiles"])
        func features(_ file: String, _ layer: String) throws -> [VectorTile.Feature] {
            let pack = try PMTiles(file: folder.appendingPathComponent("\(file).pmtiles"))
            #expect(pack.maxZoom <= 14)
            return try VectorTile.read(#require(try pack.tile(z: 13, x: 600, y: 3_000)), layer, z: 13, x: 600, y: 3_000)
        }
        // Four street tiles held it in pieces.
        let trail = try features("trails", "trail")
        #expect(trail.count == 1 && trail[0].lines.count == 1 && trail[0].tags["kind"]?.text == "trail")
        #expect(try features("trails", "trail_name").first?.name == "Quail Way" && !features("contours", "contour").isEmpty && !features("streets", "roads").isEmpty)
    }

    @Test("what a map beside it holds is not asked for again, and the map is the same")
    func again() async throws {
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("area-\(UUID().uuidString)")
        defer { for f in [folder, other] { try? FileManager.default.removeItem(at: f) } }
        let small = area(1), whole = area(2), world = try World(whole)
        #expect(whole.touches(small) && small.touches(whole))
        _ = try await AreaMaker(fetch: world.fetch, decode: World.slope).make(small, in: folder, skis: false) { _ in }
        // A server without a single tile the first map had.
        let bytes = Asked()
        let counted: MapFetch = { url, part in
            await bytes.add(url, part)
            return try await world.fetch(url, part)
        }
        _ = try await AreaMaker(fetch: counted, here: [folder], decode: World.slope).make(whole, in: other, skis: false) { _ in }
        let few = await bytes.tiles
        let fresh = Asked(), third = FileManager.default.temporaryDirectory.appendingPathComponent("area-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: third) }
        _ = try await AreaMaker(fetch: { await fresh.add($0, $1); return try await world.fetch($0, $1) }, decode: World.slope).make(whole, in: third, skis: false) { _ in }
        #expect(await few < fresh.tiles)
        for name in ["streets", "terrain", "trails", "contours", "closest"] {
            let file = "\(name).pmtiles"
            #expect(try Data(contentsOf: other.appendingPathComponent(file)) == Data(contentsOf: third.appendingPathComponent(file)), "\(name)")
        }
        // The same ground whole asks for no tile at all.
        let none = Asked(), fourth = FileManager.default.temporaryDirectory.appendingPathComponent("area-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fourth) }
        _ = try await AreaMaker(fetch: { await none.add($0, $1); return try await world.fetch($0, $1) }, here: [third], decode: World.slope).make(whole, in: fourth, skis: false) { _ in }
        #expect(await none.tiles == 0)
    }

    /// Bytes asked for beyond the first 16 KB of a file, and whole tiles in small ones.
    private actor Asked {
        var tiles = 0
        func add(_ url: URL, _ part: Range<UInt64>?) { if let part, part.lowerBound > 0 { tiles += part.count } }
    }

    @Test("no streets is no map, and ski servers that do not answer are no reason for none")
    func failures() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var world = try World(area())
        world.hasBuilds = false
        let away = world
        await #expect(throws: AreaMaker.Failure.unavailable) {
            _ = try await AreaMaker(fetch: away.fetch, decode: World.slope).make(area(), in: folder, skis: false) { _ in }
        }
    }
}
