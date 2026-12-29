// The way of the camera along a run, for a film and for the 3D view while the
// playhead plays. All of it is chosen before the first picture: a search looks
// ahead for the calmest slow turn from which nothing stands before the dot, so
// a turn begins long before the hill it goes round. Nothing corrects it later.

import Foundation

/// What a person can watch without feeling it. The sources and the reasons are
/// in docs/decisions.md, "The camera goes along with the dot".
public enum Calm {
    /// Radians a second round the run, and how quickly that may change.
    static let turn: Float = 12 * .pi / 180, turnChange: Float = 7 * .pi / 180
    /// Radians a second up and down.
    static let tilt: Float = 8 * .pi / 180
    /// The share it may come closer or go away in a second.
    static let zoom: Float = 0.35
    /// How far the place it looks at may move over the ground in a second, in
    /// heights of the picture.
    static let across: Float = 0.22
}

/// How a picture shows what the camera sees, and where in it the dot may be.
struct FollowLens: Equatable, Sendable {
    /// From top to bottom, in radians.
    var angle: Float
    /// Width by height.
    var shape: Float
    var lift: Float = 0
    /// 0 to 1 from the top left.
    var low: SIMD2<Float>
    var top: SIMD2<Float>
    /// Where it should be nearly always: about the middle, or it is a speck
    /// at the edge of a picture of something else. None is anywhere in its part.
    var core: Core?

    struct Core: Equatable, Sendable {
        var low: SIMD2<Float>
        var top: SIMD2<Float>
        /// The least share of the time, looking along with the dot.
        static let share: Float = 0.95

        func holds(_ at: SIMD2<Float>?) -> Bool {
            guard let at else { return false }
            return at.x >= low.x && at.x <= top.x && at.y >= low.y && at.y <= top.y
        }
    }

    func view(_ c: TerrainCamera) -> SceneView { SceneView(eye: c.position, target: c.target, angle: angle, lift: lift) }

    /// Planned a little inside it, for what the dot does between two looks at it.
    var inner: FollowLens {
        var out = self
        out.low.x += 0.04
        out.top.x -= 0.04
        return out
    }

    func holds(_ at: SIMD2<Float>?, slack: Float = 0) -> Bool {
        at.map { $0.x >= low.x - slack && $0.x <= top.x + slack && $0.y >= low.y - slack && $0.y <= top.y + slack } ?? false
    }

    /// Whether the dot can be seen: in its part of the picture, and nothing before it.
    func sees(_ dot: SIMD3<Float>, _ camera: TerrainCamera, _ sight: SceneSight) -> Bool {
        holds(view(camera).place(dot, shape)) && sight.isClear(dot, from: camera.position)
    }
}

/// Views all round that have something in common, as one that is there for every turn.
struct ViewRound: Sendable {
    var all: [TerrainCamera]

    /// The one that looks from about there.
    func nearest(_ turn: Float) -> Int {
        let i = Int((turn / (2 * .pi) * Float(all.count)).rounded()) % all.count
        return (i + all.count) % all.count
    }

    func at(_ turn: Float) -> TerrainCamera {
        guard all.count > 1 else { return all[0] }
        let whole = 2 * Float.pi, a = (turn / whole - (turn / whole).rounded(.down)) * Float(all.count), i = Int(a), w = FollowPath.weights(a - Float(i))
        var out = TerrainCamera(target: SIMD3(0, 0, 0), turn: turn, tilt: 0, distance: 0)
        for j in 0..<4 {
            let c = all[(i + j - 1 + all.count) % all.count]
            out.target += c.target * w[j]
            out.tilt += c.tilt * w[j]
            out.distance += c.distance * w[j]
        }
        return out
    }
}

/// What is to be shown.
struct FollowShot {
    /// Looked at this many times a second; between them all is a smooth curve.
    static let rate: Float = 8

    var seconds: Float
    /// Where the dot is, `rate` times a second, and whether it is drawn then.
    var dots: [SIMD3<Float>]
    var isShown: [Bool]
    /// 0 is the whole run, 1 along with the dot.
    var near: [Float]
    var home: ViewRound
    /// How much of the run a hill hides in the whole view, for each of `home`.
    var veiled: [Float] = []
    /// Where it must begin; none is wherever is best.
    var start: Float?
    /// The side the light looks best from.
    var best: Float = 0.74
    var closest: Float
    var farthest: Float
    var lens: FollowLens

