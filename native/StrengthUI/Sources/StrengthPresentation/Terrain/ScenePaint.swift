// The strokes of a painted map: which of them each picture needs, how many, and
// how the wood gives way to the run. Where a stroke lies and what it is like is
// decided in native/shaders/scene.wgsl, from its number alone.

import Foundation

public enum ScenePaint {
    // The shader's own numbers.
    /// Between two strokes, of their length.
    static let gap: Float = 0.6
    /// Cells of a tile, each way.
    static let tile: Float = 7
    public static let coats = 3, cornersOfTile = 7 * 7 * 6

    /// Strokes in the ground's own picture are so many pixels long, at each of its levels.
    public static let stroke: Float = 96
    /// Two to the power of these are the lengths of the strokes made anew, on the
    /// model. The first is shorter than the shortest in the ground's picture.
    static let sizes: [Float] = [-2, -3, -4]
    /// They grow in between these lengths on the screen, in points.
    public static let grows: ClosedRange<Float> = 20...34

    /// The strokes that cover one level of the ground's picture.
    public static func count(width: Int, height: Int) -> Int {
        guard min(width, height) >= 32 else { return 0 }
        func cells(_ n: Int) -> Int { Int((Float(n) / (stroke * gap)).rounded(.up)) + 2 }
        return cells(width) * cells(height) * coats
    }

    /// Eight strokes of leaves a plant, or the four that matter most.
    public static func cornersOfLeaves(_ strokes: Float) -> Int { strokes > 0.4 ? 48 : 24 }

    /// The tiles of ground whose strokes are large enough to be seen in this
    /// picture and not outside it: four numbers each, the large ones first. None
    /// from afar, where the ground's own picture has them all.
    public static func tiles(_ frame: SceneFrame, _ model: TerrainModel) -> [Float] {
        let view = frame.view, shape = frame.width / frame.height, m = view.clip(shape)
        let point = 2 * tangent(view.angle / 2) / frame.height * frame.pixelsPerPoint
        var out: [Float] = []
        for size in sizes {
            let long = Float(exp2(Double(size))), side = tile * gap * long, reach = long / (grows.lowerBound * point)
            // Only ground this near can have any.
            guard view.eye.y - model.highest < reach else { continue }
            func cells(_ eye: Float, _ edge: Float) -> ClosedRange<Int>? {
                let low = Int((max(-edge, eye - reach) / side).rounded(.down)), high = Int((min(edge, eye + reach) / side).rounded(.down))
                return low <= high ? low...high : nil
            }
            guard let columns = cells(view.eye.x, model.reach.x), let rows = cells(view.eye.z, model.reach.z) else { continue }
            // A stroke reaches out of its cell, up to its own length.
            let half = side / 2 + long
            for r in rows {
                for c in columns {
                    let x = (Float(c) + 0.5) * side, z = (Float(r) + 0.5) * side
                    let at = SIMD3(x, model.height(x: min(max(x, -model.reach.x), model.reach.x), z: min(max(z, -model.reach.z), model.reach.z)) ?? 0, z)
                    let away = at - view.eye, radius = half * 1.42 + steepest(model, x, z, half, at.y)
                    guard (away * away).sum().squareRoot() - radius < reach else { continue }
                    let p = m[0] * at.x + m[1] * at.y + m[2] * at.z + m[3], h = tangent(view.angle / 2)
                    guard p.w > -radius, abs(p.x) < p.w + radius * (1 / (h * shape) + 1), abs(p.y) < p.w + radius * (1 / h + 1) else { continue }
                    out += [Float(c), Float(r), size, 1]
                }
            }
        }
        return out
    }

    /// How far the ground of a tile rises or falls from its middle.
    private static func steepest(_ model: TerrainModel, _ x: Float, _ z: Float, _ half: Float, _ y: Float) -> Float {
        var most: Float = 0
        for (i, j) in [(-1, -1), (-1, 1), (1, -1), (1, 1), (0, 1), (0, -1), (1, 0), (-1, 0)] as [(Float, Float)] {
            if let h = model.height(x: x + i * half, z: z + j * half) { most = max(most, abs(h - y)) }
        }
        return most
    }

    /// Beside the run a wood is lower, by how wide the line is just then: each
    /// plant's kind also says how far it stands from it, up to half a unit. A
    /// `few` in sixteen stand as tall as they are, so that no strip is cut.
    static func beside(_ plants: [Float], _ line: SceneLine, few: Int = 2) -> [Float] {
        let cell: Float = 0.12, far: Float = 0.48
        var near: [SIMD2<Int>: [SIMD2<Float>]] = [:]
        func at(_ p: SIMD2<Float>) -> SIMD2<Int> { SIMD2(Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down))) }
        for piece in line.pieces {
            var last: SIMD2<Float>?
            for p in piece {
                let q = SIMD2(p.x, p.z)
                if let l = last, flatLength(q - l) < 0.01 { continue }
                near[at(q), default: []].append(q)
                last = q
            }
        }
        var out = plants
        for i in stride(from: 0, to: plants.count, by: 8) {
            let p = SIMD2(plants[i], plants[i + 2]), c = at(p)
            var least = far
            if (i / 8 * 7) % 16 >= few {
                for x in -4...4 {
                    for z in -4...4 { for q in near[SIMD2(c.x + x, c.y + z)] ?? [] { least = min(least, flatLength(q - p)) } }
                }
            }
            out[i + 7] = plants[i + 7] + least
        }
        return out
    }
}

/// How many of the strokes are drawn: it goes up and down a little at a time, so
/// none is ever seen to come or go.
public struct StrokeCount: Sendable {
    public private(set) var now: Float = 1
    public init() {}

    /// `isMoving`: under a finger, or on the way somewhere. `isSpent`: the phone is warm or saves its battery.
    public static func wanted(isMoving: Bool, isSpent: Bool) -> Float {
        isSpent ? isMoving ? 0.15 : 0.5 : isMoving ? 0.4 : 1
    }

    /// Whether it is on its way still.
    public mutating func step(_ seconds: Float, to wanted: Float) -> Bool {
        let most = seconds / 0.4
        now += min(most, max(-most, wanted - now))
        return now != wanted
    }
}
