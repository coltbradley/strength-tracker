// What the 3D view takes from the flat map: its style without everything that
// cannot lie on a slope, and the names of the peaks, which the slope then lacks.

import Foundation

public enum TerrainStyle {
    /// Words smear when draped over a hill, the scene lights the hills itself,
    /// and the run is drawn as a real line on top. So only the pack's own flat
    /// layers stay, and nothing about the run is left in the style.
    public static func draped(_ style: [String: Any]) -> [String: Any] {
        var out = style
        let sources = (style["sources"] as? [String: [String: Any]] ?? [:]).filter {
            ["vector", "raster"].contains($0.value["type"] as? String)
        }
        out["sources"] = sources
        out["layers"] = (style["layers"] as? [[String: Any]] ?? []).filter { layer in
            guard let type = layer["type"] as? String, type != "symbol", type != "hillshade" else { return false }
            guard let source = layer["source"] as? String else { return type == "background" }
            return sources[source] != nil
        }
        return out
    }
}

public struct Peak: Equatable, Sendable {
    public var name: String
    public var elevationM: Double?
    var x: Double
    var y: Double

    static let most = 6

    /// The highest named peaks inside the box, no two close together.
    public static func inside(_ box: TerrainBox, streets: PMTiles) throws -> [Peak] {
        // Small peaks are only in the finer tiles; a wide box is read coarser.
        var zoom = min(14, streets.maxZoom)
        func range(_ from: Double, _ size: Double) -> ClosedRange<Int> {
            let n = Double(1 << zoom)
            return Int(from * n)...Int((from + size) * n)
        }
        while zoom > 0, range(box.west, box.width).count * range(box.north, box.height).count > 16 { zoom -= 1 }
        var found: [Peak] = []
        for y in range(box.north, box.height) {
            for x in range(box.west, box.width) {
                guard let tile = try streets.tile(z: zoom, x: x, y: y) else { continue }
                found += try read(tile, z: zoom, x: x, y: y)
            }
        }
        let apart = max(box.width, box.height) * 0.1
        var kept: [Peak] = []
        for peak in found.sorted(by: { ($0.elevationM ?? 0, $1.name) > ($1.elevationM ?? 0, $0.name) }) where kept.count < most {
            guard peak.x > box.west, peak.x < box.west + box.width, peak.y > box.north, peak.y < box.north + box.height,
                  !kept.contains(where: { hypot($0.x - peak.x, $0.y - peak.y) < apart }) else { continue }
            kept.append(peak)
        }
        return kept
    }

    /// The peaks of one vector tile (Mapbox Vector Tile 2.1), and nothing else of it.
    static func read(_ tile: Data, z: Int, x: Int, y: Int) throws -> [Peak] {
        var out: [Peak] = []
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
            guard name == "pois" else { return }
            for feature in features {
                var tags: [String: Value] = [:], place: (Double, Double)?
                try fields(feature) { field, _, part in
                    guard var part else { return }
                    if field == 2 {
                        while !part.isAtEnd {
                            let key = try part.varint(), value = try part.varint()
                            guard key < UInt64(keys.count), value < UInt64(values.count) else { throw PMTiles.Failure.damaged }
                            tags[keys[Int(key)]] = values[Int(value)]
                        }
                    } else if field == 4 {
                        _ = try part.varint() // move to
                        place = (Double(signed(try part.varint())), Double(signed(try part.varint())))
                    }
                }
                guard tags["kind"]?.text == "peak", let (px, py) = place,
                      let name = tags["name:en"]?.text ?? tags["name"]?.text, !name.isEmpty else { continue }
                let n = Double(1 << z)
                out.append(Peak(name: String(name.prefix(40)), elevationM: tags["elevation"]?.number,
                                x: (Double(x) + px / extent) / n, y: (Double(y) + py / extent) / n))
            }
        }
        return out
    }

    private struct Value {
        var text: String?
        var number: Double?

        init(_ bytes: ByteReader) throws {
            var text: String?, number: Double?
            try Peak.fields(bytes) { field, raw, part in
                switch field {
                case 1:
                    text = part?.text
                    number = text.flatMap(Double.init)
                case 2: number = Double(Float(bitPattern: UInt32(truncatingIfNeeded: raw)))
                case 3: number = Double(bitPattern: raw)
                case 4: number = Double(Int64(bitPattern: raw))
                case 5: number = Double(raw)
                case 6: number = Double(Peak.signed(raw))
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
