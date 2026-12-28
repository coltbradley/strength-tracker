// Writes a map file as `PMTiles` reads them, and the vector tiles in it
// (Mapbox Vector Tile 2.1), so what the phone makes itself is drawn by the same
// styles as a region that was made beforehand.

import Foundation

struct ByteWriter {
    var bytes: [UInt8] = []

    mutating func varint(_ n: UInt64) {
        var n = n
        while n > 127 {
            bytes.append(UInt8(n & 127) | 128)
            n >>= 7
        }
        bytes.append(UInt8(n))
    }

    /// A field of a protocol-buffer message.
    mutating func field(_ number: UInt64, _ value: UInt64) {
        varint(number << 3)
        varint(value)
    }

    mutating func field(_ number: UInt64, _ part: [UInt8]) {
        varint(number << 3 | 2)
        varint(UInt64(part.count))
        bytes += part
    }
}

extension PMTiles {
    enum Kind: UInt8 { case vector = 1, webp = 4 }

    /// A whole file. `bbox` is west, south, east, north.
    static func archive(_ tiles: [TileSpot: Data], _ kind: Kind, zipped: Bool, bbox: [Double], layers: [String] = []) throws -> Data {
        let sorted = tiles.map { (id: $0.key.id, z: $0.key.z, data: $0.value) }.filter { !$0.data.isEmpty }.sorted { $0.id < $1.id }
        func directory(_ entries: [Entry]) -> [UInt8] {
            var w = ByteWriter(), last: UInt64 = 0
            w.varint(UInt64(entries.count))
            for e in entries {
                w.varint(e.id - last)
                last = e.id
            }
            for e in entries { w.varint(e.run) }
            for e in entries { w.varint(UInt64(e.length)) }
            for e in entries { w.varint(e.offset + 1) }
            return w.bytes
        }
        var at: UInt64 = 0
        let entries = sorted.map { t in
            defer { at += UInt64(t.data.count) }
            return Entry(id: t.id, offset: at, length: t.data.count, run: 1)
        }
        // A long list goes into leaves, so that the root stays in the first 16 KB.
        var root = directory(entries), leaves: [UInt8] = []
        if root.count > 16_000 {
            root = directory(stride(from: 0, to: entries.count, by: 1_024).map { i in
                let leaf = directory(Array(entries[i..<min(entries.count, i + 1_024)]))
                defer { leaves += leaf }
                return Entry(id: entries[i].id, offset: UInt64(leaves.count), length: leaf.count, run: 0)
            })
        }
        let about = try JSONSerialization.data(withJSONObject: ["vector_layers": layers.map { ["id": $0, "fields": [String: String]()] as [String: Any] }], options: .sortedKeys)
        var head = Array("PMTiles".utf8) + [3]
        func number(_ n: Int) { head += (0..<8).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }
        func degrees(_ d: Double) { head += (0..<4).map { UInt8(truncatingIfNeeded: Int32((d * 1e7).rounded()) >> (8 * Int32($0))) } }
        let first = Header.size + root.count
        for n in [Header.size, root.count, first, about.count, first + about.count, leaves.count, first + about.count + leaves.count, Int(at), entries.count, entries.count, entries.count] { number(n) }
        let low = UInt8(sorted.map(\.z).min() ?? 0), high = UInt8(sorted.map(\.z).max() ?? 0)
        head += [1, 1, zipped ? 2 : 1, kind.rawValue, low, high]
        for d in bbox { degrees(d) }
        head.append(high)
        degrees((bbox[0] + bbox[2]) / 2)
        degrees((bbox[1] + bbox[3]) / 2)
        var out = Data(head)
        out.append(contentsOf: root)
        out.append(about)
        out.append(contentsOf: leaves)
        for t in sorted { out.append(t.data) }
        return out
    }
}

/// Lines and points of one map, cut into tiles as they are added.
struct VectorTiles {
    enum Tag: Hashable { case text(String), number(Int) }

