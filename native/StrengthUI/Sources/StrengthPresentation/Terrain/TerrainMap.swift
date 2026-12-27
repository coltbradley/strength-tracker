// What the 3D view takes from the flat map: its style without everything that
// cannot lie on a slope, and the names of peaks and trails, which the slope
// then lacks.

import Foundation

public enum TerrainStyle {
    /// Words smear when draped over a hill, the scene lights the hills itself,
    /// and the run is drawn as a real line on top. So only the pack's own flat
    /// layers stay, and nothing about the run is left in the style. `lacking`
    /// names sources whose file this pack does not have, as one from before a
    /// file was added; `off` the parts of the map someone turned off.
    public static func draped(_ style: [String: Any], lacking: Set<String> = [], off: Set<MapPart> = []) -> [String: Any] {
        var out = style
        let all = style["layers"] as? [[String: Any]] ?? [], shown = MapPart.layers(all, off: off)
        let sources = (style["sources"] as? [String: [String: Any]] ?? [:]).filter {
            ["vector", "raster"].contains($0.value["type"] as? String) && !lacking.contains($0.key)
        }
        out["sources"] = sources
        out["layers"] = all.filter { layer in
            guard let type = layer["type"] as? String, !["symbol", "circle", "hillshade"].contains(type),
                  // Ground and trails: from the side, roads only add clutter.
                  layer["source-layer"] as? String != "roads",
                  (layer["id"] as? String).flatMap({ shown[$0] }) != false else { return false }
            guard let source = layer["source"] as? String else { return type == "background" }
            return sources[source] != nil
        }
        return out
    }

    /// The plain colour a line layer is drawn in, red, green and blue from 0 to
    /// 1, so the run has one colour on both maps. nil for anything cleverer.
    public static func lineColour(_ layer: String, in style: [String: Any]) -> SIMD3<Double>? {
        let found = (style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == layer }
        return ((found?["paint"] as? [String: Any])?["line-color"] as? String).flatMap(colour)
    }

    /// "#0a2a66", as the map's style writes a colour.
    public static func colour(_ hex: String) -> SIMD3<Double>? {
        guard hex.count == 7, hex.hasPrefix("#"), let n = Int(hex.dropFirst(), radix: 16) else { return nil }
        return SIMD3(Double(n >> 16), Double(n >> 8 & 255), Double(n & 255)) / 255
    }
}

public struct Peak: Equatable, Sendable {
    public var name: String
    public var elevationM: Double?
    var x: Double
    var y: Double

    static let most = 4

    /// The highest named peaks inside the box, no two close together.
    public static func inside(_ box: TerrainBox, streets: PMTiles) throws -> [Peak] {
        // Small peaks are only in the finer tiles; a wide box is read coarser.
        let found = try VectorTile.features("pois", in: box, of: streets, zooms: 0...14).compactMap { f -> Peak? in
            guard f.tags["kind"]?.text == "peak", let at = f.lines.first?.first, let name = f.name else { return nil }
            return Peak(name: name, elevationM: f.tags["elevation"]?.number, x: at.x, y: at.y)
        }
        let apart = max(box.width, box.height) * 0.12
        var kept: [Peak] = []
        for peak in found.sorted(by: { ($0.elevationM ?? 0, $1.name) > ($1.elevationM ?? 0, $0.name) }) where kept.count < most {
            guard box.holds(peak.x, peak.y), !kept.contains(where: { hypot($0.x - peak.x, $0.y - peak.y) < apart }) else { continue }
            kept.append(peak)
        }
        return kept
    }
}

/// A named trail the run went along.
public struct FollowedTrail: Equatable, Sendable {
    public var name: String
    /// How much of the trail lies along the run.
    public var metres: Double
    /// A point on the trail and the run, near the middle of what they share.
    var x: Double
    var y: Double

    static let most = 6
    /// Less than this is a crossing or a corner cut.
    static let shortestM = 400.0
    /// The saved line is simplified and GPS wanders under trees.
    static let nearM = 35.0

