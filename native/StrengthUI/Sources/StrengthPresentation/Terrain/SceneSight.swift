// What can stand between the camera and a place of the run: the ground, and the
// trees, buildings, bridges and towers that are drawn on it.

import Foundation

public struct SceneSight: Sendable {
    /// The line lies this far over its ground when it is asked whether a hill
    /// hides it, as in `seen` in native/shaders/scene.wgsl.
    static let over: Float = 0.03
    /// Whatever stands closer to the dot than this is drawn behind it (`closer`
    /// in the shader), so a tree beside the way does not count.
    static let beside: Float = 0.25

    /// The highest of everything in squares of ground, finest first; each level's are twice as wide.
    private struct Level: Sendable {
        var columns: Int, rows: Int
        var tops: [Float]
    }

    let reach: SIMD2<Float>
    private let cell: Float
    private let ground: Level
    private let levels: [Level]
    private let highest: Float
    /// Where water is, over all of the ground; none is known without it.
    private let water: Mask?
    /// Whether there is enough of it to look at, a fiftieth of the ground.
    let hasWater: Bool
    /// Towards the sun that is seen.
    let sun: SIMD3<Float>?

    /// `dressing` is what stands on the ground; without it the ground is bare.
    public init(_ model: TerrainModel, _ dressing: SceneDressing? = nil) {
        self.init(model, plants: dressing?.plants ?? [], shapes: dressing.map { [($0.blocks.corners, $0.blocks.triangles, 4), ($0.solids.corners, $0.solids.triangles, 9)] } ?? [], look: dressing?.look, water: dressing?.water)
    }