    /// Where it comes closer than usual, 1, and where it stands back and higher, -1.
    var story: [Float] = []
    /// The last picture from every side, and how much is wrong with each; it
    /// comes to rest in one of them and stays there for `hold` seconds.
    var last: ViewRound?
    var faults: [Float] = []
    var hold: Float = 0
    /// How much of the whole view is the last one's and no longer the first one's.
    var turnedTo: [Float] = []

    /// How much further off, as a logarithm: a quarter closer, or a third further.
    func reach(_ part: Float) -> [Float] {
        guard !story.isEmpty else { return [Float](repeating: 0, count: dots.count) }
        return story.indices.map { -0.36 * part * story[$0] * near[$0] }
    }

    static func count(_ seconds: Float) -> Int { Int((seconds * rate).rounded(.up)) + 1 }
}

public struct FollowPath: Sendable {
    private(set) var seconds: Float
    private var turns: [Float], tilts: [Float], targets: [SIMD3<Float>], near: [Float]
    private(set) var distance: Float
    /// 1 goes along with the dot; less stays that much with the whole run,
    /// where the dot is quicker than a calm view can follow, as on laps of one slope.
    private(set) var close: Float = 1
    private var home: ViewRound
    /// The picture it ends in.
    private(set) var hero: TerrainCamera?
    private var turnedTo: [Float]
    /// How much further off than usual, as a logarithm.
    private(set) var reach: [Float]

    /// Of four neighbours, for a curve whose speed changes smoothly too.
    static func weights(_ u: Float) -> SIMD4<Float> {
        let v = 1 - u, u2 = u * u, u3 = u2 * u
        return SIMD4(v * v * v, 3 * u3 - 6 * u2 + 4, 3 * (u + u2 - u3) + 1, u3) / 6
    }

    public func camera(at t: Float) -> TerrainCamera {
        let a = min(seconds, max(0, t)) * FollowShot.rate, i = min(turns.count - 1, Int(a)), w = Self.weights(a - Float(i)), n = turns.count
        var turn: Float = 0, tilt: Float = 0, target = SIMD3<Float>(0, 0, 0), z: Float = 0, end: Float = 0, off: Float = 0
        for j in 0..<4 {
            let k = i + j - 1, inside = min(n - 1, max(0, k))
            // Past an end it goes on as it went, or it would start with a jerk.
            let over = Float(k - inside), next = k < 0 ? 1 : n - 2, way: Float = k < 0 ? -1 : 1
            turn += (turns[inside] + (turns[inside] - turns[next]) * way * over) * w[j]
            tilt += (tilts[inside] + (tilts[inside] - tilts[next]) * way * over) * w[j]
            target += targets[inside] * w[j]
            z += near[inside] * w[j]
            end += turnedTo[inside] * w[j]
            off += reach[inside] * w[j]
        }
        return Self.blend(whole(turn, end), turn, tilt, distance, target, z, off)
    }

    /// The whole run from this side, as the film opens or, more and more, as it ends.
    private func whole(_ turn: Float, _ end: Float) -> TerrainCamera {
        guard end > 0, let last = hero else { return home.at(turn) }
        return Self.mixed(home.at(turn), last, end)
    }

    private static func mixed(_ first: TerrainCamera, _ last: TerrainCamera, _ end: Float) -> TerrainCamera {
        var c = first
        c.target += (last.target - c.target) * end
        c.tilt += (last.tilt - c.tilt) * end
        c.distance += (last.distance - c.distance) * end
        return c
    }

    private static func blend(_ home: TerrainCamera, _ turn: Float, _ tilt: Float, _ distance: Float, _ target: SIMD3<Float>, _ z: Float, _ off: Float) -> TerrainCamera {
        TerrainCamera(target: home.target + (target - home.target) * z, turn: turn, tilt: tilt,
                      distance: home.distance * Float(pow(Double(distance / home.distance), Double(z)) * exp(Double(off))))
    }

    // MARK: the plan

