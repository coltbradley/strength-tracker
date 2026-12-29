// The camera on the 3D model: a turntable. A finger turns and tilts it, two
// fingers move closer and across, and it never goes under the ground.

import Foundation

public struct TerrainCamera: Equatable, Sendable {
    /// What it looks at, on the ground.
    public var target: SIMD3<Float>
    /// Radians. 0 looks north from the south; it grows as the camera moves east.
    public var turn: Float
    /// Radians above the horizon.
    public var tilt: Float
    public var distance: Float

    /// The camera sees this much of a circle from top to bottom.
    public static let view: Float = 40 * .pi / 180
    static let lowest: Float = 12 * .pi / 180
    static let highest: Float = 88 * .pi / 180
    static let closest: Float = 1.2

    /// From the target to the camera, one unit long.
    private var outward: SIMD3<Float> {
        SIMD3(sine(turn) * cosine(tilt), sine(tilt), cosine(turn) * cosine(tilt))
    }

    public var position: SIMD3<Float> { target + outward * distance }

    private var right: SIMD3<Float> { SIMD3(cosine(turn), 0, -sine(turn)) }
    /// Up on the screen.
    public var up: SIMD3<Float> { TerrainModel.cross(outward, right) }

    /// Where a point lands on a screen of this size, and how far away it is;
    /// nil behind the camera.
    public func screen(_ p: SIMD3<Float>, width: Float, height: Float) -> (x: Float, y: Float, depth: Float)? {
        let d = p - position, depth = -(d * outward).sum()
        guard depth > 0.05 else { return nil }
        let scale = height / 2 / (depth * tangent(Self.view / 2))
        return (width / 2 + (d * right).sum() * scale, height / 2 - (d * up).sum() * scale, depth)
    }

    /// How long one point of the screen is at a distance.
    public static func pointSize(at depth: Float, height: Float) -> Float { 2 * depth * tangent(view / 2) / max(1, height) }

    // MARK: fingers, in points of the screen

    public mutating func drag(x: Float, y: Float) {
        turn -= x * 0.008
        tilt = min(Self.highest, max(Self.lowest, tilt + y * 0.006))
    }

    /// Wider than 1 comes closer.
    public mutating func pinch(_ by: Float, farthest: Float) {
        guard by > 0 else { return }
        distance = min(farthest, max(Self.closest, distance / by))
    }

    /// The ground under the fingers moves with them.
    public mutating func slide(x: Float, y: Float, height: Float, over model: TerrainModel) {
        let point = Self.pointSize(at: distance, height: height)
        let ahead = SIMD3<Float>(-sine(turn), 0, -cosine(turn))
        // Low over the ground a point up the screen is a long way off; not
        // following it all the way keeps the hand steady.
        target += (ahead * (y / max(0.4, sine(tilt))) - right * x) * point
        let reach = model.reach
        target.x = min(reach.x, max(-reach.x, target.x))
        target.z = min(reach.z, max(-reach.z, target.z))
        if let ground = model.height(x: target.x, z: target.z) { target.y = ground }
    }

