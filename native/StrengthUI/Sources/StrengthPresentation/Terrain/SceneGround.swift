// What the shader needs to know about the ground: where shadows end, how high
// it is, which way it faces, where trees stand, and the grain that clouds and
// earth are made of. Worked out once; the same ground is always the same.

import Foundation

/// Always the same numbers, so the same run is the same picture every time and
/// a film's pieces fit each other.
struct Dice {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    /// 0 up to 1.
    mutating func next() -> Float {
        state = state * 16_807 % 2_147_483_647
        return Float(Double(state) / 2_147_483_647)
    }
}

public enum SceneGround {
    /// A number in the two bytes a graphics chip can blend between.
    static func half(_ v: Float) -> UInt16 {
        let bits = v.bitPattern, sign = UInt16(truncatingIfNeeded: bits >> 16) & 0x8000
        let exponent = Int(bits >> 23 & 0xff) - 112
        guard exponent > 0 else { return sign } // Too small to matter here.
        guard exponent < 31 else { return sign | 0x7bff }
        let rounded = UInt32(exponent) << 10 + (bits & 0x7f_ffff + 0x1000) >> 13
        return sign | UInt16(min(rounded, 0x7bff))
    }

    /// For every corner of the ground: how high its shadow reaches, its height,
    /// and how far it leans east and south. Four halves each.
    public static func shade(_ model: TerrainModel, _ cover: LandCover, _ look: SceneLook) -> [UInt16] {
        let columns = model.box.columns, rows = model.box.rows, cell = model.unitsPerCell
        let tops = model.tops.map { $0.isNaN ? 0 : $0 }, sun = look.sunward
        let flat = (sun.x * sun.x + sun.z * sun.z).squareRoot(), dx = sun.x / flat / cell, dz = sun.z / flat / cell, rise = sun.y / flat
        // Trees throw a little shade too.
        var canopy = [Float](repeating: 0, count: tops.count)
        for r in 0..<rows {
            for c in 0..<columns {
                let at = cover.index((Float(c) - Float(columns - 1) / 2) * cell, (Float(r) - Float(rows - 1) / 2) * cell)
                canopy[r * columns + c] = tops[r * columns + c] + look.land.plants.size * 0.75 * Float(cover.wood.values[at]) / 255
            }
        }
        // And buildings more: half of one, for a cell is wider than most.
        for b in cover.city.buildings {
            let p = CityGround.middle(b.ring), c = Int((p.x / cell + Float(columns - 1) / 2).rounded()), r = Int((p.y / cell + Float(rows - 1) / 2).rounded())
            guard c >= 0, r >= 0, c < columns, r < rows else { continue }
            let i = r * columns + c
            canopy[i] = max(canopy[i], tops[i] + SceneCity.tall(b.metres) * model.unitsPerMetre * TerrainModel.exaggeration * 0.5)
        }
        var steps: [Float] = [], reach = cell * 1.2
        let highest = tops.max() ?? 0
        while reach < 9, reach * rise < highest + 0.2 {
            steps.append(reach)
            reach = reach * 1.05 + cell * 0.3
        }
        var out = [UInt16](repeating: 0, count: columns * rows * 4)
        let wide = Float(columns - 1), deep = Float(rows - 1)
        canopy.withUnsafeBufferPointer { h in
            for r in 0..<rows {
                for c in 0..<columns {
                    var top: Float = 0
                    for q in steps {
                        let x = Float(c) + dx * q, y = Float(r) + dz * q
                        if x < 0 || y < 0 || x >= wide || y >= deep { break }
                        let i = Int(x), j = Int(y), u = x - Float(i), v = y - Float(j), k = j * columns + i
                        let north = h[k] + (h[k + 1] - h[k]) * u, south = h[k + columns] + (h[k + columns + 1] - h[k + columns]) * u
                        top = max(top, north + (south - north) * v - q * rise)
                    }
                    let k = r * columns + c
                    out[k * 4] = half(top)
                    out[k * 4 + 1] = half(tops[k])
                    out[k * 4 + 2] = half(model.ground.normals[k * 3])
                    out[k * 4 + 3] = half(model.ground.normals[k * 3 + 2])
                }
            }
        }
        return out
    }

    // MARK: hollows and crests

    /// What level ground, and every even slope, is given (`LEVEL` in the shader).
    static let level: UInt8 = 191

