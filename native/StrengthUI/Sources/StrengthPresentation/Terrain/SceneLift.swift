// The lifts of a ski day in the 3D view: towers, two cables, the chairs or
// cabins on them and a house at each end. Much larger than they are, like
// everything that must be seen from a hill away. A run is a line on the snow;
// a lift stands over it, so the two are never taken for each other.

import Foundation

public enum SceneLift {
    typealias Point = SIMD3<Float>

    /// All sizes below are times this: at 1 a chair is lost from a hill away.
    static let larger: Float = 2

    /// In the model's units, as a trail's width is (`SceneStrip.path`).
    static let tower: Float = 0.062, apart: Float = 0.011, gap: Float = 0.24
    static let steel = Point(0.10, 0.12, 0.20), red = Point(0.62, 0.04, 0.09), white = Point(0.92, 0.94, 1), glass = Point(0.55, 0.78, 0.95), lamp = Point(1, 0.72, 0.30)

    /// Nine numbers a corner: where it is, which way it faces, and its colour.
    static func build(_ lifts: [LandCover.Lift], _ model: TerrainModel) -> (corners: [Float], triangles: [UInt32]) {
        var out = Maker()
        for lift in lifts { out.add(lift, model) }
        return (out.corners, out.triangles)
    }

    private struct Maker {
        var corners: [Float] = [], triangles: [UInt32] = []

        /// `middle` and half its size along each of three directions.
        mutating func box(_ middle: Point, _ x: Point, _ y: Point, _ z: Point, _ colour: Point, top: Point? = nil) {
            for (out, a, b) in [(x, y, z), (-x, z, y), (y, z, x), (-y, x, z), (z, x, y), (-z, y, x)] {
                let long = (out * out).sum().squareRoot(), n = long > 0 ? out / long : Point(0, 1, 0), first = UInt32(corners.count / 9), c = top != nil && n.y > 0.7 ? top! : colour
                for (s, t) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                    let p = (middle + out + a * s + b * t) * larger
                    corners += [p.x, p.y, p.z, n.x, n.y, n.z, c.x, c.y, c.z]
                }
                triangles += [first, first + 1, first + 2, first, first + 2, first + 3]
            }
        }