    static let extent = 4_096.0
    /// Drawn past a tile's edge, so that a wide line is not cut there.
    static let edge = 80.0

    private struct Layer {
        var keys: [String: Int] = [:], values: [Tag: Int] = [:]
        var keyList: [String] = [], valueList: [Tag] = []
        var features: [[UInt8]] = []
    }

    private var tiles: [TileSpot: [String: Layer]] = [:]
    let area: MapArea
    private(set) var layers: Set<String> = []

    init(_ area: MapArea) { self.area = area }

    mutating func add(_ layer: String, lines: [[SIMD2<Double>]], _ tags: [String: Tag], zooms: ClosedRange<Int>) {
        layers.insert(layer)
        for z in zooms {
            let n = Double(1 << z), slack = 1.5 / (n * Self.extent), pad = Self.edge / Self.extent
            var pieces: [TileSpot: [[SIMD2<Double>]]] = [:]
            for line in lines {
                let line = Polyline.simplified(line, slack)
                guard line.count > 1, let low = line.map({ $0 }).reduce(nil as SIMD2<Double>?, { pointwiseMin($0 ?? $1, $1) }),
                      let high = line.reduce(nil as SIMD2<Double>?, { pointwiseMax($0 ?? $1, $1) }) else { continue }
                for y in Int(low.y * n - pad)...Int(high.y * n + pad) {
                    for x in Int(low.x * n - pad)...Int(high.x * n + pad) {
                        let spot = TileSpot(z: z, x: x, y: y)
                        let cut = Polyline.clipped(line, from: SIMD2(spot.west - pad / n, spot.north - pad / n), to: SIMD2(spot.west + (1 + pad) / n, spot.north + (1 + pad) / n))
                        if !cut.isEmpty { pieces[spot, default: []] += cut }
                    }
                }
            }
            for (spot, lines) in pieces where holds(spot) { put(layer, lines, tags, 2, spot) }
        }
    }

    mutating func add(_ layer: String, point: SIMD2<Double>, _ tags: [String: Tag], zooms: ClosedRange<Int>) {
        layers.insert(layer)
        for z in zooms {
            let n = Double(1 << z), spot = TileSpot(z: z, x: Int(point.x * n), y: Int(point.y * n))
            if holds(spot) { put(layer, [[point]], tags, 1, spot) }
        }
    }

    private func holds(_ s: TileSpot) -> Bool {
        let shift = MapArea.zoom - s.z
        func inside(_ v: Int, _ r: ClosedRange<Int>) -> Bool {
            shift >= 0 ? v >= r.lowerBound >> shift && v <= r.upperBound >> shift : r.contains(v >> -shift)
        }
        return inside(s.x, area.columns) && inside(s.y, area.rows)
    }

    private mutating func put(_ name: String, _ lines: [[SIMD2<Double>]], _ tags: [String: Tag], _ shape: UInt64, _ spot: TileSpot) {
        var shapes = ByteWriter(), at = SIMD2<Int>(0, 0)
        func zigzag(_ n: Int) -> UInt64 { UInt64(bitPattern: Int64(n << 1 ^ n >> 63)) }
        for line in lines {
            var points: [SIMD2<Int>] = []
            for p in line {
                let q = SIMD2(Int(((p.x - spot.west) / spot.side * Self.extent).rounded()), Int(((p.y - spot.north) / spot.side * Self.extent).rounded()))
                if points.last != q { points.append(q) }
            }
            guard shape == 1 || points.count > 1 else { continue }
            for (i, p) in points.enumerated() {
                if i == 0 { shapes.varint(1 << 3 | 1) }
                if i == 1 { shapes.varint(UInt64(points.count - 1) << 3 | 2) }
                shapes.varint(zigzag(p.x - at.x))
                shapes.varint(zigzag(p.y - at.y))
                at = p
            }
        }
        guard !shapes.bytes.isEmpty else { return }
        var layer = tiles[spot]?[name] ?? Layer(), pairs = ByteWriter()
        for (key, value) in tags.sorted(by: { $0.key < $1.key }) {
            if layer.keys[key] == nil {
                layer.keys[key] = layer.keyList.count
                layer.keyList.append(key)
            }
            if layer.values[value] == nil {
                layer.values[value] = layer.valueList.count
                layer.valueList.append(value)
            }
            pairs.varint(UInt64(layer.keys[key]!))
            pairs.varint(UInt64(layer.values[value]!))
        }
        var feature = ByteWriter()
        if !pairs.bytes.isEmpty { feature.field(2, pairs.bytes) }
        feature.field(3, shape)
        feature.field(4, shapes.bytes)
        layer.features.append(feature.bytes)
        tiles[spot, default: [:]][name] = layer
    }