    /// Two fingers: the ground seen at `from` comes to lie at `to`, and nearer
    /// and turned around that place. A place in the sky holds nothing, so then
    /// it is the middle that stays.
    public mutating func hold(_ from: SIMD2<Float>, to: SIMD2<Float>, closer by: Float = 1, turned: Float = 0, farthest: Float,
                              width: Float, height: Float, over model: TerrainModel) {
        guard by > 0 else { return }
        // What is on the screen may have been tilted up over a hill.
        var now = above(model)
        guard let p = now.ground(at: from, width: width, height: height, model) else {
            turn += turned
            pinch(by, farthest: farthest)
            slide(x: to.x - from.x, y: to.y - from.y, height: height, over: model)
            return
        }
        if from != to {
            let ray = now.ray(to, width: width, height: height), eye = now.position
            guard ray.y < -0.1 else { return }
            let q = eye + ray * ((p.y - eye.y) / ray.y)
            now.target += SIMD3(p.x - q.x, 0, p.z - q.z)
        }
        let off = now.target - p, c = cosine(turned), s = sine(turned), k = min(farthest, max(Self.closest, now.distance / by)) / now.distance
        now.turn += turned
        now.target = p + SIMD3(off.x * c + off.z * s, off.y, off.z * c - off.x * s) * k
        now.distance *= k
        // What it looks at is moved back to the ground along the view, which
        // changes nothing that is seen; a little at a time, for the line is as
        // wide as this is far.
        if let middle = now.ground(at: SIMD2(width, height) / 2, width: width, height: height, model) {
            let eye = now.position, d = middle - eye, long = (d * d).sum().squareRoot()
            now.distance = min(farthest, max(Self.closest, min(now.distance * 1.04, max(now.distance * 0.96, long))))
            now.target = eye - now.outward * now.distance
        }
        let reach = model.reach
        now.target.x = min(reach.x, max(-reach.x, now.target.x))
        now.target.z = min(reach.z, max(-reach.z, now.target.z))
        self = now
    }

    /// Which way a point of the screen looks, one unit long.
    private func ray(_ at: SIMD2<Float>, width: Float, height: Float) -> SIMD3<Float> {
        let scale = tangent(Self.view / 2) / (height / 2)
        return TerrainModel.unit(right * ((at.x - width / 2) * scale) + up * ((height / 2 - at.y) * scale) - outward)
    }

    /// The ground seen at a point of the screen, or beside the block the level of what is looked at.
    func ground(at: SIMD2<Float>, width: Float, height: Float, _ model: TerrainModel) -> SIMD3<Float>? {
        let eye = position, ray = ray(at, width: width, height: height), step: Float = 0.05
        guard ray.y < -0.02 else { return nil }
        // Nothing stands above the highest ground.
        var t = max(0, (model.highest - eye.y) / ray.y), before = t
        let end = -eye.y / ray.y
        while t < end + step {
            let p = eye + ray * t
            if let ground = model.height(x: p.x, z: p.z), p.y <= ground {
                var (out, under) = (before, t)
                for _ in 0..<12 {
                    let m = (out + under) / 2, q = eye + ray * m
                    if let g = model.height(x: q.x, z: q.z), q.y <= g { under = m } else { out = m }
                }
                return eye + ray * under
            }
            (before, t) = (t, t + step)
        }
        let flat = (target.y - eye.y) / ray.y
        return ray.y < -0.1 && flat > 0 ? eye + ray * flat : nil
    }

    /// The view became taller or lower: the same ground at the same size, moved
    /// by this many points of the screen.
    public func resized(from old: Float, to new: Float, movedX x: Float = 0, y: Float = 0) -> TerrainCamera {
        guard old > 0, new > 0 else { return self }
        var out = self
        out.distance = max(Self.closest, distance * new / old)
        out.target += (up * y - right * x) * Self.pointSize(at: out.distance, height: new)
        return out
    }

    /// The same view in a smaller or larger window: as much of the ground from
    /// side to side, and the middle in the part that is not under words.
    public func placed(in new: (width: Float, height: Float, covered: Float), from old: (width: Float, height: Float, covered: Float)) -> TerrainCamera {
        guard old.width > 0, new.width > 0 else { return self }
        var out = resized(from: old.height * new.width / old.width, to: new.height)
        out.target -= out.up * ((new.covered * new.height - old.covered * old.height * new.width / old.width) / 2 * Self.pointSize(at: out.distance, height: new.height))
        return out
    }

    /// The phone was turned: the ground stays as large as it was, but never
    /// smaller than where the whole of the way fills the new shape.
    public func turned(from old: Float, to new: Float, home: TerrainCamera) -> TerrainCamera {
        let same = resized(from: old, to: new)
        return same.distance > home.distance ? home : same
    }