    /// How open each corner of the ground is, a byte each: less in a fold or a
    /// valley, more on a crest. Measured from the slope each place lies on, so
    /// that a hillside is not dark for being steep: its light tells that. Close
    /// by for gullies, and wide for valleys. The same in every look.
    public static func open(_ model: TerrainModel) -> [UInt8] {
        let columns = model.box.columns, rows = model.box.rows, cell = model.unitsPerCell
        let tops = model.tops.map { $0.isNaN ? 0 : $0 }, normals = model.ground.normals
        // How far, and how much it counts.
        let rings: [(far: Float, share: Float)] = [(0.07, 0.30), (0.15, 0.40), (0.34, 0.55), (0.70, 0.75), (1.2, 0.55)], ways = 12
        let looks = rings.enumerated().flatMap { i, ring in
            (0..<ways).map { k -> (x: Float, z: Float, ring: Int) in
                let a = (Float(k) + Float(i) * 0.37) * 2 * .pi / Float(ways)
                return (cosine(a) * ring.far, sine(a) * ring.far, i)
            }
        }
        let wide = Float(columns - 1), deep = Float(rows - 1)
        var out = [UInt8](repeating: level, count: columns * rows)
        tops.withUnsafeBufferPointer { h in
            for r in 0..<rows {
                for c in 0..<columns {
                    let k = r * columns + c, up = max(normals[k * 3 + 1], 0.2), east = -normals[k * 3] / up, south = -normals[k * 3 + 2] / up
                    var sum: Float = 0
                    for l in looks {
                        let x = Float(c) + l.x / cell, y = Float(r) + l.z / cell
                        // Beyond the edge nobody knows.
                        guard x >= 0, y >= 0, x < wide, y < deep else { continue }
                        let i = Int(x), j = Int(y), u = x - Float(i), v = y - Float(j), q = j * columns + i
                        let north = h[q] + (h[q + 1] - h[q]) * u, far = h[q + columns] + (h[q + columns + 1] - h[q + columns]) * u
                        let rise = (north + (far - north) * v - h[k] - east * l.x - south * l.z) / rings[l.ring].far
                        // What stands over it takes light away; what falls off gives a little back.
                        sum -= rise / (1 + rise * rise).squareRoot() * rings[l.ring].share * (rise > 0 ? 1 : 0.4)
                    }
                    out[k] = UInt8(min(255, max(0, Float(level) + sum / Float(ways) * 330)))
                }
            }
        }
        return out
    }

    // MARK: trees

    /// Eight numbers a plant: where it stands and how large it is; how it is
    /// turned, which colour it has, how white, and its shape. They come in no
    /// order, so any first part of them is a thinner wood. `most` is the limit
    /// for all shapes together.
    public static func plants(_ model: TerrainModel, _ cover: LandCover, _ look: SceneLook, clear: SceneClearing, most: Int) -> [Float] {
        var dice = Dice(7), out: [Float] = []
        let reach = cover.reach, plants = look.land.plants, edgeOfWoods = cover.topOfWoods(model)
        out.reserveCapacity(most * 8)
        for _ in 0..<(most * 6) where out.count < most * 8 {
            let x = (dice.next() * 2 - 1) * reach.x * 0.997, z = (dice.next() * 2 - 1) * reach.y * 0.997, at = cover.index(x, z)
            let chance = dice.next(), size = dice.next(), turn = dice.next(), white = dice.next()
            let edge = max(abs(x) / reach.x, abs(z) / reach.y)
            // Few stand between houses, and all are small beside a town's towers.
            let built = Float(cover.city.built.values[at]) / 255, town = Float(cover.city.near.values[at]) / 255
            guard built < 0.15 || (white * 53).truncatingRemainder(dividingBy: 1) > built * 0.9 else { continue }
            guard cover.water.values[at] < 60, cover.snow.values[at] < 60, clear.mask.values[at] == 0, edge <= 0.95, look.land.snow == 0 || cover.wood.values[at] > 170, let y = model.height(x: x, z: z),
                  let plant = plants.plant(cover, at, chance: chance, pick: (turn * 31).truncatingRemainder(dividingBy: 1), isAboveWoods: y > edgeOfWoods) else { continue }
            func put(_ p: Plant, _ x: Float, _ y: Float, _ z: Float, _ tall: Float) {
                out += [x, y - 0.004, z, tall * p.size, turn * 6, Float(p.colour + Int(turn * 97) % p.colours), white, Float(p.shape.rawValue)]
            }
            let tall: Float = plants.size * (0.55 + 0.8 * size) * min(1, (0.96 - edge) * 14) * (1 - 0.45 * max(built, min(1, town * 2)))
            put(plant, x, y, z, tall)
            guard plant == .saguaro, size > 0.3 else { continue }
            // Its arms, against the stem and part of the way up.
            let side = SIMD2(cosine(turn * 6), sine(turn * 6)) * tall * 0.23
            put(.arm, x + side.x, y + tall * (0.6 + 0.2 * white), z + side.y, tall)
            if size > 0.6 { put(.arm, x - side.x, y + tall * (0.85 - 0.2 * white), z - side.y, tall * 0.85) }
        }
        return Array(out.prefix(most * 8))
    }

    // MARK: grain

    public static let grainSide = 48

