// Which of the names painted on the ground can be read from here. One that
// cannot be read whole is not drawn at all; it fades as the view moves.

import Foundation

struct NameSight {
    /// As many as the shader has room for (`names` in scene.wgsl).
    static let most = 128
    /// Points on the screen a capital is tall when a name begins to show, and
    /// when it is all there.
    static let least: Float = 10, plain: Float = 12

    /// A part of the screen that is taken, in points.
    struct Taken {
        var low: SIMD2<Float>
        var top: SIMD2<Float>
        /// 0 to 1.
        var strength: Float = 1
    }

    private let view: SceneView
    private let width: Float
    private let height: Float
    private let columns: [SIMD4<Float>]
    /// Points on the screen of one unit, one unit away.
    private let unit: Float

    init(_ view: SceneView, width: Float, height: Float) {
        self.view = view
        self.width = width
        self.height = height
        columns = view.clip(width / height)
        unit = height / 2 / tangent(view.angle / 2)
    }

    private func place(_ p: SIMD3<Float>) -> (at: SIMD2<Float>, away: Float)? {
        let c = columns[0] * p.x + columns[1] * p.y + columns[2] * p.z + columns[3]
        guard c.w > 0.05 else { return nil }
        return (SIMD2((c.x / c.w / 2 + 0.5) * width, (0.5 - c.y / c.w / 2) * height), c.w)
    }

    /// A word on the screen: the line through the middle of its letters.
    private struct Seen {
        var middle: [SIMD2<Float>]
        var tall: Float
        var strength: Float
    }

    /// 0 to 1 for each name. The run is `route`, `radius` wide to each side.
    /// Names that come first are kept where two would cover each other.
    func strengths(_ names: [PaintedName], _ model: TerrainModel, route: [SIMD3<Float>], radius: Float, taken: [Taken]) -> [Float] {
        var seen: [Seen?] = names.map { see($0, model, taken) }
        guard seen.contains(where: { $0 != nil }) else { return names.map { _ in 0 } }
        let run = route.compactMap(place)
        for i in seen.indices {
            guard var one = seen[i] else { continue }
            for p in run {
                let gap = Self.away(p.at, one.middle) - one.tall / 2 - radius * unit / p.away
                one.strength *= Self.ease((gap - 0.5) / 3)
                if one.strength == 0 { break }
            }
            for j in 0..<i {
                guard let other = seen[j], other.strength > 0 else { continue }
                var over: Float = 1
                if names[i].text != names[j].text {
                    let gap = one.middle.map { Self.away($0, other.middle) }.min()! - (one.tall + other.tall) / 2
                    over = 1 - Self.ease((gap - 4) / 8)
                }
                one.strength *= 1 - over * other.strength
            }
            seen[i] = one
        }
        return seen.map { $0?.strength ?? 0 }
    }

    private func see(_ name: PaintedName, _ model: TerrainModel, _ taken: [Taken]) -> Seen? {
        let spine = name.spine, capital = name.size * PaintedName.capital
        var middle: [SIMD2<Float>] = [], low: [SIMD2<Float>] = [], tops: [SIMD2<Float>] = [], open: Float = 1
        for i in stride(from: 0, to: spine.count, by: 5) {
            let d = spine[min(i + 1, spine.count - 1)] - spine[max(i - 1, 0)], ahead = d / max(flatLength(d), 1e-9), up = SIMD2(ahead.y, -ahead.x)
            let foot = spine[i] + up * name.lift, head = foot + up * capital
            let u = Float(i) / Float(spine.count - 1) * 2 - 1, a = name.sheet.height(u, name.lift), b = name.sheet.height(u, name.lift + capital)
            let below = SIMD3(foot.x, a, foot.y), above = SIMD3(head.x, b, head.y)
            guard let p = place(below), let q = place(above) else { return nil }
            low.append(p.at)
            tops.append(q.at)
            middle.append((p.at + q.at) / 2)
            open = min(open, clear(below, model))
            if open == 0 { return nil }
        }
        let whole = middle[middle.count - 1] - middle[0], long = flatLength(whole)
        guard long > 1 else { return nil }
        // Upright, and one line of letters of about one size.
        var strength = open * Self.ease((whole.x / long + 0.08) / 0.12)
        var least = Float.infinity, most: Float = 0
        for i in 1..<middle.count {
            let step = middle[i] - middle[i - 1], length = max(flatLength(step), 1e-6), up = tops[i] - low[i]
            let tall = abs(step.x * up.y - step.y * up.x) / length
            least = min(least, tall)
            most = max(most, tall)
            // Half a letter's size is about as wide as a letter.
            let wide = length / (name.length / Float(middle.count - 1)) * name.size * 0.5
            strength *= Self.ease((wide - 5) / 2) * Self.ease(((step * whole).sum() / length / long - 0.8) / 0.12)
        }
        strength *= Self.ease((least - Self.least) / (Self.plain - Self.least)) * Self.ease((least / most - 0.25) / 0.1)
        for p in low + tops {
            strength *= Self.ease(min(p.x, width - p.x, p.y, height - p.y) / 14 - 0.4)
            for t in taken {
                let away = max(t.low - p, p - t.top, SIMD2(0, 0))
                strength *= 1 - t.strength * (1 - Self.ease(flatLength(away) / 12))
            }
        }
        return strength > 0 ? Seen(middle: middle, tall: most, strength: strength) : nil
    }

