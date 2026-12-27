// The 3D view of a run, against the real piece of map the UI tests use
// (Mount Tamalpais). Its elevation tiles are WebP, which only Apple's systems
// decode here, so the tests of real heights run on a Mac; on Linux they run
// when TERRAIN_RGBA names a folder of the tiles already unpacked.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let mapPack = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../UITests/MapPack").standardizedFileURL

#if canImport(ImageIO)
private let decodesTiles = true
private func pixels(_ tile: Data) throws -> TilePixels { try TerrainImage.pixels(tile) }
#else
private let unpacked = ProcessInfo.processInfo.environment["TERRAIN_RGBA"]
private let decodesTiles = unpacked != nil
private func pixels(_ tile: Data) throws -> TilePixels {
    let name = "\(tile.count)-\(tile.reduce(0) { $0 + Int($1) })"
    return TilePixels(side: 512, rgba: [UInt8](try Data(contentsOf: URL(fileURLWithPath: unpacked!).appendingPathComponent(name))))
}
#endif

private func demoRoute() throws -> RouteDrawing {
    try #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: FixtureReads.demoKm, trimRadiusM: 200)))
}

private func box(_ route: RouteDrawing) throws -> TerrainBox {
    let (sw, ne) = route.corners
    return try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
}

/// Made-up ground: `height` gets how far east and south a corner is, 0 to 1.
private func madeUp(_ box: TerrainBox, _ height: (Double, Double) -> Float) -> TerrainGrid {
    var heights: [Float] = []
    for r in 0..<box.rows {
        for c in 0..<box.columns { heights.append(height(Double(c) / Double(box.columns - 1), Double(r) / Double(box.rows - 1))) }
    }
    return TerrainGrid(box: box, heights: heights)
}

private func model(_ height: (Double, Double) -> Float) throws -> TerrainModel {
    let route = try demoRoute(), box = try box(route)
    return try #require(TerrainModel(route: route, grid: madeUp(box, height), picture: box.picture()))
}

@Suite("Map pack files")
struct PMTilesTests {
    @Test("tiles are numbered along the curve the format names")
    func numbers() {
        #expect(PMTiles.id(z: 0, x: 0, y: 0) == 0)
        #expect([(0, 0), (0, 1), (1, 1), (1, 0)].map { PMTiles.id(z: 1, x: $0.0, y: $0.1) } == [1, 2, 3, 4])
        #expect(PMTiles.id(z: 12, x: 653, y: 1581) == 8_921_949)
        #expect(PMTiles.id(z: 12, x: 652, y: 1580) == 8_921_951)
        #expect(PMTiles.id(z: 1, x: 2, y: 0) == nil)
        // Every tile of a zoom has its own number, with none left out.
        let all = (0..<16).flatMap { x in (0..<16).compactMap { PMTiles.id(z: 4, x: x, y: $0) } }
        #expect(all.sorted() == Array(85..<341))
    }

    @Test("the real pack gives its tiles, and nil for one it does not hold")
    func real() throws {
        let pack = try PMTiles(file: mapPack.appendingPathComponent("terrain.pmtiles"))
        #expect(pack.maxZoom == 13)
        let tile = try #require(try pack.tile(z: 12, x: 652, y: 1580))
        #expect(tile.count == 148_956)
        #expect(String(decoding: tile.prefix(4), as: UTF8.self) == "RIFF")
        #expect(try pack.tile(z: 12, x: 700, y: 1580) == nil)
    }

    /// A pack of three tiles written here: two alike in one entry, one found
    /// through a second directory.
    @Test("a second directory and a run of tiles alike are followed")
    func leaves() throws {
        let root: [UInt8] = [2, 0, 5, 2, 0, 3, 5, 1, 1] // ids 0 and 5; the second is a directory
        let leaf: [UInt8] = [1, 5, 1, 4, 4]
        let file = Self.pack(root: root, leaf: leaf, tiles: Array("oneFOUR".utf8))
        let pack = try PMTiles { offset, length in Data(file.dropFirst(Int(offset)).prefix(length)) }
        #expect(try pack.tile(z: 0, x: 0, y: 0) == Data("one".utf8))
        #expect(try pack.tile(z: 1, x: 0, y: 0) == Data("one".utf8))
        #expect(try pack.tile(z: 1, x: 0, y: 1) == nil)
        #expect(try pack.tile(z: 2, x: 0, y: 0) == Data("FOUR".utf8))
        // The file ends early.
        let short = try PMTiles { offset, length in Data(file.dropLast(2).dropFirst(Int(offset)).prefix(length)) }
        #expect(throws: PMTiles.Failure.damaged) { try short.tile(z: 2, x: 0, y: 0) }
    }