    init(_ shot: FollowShot, _ sight: SceneSight) {
        let n = shot.dots.count
        seconds = shot.seconds
        home = shot.home
        near = shot.near
        turns = [Float](repeating: shot.start ?? shot.best, count: n)
        tilts = [Float](repeating: Self.lowest, count: n)
        distance = shot.closest
        targets = Self.soft(shot.dots, 1.6)
        turnedTo = shot.turnedTo.isEmpty ? [Float](repeating: 0, count: n) : shot.turnedTo
        reach = shot.reach(0)

        var plan = Plan(shot, sight, calm: targets)
        var best: (path: FollowPath, bad: Float, isOut: Bool)?, isOut = false
        for round in 0..<10 {
            turns = plan.turns(self, isFirst: round == 0)
            hero = shot.last.map { $0.all[$0.nearest(turns[n - 1])] }
            tilts = plan.tilts(self)
            if round < 2 || isOut && round < 4 { (distance, close, reach) = plan.distance(self) }
            near = shot.near.map { $0 * close }
            targets = plan.targets(self, distance)
            let (bad, hidden, out) = plan.look(self)
            isOut = out
            if best == nil || bad < best!.bad { best = (self, bad, out) }
            guard round < 1 || bad > 0 else { break }
            plan.warn(hidden)
        }
        self = best!.path
        // Too quick for the middle of the picture, as on many laps of one slope: then anywhere in its part of it.
        if best!.isOut, shot.lens.core != nil {
            var wider = shot
            wider.lens.core = nil
            self = FollowPath(wider, sight)
        }
    }

    static let lowest: Float = 16 * .pi / 180, highest: Float = 74 * .pi / 180

    /// Each with its neighbours over a time; past an end it goes on as it went.
    static func soft(_ v: [Float], _ seconds: Float) -> [Float] {
        let wide = seconds * FollowShot.rate, reach = Int((wide * 3).rounded(.up)), n = v.count
        let weights = (-reach...reach).map { Float(exp(-Double($0 * $0) / Double(2 * wide * wide))) }, whole = weights.reduce(0, +)
        return (0..<n).map { k in
            var sum: Float = 0
            for j in -reach...reach {
                let i = k + j
                let x = i < 0 ? 2 * v[0] - v[min(n - 1, -i)] : i > n - 1 ? 2 * v[n - 1] - v[max(0, 2 * (n - 1) - i)] : v[i]
                sum += x * weights[j + reach]
            }
            return sum / whole
        }
    }

    private static func soft(_ v: [SIMD3<Float>], _ seconds: Float) -> [SIMD3<Float>] {
        let x = soft(v.map(\.x), seconds), y = soft(v.map(\.y), seconds), z = soft(v.map(\.z), seconds)
        return v.indices.map { SIMD3(x[$0], y[$0], z[$0]) }
    }

    /// How wide the line looks at the dot, of its full width: it lies on the
    /// ground, a little over half as high as wide, so it is thin where it runs
    /// across a low view, and where the dot is further off than what is looked at.
    static func shown(_ way: SIMD2<Float>, _ dot: SIMD3<Float>, _ camera: TerrainCamera) -> Float {
        let d = camera.position - dot, long = max(0.1, (d * d).sum().squareRoot())
        let down = d.y / long, across = (way.y * d.x - way.x * d.z) / long
        let flat = down * down, side = across * across
        let part = ((flat + 0.3 * side) / max(0.0001, flat + side)).squareRoot()
        return part * camera.distance / long
    }

    private struct Plan {
        let shot: FollowShot
        let sight: SceneSight
        let calm: [SIMD3<Float>]
        let sky: SceneSight.Skyline
        /// Which way the run goes at each time, over some seconds.
        let ways: [SIMD2<Float>]
        /// Where it was still hidden, what is asked of the next try.
        var weight: [Float]
        var margin: [Float]

        /// How high it stands where nothing asks for more, by the story.
        let heights: [Float]
        /// From here on it neither turns nor rises.
        let still: Int

        /// Half a second in which the speed of a turn stays the same.
        static let step = 4
        /// Turns are told apart this finely: at one of them a step it is 2.4 degrees a second.
        static let round = 300
        /// In which speeds it turns, both ways; it may also stand still, and then knows which way it came.
        static let speeds = [0, 0, 1, 2, 3, 4, 5, -1, -2, -3, -4, -5], ways = [1, -1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1]