    init(_ model: TerrainModel, plants: [Float], shapes: [(corners: [Float], triangles: [UInt32], stride: Int)], look: SceneLook?, water: Mask? = nil) {
        self.water = water
        let wet = water?.values.lazy.filter { $0 > 127 }.count ?? 0, all = water?.values.count ?? 0
        hasWater = wet * 50 > all
        sun = look.flatMap { $0.isLight ? $0.discward : nil }
        reach = SIMD2(model.reach.x, model.reach.z)
        let columns = model.box.columns, rows = model.box.rows, fine = model.unitsPerCell / 2
        let ground = Level(columns: columns, rows: rows, tops: model.tops.map { $0.isNaN ? -1 : $0 })
        self.ground = ground
        cell = fine
        var first = Level(columns: (columns - 1) * 2, rows: (rows - 1) * 2, tops: [])
        first.tops = [Float](repeating: -1, count: first.columns * first.rows)
        let reach = self.reach
        let across = first.columns, down = first.rows
        first.tops.withUnsafeMutableBufferPointer { out in
            ground.tops.withUnsafeBufferPointer { g in
                for r in 0..<down {
                    for c in 0..<across {
                        // The middle of a quarter of a cell.
                        let i = c / 2, j = r / 2, u: Float = c % 2 == 0 ? 0.25 : 0.75, v: Float = r % 2 == 0 ? 0.25 : 0.75, k = j * columns + i
                        let north = g[k] + (g[k + 1] - g[k]) * u, south = g[k + columns] + (g[k + columns + 1] - g[k + columns]) * u
                        out[r * across + c] = north + (south - north) * v
                    }
                }
            }
            /// Whatever is this high at a place.
            func put(_ x: Float, _ z: Float, _ y: Float) {
                let c = Int((x + reach.x) / fine), r = Int((z + reach.y) / fine)
                guard c >= 0, r >= 0, c < across, r < down else { return }
                out[r * across + c] = max(out[r * across + c], y)
            }
            if let own = look?.land.plants {
                let cone = max(own.lower.y, own.overlap + own.upper.y) * own.stretch.y, wide = max(own.lower.x, own.upper.x) * own.stretch.x
                for i in stride(from: 0, to: plants.count - 7, by: 8) {
                    let size = plants[i + 3], kind = Int(plants[i + 7]), form = kind > 0 && kind <= PlantShape.sides.count ? PlantShape.sides[kind - 1].1 : nil
                    let tall = (form?.w ?? cone) * size, half = (form.map { max($0.x, $0.y) } ?? wide) * size
                    put(plants[i], plants[i + 2], plants[i + 1] + tall)
                    // The skirt of a wide one reaches the squares beside it.
                    guard half > fine * 0.6 else { continue }
                    for (x, z) in [(-half, 0), (half, 0), (0, -half), (0, half)] as [(Float, Float)] { put(plants[i] + x * 0.7, plants[i + 2] + z * 0.7, plants[i + 1] + tall * 0.5) }
                }
            }
            for (corners, triangles, wide) in shapes {
                corners.withUnsafeBufferPointer { q in
                    for t in stride(from: 0, to: triangles.count - 2, by: 3) {
                        let a = Int(triangles[t]) * wide, b = Int(triangles[t + 1]) * wide, c = Int(triangles[t + 2]) * wide
                        let ab = SIMD2(q[b] - q[a], q[b + 2] - q[a + 2]), ac = SIMD2(q[c] - q[a], q[c + 2] - q[a + 2])
                        let twice = abs(ab.x * ac.y - ab.y * ac.x), long = max(flatLength(ab), flatLength(ac), flatLength(ab - ac))
                        // Seen from above: walls have no width there, and cables too little to hide anything.
                        guard long > 1e-4, twice / long > 0.006 else { continue }
                        let steps = max(1, Int((long / (fine * 0.7)).rounded(.up)))
                        for i in 0...steps {
                            for j in 0...(steps - i) {
                                let u = Float(i) / Float(steps), v = Float(j) / Float(steps)
                                put(q[a] + ab.x * u + ac.x * v, q[a + 2] + ab.y * u + ac.y * v, q[a + 1] + (q[b + 1] - q[a + 1]) * u + (q[c + 1] - q[a + 1]) * v)
                            }
                        }
                    }
                }
            }
        }
        var levels = [first]
        while levels.count < 6, let last = levels.last, last.columns > 4, last.rows > 4 {
            var next = Level(columns: (last.columns + 1) / 2, rows: (last.rows + 1) / 2, tops: [])
            next.tops = [Float](repeating: -1, count: next.columns * next.rows)
            let wide = next.columns
            next.tops.withUnsafeMutableBufferPointer { out in
                last.tops.withUnsafeBufferPointer { from in
                    for r in 0..<last.rows { for c in 0..<last.columns { out[r / 2 * wide + c / 2] = max(out[r / 2 * wide + c / 2], from[r * last.columns + c]) } }
                }
            }
            levels.append(next)
        }
        self.levels = levels
        highest = levels[levels.count - 1].tops.max() ?? 0
    }

    /// The bare ground; nil beside it.
    func ground(_ x: Float, _ z: Float) -> Float? {
        let c = (x + reach.x) / (cell * 2), r = (z + reach.y) / (cell * 2)
        guard c >= 0, r >= 0, c < Float(ground.columns - 1), r < Float(ground.rows - 1) else { return nil }
        let i = Int(c), j = Int(r), u = c - Float(i), v = r - Float(j), k = j * ground.columns + i
        return ground.tops.withUnsafeBufferPointer { g in
            let north = g[k] + (g[k + 1] - g[k]) * u, south = g[k + ground.columns] + (g[k + ground.columns + 1] - g[k + ground.columns]) * u
            return north + (south - north) * v
        }
    }

    func isWater(_ x: Float, _ z: Float) -> Bool {
        guard let water, abs(x) < reach.x, abs(z) < reach.y else { return false }
        let across: Float = (x / reach.x + 1) / 2, down: Float = (z / reach.y + 1) / 2
        let c = Int(across * Float(water.columns)), r = Int(down * Float(water.rows))
        return water.values[min(water.rows - 1, r) * water.columns + min(water.columns - 1, c)] > 127
    }

    /// The top of whatever is highest there.
    private func top(_ x: Float, _ z: Float) -> Float? {
        let c = Int((x + reach.x) / cell), r = Int((z + reach.y) / cell)
        guard x > -reach.x, z > -reach.y, c < levels[0].columns, r < levels[0].rows else { return nil }
        return levels[0].tops[r * levels[0].columns + c]
    }