    /// Two bytes a voxel that repeat without a seam: heaps for the clouds, and
    /// something finer to fray them.
    public static func grain() -> [UInt8] {
        var dice = Dice(11)
        let n = grainSide
        func lattice(_ cells: Int) -> [Float] {
            let v = (0..<(cells * cells * cells)).map { _ in dice.next() }
            // Smooth between the lattice's points, one axis at a time.
            var out = [Float](repeating: 0, count: n * n * n)
            let steps = (0..<n).map { i -> (Int, Int, Float) in
                let x = Float(i * cells) / Float(n), a = Int(x), f = x - Float(a)
                return (a, (a + 1) % cells, f * f * (3 - 2 * f))
            }
            v.withUnsafeBufferPointer { v in
                for k in 0..<n {
                    let (k0, k1, w) = steps[k]
                    for j in 0..<n {
                        let (j0, j1, t) = steps[j]
                        for i in 0..<n {
                            let (i0, i1, u) = steps[i]
                            func row(_ k: Int, _ j: Int) -> Float {
                                let a = v[(k * cells + j) * cells + i0], b = v[(k * cells + j) * cells + i1]
                                return a + (b - a) * u
                            }
                            let near = row(k0, j0) + (row(k0, j1) - row(k0, j0)) * t, far = row(k1, j0) + (row(k1, j1) - row(k1, j0)) * t
                            out[(k * n + j) * n + i] = near + (far - near) * w
                        }
                    }
                }
            }
            return out
        }
        /// How close the nearest of many scattered points is: 1 on it.
        func heaps(_ cells: Int) -> [Float] {
            let p = (0..<(cells * cells * cells)).map { _ in SIMD3(dice.next(), dice.next(), dice.next()) }
            var out = [Float](repeating: 0, count: n * n * n)
            p.withUnsafeBufferPointer { p in
                for k in 0..<n {
                    for j in 0..<n {
                        for i in 0..<n {
                            let at = SIMD3(Float(i), Float(j), Float(k)) * Float(cells) / Float(n)
                            let c = (Int(at.x), Int(at.y), Int(at.z))
                            var best: Float = 9
                            for dz in -1...1 {
                                for dy in -1...1 {
                                    for dx in -1...1 {
                                        let x = (c.0 + dx + cells) % cells, y = (c.1 + dy + cells) % cells, z = (c.2 + dz + cells) % cells
                                        let q = p[(z * cells + y) * cells + x]
                                        let d = SIMD3(Float(c.0 + dx), Float(c.1 + dy), Float(c.2 + dz)) + q - at
                                        best = min(best, (d * d).sum())
                                    }
                                }
                            }
                            out[(k * n + j) * n + i] = 1 - min(1, best.squareRoot())
                        }
                    }
                }
            }
            return out
        }
        let l1 = lattice(4), l2 = lattice(8), l3 = lattice(16), h1 = heaps(4), h2 = heaps(8), h3 = heaps(14)
        var out = [UInt8](repeating: 0, count: n * n * n * 2)
        for i in l1.indices {
            let heap: Float = l1[i] * 0.35 + l2[i] * 0.15 + h1[i] * 0.32 + h2[i] * 0.18
            let fine: Float = h2[i] * 0.5 + h3[i] * 0.3 + l3[i] * 0.2
            out[i * 2] = UInt8(255 * heap)
            out[i * 2 + 1] = UInt8(255 * fine)
        }
        return out
    }
}

/// Where no tree may stand: on trails, on the run and under painted names.
public struct SceneClearing: Sendable {
    var mask: Mask

    /// `around` has the landmarks that no tree may grow through; none where they are not drawn.
    public init(_ cover: LandCover, line: SceneLine, names: [PaintedName], tracks: Bool = true, around model: TerrainModel? = nil) {
        var mask = Mask(cover.wood.columns, cover.wood.rows)
        let wide = Float(mask.columns) / (2 * cover.reach.x)
        func pixels(_ p: SIMD2<Float>) -> SIMD2<Float> { LandCover.pixel(p, cover.reach, mask) }
        for t in cover.trails { mask.stroke(t.line.map(pixels), 0.085 * wide, 255) }
        for piece in line.drawn {
            // Room for every strand, as wide as they are from not far off.
            let most = piece.map { abs($0.lane) }.max() ?? 0
            for side in most > 0.1 ? [Float(-1), 0, 1] : [0] {
                mask.stroke(piece.indices.map { i in
                    let d = piece[min(i + 1, piece.count - 1)].at - piece[max(i - 1, 0)].at, long = flatLength(SIMD2(d.x, d.z))
                    let across = long > 0 ? SIMD2(-d.z, d.x) / long : SIMD2<Float>(0, 0)
                    return pixels(SIMD2(piece[i].at.x, piece[i].at.z) + across * (side * abs(piece[i].lane) * 0.05))
                }, 0.075 * wide, 255)
            }
        }
        for b in cover.city.buildings { mask.fill([b.ring.map(pixels)], 255) }
        for one in cover.city.lone { mask.stroke([pixels(one), pixels(one + SIMD2(0.001, 0))], CityGround.clearing * 2 * wide, 255) }
        if let model {
            for l in model.landmarks where l.landmark.clears > 0 {
                let p = SIMD2(l.at.x, l.at.z)
                mask.stroke([pixels(p), pixels(p + SIMD2(0.001, 0))], l.landmark.clears * 2.3 * model.unitsPerMetre * wide, 255)
            }
        }
        for street in cover.city.streets { mask.stroke(street.line.map(pixels), 0.02 * wide, 255) }
        // Larger ones are read from where trees are small beside them.
        for name in names where name.size < 0.2 { mask.stroke(name.spine.map(pixels), name.size * 2 * wide, 255) }
        self.mask = mask
    }
}
