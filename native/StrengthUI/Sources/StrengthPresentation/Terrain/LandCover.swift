// What grows on the ground around a run and which trails cross it, read from
// the region's own files on this phone and drawn as small masks in the model's
// own frame.

import Foundation

/// A picture of one number a pixel over the whole block, north-west first.
struct Mask: Sendable {
    let columns: Int
    let rows: Int
    var values: [UInt8]

    init(_ columns: Int, _ rows: Int) {
        self.columns = columns
        self.rows = rows
        values = [UInt8](repeating: 0, count: columns * rows)
    }

    /// Fills an area. Rings inside it are holes: a place is in the area when an
    /// odd number of edges lies west of it.
    mutating func fill(_ rings: [[SIMD2<Float>]], _ value: UInt8) {
        let edges = rings.filter { $0.count > 2 }.flatMap { ring in zip(ring, ring.dropFirst() + ring.prefix(1)).map { ($0, $1) } }
        guard let low = edges.map({ min($0.0.y, $0.1.y) }).min(), let high = edges.map({ max($0.0.y, $0.1.y) }).max() else { return }
        let first = max(0, Int((low - 0.5).rounded(.up))), last = min(rows - 1, Int((high - 0.5).rounded(.down)))
        guard first <= last else { return }
        var crossings = [[Float]](repeating: [], count: last - first + 1)
        for (a, b) in edges where a.y != b.y {
            let (top, bottom) = a.y < b.y ? (a, b) : (b, a)
            let from = max(first, Int((top.y - 0.5).rounded(.up))), to = min(last, Int((bottom.y - 0.5).rounded(.up)) - 1)
            guard from <= to else { continue }
            for r in from...to {
                crossings[r - first].append(top.x + (bottom.x - top.x) * (Float(r) + 0.5 - top.y) / (bottom.y - top.y))
            }
        }
        for (i, xs) in crossings.enumerated() {
            let xs = xs.sorted()
            for k in stride(from: 0, to: xs.count - 1, by: 2) {
                let from = max(0, Int((xs[k] - 0.5).rounded(.up))), to = min(columns, Int((xs[k + 1] - 0.5).rounded(.up)))
                guard from < to else { continue }
                for c in from..<to { values[(first + i) * columns + c] = value }
            }
        }
    }

    /// A line this many pixels wide, with round ends.
    mutating func stroke(_ line: [SIMD2<Float>], _ wide: Float, _ value: UInt8) {
        let reach = max(0.5, wide / 2)
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a, length = (d * d).sum()
            let left = max(0, Int(min(a.x, b.x) - reach)), right = min(columns - 1, Int(max(a.x, b.x) + reach))
            let top = max(0, Int(min(a.y, b.y) - reach)), bottom = min(rows - 1, Int(max(a.y, b.y) + reach))
            guard left <= right, top <= bottom else { continue }
            for r in top...bottom {
                for c in left...right {
                    let p = SIMD2(Float(c) + 0.5, Float(r) + 0.5) - a
                    let t = length > 0 ? min(1, max(0, (p * d).sum() / length)) : 0
                    let off = p - d * t
                    if (off * off).sum() <= reach * reach { values[r * columns + c] = value }
                }
            }
        }
    }

    /// Softer edges, by averaging a square of `2 * reach + 1` twice over.
    func softened(_ reach: Int) -> Mask {
        var out = self
        func pass(_ count: Int, _ lines: Int, _ step: Int, _ jump: Int) {
            out.values.withUnsafeMutableBufferPointer { v in
                var line = [Int](repeating: 0, count: count)
                for l in 0..<lines {
                    for i in 0..<count { line[i] = Int(v[l * jump + i * step]) }
                    var sum = 0
                    for i in -reach..<reach { sum += line[min(count - 1, max(0, i))] }
                    for i in 0..<count {
                        sum += line[min(count - 1, i + reach)]
                        v[l * jump + i * step] = UInt8(sum / (2 * reach + 1))
                        sum -= line[max(0, i - reach)]
                    }
                }
            }
        }
        for _ in 0..<2 {
            pass(columns, rows, 1, columns)
            pass(rows, columns, columns, 1)
        }
        return out
    }
}

public struct LandCover: Sendable {
    public struct Trail: Sendable {
        /// A fire road, rather than a path.
        public var isTrack: Bool
        public var name: String?
        /// East and south on the model.
        var line: [SIMD2<Float>]
    }