        init(_ shot: FollowShot, _ sight: SceneSight, calm: [SIMD3<Float>]) {
            self.shot = shot
            self.sight = sight
            self.calm = calm
            sky = sight.skyline(shot.dots)
            weight = [Float](repeating: 1, count: shot.dots.count)
            margin = [Float](repeating: 0.07, count: shot.dots.count)
            let n = shot.dots.count
            heights = shot.story.isEmpty ? [Float](repeating: FollowPath.lowest + 0.035, count: n) : shot.story.map { s -> Float in 0.42 - (s > 0 ? 0.13 : 0.24) * s }
            // The last movement is rounded off over a second.
            still = shot.last == nil ? n * 2 : Int((shot.seconds - shot.hold - 1) * FollowShot.rate)
            ways = (0..<n).map { k in
                let d = calm[min(n - 1, k + 12)] - calm[max(0, k - 12)], long = flatLength(SIMD2(d.x, d.z))
                return long > 0.05 ? SIMD2(d.x, d.z) / long : SIMD2(0, 0)
            }
        }

        /// What it costs a second to look from here at this time.
        private func cost(_ k: Int, _ camera: TerrainCamera, _ home: TerrainCamera, _ z: Float) -> Float {
            let eye = camera.position
            var out: Float = 0
            if let ground = sight.ground(eye.x, eye.z), eye.y < ground + 0.6 { out += 60 * min(2, ground + 0.6 - eye.y) }
            if shot.isShown[k] {
                let dot = shot.dots[k], d = eye - dot, far = flatLength(SIMD2(d.x, d.z)), turn = Float(atan2(Double(d.x), Double(d.z)))
                let clear = (d.y - SceneSight.over) / max(0.1, far) - sky.slope(k, turn, far)
                if clear < 0 { out += (30 + 30 * min(1, -clear * 3)) * weight[k] } else if clear < margin[k] {
                    let x = 1 - clear / margin[k]
                    out += 8 * x * x * weight[k]
                }
            }
            if shot.lens.core != nil, shot.isShown[k] {
                let thin = max(0, Self.wide - FollowPath.shown(ways[k], shot.dots[k], camera)) * z
                out += 60 * thin * thin
            }
            let high = (camera.tilt - heights[k]) * z / 0.45
            let off = (camera.tilt - home.tilt) / 0.1
            out += 0.9 * high * high + 1.2 * off * off * (1 - z) + 0.2 * (1 - cosine(camera.turn - shot.best))
            // Across the picture the way is seen best; from behind or ahead least.
            let along = ways[k].x * sine(camera.turn) + ways[k].y * cosine(camera.turn)
            out += (shot.story.isEmpty ? 0.16 : 0.3) * along * along * z
            if !shot.veiled.isEmpty {
                let whole = 2 * Float.pi, a = (camera.turn / whole - (camera.turn / whole).rounded(.down)) * Float(shot.veiled.count)
                out += 3 * shot.veiled[Int(a) % shot.veiled.count] * (1 - z) * (shot.turnedTo.isEmpty ? 1 : 1 - shot.turnedTo[k])
            }
            return out
        }

        /// How wide the line should look at the dot, of its full width.
        static let wide: Float = 0.76

        /// How far beyond the middle of the run the dot is, 0 to 1, seen from this way round.
        private func beyond(_ now: FollowPath) -> [Float] {
            let n = shot.dots.count
            var deep = [Float](repeating: 0, count: n), most: Float = 0.5
            for k in 0..<n {
                let d = calm[k] - now.home.at(now.turns[k]).target
                deep[k] = max(0, -(d.x * sine(now.turns[k]) + d.z * cosine(now.turns[k])))
                most = max(most, flatLength(SIMD2(d.x, d.z)))
            }
            return FollowPath.soft(deep.indices.map { min(1, 1.5 * deep[$0] / most) * now.near[$0] }, 1)
        }

