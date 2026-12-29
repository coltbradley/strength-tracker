// The wood of a summer's day: fewer trees than are planted (SceneGround.plants),
// large and round, in clumps with room between them.

import Foundation

enum SceneGrove {
    /// Between two trees, on the model: the widest first. The view shows only
    /// those that still stand at the spacing its distance asks for (`grown` in
    /// native/shaders/scene.wgsl), so that a wood from afar is not specks.
    static let spacings: [Float] = [0.34, 0.29, 0.25, 0.21, 0.18, 0.15, 0.125, 0.105, 0.088, 0.074, 0.062, 0.052]
    /// Across a clump.
    static let clump: Float = 0.667

    /// Eight numbers each, as they were, but with how tall it is as a share of the
    /// tallest, and in place of its white the widest spacing at which it stands.
    static func grown(_ plants: [Float], _ model: TerrainModel, _ cover: LandCover, _ look: SceneLook) -> [Float] {
        var out = thinned(plants, model), dice = Dice(23)
        let isLeafy = look.land.snow == 0 && look.land.place != .highMountain
        for k in stride(from: 0, to: out.count, by: 8) {
            let shape = PlantShape(rawValue: Int(out[k + 7])) ?? .cone
            let size = dice.next(), pick = dice.next(), at = SIMD2(out[k], out[k + 2])
            let built: Float = Float(cover.city.near.values[cover.index(at.x, at.y)]) / 255
            let grew: Float = 0.66 + 0.62 * Float(pow(Double(size), 1.3))
            var tall: Float = grew * (1 - 0.35 * built)
            switch shape {
            case .cone, .round:
                // Below the high ground a summer wood is mostly leaf.
                if shape == .cone, isLeafy, pick < 0.72 { out[k + 7] = Float(PlantShape.round.rawValue) }
                let (to, group) = drawn(at, cover)
                guard let y = model.height(x: to.x, z: to.y) else { break }
                (out[k], out[k + 1], out[k + 2]) = (to.x, y - 0.004, to.y)
                tall *= group
            case .column: tall *= 0.8
            case .tuft: tall *= 0.6
            case .boulder: tall *= 0.45
            }
            out[k + 3] = tall
        }
        return out
    }

    /// Trees draw together, large in the middle and small at the rim. Only within a wood.
    private static func drawn(_ at: SIMD2<Float>, _ cover: LandCover) -> (at: SIMD2<Float>, size: Float) {
        let cell = SIMD2<Float>((at.x / clump).rounded(.down), (at.y / clump).rounded(.down))
        // Its own dice, so that every tree of a clump knows the same middle.
        let column: Int = (Int(cell.x) + 1_000) * 7_919, row: Int = (Int(cell.y) + 1_000) * 104_729
        var dice = Dice(UInt64(truncatingIfNeeded: column + row))
        _ = dice.next()
        // Anywhere in the middle six tenths of its cell.
        let x: Float = 0.2 + 0.6 * dice.next(), y: Float = 0.2 + 0.6 * dice.next()
        let heart: SIMD2<Float> = (cell + SIMD2<Float>(x, y)) * clump
        let share: Float = 0.12 + 0.34 * dice.next()
        let to: SIMD2<Float> = at + (heart - at) * share
        guard cover.wood.values[cover.index(to.x, to.y)] > 128, cover.wood.values[cover.index(at.x, at.y)] > 128 else { return (at, 1) }
        let out: Float = flatLength(to - heart) / clump
        let rim: Float = min(1, max(0, (out - 0.05) / 0.35))
        let small: Float = 0.58 * rim * rim * (3 - 2 * rim), own: Float = 0.80 + 0.35 * dice.next()
        return (to, (1.36 - small) * own)
    }

    /// In the order they were planted, so that the first of them are the same in a
    /// view and in a film, which has more.
    private static func thinned(_ plants: [Float], _ model: TerrainModel) -> [Float] {
        let cell = spacings[0]
        var near: [SIMD2<Int>: [SIMD2<Float>]] = [:], out: [Float] = []
        // A cactus's arms are on its picture already.
        var left: [Int] = (0..<(plants.count / 8)).filter { i -> Bool in
            guard PlantShape(rawValue: Int(plants[i * 8 + 7])) == .column else { return true }
            let ground: Float = model.height(x: plants[i * 8], z: plants[i * 8 + 2]) ?? 0
            return plants[i * 8 + 1] < ground + 0.01
        }
        out.reserveCapacity(plants.count)
        for apart in spacings {
            left.removeAll { i -> Bool in
                let p = SIMD2<Float>(plants[i * 8], plants[i * 8 + 2])
                let c = SIMD2<Int>(Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down)))
                for x in -1...1 {
                    for z in -1...1 { for q in near[SIMD2(c.x + x, c.y + z)] ?? [] where flatLength(q - p) < apart { return false } }
                }
                near[c, default: []].append(p)
                out += plants[(i * 8)..<(i * 8 + 6)]
                out += [apart, plants[i * 8 + 7]]
                return true
            }
        }
        return out
    }
}