    /// Tilted up until it clears the ground beneath it.
    public func above(_ model: TerrainModel) -> TerrainCamera {
        var out = self
        while out.tilt < Self.highest, let ground = model.height(x: out.position.x, z: out.position.z), out.position.y < ground + 0.25 {
            out.tilt = min(Self.highest, out.tilt + 0.02)
        }
        return out
    }

    /// Part of the way to another view, the short way round.
    public func toward(_ other: TerrainCamera, _ share: Float) -> TerrainCamera {
        let f = min(1, max(0, share)), eased = f * f * (3 - 2 * f)
        let whole = 2 * Float.pi
        var round = (other.turn - turn).truncatingRemainder(dividingBy: whole)
        if round > .pi { round -= whole } else if round < -.pi { round += whole }
        return TerrainCamera(target: target + (other.target - target) * eased, turn: turn + round * eased,
                             tilt: tilt + (other.tilt - tilt) * eased, distance: distance + (other.distance - distance) * eased)
    }

    // MARK: the first view

    /// Three quarters from above with the whole run in sight. Of the views from
    /// the southern side, the one that comes closest wins, and one that looks
    /// up at the hills rather than down from them wins over one that does not.
    /// `covered` is how much of the foot of the picture is under something else.
    public static func opening(_ model: TerrainModel, width: Float, height: Float, covered: Float = 0) -> TerrainCamera {
        let points = model.line.flatMap { $0 }
        func middle(_ of: (SIMD3<Float>) -> Float) -> Float {
            let all = points.map(of)
            return ((all.min() ?? 0) + (all.max() ?? 0)) / 2
        }
        let target = SIMD3(middle { $0.x }, middle { $0.y }, middle { $0.z })
        // A long run needs no more than this many points to be framed.
        let sample = stride(from: 0, to: points.count, by: max(1, points.count / 200)).map { points[$0] } + points.suffix(1)
        let slope = model.fall, free = height * (1 - covered), top = (height - free) / 2
        var best: (camera: TerrainCamera, score: Float)?
        for degrees in stride(from: Float(-60), through: 60, by: 15) {
            var camera = TerrainCamera(target: target, turn: degrees * .pi / 180, tilt: 36 * .pi / 180, distance: 60)
            var near: Float = 2, far: Float = 60
            for _ in 0..<16 {
                camera.distance = (near + far) / 2
                let fits = sample.allSatisfy { p in
                    guard let at = camera.screen(p, width: width, height: height) else { return false }
                    // Room for the labels above the line and the words below it.
                    return at.x > width * 0.09 && at.x < width * 0.91 && at.y > top + free * 0.16 && at.y < top + free * 0.83
                }
                if fits { far = camera.distance } else { near = camera.distance }
            }
            camera.distance = far
            // Straight on is the flattest of the views, and the low sun hangs
            // in the north-west.
            let front = SIMD3<Float>(sine(camera.turn), 0, cosine(camera.turn))
            let score = far * (1 - 0.15 * (slope * front).sum()) * (abs(degrees) < 20 ? 1.1 : 1) * (1.2 - 0.2 * cosine(camera.turn - 0.7))
            if best == nil || score < best!.score { best = (camera, score) }
        }
        var out = (best?.camera ?? TerrainCamera(target: target, turn: 0.5, tilt: 0.8, distance: 25)).above(model)
        // Up into the part that is seen.
        if covered > 0 { out.target -= out.up * (top * pointSize(at: out.distance, height: height)) }
        return out
    }

    /// Whether the ground hides a point from the camera.
    public func hides(_ p: SIMD3<Float>, _ model: TerrainModel) -> Bool {
        let from = position, d = p - from
        // The last stretch is left out: the point lies on the ground itself.
        for i in 1..<60 {
            let at = from + d * (Float(i) / 60)
            if let ground = model.height(x: at.x, z: at.z), ground > at.y + 0.02 { return true }
        }
        return false
    }
}

