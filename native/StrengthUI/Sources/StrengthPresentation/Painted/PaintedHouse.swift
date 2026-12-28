// The houses at the ends of the lifts. They are part of the painting, not of
// what is written on it: boards and snow with a grain, a drift at the foot, a
// shadow, the same air as the hill they stand on, and trees in front of them.

import Foundation

struct PaintedHouse: Sendable {
    typealias Point = SIMD2<Float>

    /// The foot of the house in the picture, and where that is on the ground.
    var at: Point, ground: Point
    var d: Float
    /// Pixels for one of the units it is drawn in; the house is about 45 wide.
    var n: Float

    /// The ends of every lift that can be seen. Lifts that meet share a house, and a carpet has none.
    static func all(_ ground: PaintedGround, _ view: PaintedView, _ far: UnsafePointer<Float>) -> [PaintedHouse] {
        var out: [PaintedHouse] = []
        let unit = Float(view.width) / 3_400
        for lift in ground.lifts where !["magic_carpet", "rope_tow"].contains(lift.kind) && PaintedView.along(lift.line, 12 * view.scale).count > 3 {
            for p in [lift.line.first!, lift.line.last!] {
                let to = view.seen(p), at = view.pixel(to.u, to.d, ground.height(p.x, p.y)), c = Int(at.x), r = Int(at.y)
                guard at.x >= 0, c < view.width, r >= 0, r < view.height + 40, far[min(view.height - 1, r) * view.width + c] >= to.d - 45 * view.scale else { continue }
                let n = 1.3 * max(0.55, view.depth(to.d).size / view.size) * unit
                guard !out.contains(where: { let o = $0.at - at; return (o * o).sum().squareRoot() < 40 * unit }) else { continue }
                out.append(PaintedHouse(at: at, ground: p, d: to.d, n: n))
            }
        }
        return out.sorted { $0.d > $1.d }
    }

    /// Whether a place in the picture lies on the house.
    func covers(_ p: Point) -> Bool {
        let q = (p - at) / n
        return q.x > -20 && q.x < 25 && q.y > -29 && q.y < 9
    }

    /// Whether a tree rooted here would stand in the house or hide most of it. Beside it, trees come close.
    func bars(_ c: Float, _ r: Float) -> Bool {
        let x = (c - at.x) / n, y = (r - at.y) / n
        return y > -8 && y < 12 ? x > -24 && x < 30 : y >= 12 && y < 58 && x > -15 && x < 19
    }

    // MARK: its shape, in units from the foot: right and down

    static let left: Float = -46, right: Float = 60, top: Float = -40, bottom: Float = 26

    enum Face { case snow, roof, front, side }

    private static let roof: [Point] = [Point(-8, -26), Point(12, -32), Point(27, -13), Point(6, -5)]
    private static let verge: [Point] = [Point(-8, -26), Point(-22, -9), Point(-19, -6), Point(-5, -21), Point(6, -5), Point(8, -8)]
    private static let front: [Point] = [Point(-18, 5), Point(4, 10), Point(4, -7), Point(-7, -23), Point(-18, -10)]
    private static let side: [Point] = [Point(4, 10), Point(23, 3), Point(23, -14), Point(4, -7)]

    static func isIn(_ p: Point, _ shape: [Point]) -> Bool {
        var inside = false, j = shape.count - 1
        for i in shape.indices {
            let a = shape[i], b = shape[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    static func face(_ p: Point) -> Face? {
        isIn(p, verge) ? .snow : isIn(p, roof) ? .roof : isIn(p, front) ? .front : isIn(p, side) ? .side : nil
    }

    /// How far above the ground a point of a wall is, and how far under the eaves.
    static func wall(_ p: Point, _ face: Face) -> (foot: Float, eaves: Float) {
        if face == .front {
            let eaves = p.x < -7 ? -10 - (p.x + 18) * 13 / 11 : -23 + (p.x + 7) * 16 / 11
            return (5 + (p.x + 18) * 5 / 22 - p.y, p.y - eaves)
        }
        return (10 - (p.x - 4) * 7 / 19 - p.y, p.y - (-7 - (p.x - 4) * 7 / 19))
    }

    /// A lit window, or the gate the chairs go through.
    static func isLight(_ p: Point, _ face: Face) -> Bool {
        let foot = wall(p, face).foot
        if face == .front { return p.x > -13 && p.x < -1.5 && foot > 1.5 && foot < 11 }
        return foot > 6 && foot < 11.5 && ((p.x > 8 && p.x < 12) || (p.x > 15.5 && p.x < 19.5)) && abs(p.x - (p.x < 14 ? 10 : 17.5)) > 0.35
    }
}