        /// The turn over time that costs least, all of it weighed at once.
        func turns(_ now: FollowPath, isFirst: Bool) -> [Float] {
            let n = shot.dots.count, around = Self.round / 3, round = Self.round, kinds = Self.speeds.count, steps = (n - 1 + Self.step - 1) / Self.step
            var nodes = [Float](repeating: 0, count: n * around)
            for a in 0..<around {
                let turn = Float(a) / Float(around) * 2 * .pi, open = shot.home.at(turn), last = shot.last?.at(turn)
                for k in 0..<n {
                    let z = now.near[k], home = last.map { FollowPath.mixed(open, $0, now.turnedTo[k]) } ?? open
                    var least = Float.infinity
                    for i in 0..<(isFirst ? 6 : 3) {
                        // As high as it was, or somewhat higher if that helps; the first time any height.
                        let tilt = isFirst ? home.tilt + (FollowPath.lowest + Float(i) * 0.15 - home.tilt) * z : min(FollowPath.highest, now.tilts[k] + Float(i) * 0.09)
                        let own = cost(k, FollowPath.blend(home, turn, tilt, now.distance, now.targets[k], z, now.reach[k]), home, z) + (isFirst ? 0 : Float(i * i) * 0.6)
                        least = min(least, own)
                        if own < 1 { break }
                    }
                    nodes[k * around + a] = least
                }
            }
            /// At one of the finer turns.
            func node(_ k: Int, _ i: Int) -> Float {
                let i = (i % round + round) % round, a = i / 3, u = Float(i % 3) / 3, at = min(n - 1, k) * around
                return nodes[at + a] + (nodes[at + (a + 1) % around] - nodes[at + a]) * u
            }
            let second = Float(Self.step) / FollowShot.rate, first = shot.start.map { Int(($0 / (2 * .pi) * Float(round)).rounded()) }
            var costs = [Float](repeating: .infinity, count: round * kinds), from = [UInt8](repeating: 0, count: steps * round * kinds)
            for i in 0..<round {
                for s in 0..<kinds where first == nil ? abs(Self.speeds[s]) < 3 : Self.speeds[s] == 0 && (first! % round + round) % round == i { costs[i * kinds + s] = 0 }
            }
            // Never quite still, and the faster the dearer.
            let dear: [Float] = shot.story.isEmpty ? [0.22, 0, 0.08, 0.26, 0.6, 1.2] : [0.22, 0, 0.06, 0.2, 0.5, 1.1]
            for j in 0..<steps {
                var next = [Float](repeating: .infinity, count: round * kinds)
                for s in 0..<kinds {
                    let speed = Self.speeds[s]
                    if j * Self.step >= still, speed != 0 { continue }
                    for i in 0..<round {
                        var before = Float.infinity, which = 0
                        let left = ((i - speed) % round + round) % round
                        for b in 0..<kinds {
                            let change = abs(Self.speeds[b] - speed)
                            guard change < 2 else { continue }
                            let c = costs[left * kinds + b] + Float(change) * 0.18 + (Self.ways[b] == Self.ways[s] ? 0 : 3)
                            if c < before { (before, which) = (c, b) }
                        }
                        guard before < .infinity else { continue }
                        var own = dear[abs(speed)] * second
                        for q in 1...Self.step { own += node(j * Self.step + q, left + speed * q / Self.step) / FollowShot.rate }
                        next[i * kinds + s] = before + own
                        from[(j * round + i) * kinds + s] = UInt8(which)
                    }
                }
                costs = next
            }
            if let last = shot.last {
                let each = round / last.all.count
                for i in 0..<round { for s in 0..<kinds { costs[i * kinds + s] += i % each == 0 ? shot.faults[i / each] : .infinity } }
            }
            var at = costs.indices.min { costs[$0] < costs[$1] }!, i = at / kinds, all = [i]
            var s = at % kinds
            for j in stride(from: steps - 1, through: 0, by: -1) {
                at = (j * round + (i % round + round) % round) * kinds + s
                i -= Self.speeds[s]
                s = Int(from[at])
                all.append(i)
            }
            all.reverse()
            // From the first one on it is one long way round, however often.
            let unit = 2 * Float.pi / Float(round), shift = shot.start.map { $0 - Float(all[0]) * unit } ?? 0
            let curve = (0..<n).map { k -> Float in
                let j = min(all.count - 2, k / Self.step), u = Float(k - j * Self.step) / Float(Self.step)
                return (Float(all[j]) + Float(all[j + 1] - all[j]) * u) * unit + shift
            }
            return FollowPath.soft(curve, 0.55)
        }