    private static func pack(root: [UInt8], leaf: [UInt8], tiles: [UInt8]) -> [UInt8] {
        var head = Array("PMTiles".utf8) + [3]
        let leafAt = 127 + root.count, tilesAt = leafAt + leaf.count
        for n in [127, root.count, 0, 0, leafAt, leaf.count, tilesAt, tiles.count, 3, 2, 2] {
            head += (0..<8).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) }
        }
        head += [1, 1, 1, 1, 0, 2]
        head += [UInt8](repeating: 0, count: 127 - head.count)
        return head + root + leaf + tiles
    }

    @Test("something else is not taken for a pack")
    func notAPack() {
        #expect(throws: PMTiles.Failure.notPMTiles) { try PMTiles { _, length in Data(repeating: 7, count: length) } }
        #expect(throws: PMTiles.Failure.notPMTiles) { try PMTiles { _, _ in Data() } }
    }

    @Test("gzip is unpacked, whichever way it was packed")
    func gzip() throws {
        // Python's gzip: codes of its own, then the built-in ones.
        let own = try #require(Data(base64Encoded: "H4sIAAAAAAAC/+XT5yKQAQCFYSUJJSQpRClJKEloIElJ0pCEBpKUJClJ0UDSkCQliRaShiQpSWggTUlSktBAkpLmOd9t9Pw4V/AeEXFxaWnpvqBM6lpaenp6RmBKljY2dnZ2TuBKnj4+/v7+QRBKu6Oj4+LikiCFzmdl5ebmFkIJPa6srKmpaYBmav/1S1RUVBJkSVFVVUNDQwfG0Hhzcysrq1kwnxa5u3t5ea2FjbQ1PDwyMvIgHKWTaWkZGRlX4SbdKSsrLy9/CW/pQ2trR0fHX+hOveTllZSUBsNwGmVoaGJiMgVm0FxHRxcXl+WwmtZv3hwSErIL9tPhxMTk5ORzcJmuFxQUFxc/guf0ur6+qanpK/ykrhISMjIy/WAgDdXW1tfXHweTaJqtrb29/UJYSit9fQMCArbADtobExMfH38CztDF7Oy8vLzbcJ+eVlXV1ta+h8/0/c8fMTGxntCHBgwapKmpORLG0kQLC2tr6zmwgJZ4eHh7e6+DTbQ9IiIqKuoQHKPT6emZmZnX4Bbde/iwoqLiFbyjT21tnZ2dXaAH9VZQUFFRGQIjaLSxsZmZ2VSYSfOcnd3c3FbAGtoQHBwWFrYHDtCR48dTU1MvwBW6UVRUWlr6BF7Qm8bGlpaWb/CbuklJycnJ9Qc1Gqara2BgMAEm0/TZsx0cHBbDMlrl5xcYGLgNdtK+2NiEhIRTcJYu5eTk5+ffhQf0rLq6rq7uI3yhHyIi4kL/wgH6Kqsjf/YvHMDI1BL5s3/hAE6unsif/QsHCArdjfzZv3CApJTzyJ/9CwcoLHmM/Nm/cICG5nbkz/6FA0jKKiJ/9i8cQMfP18XTS+3/2X9p6PJVdAQAAA=="))
        var plain: [UInt8] = []
        for i in 0..<300 { plain += [UInt8](repeating: UInt8(i * 7 % 256), count: i % 5 + 1) }
        plain += Array(String(repeating: "trail ", count: 40).utf8)
        #expect(try Inflate.gunzip(own) == plain)
        let builtIn = try #require(Data(base64Encoded: "H4sIAAAAAAAC/yspSszMUShBJwGswthRFwAAAA=="))
        #expect(String(decoding: try Inflate.gunzip(builtIn), as: UTF8.self) == "trail trail trail trail")
        // Cut short, it is an error and not half an answer.
        #expect(throws: PMTiles.Failure.damaged) { try Inflate.gunzip(own.prefix(400)) }
    }
}