extension TerrainModel {
    /// Which way the ground falls across the whole block, at most one unit long:
    /// from its higher half to its lower.
    var fall: SIMD3<Float> {
        var sum = SIMD3<Float>(0, 0, 0), high: Float = 0.001
        for i in stride(from: 0, to: ground.count, by: 7) {
            let y = ground.positions[i * 3 + 1]
            sum -= SIMD3(ground.positions[i * 3], 0, ground.positions[i * 3 + 2]) * y
            high += y
        }
        let v = sum / high
        let length = (v * v).sum().squareRoot()
        return length > 1 ? v / length : v
    }
}

func sine(_ a: Float) -> Float { Float(sin(Double(a))) }
func cosine(_ a: Float) -> Float { Float(cos(Double(a))) }
func tangent(_ a: Float) -> Float { Float(tan(Double(a))) }

/// What the 3D view says.
public enum TerrainText {
    public static let scale = "Heights are drawn 1.3 times as tall"
    /// `SceneCity.tall`, and landmarks and lone houses are larger every way.
    public static let townScale = "Heights are drawn 1.3 times as tall, and buildings larger than they are"
    public static let building = "Building the 3D view"
    public static let whole = "Show the whole run"
    public static let failed = "The 3D view could not be made from this map. The flat map still works."
    /// Where there is no flat map.
    public static let failedAlone = "The 3D view could not be made from this map."
    public static let label = "3D model of the ground around the run, with the run drawn on it. Everything it shows is also on the run's page."
}

/// Which labels to show in a view.
public struct TerrainLabels: Sendable {
    public struct Shown: Equatable, Sendable {
        /// Along with the camera's distance: how far this label is.
        public var depth: Float
        /// Behind a hill: drawn faintly, so it is not taken for the near side.
        public var hidden: Bool
    }

    /// One answer per label, nil where it is out of sight or would cover one
    /// that matters more. `sizes` are in points; a label stands on its point.
    public static func layout(_ labels: [TerrainLabel], sizes: [(width: Float, height: Float)], camera: TerrainCamera,
                              model: TerrainModel, width: Float, height: Float) -> [Shown?] {
        var taken: [(x: ClosedRange<Float>, y: ClosedRange<Float>)] = []
        // A hill's name is not written across a tower, nor a landmark's across the middle of a nearer one.
        let towers = labels.compactMap { l -> (x: ClosedRange<Float>, y: ClosedRange<Float>, middle: Float, depth: Float)? in
            guard let foot = l.foot, let top = camera.screen(l.at, width: width, height: height),
                  let low = camera.screen(SIMD3(l.at.x, foot, l.at.z), width: width, height: height) else { return nil }
            let half = l.half / TerrainCamera.pointSize(at: top.depth, height: height)
            return (min(top.x, low.x) - half ... max(top.x, low.x) + half, min(top.y, low.y)...max(top.y, low.y), top.x, top.depth)
        }
        return zip(labels, sizes).map { label, size in
            guard let at = camera.screen(label.at, width: width, height: height) else { return nil }
            let x = (at.x - size.width / 2)...(at.x + size.width / 2), y = (at.y - size.height)...at.y
            guard x.upperBound > 0, x.lowerBound < width, y.upperBound > 0, y.lowerBound < height,
                  !taken.contains(where: { $0.x.overlaps(x) && $0.y.overlaps(y) }),
                  label.kind != .summit || !towers.contains(where: { $0.x.overlaps(x) && $0.y.overlaps(y) }),
                  label.kind != .landmark || !towers.contains(where: { $0.depth < at.depth - 1e-3 && x.contains($0.middle) && $0.y.overlaps(y) }) else { return nil }
            taken.append((x, y))
            return Shown(depth: at.depth, hidden: camera.hides(label.at, model))
        }
    }
}