        /// How high over time, on that way round.
        func tilts(_ now: FollowPath) -> [Float] {
            let n = shot.dots.count, levels = 30, unit = (FollowPath.highest - FollowPath.lowest) / Float(levels - 1), steps = (n - 1 + Self.step - 1) / Self.step
            let homes = now.turns.indices.map { now.whole(now.turns[$0], now.turnedTo[$0]) }
            var costs = [Float](repeating: 0, count: levels), from = [Int](repeating: 0, count: steps * levels)
            for j in 0..<steps {
                var next = [Float](repeating: .infinity, count: levels)
                for i in 0..<levels {
                    let most = j * Self.step >= still ? 0 : 2
                    for b in max(0, i - most)...min(levels - 1, i + most) {
                        let c = costs[b] + 0.08 * Float((b - i) * (b - i))
                        if c < next[i] {
                            next[i] = c
                            from[j * levels + i] = b
                        }
                    }
                    for q in 1...Self.step {
                        let k = min(n - 1, j * Self.step + q)
                        next[i] += cost(k, FollowPath.blend(homes[k], now.turns[k], FollowPath.lowest + Float(i) * unit, now.distance, now.targets[k], now.near[k], now.reach[k]), homes[k], now.near[k]) / FollowShot.rate
                    }
                }
                costs = next
            }
            var i = costs.indices.min { costs[$0] < costs[$1] }!, all = [i]
            for j in stride(from: steps - 1, through: 0, by: -1) {
                i = from[j * levels + i]
                all.append(i)
            }
            all.reverse()
            let curve = (0..<n).map { k -> Float in
                let j = min(all.count - 2, k / Self.step), u = Float(k - j * Self.step) / Float(Self.step)
                return FollowPath.lowest + (Float(all[j]) + Float(all[j + 1] - all[j]) * u) * unit
            }
            return FollowPath.soft(curve, 0.6).map { max(FollowPath.lowest, $0) }
        }

        /// From how far away the ground passes calmly with the dot in its part
        /// of the picture; and where no distance does, how much of the whole run to keep in it.
        func distance(_ now: FollowPath) -> (Float, close: Float, reach: [Float]) {
            // So near the whole run's own distance that coming closer is no rush.
            let wide = shot.dots.indices.filter { shot.near[$0] < 0.5 }.map { now.whole(now.turns[$0], now.turnedTo[$0]).distance }.max() ?? 0
            let closest = max(shot.closest, wide / 2.9), farthest = max(closest, shot.farthest)
            var tries: [(Float, Float)] = [], far = closest
            while far < farthest {
                tries.append((far, 1))
                far *= 1.08
            }
            // With more of the whole run also from a little further away, so that the ends of it are not at the edges.
            tries += [(Float(1), [Float(1)]), (0.85, [1, 1.35]), (0.7, [1, 1.35, 1.8]), (0.55, [1, 1.35, 1.8]), (0.4, [1, 1.35, 1.8, 2.4]), (0.25, [1, 1.8, 2.4, 3])]
                .flatMap { close, wider in wider.map { (farthest * $0, close) } }
            func path(_ distance: Float, _ close: Float, _ part: Float) -> FollowPath {
                var path = now
                path.distance = distance
                path.close = close
                path.reach = shot.reach(part)
                path.near = shot.near.map { $0 * close }
                path.targets = targets(path, distance)
                return path
            }
            // All of the story from somewhat further off is worth more than a part of it from close by.
            var best: (path: FollowPath, worth: Float)?
            for part in shot.story.isEmpty ? [0] : [1, 0.5, 0] as [Float] {
                for (distance, close) in tries where close == 1 {
                    let worth = 0.5 * part - Float(log(Double(distance)))
                    if let best, best.worth >= worth { break }
                    let path = path(distance, close, part)
                    if isCalm(path) {
                        best = (path, worth)
                        break
                    }
                }
            }
            if let best {
                // Nearer yet where the dot is on the far side, or it is small behind much else.
                let deep = shot.lens.core == nil ? [] : beyond(now)
                for more in deep.isEmpty ? [] : [0.5, 0.35, 0.2] as [Float] {
                    var nearer = best.path
                    nearer.reach = zip(best.path.reach, deep).map { $0 - more * $1 }
                    nearer.targets = targets(nearer, nearer.distance)
                    if isCalm(nearer) { return (nearer.distance, 1, nearer.reach) }
                }
                return (best.path.distance, 1, best.path.reach)
            }
            for (distance, close) in tries where close < 1 {
                for part in shot.story.isEmpty ? [0] : [1, 0] as [Float] {
                    let path = path(distance, close, part)
                    if isCalm(path) { return (distance, close, path.reach) }
                }
            }
            let widest = tries[tries.count - 1]
            return (widest.0, widest.1, shot.reach(0))
        }