@Suite("Terrain heights")
struct TerrainGridTests {
    @Test("the box holds the run with room around it, in square cells")
    func boxes() throws {
        let box = try box(demoRoute())
        #expect(box.columns == 243 && box.rows == 256)
        #expect(abs(box.cell * box.metres - 19.58) < 0.01)
        // A short run still gets 1.5 km of ground.
        let short = try #require(TerrainBox(south: 37.9, west: -122.6, north: 37.901, east: -122.599))
        #expect(Double(short.columns - 1) * short.cell * short.metres >= 1_499)
        #expect(Double(short.rows - 1) * short.cell * short.metres >= 1_499)
        // One along a line gets a broad piece, and a very long one stays small in corners.
        let long = try #require(TerrainBox(south: 37.0, west: -122.6, north: 38.0, east: -122.6))
        #expect(long.rows == 256 && long.columns >= 153)
        #expect(TerrainBox(south: 1, west: 5, north: 0, east: 6) == nil)
    }

    @Test("the picture of the map covers the box exactly across, and no less down")
    func picture() throws {
        for (south, west, north, east) in [(37.9, -122.63, 37.94, -122.58), (37.9, -122.6, 37.901, -122.599), (37.0, -122.9, 38.0, -122.6)] {
            let box = try #require(TerrainBox(south: south, west: west, north: north, east: east))
            let p = box.picture(), world = 512 * pow(2, p.zoom)
            #expect(abs(box.width * world - Double(p.width)) < 1e-6)
            #expect(Double(p.height) >= box.height * world - 1e-3 && Double(p.height) < box.height * world + 1)
            #expect(Double(max(p.width, p.height)) * p.scale < 3_073)
        }
    }

    /// A flat pack whose tiles say their own height, and one tile missing.
    @Test("heights run on across tiles, and a missing tile is a gap, never a spike")
    func seams() throws {
        let box = try box(demoRoute())
        // Zoom 12 is all the pack has; a tile's bytes name its column.
        let ids = [652, 653].flatMap { x in [1580, 1581].map { (x, $0) } }.filter { $0 != (653, 1581) }
        let pack = try Self.pack(ids)
        let grid = try TerrainGrid.load(box, from: pack) { tile in
            // Height grows by one metre a pixel eastward, across both tiles.
            let base = tile[tile.startIndex] == 0 ? 0 : 512
            var rgba = [UInt8](repeating: 0, count: 512 * 512 * 4)
            for i in 0..<(512 * 512) {
                let h = 32_768 + base + i % 512
                rgba[i * 4] = UInt8(h >> 8)
                rgba[i * 4 + 1] = UInt8(h & 255)
            }
            return TilePixels(side: 512, rgba: rgba)
        }
        let pixel = box.cell * 4096 * 512
        var gaps = 0
        for row in 0..<box.rows {
            for column in 0..<box.columns {
                guard let h = grid.height(column: column, row: row) else {
                    gaps += 1
                    continue
                }
                // The exact plane everywhere, the seam included.
                let expected = (box.west + box.cell * Double(column)) * 4096 * 512 - 0.5 - 652 * 512
                #expect(abs(Double(h) - expected) < 0.6, "at \(column), \(row)")
            }
        }
        #expect(pixel > 1 && gaps > 1_000)
        let route = try demoRoute()
        let model = try #require(TerrainModel(route: route, grid: grid, picture: box.picture()))
        #expect(!model.ground.positions.contains { $0.isNaN } && !model.ground.normals.contains { $0.isNaN })
        #expect(model.ground.triangles.count / 6 < (box.columns - 1) * (box.rows - 1) - gaps / 2)
    }