    /// Empty tiles are left out, as the format allows.
    func archive() throws -> Data {
        try PMTiles.archive(tiles.mapValues { layers in
            var tile = ByteWriter()
            for (name, layer) in layers.sorted(by: { $0.key < $1.key }) {
                var w = ByteWriter()
                w.field(15, 2)
                w.field(1, Array(name.utf8))
                for f in layer.features { w.field(2, f) }
                for k in layer.keyList { w.field(3, Array(k.utf8)) }
                for v in layer.valueList {
                    var value = ByteWriter()
                    switch v {
                    case .text(let t): value.field(1, Array(t.utf8))
                    case .number(let n): value.field(4, UInt64(bitPattern: Int64(n)))
                    }
                    w.field(4, value.bytes)
                }
                w.field(5, UInt64(Self.extent))
                tile.field(3, w.bytes)
            }
            return Data(tile.bytes)
        }, .vector, zipped: false, bbox: area.bbox, layers: layers.sorted())
    }
}

enum Polyline {
    /// Leaves out corners nearer than `slack` to the line without them.
    static func simplified(_ line: [SIMD2<Double>], _ slack: Double) -> [SIMD2<Double>] {
        guard line.count > 2 else { return line }
        var keep = [Bool](repeating: false, count: line.count), open = [(0, line.count - 1)]
        (keep[0], keep[line.count - 1]) = (true, true)
        while let (a, b) = open.popLast() {
            guard b - a > 1 else { continue }
            let from = line[a], d = line[b] - from, long = (d * d).sum()
            var worst = slack * slack, at = -1
            for i in (a + 1)..<b {
                let p = line[i] - from, t = long > 0 ? min(1, max(0, (p * d).sum() / long)) : 0, off = p - d * t, far = (off * off).sum()
                if far > worst { (worst, at) = (far, i) }
            }
            guard at > 0 else { continue }
            keep[at] = true
            open += [(a, at), (at, b)]
        }
        return line.indices.filter { keep[$0] }.map { line[$0] }
    }

    /// The parts of a line inside a box.
    static func clipped(_ line: [SIMD2<Double>], from low: SIMD2<Double>, to high: SIMD2<Double>) -> [[SIMD2<Double>]] {
        var out: [[SIMD2<Double>]] = [], now: [SIMD2<Double>] = []
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a
            var enter = 0.0, leave = 1.0, misses = false
            for k in 0..<2 {
                if d[k] == 0 {
                    if a[k] < low[k] || a[k] > high[k] { misses = true }
                } else {
                    let t = ((low[k] - a[k]) / d[k], (high[k] - a[k]) / d[k])
                    enter = max(enter, min(t.0, t.1))
                    leave = min(leave, max(t.0, t.1))
                }
            }
            guard !misses, enter <= leave else {
                if now.count > 1 { out.append(now) }
                now = []
                continue
            }
            if enter > 0 || now.isEmpty {
                if now.count > 1 { out.append(now) }
                now = [a + d * enter]
            }
            now.append(a + d * leave)
            if leave < 1 {
                if now.count > 1 { out.append(now) }
                now = []
            }
        }
        if now.count > 1 { out.append(now) }
        return out
    }
}