    /// The trails that the run followed furthest, longest first. Worked out on
    /// this phone from the pack's own names; the run goes nowhere (ST-177).
    public static func along(_ route: RouteDrawing, in box: TerrainBox, trails: PMTiles) throws -> [FollowedTrail] {
        let near = nearM / box.metres, step = near / 2
        struct Cell: Hashable { var x: Int, y: Int }
        func cell(_ x: Double, _ y: Double) -> Cell { Cell(x: Int((x / near).rounded(.down)), y: Int((y / near).rounded(.down))) }
        var run: [Cell: [SIMD2<Double>]] = [:]
        for line in route.lines {
            let points = line.map { p -> SIMD2<Double> in
                let place = route.place(p)
                return SIMD2(Mercator.x(place.lon), Mercator.y(place.lat))
            }
            for p in spaced(points, step) { run[cell(p.x, p.y), default: []].append(p) }
        }
        func onRun(_ p: SIMD2<Double>) -> Bool {
            let c = cell(p.x, p.y)
            for dx in -1...1 {
                for dy in -1...1 where (run[Cell(x: c.x + dx, y: c.y + dy)] ?? []).contains(where: { hypot($0.x - p.x, $0.y - p.y) <= near }) {
                    return true
                }
            }
            return false
        }
        var shared: [String: [SIMD2<Double>]] = [:]
        // Names start at zoom 12.
        for f in try VectorTile.features("trail_name", in: box, of: trails, zooms: 12...14) {
            guard let name = f.name else { continue }
            // Tiles overlap a little; each counts only what is its own.
            shared[name, default: []] += f.lines.flatMap { spaced($0, step) }.filter { f.owns($0) && onRun($0) }
        }
        return shared.compactMap { name, points -> FollowedTrail? in
            let metres = Double(points.count) * step * box.metres
            guard metres >= shortestM else { return nil }
            let middle = points.reduce(SIMD2(0, 0), +) / Double(points.count)
            func off(_ p: SIMD2<Double>) -> Double { hypot(p.x - middle.x, p.y - middle.y) }
            guard let at = points.min(by: { off($0) < off($1) }) else { return nil }
            return FollowedTrail(name: name, metres: metres, x: at.x, y: at.y)
        }
        .sorted { ($0.metres, $1.name) > ($1.metres, $0.name) }
        .prefix(most).map { $0 }
    }

    private static func spaced(_ line: [SIMD2<Double>], _ step: Double) -> [SIMD2<Double>] {
        var out: [SIMD2<Double>] = []
        for (a, b) in zip(line, line.dropFirst()) {
            let n = max(1, Int((hypot(b.x - a.x, b.y - a.y) / step).rounded()))
            for i in 0..<n { out.append(a + (b - a) * (Double(i) / Double(n))) }
        }
        return out
    }
}

extension TerrainBox {
    func holds(_ x: Double, _ y: Double) -> Bool { x > west && x < west + width && y > north && y < north + height }
}

/// Reads one layer of a pack's vector tiles (Mapbox Vector Tile 2.1): what each
/// thing is, and its points in `Mercator` units.
enum VectorTile {
    struct Feature {
        var tags: [String: Value]
        /// A point is a line of one.
        var lines: [[SIMD2<Double>]]
        /// The tile it came from, without its overlap.
        var west, north, side: Double

        func owns(_ p: SIMD2<Double>) -> Bool { p.x >= west && p.x < west + side && p.y >= north && p.y < north + side }

        /// In English where the map has it, as on the flat map.
        var name: String? {
            guard let name = tags["name:en"]?.text ?? tags["name"]?.text, !name.isEmpty else { return nil }
            return String(name.prefix(40))
        }
    }

    /// From the finest zoom that covers the box with a few tiles. Nothing when
    /// even the coarsest zoom takes too many.
    static func features(_ layer: String, in box: TerrainBox, of pack: PMTiles, zooms: ClosedRange<Int>) throws -> [Feature] {
        func range(_ from: Double, _ size: Double, _ zoom: Int) -> ClosedRange<Int> {
            let n = Double(1 << zoom)
            return Int(from * n)...Int((from + size) * n)
        }
        guard let zoom = zooms.reversed().first(where: {
            $0 <= pack.maxZoom && range(box.west, box.width, $0).count * range(box.north, box.height, $0).count <= 20
        }) else { return [] }
        var out: [Feature] = []
        for y in range(box.north, box.height, zoom) {
            for x in range(box.west, box.width, zoom) {
                guard let tile = try pack.tile(z: zoom, x: x, y: y) else { continue }
                out += try read(tile, layer, z: zoom, x: x, y: y)
            }
        }
        return out
    }