        private func isCalm(_ path: FollowPath) -> Bool {
            let high = 2 * tangent(shot.lens.angle / 2)
            var last: TerrainCamera?, looks: Float = 0, astray: Float = 0
            for q in 0..<shot.dots.count * 2 - 1 {
                let k = q / 2, camera = path.camera(at: Float(q) / 2 / FollowShot.rate)
                defer { last = camera }
                guard shot.near[k] > 0.6, let last else { continue }
                if abs(camera.distance / last.distance - 1) * 2 * FollowShot.rate > Calm.zoom * 0.95 { return false }
                let d = camera.target - last.target
                if (d * d).sum().squareRoot() * 2 * FollowShot.rate > Calm.across * high * camera.distance { return false }
                let dot = (shot.dots[k] + shot.dots[(q + 1) / 2]) / 2
                guard shot.isShown[k], shot.near[k] > 0.95 else { continue }
                let at = shot.lens.view(camera).place(dot, shot.lens.shape)
                if !shot.lens.holds(at, slack: 0.01) { return false }
                looks += 1
                if let core = shot.lens.core, !core.holds(at) { astray += 1 }
            }
            return astray <= looks * (1 - FollowLens.Core.share)
        }

        /// What it looks at: as still as it can be with the dot, now and in half
        /// a second, inside its part of the picture.
        func targets(_ now: FollowPath, _ distance: Float) -> [SIMD3<Float>] {
            let n = shot.dots.count, lens = shot.lens, high = tangent(lens.angle / 2), wide = high * lens.shape
            // Where in the picture, from its middle, in halves of it.
            let first = lens.core?.low ?? lens.low, final = lens.core?.top ?? lens.top
            let low = SIMD2(2 * first.x - 1, 1 - 2 * final.y - lens.lift), top = SIMD2(2 * final.x - 1, 1 - 2 * first.y - lens.lift), middle = (low.y + top.y) / 2
            struct Side { var right: SIMD3<Float>, up: SIMD3<Float>, out: SIMD3<Float>, home: SIMD3<Float>, far: Float }
            let sides = (0..<n).map { k -> Side in
                let turn = now.turns[k], whole = now.whole(turn, now.turnedTo[k]), c = FollowPath.blend(whole, turn, now.tilts[k], distance, calm[k], now.near[k], now.reach[k])
                let out = (c.position - c.target) / c.distance
                return Side(right: SIMD3(cosine(turn), 0, -sine(turn)), up: c.up, out: out, home: whole.target, far: c.distance)
            }
            // The more of the whole run is kept in it, the more it stays where that is best seen.
            let rests = (0..<n).map { k -> SIMD3<Float> in
                let s = sides[k], under = middle * 0.35 * distance * Float(exp(Double(now.reach[k]))) * high
                return s.home + (calm[k] - s.up * under - s.home) * now.close
            }
            var on = rests, held = [Bool](repeating: false, count: n * 4)
            let rate2 = FollowShot.rate * FollowShot.rate, bend: Float = 1.0 * rate2 * rate2, slide: Float = 0.35 * rate2, rest: Float = lens.core == nil ? 0.12 : 0.5
            for _ in 0..<8 {
                var pulls: [(k: Int, row: SIMD3<Float>, value: Float)] = [], holds = held
                for k in 0..<n where shot.isShown[k] {
                    let z = now.near[k], s = sides[k]
                    guard z > 0.02 else { continue }
                    for ahead in [0, 4] {
                        let dot = shot.dots[min(n - 1, k + ahead)], d = dot - s.home * (1 - z) - on[k] * z, deep = max(0.5, s.far - (d * s.out).sum())
                        let slack: Float = ahead == 0 ? 0 : 0.10
                        for (i, (axis, unit, from, to)) in [(s.right, deep * wide, low.x, top.x), (s.up, deep * high, low.y, top.y)].enumerated() {
                            let at = (d * axis).sum() / unit
                            // One that was held stays held, or it would go back and forth between two answers.
                            let was = held[k * 4 + ahead / 2 + i]
                            let end = at < from - slack + 0.04 ? from - slack + 0.05 : at > to + slack - 0.04 ? to + slack - 0.05 : was ? min(to + slack, max(from - slack, at)) : nil
                            guard let end else { continue }
                            holds[k * 4 + ahead / 2 + i] = true
                            pulls.append((k * 2 + ahead / 4, axis, end))
                        }
                    }
                }
                held = holds
                var system = Band(n * 3)
                for k in 0..<n {
                    for a in 0..<3 {
                        system.add(k * 3 + a, k * 3 + a, rest)
                        system.right[k * 3 + a] += rest * rests[k][a]
                        if k > 0 { system.square([(k * 3 + a, 1), (k * 3 + a - 3, -1)], slide) }
                        if k > 0, k < n - 1 { system.square([(k * 3 + a - 3, 1), (k * 3 + a, -2), (k * 3 + a + 3, 1)], bend) }
                    }
                }
                for p in pulls {
                    let k = p.k / 2, z = now.near[k], s = sides[k], dot = shot.dots[min(n - 1, k + p.k % 2 * 4)], d = dot - s.home * (1 - z) - on[k] * z
                    let deep = max(0.5, s.far - (d * s.out).sum()), unit = deep * (p.row == s.right ? wide : high)
                    // (dot - home part - z * target) along the axis is to be value * unit.
                    let value = ((dot - s.home * (1 - z)) * p.row).sum() - p.value * unit, w: Float = 3_000 / (unit * unit)
                    for a in 0..<3 {
                        for b in 0...a { system.add(k * 3 + a, k * 3 + b, w * z * z * p.row[a] * p.row[b]) }
                        system.right[k * 3 + a] += w * z * p.row[a] * value
                    }
                }
                let x = system.solved()
                on = (0..<n).map { SIMD3(x[$0 * 3], x[$0 * 3 + 1], x[$0 * 3 + 2]) }
            }
            return on
        }

