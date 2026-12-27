// Height lines, made on the phone from the area's own heights, in the layers
// scripts/map-pack/build.mjs writes for a whole region.

import Foundation

/// Heights of an area, evenly spaced; NaN where nobody measured.
struct AreaHeights {
    static let most = 2_048

    let area: MapArea
    let columns, rows: Int
    /// Side of a cell, with the world 1 wide.
    let cell: Double
    var values: [Float]

    init(_ area: MapArea, zoom: Int) {
        self.area = area
        let f = area.frame, pixel = 1 / Double(1 << zoom) / 512
        // Whole pixels to a cell, so that each is their plain mean.
        let each = max(1, (max(f.width, f.height) / pixel / Double(Self.most)).rounded(.up))
        cell = pixel * each
        columns = Int((f.width / cell).rounded())
        rows = Int((f.height / cell).rounded())
        values = [Float](repeating: .nan, count: columns * rows)
    }

    mutating func put(_ image: TilePixels, at spot: TileSpot) throws {
        guard image.side == 512, image.rgba.count == 512 * 512 * 4 else { throw TerrainGrid.Failure.damaged }
        let f = area.frame, pixel = spot.side / 512, each = Int((cell / pixel).rounded())
        let left = Int(((spot.west - f.west) / cell).rounded()), top = Int(((spot.north - f.north) / cell).rounded()), across = 512 / each
        image.rgba.withUnsafeBufferPointer { p in
            for r in 0..<across where (0..<rows).contains(top + r) {
                for c in 0..<across where (0..<columns).contains(left + c) {
                    var sum: Float = 0
                    for j in 0..<each {
                        for i in 0..<each {
                            let k = ((r * each + j) * 512 + c * each + i) * 4
                            sum += TerrainGrid.metres(p[k], p[k + 1], p[k + 2])
                        }
                    }
                    values[(top + r) * columns + left + c] = sum / Float(each * each)
                }
            }
        }
    }
}

enum AreaContours {
    static let step = 10
    static let index = 100

    /// Every line at every tenth metre above the sea, along cell middles, in
    /// `Mercator` units. A line ends at the area's edge and where heights are missing.
    static func lines(_ h: AreaHeights) -> [Int: [[SIMD2<Double>]]] {
        let columns = h.columns, rows = h.rows, f = h.area.frame
        // Where a line crosses: an edge of the grid, twice its cell and once more for the way down.
        var ends: [Int: [Int: (Int, Int)]] = [:]
        h.values.withUnsafeBufferPointer { v in
            for r in 0..<(rows - 1) {
                for c in 0..<(columns - 1) {
                    let at = r * columns + c
                    let a = v[at], b = v[at + 1], d = v[at + columns], e = v[at + columns + 1]
                    let low = min(a, b, d, e), high = max(a, b, d, e)
                    guard low == low, high == high, !(a + b + d + e).isNaN, high > 0 else { continue }
                    var level = max(1, Int((low / Float(step)).rounded(.down)) + 1)
                    while Float(level * step) <= high {
                        let z = Float(level * step), middle = (a + b + d + e) / 4
                        // Above or not at each corner, clockwise from the north-west.
                        let up = (a >= z ? 1 : 0) | (b >= z ? 2 : 0) | (e >= z ? 4 : 0) | (d >= z ? 8 : 0)
                        let north = at * 2, west = at * 2 + 1, south = (at + columns) * 2, east = (at + 1) * 2 + 1
                        func join(_ p: Int, _ q: Int) {
                            for (x, y) in [(p, q), (q, p)] {
                                if let old = ends[level]?[x] { ends[level]![x] = (old.0, y) } else { ends[level, default: [:]][x] = (y, -1) }
                            }
                        }
                        switch up {
                        case 1, 14: join(west, north)
                        case 2, 13: join(north, east)
                        case 3, 12: join(west, east)
                        case 4, 11: join(east, south)
                        case 6, 9: join(north, south)
                        case 7, 8: join(west, south)
                        case 5:
                            if middle >= z { join(north, east); join(west, south) } else { join(west, north); join(east, south) }
                        case 10:
                            if middle >= z { join(west, north); join(east, south) } else { join(north, east); join(west, south) }
                        default: break
                        }
                        level += 1
                    }
                }
            }
        }
        var out: [Int: [[SIMD2<Double>]]] = [:]
        for (level, next) in ends {
            let z = Float(level * step)
            func place(_ edge: Int) -> SIMD2<Double> {
                let at = edge / 2, c = at % columns, r = at / columns, down = edge & 1 == 1
                let from = h.values[at], to = h.values[down ? at + columns : at + 1]
                let t = Double(from == to ? 0.5 : (z - from) / (to - from))
                return SIMD2(f.west + (Double(c) + 0.5 + (down ? 0 : t)) * h.cell, f.north + (Double(r) + 0.5 + (down ? t : 0)) * h.cell)
            }
            var left = next, lines: [[SIMD2<Double>]] = []
            func walk(_ start: Int) {
                var line = [place(start)], before = -1, here = start
                while let (a, b) = left.removeValue(forKey: here) {
                    let to = a == before ? b : a
                    guard to >= 0 else { break }
                    (before, here) = (here, to)
                    line.append(place(here))
                    if here == start { break }
                }
                if line.count > 3 { lines.append(line) }
            }
            // Open lines from an end first; what is left are rings.
            for (edge, pair) in next.sorted(by: { $0.key < $1.key }) where pair.1 < 0 && left[edge] != nil { walk(edge) }
            for edge in next.keys.sorted() where left[edge] != nil { walk(edge) }
            out[level * step] = lines
        }
        return out
    }