        mutating func add(_ lift: LandCover.Lift, _ model: TerrainModel) {
            let isBelt = ["magic_carpet", "rope_tow"].contains(lift.kind), isCabin = ["gondola", "cable_car", "mixed_lift"].contains(lift.kind), isDrag = ["drag_lift", "platter", "t-bar", "j-bar"].contains(lift.kind)
            let high = isBelt ? 0.006 : isDrag ? tower * 0.7 : tower
            // Only as far as there is ground.
            var ground: [Point] = []
            for p in SceneStrip.spaced(lift.line, 0.04) {
                if let y = model.height(x: p.x, z: p.y) { ground.append(Point(p.x, y, p.y) / larger) } else if ground.count > 1 { break } else { ground = [] }
            }
            guard ground.count > 2 else { return }
            var along: [Float] = [0]
            for (a, b) in zip(ground, ground.dropFirst()) { along.append(along[along.count - 1] + TerrainModel.flat(a, b)) }
            let whole = along[along.count - 1]
            guard whole > 0.06 else { return }
            func at(_ s: Float) -> Point {
                let s = min(whole, max(0, s)), i = min(along.count - 2, max(0, (along.firstIndex { $0 >= s } ?? 1) - 1)), d = along[i + 1] - along[i]
                return ground[i] + (ground[i + 1] - ground[i]) * (d > 0 ? (s - along[i]) / d : 0)
            }
            let up = Point(0, 1, 0), count = max(1, Int((whole / gap).rounded())), space = whole / Float(count)
            func ahead(_ s: Float) -> Point {
                let d = at(s + 0.05) - at(s - 0.05), long = (d.x * d.x + d.z * d.z).squareRoot()
                return long > 0 ? Point(d.x / long, 0, d.z / long) : Point(1, 0, 0)
            }
            // The cable hangs from tower to tower, and over any rise between them.
            var tops = (0...count).map { at(Float($0) * space) + up * ($0 == 0 || $0 == count ? high * 0.55 : high) }
            for k in 0..<count {
                for q in 1..<6 {
                    let s = Float(q) / 6, place: Float = (Float(k) + s) * space, rise: Float = tops[k + 1].y - tops[k].y
                    let cable: Float = tops[k].y + rise * s, clear: Float = at(place).y + high * 0.45
                    let need: Float = clear - cable
                    if need > 0 {
                        tops[k].y += need
                        tops[k + 1].y += need
                    }
                }
            }
            func cable(_ s: Float) -> Point {
                let k = min(count - 1, max(0, Int(s / space))), t = s / space - Float(k), p = at(s)
                return Point(p.x, tops[k].y + (tops[k + 1].y - tops[k].y) * t - (isBelt ? 0 : 0.012 * 4 * t * (1 - t)), p.z)
            }
            let steps = max(2, Int(whole / 0.04))
            for side in isBelt ? [Float(0)] : [Float(-1), 1] {
                for i in 0..<steps {
                    let s0 = whole * Float(i) / Float(steps), s1 = whole * Float(i + 1) / Float(steps), across = Point(-ahead(s0).z, 0, ahead(s0).x), next = Point(-ahead(s1).z, 0, ahead(s1).x)
                    let a = cable(s0) + across * (side * apart), b = cable(s1) + next * (side * apart), half = (b - a) / 2
                    let wide: Float = isBelt ? 0.006 : 0.0016
                    box((a + b) / 2, half, up * wide * (isBelt ? 0.4 : 1), across * wide, steel)
                }
            }
            if !isBelt, count > 1 {
                for k in 1..<count {
                    let s = Float(k) * space, foot = at(s), f = ahead(s), across = Point(-f.z, 0, f.x), tall = tops[k].y - foot.y
                    box(foot + up * (tall / 2 - 0.004), f * 0.0026, up * (tall / 2 + 0.004), across * 0.0026, steel)
                    box(tops[k], f * 0.0028, up * 0.0018, across * (apart * 1.35), steel)
                }
                let each: Float = isCabin ? 0.17 : isDrag ? 0.10 : 0.115, n = Int(whole / each)
                for i in 0..<n {
                    let s = (Float(i) + 0.5) * whole / Float(n), f = ahead(s), across = Point(-f.z, 0, f.x), p = cable(s) + across * (i % 2 == 0 ? apart : -apart)
                    if isCabin {
                        box(p - up * 0.004, f * 0.001, up * 0.004, across * 0.001, steel)
                        box(p - up * 0.0155, f * 0.009, up * 0.0075, across * 0.007, red, top: white)
                        box(p - up * 0.0135, f * 0.0094, up * 0.003, across * 0.0074, glass)
                    } else if isDrag {
                        box(p - up * 0.012, f * 0.0008, up * 0.012, across * 0.0008, steel)
                        box(p - up * 0.024, f * 0.001, up * 0.001, across * 0.006, red)
                    } else {
                        box(p - up * 0.006, f * 0.0009, up * 0.006, across * 0.0009, steel)
                        box(p - up * 0.0155, f * 0.0055, up * 0.0012, across * 0.009, red)
                        box(p - up * 0.0105 - f * 0.005, f * 0.0011, up * 0.0055, across * 0.009, red)
                    }
                }
            }
            for s in [0, whole] {
                let p = at(s), f = ahead(s), across = Point(-f.z, 0, f.x), size: Float = isBelt || isDrag ? 0.6 : 1
                box(p + up * (0.013 * size), f * (0.026 * size), up * (0.019 * size), across * (0.019 * size), red)
                box(p + up * (0.034 * size), f * (0.029 * size), up * (0.0035 * size), across * (0.022 * size), white)
                box(p + up * (0.015 * size), f * (0.0265 * size), up * (0.007 * size), across * (0.009 * size), lamp)
            }
        }
    }
}