        /// Every picture looked at again: how much is wrong, and at which times something is before the dot.
        func look(_ path: FollowPath) -> (bad: Float, hidden: [Int], isOut: Bool) {
            var bad: Float = 0, hidden: [Int] = [], isOut = false
            let n = shot.dots.count
            for k in 0..<n * 2 - 1 where shot.isShown[k / 2] && shot.isShown[(k + 1) / 2] {
                let dot = (shot.dots[k / 2] + shot.dots[(k + 1) / 2]) / 2, camera = path.camera(at: Float(k) / 2 / FollowShot.rate)
                if !sight.isClear(dot, from: camera.position) {
                    bad += 1
                    hidden.append(k / 2)
                }
                if shot.near[k / 2] > 0.95, !shot.lens.holds(shot.lens.view(camera).place(dot, shot.lens.shape), slack: 0.01) {
                    bad += 0.3
                    isOut = true
                }
            }
            return (bad, hidden, isOut)
        }

        mutating func warn(_ hidden: [Int]) {
            for k in Set(hidden.flatMap { Array(max(0, $0 - 3)...min(weight.count - 1, $0 + 3)) }) {
                weight[k] = min(20, weight[k] * 2)
                margin[k] = min(0.3, margin[k] + 0.05)
            }
        }
    }
}

/// Equations in which each unknown knows only the six before it.
private struct Band {
    static let reach = 6
    let n: Int
    var left: [Double]
    var right: [Float]

    init(_ n: Int) {
        self.n = n
        left = [Double](repeating: 0, count: n * (Self.reach + 1))
        right = [Float](repeating: 0, count: n)
    }

    /// `row` is not before `column`.
    mutating func add(_ row: Int, _ column: Int, _ v: Float) { left[row * (Self.reach + 1) + row - column] += Double(v) }

    /// The square of a sum of unknowns.
    mutating func square(_ parts: [(Int, Float)], _ weight: Float) {
        for (i, a) in parts { for (j, b) in parts where j <= i { add(i, j, a * b * weight) } }
    }

    func solved() -> [Float] {
        var l = left, x = right.map(Double.init)
        let w = Self.reach + 1
        l.withUnsafeMutableBufferPointer { l in
            for i in 0..<n {
                for j in max(0, i - Self.reach)...i {
                    var sum = l[i * w + i - j]
                    for k in max(0, i - Self.reach, j - Self.reach)..<max(j, max(0, i - Self.reach, j - Self.reach)) { sum -= l[i * w + i - k] * l[j * w + j - k] }
                    l[i * w + i - j] = i == j ? sum.squareRoot() : sum / l[j * w]
                }
            }
            for i in 0..<n {
                for k in max(0, i - Self.reach)..<i { x[i] -= l[i * w + i - k] * x[k] }
                x[i] /= l[i * w]
            }
            for i in stride(from: n - 1, through: 0, by: -1) {
                x[i] /= l[i * w]
                for k in max(0, i - Self.reach)..<i { x[k] -= l[i * w + i - k] * x[i] }
            }
        }
        return x.map(Float.init)
    }
}