    static let longSide = 768

    var wood: Mask
    var bare: Mask
    var water: Mask
    var snow: Mask
    public var trails: [Trail]
    let reach: SIMD2<Float>

    public init(model: TerrainModel, streets: PMTiles?, trails pack: PMTiles?) throws {
        let reach = SIMD2(model.reach.x, model.reach.z), long = max(reach.x, reach.y)
        self.reach = reach
        let columns = max(2, Int((Float(Self.longSide) * reach.x / long).rounded())), rows = max(2, Int((Float(Self.longSide) * reach.y / long).rounded()))
        var wood = Mask(columns, rows), bare = wood, water = wood, snow = wood
        func pixel(_ p: SIMD2<Double>) -> SIMD2<Float> { Self.pixel(model.spot(p.x, p.y), reach, wood) }
        func areas(_ layer: String, _ zooms: ClosedRange<Int>, _ each: (String, [[SIMD2<Float>]]) -> Void) throws {
            guard let streets else { return }
            for f in try VectorTile.features(layer, in: model.box, of: streets, zooms: zooms) where f.isArea {
                each(f.tags["kind"]?.text ?? "", f.lines.map { $0.map(pixel) })
            }
        }
        // Coarse first, from space; then what people drew, which is finer.
        try areas("landcover", 0...7) { kind, rings in
            switch kind {
            case "forest": wood.fill(rings, 255)
            case "barren": bare.fill(rings, 255)
            case "glacier": snow.fill(rings, 255)
            default: break
            }
        }
        var open: [[[SIMD2<Float>]]] = [], woods = open
        try areas("landuse", 0...14) { kind, rings in
            switch kind {
            case "wood", "forest": woods.append(rings)
            case "grassland", "grass", "meadow", "scrub", "farmland", "beach", "sand", "residential": open.append(rings)
            case "bare_rock", "scree", "rock": bare.fill(rings, 255)
            case "glacier": snow.fill(rings, 255)
            default: break
            }
        }
        // A gap someone drew in a wood is a clearing, whatever it looks like from space.
        for hole in woods.joined() where Self.isHole(hole) { wood.fill([hole], 0) }
        for rings in woods { wood.fill(rings, 255) }
        for rings in open { wood.fill(rings, 0) }
        try areas("water", 0...14) { _, rings in water.fill(rings, 255) }
        for i in water.values.indices where water.values[i] > 0 { wood.values[i] = 0 }

        var trails: [Trail] = []
        if let pack {
            for f in try VectorTile.features("trail", in: model.box, of: pack, zooms: 0...14) where !f.isArea && f.tags["closed"]?.number != 1 {
                for line in f.lines where line.count > 1 {
                    trails.append(Trail(isTrack: f.tags["kind"]?.text == "track", name: f.name, line: line.map { model.spot($0.x, $0.y) }))
                }
            }
        }
        (self.wood, self.bare, self.water, self.snow, self.trails) = (wood.softened(2), bare.softened(2), water.softened(1), snow.softened(2), trails)
    }

    /// Vector tiles wind an area's holes the other way.
    static func isHole(_ ring: [SIMD2<Float>]) -> Bool {
        var area: Float = 0
        for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) { area += a.x * b.y - b.x * a.y }
        return area < 0
    }

    static func pixel(_ p: SIMD2<Float>, _ reach: SIMD2<Float>, _ m: Mask) -> SIMD2<Float> {
        SIMD2((p.x / reach.x + 1) / 2 * Float(m.columns), (p.y / reach.y + 1) / 2 * Float(m.rows))
    }

    func index(_ x: Float, _ z: Float) -> Int {
        let c = min(wood.columns - 1, max(0, Int((x / reach.x + 1) / 2 * Float(wood.columns))))
        let r = min(wood.rows - 1, max(0, Int((z / reach.y + 1) / 2 * Float(wood.rows))))
        return r * wood.columns + c
    }

    public var columns: Int { wood.columns }
    public var rows: Int { wood.rows }

    /// Woods, bare rock, water and snow, four bytes a pixel, for the shader.
    public var pixels: [UInt8] {
        var out = [UInt8](repeating: 0, count: wood.values.count * 4)
        for i in wood.values.indices {
            out[i * 4] = wood.values[i]
            out[i * 4 + 1] = bare.values[i]
            out[i * 4 + 2] = water.values[i]
            out[i * 4 + 3] = snow.values[i]
        }
        return out
    }
}