    private static func pack(_ tiles: [(Int, Int)]) throws -> PMTiles {
        let entries = tiles.map { (id: PMTiles.id(z: 12, x: $0.0, y: $0.1)!, first: UInt8($0.0 - 652)) }.sorted { $0.id < $1.id }
        func varint(_ n: UInt64) -> [UInt8] { n < 128 ? [UInt8(n)] : [UInt8(n & 127) | 128] + varint(n >> 7) }
        var root = varint(UInt64(entries.count)), last: UInt64 = 0
        for e in entries {
            root += varint(e.id - last)
            last = e.id
        }
        root += entries.map { _ in 1 } + entries.map { _ in 1 } + [1] + entries.dropFirst().map { _ in 0 }
        var head = Array("PMTiles".utf8) + [3]
        for n in [127, root.count, 0, 0, 0, 0, 127 + root.count, entries.count, 0, 0, 0] { head += (0..<8).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
        head += [1, 1, 1, 4, 12, 12]
        head += [UInt8](repeating: 0, count: 127 - head.count)
        let file = head + root + entries.map(\.first)
        return try PMTiles { offset, length in Data(file.dropFirst(Int(offset)).prefix(length)) }
    }

    @Test("a marker for no data is not a height")
    func noData() {
        #expect(TerrainGrid.metres(0, 0, 0).isNaN)
        #expect(TerrainGrid.metres(255, 255, 255).isNaN)
        #expect(TerrainGrid.metres(131, 16, 128) == 784.5)
    }

    /// GDAL 3.8.4 read the same tiles as one raster in EPSG:3857 and sampled it,
    /// bilinear, at the corners worked out from the box's written rules.
    @Test("real heights agree with GDAL, and the East Peak is 784 m", .enabled(if: decodesTiles))
    func heights() throws {
        let box = try box(demoRoute())
        let grid = try TerrainGrid.load(box, from: PMTiles(file: mapPack.appendingPathComponent("terrain.pmtiles")), decode: pixels)
        let truth: [(Int, Int, Float)] = [
            (0, 0, 250.06), (20, 200, 414.64), (60, 60, 590.78), (100, 140, 526.27), (121, 128, 486.91),
            (150, 90, 680.92), (180, 170, 235.59), (200, 110, 463.47), (242, 255, 48.59), (210, 40, 598.43),
        ]
        for (column, row, metres) in truth {
            let h = try #require(grid.height(column: column, row: row))
            #expect(abs(h - metres) < 0.1, "at \(column), \(row): \(h)")
        }
        #expect(!grid.heights.contains { $0.isNaN })
        // The grid's corners fall beside the very top, never above it.
        let top = try #require(grid.heights.max())
        #expect(top > 770 && top < 786)
        let model = try #require(TerrainModel(route: demoRoute(), grid: grid, peaks: Peak.inside(box, streets: PMTiles(file: mapPack.appendingPathComponent("streets.pmtiles"))), picture: box.picture()))
        let peak = try #require(model.labels.first { $0.kind == .summit })
        #expect(peak.text == "Mount Tamalpais East Peak\n784 m")
        #expect(abs(model.metres(peak.at.y) - 784) < 15)
    }

    @Test("a short run is read from the finer tiles, few of them", .enabled(if: decodesTiles))
    func shortRun() throws {
        let box = try #require(TerrainBox(south: 37.9285, west: -122.5785, north: 37.9300, east: -122.5770))
        var tiles = 0
        let grid = try TerrainGrid.load(box, from: PMTiles(file: mapPack.appendingPathComponent("terrain.pmtiles"))) { tile in
            tiles += 1
            return try pixels(tile)
        }
        // Zoom 13 is 7.5 m a pixel here, zoom 12 is 15 m.
        #expect(box.cell * box.metres < 8.01 && box.columns <= 256 && box.rows <= 256)
        #expect((1...4).contains(tiles))
        #expect(!grid.heights.contains { $0.isNaN })
        #expect((776...787).contains(try #require(grid.heights.max())))
    }
}

@Suite("Terrain names and style")
struct TerrainMapTests {
    @Test("the highest named peaks, none crowding another")
    func peaks() throws {
        let box = try box(demoRoute())
        let peaks = try Peak.inside(box, streets: PMTiles(file: mapPack.appendingPathComponent("streets.pmtiles")))
        #expect(peaks.map(\.name).starts(with: ["Mount Tamalpais East Peak", "Mount Tamalpais West Peak"]))
        #expect(peaks[0].elevationM == 784)
        #expect(peaks.count <= Peak.most)
    }

    @Test("the trails the run followed, longest first")
    func trails() throws {
        let route = try demoRoute()
        let trails = try FollowedTrail.along(route, in: box(route), trails: PMTiles(file: mapPack.appendingPathComponent("trails.pmtiles")))
        #expect(trails.map(\.name).contains("Bootjack Trail") && trails.map(\.name).contains("Matt Davis Trail"))
        #expect(trails.map(\.metres) == trails.map(\.metres).sorted(by: >))
        #expect(trails.allSatisfy { $0.metres >= 400 && $0.metres < 24_600 })
        #expect(Set(trails.map(\.name)).count == trails.count)
        // A pack without the names says so by having none.
        #expect(try FollowedTrail.along(route, in: box(route), trails: PMTiles(file: mapPack.appendingPathComponent("streets.pmtiles"))).isEmpty)
    }

