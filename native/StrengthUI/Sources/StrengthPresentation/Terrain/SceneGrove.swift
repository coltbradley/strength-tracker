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
        var out = plants, dice = Dice(23)
        let isLeafy = look.land.snow == 0 && look.land.place != .highMountain
        var stands = [Bool](repeating: true, count: plants.count / 8)
        for i in stands.indices {
            let k = i * 8, shape = PlantShape(rawValue: Int(plants[k + 7])) ?? .cone
            let size = dice.next(), pick = dice.next(), at = SIMD2(plants[k], plants[k + 2])
            let built = Float(cover.city.near.values[cover.index(at.x, at.y)]) / 255
            var tall = (0.66 + 0.62 * Float(pow(Double(size), 1.3))) * (1 - 0.35 * built)
            switch shape {
            case .cone, .round:
                // Below the high ground a summer wood is mostly leaf.
                if shape == .cone, isLeafy, pick < 0.72 { out[k + 7] = Float(PlantShape.round.rawValue) }
                let (to, group) = drawn(at, cover)
                guard let y = model.height(x: to.x, z: to.y) else { break }
                (out[k], out[k + 1], out[k + 2]) = (to.x, y - 0.004, to.y)
                tall *= group
            case .column:
                // One picture has the arms on it already.
                if let y = model.height(x: at.x, z: at.y), plants[k + 1] > y + 0.01 { stands[i] = false }
                tall *= 0.8
            case .tuft: tall *= 0.6
            case .boulder: tall *= 0.45
            }
            out[k + 3] = tall
        }
        return thinned(out, stands)
    }

    /// Trees draw together, large in the middle and small at the rim. Only within a wood.
    private static func drawn(_ at: SIMD2<Float>, _ cover: LandCover) -> (at: SIMD2<Float>, size: Float) {
        let cell = SIMD2((at.x / clump).rounded(.down), (at.y / clump).rounded(.down))
        // Its own dice, so that every tree of a clump knows the same middle.
        var dice = Dice(UInt64(truncatingIfNeeded: (Int(cell.x) + 1_000) * 7_919 + (Int(cell.y) + 1_000) * 104_729))
        _ = dice.next()
        let heart = (cell + 0.5 + (SIMD2(dice.next(), dice.next()) - 0.5) * 0.6) * clump
        let to = at + (heart - at) * (0.12 + 0.34 * dice.next())
        guard cover.wood.values[cover.index(to.x, to.y)] > 128, cover.wood.values[cover.index(at.x, at.y)] > 128 else { return (at, 1) }
        let rim = min(1, max(0, (flatLength(to - heart) / clump - 0.05) / 0.35))
        return (to, (1.36 - 0.58 * rim * rim * (3 - 2 * rim)) * (0.80 + 0.35 * dice.next()))
    }

    /// In the order they were planted, so that the first of them are the same in a
    /// view and in a film, which has more.
    private static func thinned(_ plants: [Float], _ stands: [Bool]) -> [Float] {
        let cell = spacings[0]
        var near: [SIMD2<Int>: [SIMD2<Float>]] = [:], left = stands.indices.filter { stands[$0] }, out: [Float] = []
        out.reserveCapacity(plants.count)
        for apart in spacings {
            left.removeAll { i in
                let p = SIMD2(plants[i * 8], plants[i * 8 + 2]), c = SIMD2(Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down)))
                for x in -1...1 {
                    for z in -1...1 { for q in near[SIMD2(c.x + x, c.y + z)] ?? [] where flatLength(q - p) < apart { return false } }
                }
                near[c, default: []].append(p)
                out += plants[(i * 8)..<(i * 8 + 6)] + [apart, plants[i * 8 + 7]]
                return true
            }
        }
        return out
    }
}
