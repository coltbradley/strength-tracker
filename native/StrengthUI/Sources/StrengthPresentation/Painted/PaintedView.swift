// Where the painted map is looked at from. Like the maps resorts hang by their
// lifts: from the foot of the hill, tilted so what is further lies higher, and
// from the side where the hills hide the least.

import Foundation

struct PaintedView: Sendable {
    typealias Point = SIMD2<Float>

    let width: Int, height: Int
    /// Radians the picture is turned; 0 looks south.
    var turn: Float
    /// Pixels in a metre at the front.
    var size: Float = 1
    /// The row the front of the resort stands on, and the metres that are in the middle.
    var foot: Float = 0
    var across: Float = 0
    /// How large the resort is (`PaintedGround.scale`), and how much taller hills are drawn.
    let scale: Float
    let tall: Float
    let lowest: Float
    /// Metres from the front of the picture to the resort's middle.
    let front: Float

    /// A wide, low resort is looked at from higher up, so it fills the picture.
    private var tilt: Float = 0.47
    private let sine: Float, cosine: Float

    init(_ ground: PaintedGround, turn: Float, width: Int, height: Int) {
        (self.turn, self.width, self.height) = (turn, width, height)
        scale = ground.scale
        lowest = ground.lowest
        tall = min(2, max(0.75, 0.37 * 4_600 * ground.scale / max(200, ground.highest - ground.lowest)))
        front = 3_000 * ground.scale
        (sine, cosine) = (sin(turn), cos(turn))
        fit(ground)
    }

    /// Metres on the ground for `u` to the right and `d` away.
    @inline(__always) func place(_ u: Float, _ d: Float) -> Point {
        let x = -u, y = front - d
        return Point(x * cosine - y * sine, x * sine + y * cosine)
    }

    @inline(__always) func seen(_ p: Point) -> (u: Float, d: Float) {
        (-(p.x * cosine + p.y * sine), front - (p.y * cosine - p.x * sine))
    }

    /// How a place `d` away is drawn: how large, how far up, and how much its
    /// height counts. The far ground folds up, so the hills behind stay low.
    @inline(__always) func depth(_ d: Float) -> (size: Float, up: Float, tall: Float) {
        let s = size / (1 + max(d, 0) / (13_000 * scale)), fold = 5_600 * scale
        let up = d > 0 ? tilt * fold * (1 - exp(-d / fold)) : tilt * d
        return (s, size * up, tall * s * (0.5 + 0.5 / (1 + max(d - 7_000 * scale, 0) / (9_000 * scale))))
    }

    @inline(__always) func pixel(_ u: Float, _ d: Float, _ z: Float) -> Point {
        let at = depth(d)
        return Point(Float(width) / 2 + (u - across) * at.size, foot - at.up - (z - lowest) * at.tall)
    }

    /// Sized and placed so that every piste and lift fills the picture.
    private mutating func fit(_ ground: PaintedGround) {
        let points = (ground.pistes.map(\.line) + ground.lifts.map(\.line)).flatMap { $0 }.map { p -> (u: Float, d: Float, z: Float) in
            let at = seen(p)
            return (at.u, at.d, ground.height(p.x, p.y))
        }
        across = 0
        for angle in [0.47, 0.52, 0.58] as [Float] {
            tilt = angle
            size = 1
            foot = 0
            for _ in 0..<5 {
                let xs = points.map { pixel($0.u, $0.d, $0.z).x - Float(width) / 2 }
                across += (xs.min()! + xs.max()!) / 2 * 1.2
            }
            let at = points.map { pixel($0.u, $0.d, $0.z) }, left = at.map(\.x).min()!, right = at.map(\.x).max()!, top = at.map(\.y).min()!, bottom = at.map(\.y).max()!
            let wide = Float(width) * 0.86 / max(1, right - left), high = Float(height) * 0.71 / max(1, bottom - top)
            size = min(wide, high)
            // What is left over goes above and below it.
            foot = Float(height) * 0.955 - bottom * size - max(0, Float(height) * 0.71 - (bottom - top) * size) * 0.3
            if high < wide * 1.05 { break }
        }
    }

    /// How far away the ground in each pixel is; a very large number is sky.
    func distances(_ ground: PaintedGround, step near: Float = 3) -> [Float] {
        let w = width, h = height
        var steps: [(d: Float, size: Float, up: Float, tall: Float)] = [], d = -1_800 * scale
        while d < 50_000 {
            let at = depth(d)
            steps.append((d, at.size, at.up, at.tall))
            d += (d < 9_000 * scale ? near : near * 9) * scale
        }
        var out = [Float](repeating: 1e9, count: w * h)
        out.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let o = out.baseAddress!
            steps.withUnsafeBufferPointer { steps in
                nonisolated(unsafe) let steps = steps
                DispatchQueue.concurrentPerform(iterations: w) { c in
                    var top = h
                    for s in steps {
                        let p = place((Float(c) - Float(w) / 2) / s.size + across, s.d)
                        let row = max(0, Int((foot - s.up - (ground.height(p.x, p.y) - lowest) * s.tall).rounded(.up)))
                        if row < top {
                            for r in row..<top { o[r * w + c] = s.d }
                            top = row
                            if top == 0 { break }
                        }
                    }
                }
            }
        }
        return out
    }

    /// The side that shows the most of the resort, the larger the better, with
    /// a leaning towards looking up the hill.
    static func best(_ ground: PaintedGround, width: Int, height: Int) -> PaintedView {
        let points = ground.pistes.flatMap { Self.along($0.line, 60 * ground.scale) } + ground.lifts.flatMap { Self.along($0.line, 60 * ground.scale) }
        var best: (Float, PaintedView)?, tries: [(Float, Float, Float, PaintedView)] = []
        for k in 0..<24 {
            let small = PaintedView(ground, turn: Float(k) * .pi / 12, width: 560, height: 560 * height / width), far = small.distances(ground, step: 10)
            var shown: Float = 0, ds: Float = 0, zs: Float = 0, dd: Float = 0, dz: Float = 0, zz: Float = 0
            for p in points {
                let at = small.seen(p), z = ground.height(p.x, p.y), q = small.pixel(at.u, at.d, z + 8), i = Int(q.x), j = Int(q.y)
                if i >= 0, j >= 0, i < small.width, j < small.height, far[j * small.width + i] >= at.d - 70 * ground.scale { shown += 1 }
                (ds, zs, dd, dz, zz) = (ds + at.d, zs + z, dd + at.d * at.d, dz + at.d * z, zz + z * z)
            }
            let n = Float(points.count), rise = (dz / n - ds / n * zs / n) / max(1, ((dd / n - ds / n * ds / n) * (zz / n - zs / n * zs / n)).squareRoot())
            tries.append((shown / n, small.size, rise, small))
        }
        let largest = tries.map(\.1).max()!
        for t in tries {
            let score = t.0 + 0.2 * t.1 / largest + 0.18 * t.2
            if score > best?.0 ?? -1 { best = (score, t.3) }
        }
        return PaintedView(ground, turn: best!.1.turn, width: width, height: height)
    }

    /// Points this many metres apart along a line, with both its ends.
    static func along(_ line: [Point], _ step: Float) -> [Point] {
        var out: [Point] = [line[0]], left = step
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a, long = (d * d).sum().squareRoot()
            var at = left
            while at < long {
                out.append(a + d * (at / long))
                at += step
            }
            left = at - long
        }
        if let last = line.last { out.append(last) }
        return out
    }
}