    /// Whether no hill stands before it: the steepness left between the ground
    /// and the way to the eye.
    private func clear(_ p: SIMD3<Float>, _ model: TerrainModel) -> Float {
        let to = view.eye - p, flat = flatLength(SIMD2(to.x, to.z))
        guard flat > 0.01 else { return 1 }
        var least = Float.infinity
        for i in 1...24 {
            let s = Float(i) * 0.12
            if s > flat { break }
            let at = p + to * (s / flat)
            if at.y > model.highest { break }
            guard let ground = model.height(x: at.x, z: at.z) else { break }
            least = min(least, (at.y - ground) / s)
        }
        return Self.ease((least - 0.05) / 0.08)
    }

    private static func ease(_ x: Float) -> Float {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    /// From a point to a line of points.
    private static func away(_ p: SIMD2<Float>, _ line: [SIMD2<Float>]) -> Float {
        var least = Float.infinity
        for i in 1..<line.count {
            let a = line[i - 1], d = line[i] - a, t = min(1, max(0, ((p - a) * d).sum() / max((d * d).sum(), 1e-9)))
            least = min(least, flatLength(p - a - d * t))
        }
        return least
    }
}

/// Names come and go in a quarter of a second, and never stop halfway when the
/// finger does.
public struct NameFade: Sendable {
    public var wanted: [Float] = []
    public private(set) var shown: [Float] = []
    public private(set) var isMoving = false

    public init() {}

    public mutating func step(_ seconds: Float, atOnce: Bool) {
        if shown.count != wanted.count { shown = wanted.map { _ in 0 } }
        isMoving = false
        for i in wanted.indices {
            // One that shows stays until it is clearly worse.
            let end: Float = wanted[i] > (shown[i] > 0 ? 0.35 : 0.6) ? 1 : 0, most = atOnce ? 1 : seconds * 4
            shown[i] += Swift.max(-most, Swift.min(most, end - shown[i]))
            if shown[i] != end { isMoving = true }
        }
    }

    /// A film's pictures are drawn apart from each other, so there the view
    /// alone decides; it only passes the faint part quickly.
    public static func film(_ strength: Float) -> Float {
        let t = Swift.min(1, Swift.max(0, (strength - 0.25) / 0.5))
        return t * t * (3 - 2 * t)
    }
}

private func max(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> SIMD2<Float> {
    SIMD2(Swift.max(a.x, b.x, c.x), Swift.max(a.y, b.y, c.y))
}

private func min(_ a: Float, _ b: Float) -> Float { Swift.min(a, b) }
private func min(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float { Swift.min(a, b, c, d) }
private func max(_ a: Float, _ b: Float) -> Float { Swift.max(a, b) }

extension SceneDressing {
    /// Tells a picture which painted names to show. `signs` and `cards` are what is written over them.
    public func sight(_ frame: inout SceneFrame, signs: [SceneSigns.Shown], over: FilmFrame? = nil) {
        let wide = frame.width / frame.pixelsPerPoint, high = frame.height / frame.pixelsPerPoint
        var taken = over?.taken ?? []
        for s in signs {
            guard let at = frame.view.place(s.at, wide / high) else { continue }
            let half = (s.lines.map { Float($0.text.count) * $0.size }.max() ?? 0) * 0.3 * s.scale, tall = s.lines.reduce(0) { $0 + $1.size * 1.3 } * s.scale
            let x = at.x * wide, y = at.y * high - s.post
            taken.append(NameSight.Taken(low: SIMD2(x - half, y - tall), top: SIMD2(x + half, y + s.post), strength: s.strength))
        }
        frame.names = NameSight(frame.view, width: wide, height: high)
            .strengths(names, model, route: route, radius: frame.lineRadius, taken: taken)
    }
}

extension FilmFrame {
    /// Where the title, the numbers and the credit are written.
    var taken: [NameSight.Taken] {
        [NameSight.Taken(low: SIMD2(0, 535), top: SIMD2(totals > 0 ? 430 : 270, 640)),
         NameSight.Taken(low: SIMD2(0, 650), top: SIMD2(470, 725)),
         NameSight.Taken(low: SIMD2(0, 735), top: SIMD2(FilmPlan.width, 815)),
         NameSight.Taken(low: SIMD2(0, 100), top: SIMD2(FilmPlan.width, 215), strength: title)]
    }
}
