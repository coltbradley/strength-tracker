// The streets and buildings of a town as shapes for the graphics chip: plain
// blocks on the ground, lower beside the run so it is never hidden. A town is
// drawn as a model of one, not as a map: no names, numbers or road colours.

import Foundation

public enum SceneCity {
    typealias Point = SIMD3<Float>

    /// No more triangles than this for all blocks together. Outlines are plainer
    /// away from the run, and more so until they fit; if they never do, the
    /// smallest far from the run are left out.
    static let most = 180_000
    /// Beside the run a block is at most this high, and rises by this much of
    /// the way to it: under the view's own tilt nothing stands before the line.
    static let low: Float = 0.014, rise: Float = 0.5
    /// Up to here nothing rises at all.
    static let free: Float = 0.03

    /// How high a building is drawn, in metres. Houses are twice as tall as
    /// they are, or a street of them is a flat floor from a hill away; towers
    /// are nearly true.
    static func tall(_ metres: Float) -> Float { metres + 11 * (1 - Float(exp(Double(-metres / 9)))) }

    static func streets(_ city: CityGround, _ model: TerrainModel) -> (corners: [Float], triangles: [UInt32]) {
        // Wide ones last, so they lie over the small ones that meet them.
        let ordered = city.streets.sorted { $0.wide < $1.wide }
        var out = SceneStrip.build(ordered.map { ($0.line, $0.wide * model.unitsPerMetre, []) }), at = 7
        for strength in ordered.lazy.flatMap(\.strength) {
            (out.corners[at], out.corners[at + 8]) = (strength, strength)
            at += 16
        }
        return out
    }

    /// Four numbers a corner: where it is, and in one number which way its wall
    /// faces (0 to 255, 256 for a roof), its colour and whether it is at the
    /// top. The first corner of a triangle speaks for all of it.
    static func blocks(_ city: CityGround, _ model: TerrainModel, line: SceneLine) -> (corners: [Float], triangles: [UInt32]) {
        guard !city.buildings.isEmpty else { return ([], []) }
        let far = Distance(line, model), unit = model.unitsPerMetre
        var plain = max(2.2 * unit, 0.0022), rings: [(ring: [SIMD2<Float>], metres: Float, away: Float, worth: Float, least: Float)] = []
        let tries = 6
        for attempt in 1...tries {
            rings = city.buildings.compactMap { b in
                let from = far.at(CityGround.middle(b.ring))
                let ring = simple(b.ring, plain * (1 + min(1.2, from * 0.6))), area = abs(size(ring))
                guard ring.count > 2, area > plain * plain * 4 else { return nil }
                let away = ring.reduce(from) { min($0, far.at($1)) }
                return (ring, b.metres, away, area * (b.metres + 4) / (0.4 + away), b.isLone ? min(0.022, area.squareRoot() * 0.55) : 0)
            }
            if attempt == tries || rings.reduce(0, { $0 + $1.ring.count * 3 - 2 }) <= most { break }
            plain *= 1.2
        }
        rings.sort { $0.worth > $1.worth }
        var corners: [Float] = [], triangles: [UInt32] = [], dice = Dice(23)
        for (ring, metres, away, _, least) in rings {
            guard triangles.count / 3 + ring.count * 3 <= most else { break }
            let feet = ring.map { model.height(x: $0.x, z: $0.y) ?? .nan }
            guard !feet.contains(where: \.isNaN) else { continue }
            let mean = feet.reduce(0, +) / Float(feet.count)
            let high = min(max(least, tall(metres) * unit * TerrainModel.exaggeration), low + max(0, away - free) * rise)
            // A row of houses climbs its hill; a tower's roof is level.
            let level = min(1, max(0, (metres - 15) / 15))
            let tone = Float(Int(dice.next() * 8)) * 512
            func add(_ i: Int, _ top: Bool, _ way: Float) {
                let ground = feet[i], y = top ? max(ground + low * 0.4, ground + (mean - ground) * level + high) : ground - 0.012
                corners += [ring[i].x, y, ring[i].y, way + tone + (top ? 4_096 : 0)]
            }
            let first = UInt32(corners.count / 4), n = UInt32(ring.count)
            // Seen from above, the outline runs so that its outside is on the left.
            let turned: Float = size(ring) > 0 ? 1 : -1
            for i in ring.indices {
                let d = ring[(i + 1) % ring.count] - ring[i], out = SIMD2(d.y, -d.x) * turned
                let way = Float(Int((atan2(Double(out.y), Double(out.x)) / (2 * .pi) + 1) * 256) % 256)
                add(i, false, way)
                add(i, true, way)
            }
            for i in ring.indices { add(i, true, 256) }
            for i in 0..<n {
                let a = first + i * 2, b = first + (i + 1) % n * 2
                triangles += [a, b, b + 1, a + 1, a, b + 1]
            }
            for t in ears(ring) { triangles.append(first + n * 2 + UInt32(t)) }
        }
        return (corners, triangles)
    }