    @Test("the draped style keeps the trails and drops words, shading and the run")
    func style() throws {
        for theme in ["light", "dark", "poster", "ink"] {
            let url = mapPack.appendingPathComponent("../../App/Map/topo-\(theme).json").standardizedFileURL
            let style = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let draped = TerrainStyle.draped(style)
            let layers = try #require(draped["layers"] as? [[String: Any]])
            let ids = layers.compactMap { $0["id"] as? String }
            #expect(Set(["background", "water", "contour", "trail-path", "trail-track"]).isSubset(of: ids))
            #expect(!layers.contains { ["symbol", "hillshade"].contains($0["type"] as? String) })
            #expect(!ids.contains { $0.hasPrefix("route") || $0 == "km" || $0 == "here" })
            let sources = try #require(draped["sources"] as? [String: Any])
            #expect(Set(sources.keys) == ["streets", "contours", "trails"])
            #expect(!layers.contains { $0["source-layer"] as? String == "roads" || $0["type"] as? String == "circle" }, "\(theme)")
            for line in ["route", "route-edge", "trail-path"] { #expect(TerrainStyle.lineColour(line, in: style) != nil, "\(theme) \(line)") }
            let fewer = TerrainStyle.draped(style, off: [.trails, .contours])["layers"] as? [[String: Any]] ?? []
            #expect(!fewer.contains { ["trail-path", "contour"].contains($0["id"] as? String) })
            #expect(fewer.contains { $0["id"] as? String == "trail-track" })
        }
        let old = TerrainStyle.draped(["sources": ["trails": ["type": "vector"]], "layers": [["id": "t", "type": "line", "source": "trails"]]], lacking: ["trails"])
        #expect((old["layers"] as? [[String: Any]])?.isEmpty == true)
        #expect(TerrainStyle.lineColour("a", in: ["layers": [["id": "a", "paint": ["line-color": "#ff8000"]]]]) == SIMD3(1, 128.0 / 255, 0))
        #expect(TerrainStyle.lineColour("a", in: ["layers": [["id": "a", "paint": ["line-color": ["get", "c"]]]]]) == nil)
    }
}

@Suite("Terrain model")
struct TerrainModelTests {
    static func corner(_ m: TerrainMesh, _ i: UInt32) -> SIMD3<Float> {
        SIMD3(m.positions[Int(i) * 3], m.positions[Int(i) * 3 + 1], m.positions[Int(i) * 3 + 2])
    }

    /// Every triangle faces the way its corners' normals do.
    static func facesOut(_ m: TerrainMesh) -> Bool {
        stride(from: 0, to: m.triangles.count, by: 3).allSatisfy { i in
            let (a, b, c) = (corner(m, m.triangles[i]), corner(m, m.triangles[i + 1]), corner(m, m.triangles[i + 2]))
            let n = Int(m.triangles[i]) * 3
            let normal = SIMD3(m.normals[n], m.normals[n + 1], m.normals[n + 2])
            return (TerrainModel.cross(b - a, c - a) * normal).sum() > 0
        }
    }

    @Test("the block is closed, ten wide and faces outward")
    func block() throws {
        let m = try model { x, y in Float(300 + 200 * sin(x * 5) * cos(y * 4)) }
        #expect(m.ground.count == 243 * 256 && m.ground.triangles.count == 242 * 255 * 6)
        #expect(m.ground.positions.count == m.ground.normals.count && m.ground.texture.count == m.ground.count * 2)
        #expect(m.sides.triangles.count == (242 + 255) * 2 * 6)
        #expect(Self.facesOut(m.ground) && Self.facesOut(m.sides))
        #expect(abs(m.reach.z - 5) < 1e-4 && m.reach.x < 5)
        #expect(m.ground.triangles.max()! < UInt32(m.ground.count))
        // The picture's corners are the block's corners.
        #expect(abs(m.ground.texture[0]) < 1e-4 && abs(m.ground.texture[1]) < 1e-3)
        #expect(abs(m.ground.texture[m.ground.texture.count - 2] - 1) < 1e-4)
    }