    static func read(_ tile: Data, _ wanted: String, z: Int, x: Int, y: Int) throws -> [Feature] {
        var out: [Feature] = []
        let side = 1 / Double(1 << z), west = Double(x) * side, north = Double(y) * side
        try fields(ByteReader([UInt8](tile))) { field, _, part in
            guard field == 3, let layer = part else { return }
            var name = "", features: [ByteReader] = [], keys: [String] = [], values: [Value] = [], extent = 4096.0
            try fields(layer) { field, number, part in
                switch (field, part) {
                case (1, let part?): name = part.text
                case (2, let part?): features.append(part)
                case (3, let part?): keys.append(part.text)
                case (4, let part?): values.append(try Value(part))
                case (5, nil): extent = Double(max(1, number))
                default: break
                }
            }
            guard name == wanted else { return }
            for feature in features {
                var tags: [String: Value] = [:], lines: [[SIMD2<Double>]] = []
                try fields(feature) { field, _, part in
                    guard var part else { return }
                    if field == 2 {
                        while !part.isAtEnd {
                            let key = try part.varint(), value = try part.varint()
                            guard key < UInt64(keys.count), value < UInt64(values.count) else { throw PMTiles.Failure.damaged }
                            tags[keys[Int(key)]] = values[Int(value)]
                        }
                    } else if field == 4 {
                        lines = try shape(part).map { $0.map { SIMD2(west + $0.x / extent * side, north + $0.y / extent * side) } }
                    }
                }
                out.append(Feature(tags: tags, lines: lines, west: west, north: north, side: side))
            }
        }
        return out
    }

    /// Commands and steps from the point before, as the format writes them.
    private static func shape(_ bytes: ByteReader) throws -> [[SIMD2<Double>]] {
        var bytes = bytes, at = SIMD2<Double>(0, 0), lines: [[SIMD2<Double>]] = []
        while !bytes.isAtEnd {
            let command = try bytes.varint()
            guard command & 7 != 7 else { continue } // back to the start of a ring
            for _ in 0..<(command >> 3) {
                at += SIMD2(Double(signed(try bytes.varint())), Double(signed(try bytes.varint())))
                if command & 7 == 1 || lines.isEmpty { lines.append([]) }
                lines[lines.count - 1].append(at)
            }
        }
        return lines
    }

    struct Value {
        var text: String?
        var number: Double?

        init(_ bytes: ByteReader) throws {
            var text: String?, number: Double?
            try fields(bytes) { field, raw, part in
                switch field {
                case 1:
                    text = part?.text
                    number = text.flatMap(Double.init)
                case 2: number = Double(Float(bitPattern: UInt32(truncatingIfNeeded: raw)))
                case 3: number = Double(bitPattern: raw)
                case 4: number = Double(Int64(bitPattern: raw))
                case 5: number = Double(raw)
                case 6: number = Double(signed(raw))
                default: break
                }
            }
            self.text = text
            self.number = number
        }
    }

    private static func signed(_ n: UInt64) -> Int64 { Int64(bitPattern: n >> 1) ^ -Int64(bitPattern: n & 1) }

    /// Every field of a protocol-buffer message: its number, and either the
    /// number it holds or its bytes.
    private static func fields(_ message: ByteReader, _ each: (UInt64, UInt64, ByteReader?) throws -> Void) throws {
        var message = message
        while !message.isAtEnd {
            let tag = try message.varint()
            switch tag & 7 {
            case 0: try each(tag >> 3, try message.varint(), nil)
            case 1: try each(tag >> 3, try message.fixed(8), nil)
            case 2: try each(tag >> 3, 0, try message.part(try message.varint()))
            case 5: try each(tag >> 3, try message.fixed(4), nil)
            default: throw PMTiles.Failure.damaged
            }
        }
    }
}