    /// Cuts lines where OpenStreetMap has rock or lasting ice: brown, grey and
    /// blue lines, as on Swiss maps.
    static func archive(_ heights: AreaHeights, rock: Mask, detail: Int) throws -> Data {
        var tiles = VectorTiles(heights.area)
        let f = heights.area.frame, slack = 3 / Mercator.around
        func ground(_ p: SIMD2<Double>) -> UInt8 {
            let c = min(rock.columns - 1, max(0, Int((p.x - f.west) / f.width * Double(rock.columns)))), r = min(rock.rows - 1, max(0, Int((p.y - f.north) / f.height * Double(rock.rows))))
            return rock.values[r * rock.columns + c]
        }
        for (ele, lines) in lines(heights).sorted(by: { $0.key < $1.key }) {
            var parts: [UInt8: [[SIMD2<Double>]]] = [:]
            for line in lines {
                let line = Polyline.simplified(line, slack)
                var now = [line[0]], kind = ground(line[0])
                for (a, b) in zip(line, line.dropFirst()) {
                    now.append(b)
                    let next = ground((a + b) / 2)
                    if next != kind {
                        now.removeLast()
                        if now.count > 1 { parts[kind, default: []].append(now) }
                        (now, kind) = ([a, b], next)
                    }
                }
                if now.count > 1 { parts[kind, default: []].append(now) }
            }
            let isIndex = ele % index == 0
            for (kind, lines) in parts {
                var tags: [String: VectorTiles.Tag] = ["ele": .number(ele), "major": .number(isIndex ? 1 : 0)]
                if kind > 0 { tags["ground"] = .text(kind == rockValue ? "rock" : "ice") }
                if isIndex { tiles.add("contour", lines: lines, tags, zooms: 9...min(11, detail)) }
                if detail >= 12 {
                    if ele % (2 * step) == 0 { tiles.add("contour", lines: lines, tags, zooms: 12...detail) }
                    else if detail == 14 { tiles.add("contour_close", lines: lines, tags, zooms: 14...14) }
                }
            }
        }
        return try tiles.archive()
    }

    static let rockValue: UInt8 = 1, iceValue: UInt8 = 2

    static func rock(_ area: MapArea, _ streets: PMTiles, zoom: Int) throws -> Mask {
        let f = area.frame, long = max(f.width, f.height)
        var mask = Mask(max(1, Int(1_024 * f.width / long)), max(1, Int(1_024 * f.height / long)))
        var ice: [[[SIMD2<Float>]]] = []
        for spot in area.tiles(zoom) {
            guard let tile = try streets.tile(z: spot.z, x: spot.x, y: spot.y) else { continue }
            for g in try VectorTile.read(tile, "landuse", z: spot.z, x: spot.x, y: spot.y) where g.isArea {
                let kind = g.tags["kind"]?.text
                guard kind == "bare_rock" || kind == "glacier" else { continue }
                let rings = g.lines.map { $0.map { SIMD2(Float(($0.x - f.west) / f.width * Double(mask.columns)), Float(($0.y - f.north) / f.height * Double(mask.rows))) } }
                if kind == "glacier" { ice.append(rings) } else { mask.fill(rings, rockValue) }
            }
        }
        for rings in ice { mask.fill(rings, iceValue) }
        return mask
    }
}