    // MARK: outlines

    /// Twice nothing: the area, over 0 when it runs clockwise as a map shows it.
    static func size(_ ring: [SIMD2<Float>]) -> Float {
        var sum: Float = 0
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    /// The outline without corners that stand out less than `by`.
    static func simple(_ ring: [SIMD2<Float>], _ by: Float) -> [SIMD2<Float>] {
        guard ring.count > 3 else { return ring }
        // From one corner to the one furthest from it, and back.
        var far = 0, most: Float = 0
        for i in ring.indices {
            let d = flatLength(ring[i] - ring[0])
            if d > most { (far, most) = (i, d) }
        }
        guard most > by else { return [] }
        let closed = ring + [ring[0]]
        var keep = [Bool](repeating: false, count: closed.count), open = [(0, far), (far, ring.count)]
        (keep[0], keep[far]) = (true, true)
        while let (a, b) = open.popLast() {
            guard b - a > 1 else { continue }
            let p = closed[a], d = closed[b] - p, long = max(flatLength(d), 1e-9)
            var at = a, out: Float = 0
            for i in (a + 1)..<b {
                let q = closed[i] - p, off = abs(q.x * d.y - q.y * d.x) / long
                if off > out { (at, out) = (i, off) }
            }
            guard out > by else { continue }
            keep[at] = true
            open += [(a, at), (at, b)]
        }
        return ring.indices.filter { keep[$0] }.map { ring[$0] }
    }

    /// The outline in triangles, three corners each, by cutting ears off it.
    static func ears(_ ring: [SIMD2<Float>]) -> [Int] {
        var left = Array(ring.indices), out: [Int] = []
        let way: Float = size(ring) > 0 ? 1 : -1
        func side(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) * way }
        while left.count > 3 {
            var ear: Int?
            for i in left.indices {
                let a = ring[left[(i + left.count - 1) % left.count]], b = ring[left[i]], c = ring[left[(i + 1) % left.count]]
                guard side(a, b, c) > 0 else { continue }
                let holds = left.contains { k in
                    let p = ring[k]
                    return p != a && p != b && p != c && side(a, b, p) >= 0 && side(b, c, p) >= 0 && side(c, a, p) >= 0
                }
                if !holds {
                    ear = i
                    break
                }
            }
            // An outline that crosses itself has none left: a flat roof all the same.
            let i = ear ?? 0
            out += [left[(i + left.count - 1) % left.count], left[i], left[(i + 1) % left.count]]
            left.remove(at: i)
        }
        return out + (left.count == 3 ? left : [])
    }

    /// How far every place is from the run, on the model.
    struct Distance {
        static let side = 320
        let columns: Int, rows: Int
        let reach: SIMD2<Float>
        var values: [Float]

        init(_ line: SceneLine, _ model: TerrainModel) {
            self.reach = SIMD2(model.reach.x, model.reach.z)
            let long = max(reach.x, reach.y), cell = 2 * long / Float(Self.side)
            columns = max(2, Int(2 * reach.x / cell))
            rows = max(2, Int(2 * reach.y / cell))
            let reach = self.reach
            var mask = Mask(columns, rows)
            for piece in line.pieces { mask.stroke(piece.map { LandCover.pixel(SIMD2($0.x, $0.z), reach, mask) }, 1, 1) }
            values = mask.values.map { $0 > 0 ? 0 : 99 }
            // Twice over the grid, each cell from the ones already done.
            let near: [(Int, Int, Float)] = [(-1, 0, 1), (0, -1, 1), (-1, -1, 1.414), (1, -1, 1.414)]
            for back in [false, true] {
                for k in 0..<(columns * rows) {
                    let i = back ? columns * rows - 1 - k : k, r = i / columns, c = i % columns
                    for (dx, dy, d) in near {
                        let x = back ? c - dx : c + dx, y = back ? r - dy : r + dy
                        guard x >= 0, y >= 0, x < columns, y < rows else { continue }
                        values[i] = min(values[i], values[y * columns + x] + d * cell)
                    }
                }
            }
        }

        func at(_ p: SIMD2<Float>) -> Float {
            let c = Int((p.x / reach.x + 1) / 2 * Float(columns)), r = Int((p.y / reach.y + 1) / 2 * Float(rows))
            return values[min(rows - 1, max(0, r)) * columns + min(columns - 1, max(0, c))]
        }
    }
}