    @Test("the line lies on the drawn ground everywhere")
    func line() throws {
        let m = try model { x, y in Float(300 + 200 * sin(x * 40) * cos(y * 30)) }
        #expect(m.line.count == 1 && m.line[0].count > 1_000)
        for p in m.line[0] { #expect(abs((m.height(x: p.x, z: p.z) ?? -9) - p.y) < 1e-3) }
        for (a, b) in zip(m.line[0], m.line[0].dropFirst()) { #expect(TerrainModel.flat(a, b) < 10.0 / 255 * 0.5) }
        let tube = TerrainModel.tube(m.line, radius: 0.05, rise: 0.05)
        #expect(tube.count == m.line[0].count * 8 + 2 && !tube.positions.contains { $0.isNaN })
        let straight = try #require(TerrainBox(south: 37.9, west: -122.61, north: 37.9, east: -122.59))
        let along = try #require(RouteDrawing(ActivityRoute(segments: [ActivityDetailTests.encode([(37.9, -122.61), (37.9, -122.59)])], kmMarkers: [], trimRadiusM: 200)))
        let flat = try #require(TerrainModel(route: along, grid: madeUp(straight) { _, _ in 5 }, picture: straight.picture()))
        #expect(Self.facesOut(TerrainModel.tube(flat.line, radius: 0.05, rise: 0.05)))
    }

    @Test("the bands lie on the same ground as the line, and are none when unknown")
    func bands() throws {
        #expect(try model { _, _ in 1 }.bands.isEmpty)
        var route = try demoRoute()
        let line = route.lines[0], half = line.count / 2
        route.grades = RouteGrades(lines: [GradeLine(band: .up, line: Array(line[...half])), GradeLine(band: .down, line: Array(line[half...]))], notes: [])
        let box = try box(route)
        let m = try #require(TerrainModel(route: route, grid: madeUp(box) { x, _ in Float(x * 700) }, picture: box.picture()))
        #expect(m.bands.map(\.band) == [.down, .up])
        for p in m.bands.flatMap(\.line).flatMap({ $0 }) { #expect(abs((m.height(x: p.x, z: p.z) ?? -9) - p.y) < 1e-3) }
        #expect(m.bands[1].line[0].first == m.line[0].first)
    }

    @Test("a gap in the ground breaks the line and gets walls of its own")
    func gap() throws {
        let whole = try model { _, _ in 100 }
        let m = try model { x, _ in x > 0.45 && x < 0.5 ? .nan : 100 }
        #expect(m.line.count > 1)
        #expect(m.sides.triangles.count > whole.sides.triangles.count)
        #expect(m.height(x: -0.2, z: 0) == nil)
        let route = try demoRoute(), box = try box(route)
        #expect(TerrainModel(route: route, grid: madeUp(box) { _, _ in .nan }, picture: box.picture()) == nil)
    }

    @Test("start, finish, kilometres and north are named, most important first")
    func labels() throws {
        let m = try model { _, _ in 100 }
        #expect(m.labels.prefix(3).map(\.text) == ["Start", "Finish", "N"])
        #expect(m.labels.filter { $0.kind == .kilometre }.map(\.text) == ["5", "10", "15", "20"])
        #expect(TerrainText.scale.contains("\(TerrainModel.exaggeration)"))
    }

    @Test("heights are drawn 1.3 times as tall as the ground is wide")
    func scale() throws {
        let m = try model { x, _ in Float(x * 1_000) }
        let box = try box(demoRoute())
        let unitsPerMetre = 10 / (Double(box.rows - 1) * box.cell * box.metres)
        #expect(abs(Double(m.ground.positions[242 * 3 + 1]) - 1_000 * unitsPerMetre * 1.3) < 1e-3)
        #expect(abs(m.metres(m.ground.positions[242 * 3 + 1]) - 1_000) < 0.1)
    }
}

@Suite("Terrain camera")
struct TerrainCameraTests {
    private let width: Float = 393, height: Float = 640

    @Test("the first view holds the whole run, from the south and from above")
    func opening() throws {
        let m = try model { x, y in Float(800 * (1 - y) * x) }
        for (w, h) in [(width, height), (Float(800), Float(400))] {
            let c = TerrainCamera.opening(m, width: w, height: h)
            for p in m.line[0] {
                let at = try #require(c.screen(p, width: w, height: h))
                #expect(at.x > 0 && at.x < w && at.y > 0 && at.y < h)
            }
            #expect(c.position.z > 0 && c.tilt > 0.6 && c.tilt < 1.1)
        }
    }

    @Test("a point to the right is on the right, a higher one is higher")
    func screen() {
        let c = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 0.6, distance: 20)
        let middle = c.screen(SIMD3(0, 0, 0), width: 400, height: 600)!
        #expect(abs(middle.x - 200) < 1e-3 && abs(middle.y - 300) < 1e-3 && abs(middle.depth - 20) < 1e-3)
        #expect(c.screen(SIMD3(1, 0, 0), width: 400, height: 600)!.x > 200)
        #expect(c.screen(SIMD3(0, 1, 0), width: 400, height: 600)!.y < 300)
        #expect(c.screen(SIMD3(0, 0, -3), width: 400, height: 600)!.depth > 20)
        #expect(c.screen(SIMD3(0, 20, 40), width: 400, height: 600) == nil)
        // From the east, north is on the right.
        let east = TerrainCamera(target: SIMD3(0, 0, 0), turn: .pi / 2, tilt: 0.6, distance: 20)
        #expect(east.position.x > 0 && east.screen(SIMD3(0, 0, -1), width: 400, height: 600)!.x > 200)
    }

    @Test("no drag, pinch or slide takes it under the ground or away from the block")
    func limits() throws {
        let m = try model { x, y in Float(500 * sin(x * 9) * sin(y * 9)) }
        var c = TerrainCamera.opening(m, width: width, height: height)
        for i in 0..<400 {
            c.drag(x: Float(i % 7) * 20 - 40, y: Float(i % 5) * 60 - 160)
            c.pinch(i % 3 == 0 ? 0.6 : 1.5, farthest: 40)
            c.slide(x: Float(i % 11) * 30 - 150, y: Float(i % 13) * 20 - 100, height: height, over: m)
            let shown = c.above(m)
            #expect(shown.tilt <= 1.54 && shown.tilt > 0.2 && shown.distance >= 1.2 && shown.distance <= 40)
            #expect(abs(shown.target.x) <= 5 && abs(shown.target.z) <= 5)
            if let ground = m.height(x: shown.position.x, z: shown.position.z) { #expect(shown.position.y > ground) }
        }
    }

    @Test("the ground follows the fingers")
    func slide() throws {
        let m = try model { _, _ in 10 }
        var c = TerrainCamera(target: SIMD3(0, 0, 0), turn: 1, tilt: 1.2, distance: 10)
        c.slide(x: 40, y: 30, height: height, over: m)
        let at = try #require(c.screen(SIMD3(0, 0, 0), width: width, height: height))
        #expect(abs(at.x - width / 2 - 40) < 3 && abs(at.y - height / 2 - 30) < 5)
    }

    @Test("the line keeps its width on the screen, near and far")
    func thickness() {
        for distance in stride(from: Float(1.2), to: 60, by: 0.7) {
            let c = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 1, distance: distance)
            let points = c.lineRadius * 2 / TerrainCamera.pointSize(at: distance, height: height)
            #expect(points > 5 && points < 7)
        }
    }

    @Test("moving between views takes the short way round and ends exactly there")
    func toward() {
        let a = TerrainCamera(target: SIMD3(0, 0, 0), turn: 3, tilt: 0.5, distance: 10)
        let b = TerrainCamera(target: SIMD3(1, 0, 0), turn: -3, tilt: 1, distance: 20)
        #expect(a.toward(b, 0) == a)
        #expect(a.toward(b, 0.5).turn > 3)
        let end = a.toward(b, 1)
        #expect(abs(end.position.x - b.position.x) < 1e-3 && abs(end.position.z - b.position.z) < 1e-3 && end.distance == 20)
    }

    @Test("labels give way to more important ones, and one behind a hill is marked")
    func layout() throws {
        // A ridge from west to east across the middle.
        let m = try model { _, y in abs(y - 0.5) < 0.1 ? 1_500 : 0 }
        let c = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 0.3, distance: 20)
        let labels = [
            TerrainLabel(kind: .end, text: "Start", at: SIMD3(0, 0, 3)),
            TerrainLabel(kind: .kilometre, text: "1", at: SIMD3(0.05, 0, 3)),
            TerrainLabel(kind: .kilometre, text: "2", at: SIMD3(1, 0, -2)),
            TerrainLabel(kind: .kilometre, text: "3", at: SIMD3(400, 0, 0)),
        ]
        let shown = TerrainLabels.layout(labels, sizes: labels.map { _ in (24, 20) }, camera: c, model: m, width: width, height: height)
        #expect(shown[0]?.hidden == false)
        #expect(shown[1] == nil)
        #expect(shown[2]?.hidden == true)
        #expect(shown[3] == nil)
    }
}