    /// Whether nothing stands between a place of the run and the eye, asked of the whole way.
    func isClear(_ dot: SIMD3<Float>, from eye: SIMD3<Float>) -> Bool {
        let p = SIMD3(dot.x, max(dot.y, ground(dot.x, dot.z) ?? dot.y) + Self.over, dot.z), to = eye - p, long = (to * to).sum().squareRoot()
        guard long > 0.01 else { return true }
        let way = to / long
        var s: Float = 0.02
        while s < long {
            let q = p + way * s
            if q.y > highest { break }
            guard let y = ground(q.x, q.z) else { break }
            if y > q.y + 0.004 { return false }
            if s > Self.beside, let y = top(q.x, q.z), y > q.y { return false }
            s += 0.015
        }
        return true
    }

    /// How steeply one has to look down on a place to see it, all round and at
    /// every distance, for many places at once.
    struct Skyline: Sendable {
        static let around = 72, rings = 20
        /// How far out each ring is.
        static let far: [Float] = (0..<rings).map { 0.6 + Float($0) * 0.8 }
        fileprivate(set) var values: [Float]

        /// The steepest thing that stands closer than `far` in this direction, 0 at the south as the camera's own turn.
        func slope(_ place: Int, _ turn: Float, _ far: Float) -> Float {
            let whole = 2 * Float.pi, a = (turn / whole - (turn / whole).rounded(.down)) * Float(Self.around), i = Int(a) % Self.around, u = a - Float(Int(a))
            let ring = min(Self.rings - 1, max(0, Int(((far - 0.6) / 0.8).rounded(.up)))), at = place * Self.around * Self.rings + ring
            return values.withUnsafeBufferPointer { v in v[at + i * Self.rings] * (1 - u) + v[at + (i + 1) % Self.around * Self.rings] * u }
        }
    }

    func skyline(_ dots: [SIMD3<Float>]) -> Skyline {
        let around = Skyline.around, rings = Skyline.rings
        var out = Skyline(values: [Float](repeating: -9, count: dots.count * around * rings))
        let ways = (0..<around).map { a -> SIMD2<Float> in
            let turn = Float(a) / Float(around) * 2 * .pi
            return SIMD2(sine(turn), cosine(turn))
        }
        out.values.withUnsafeMutableBufferPointer { v in
            for (k, dot) in dots.enumerated() {
                let y = max(dot.y, ground(dot.x, dot.z) ?? dot.y) + Self.over
                for a in 0..<around {
                    let way = ways[a]
                    var most: Float = -9, s: Float = 0.03, ring = 0
                    while ring < rings {
                        let step = max(0.03, s * 0.06)
                        while ring < rings, Skyline.far[ring] < s {
                            v[(k * around + a) * rings + ring] = most
                            ring += 1
                        }
                        let x = dot.x + way.x * s, z = dot.z + way.y * s
                        guard abs(x) < reach.x, abs(z) < reach.y, y + most * s < highest || most < -8 else { break }
                        if s < Self.beside {
                            if let g = ground(x, z) { most = max(most, (g - 0.004 - y) / s) }
                        } else {
                            // In squares about as wide as the step, so that no ridge is stepped over.
                            var level = 0, wide = cell
                            while level < levels.count - 1, wide < step * 0.8 { (level, wide) = (level + 1, wide * 2) }
                            let c = min(levels[level].columns - 1, Int((x + reach.x) / wide)), r = min(levels[level].rows - 1, Int((z + reach.y) / wide))
                            most = max(most, (levels[level].tops.withUnsafeBufferPointer { $0[r * levels[level].columns + c] } - y) / s)
                        }
                        s += step
                    }
                    for left in ring..<max(ring, rings) { v[(k * around + a) * rings + left] = most }
                }
            }
        }
        return out
    }
}

private func max(_ a: Float, _ b: Float, _ c: Float) -> Float { Swift.max(a, Swift.max(b, c)) }
private func max(_ a: Float, _ b: Float) -> Float { Swift.max(a, b) }
private func max(_ a: Int, _ b: Int) -> Int { Swift.max(a, b) }
