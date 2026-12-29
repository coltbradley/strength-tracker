// When a film shows which part of the way: the whole of it first, then drawn
// from the start on. A run goes a little slower where the camera is close and
// quicker where it stands back (FilmStory). A ski day gives its time to
// the runs; lifts pass quickly, but are never cut out, so the eye keeps the place.

import Foundation

struct FilmPace: Sendable {
    /// The film's own time. One made shorter tells the same in less.
    let seconds: Float
    /// How far along the line after each even part of the drawing time.
    private let shares: [Float]

    init(_ line: SceneLine, seconds: Float) {
        self.seconds = seconds
        shares = line.legs.isEmpty ? Self.shares(line.story) : Self.shares(line.legs)
    }

    private var drawing: Float { seconds - FilmPlan.opening - FilmPlan.closing + 0.7 }

    /// 0 with the whole run in sight, 1 along with the runner.
    func near(_ t: Float) -> Float { near(t, 0.2, 5.6, 2.9, FilmPlan.closing + 2.9 - FilmPlan.hold) }

    func near(_ t: Float, _ start: Float, _ long: Float, _ before: Float, _ back: Float) -> Float {
        func soft(_ x: Float) -> Float {
            let x = min(1, max(0, x))
            return x * x * (3 - 2 * x)
        }
        return soft((t - start) / long) * (1 - soft((t - (seconds - FilmPlan.closing - before)) / back))
    }

    /// How far the runner is: an even pace that starts and ends gently.
    func pace(_ t: Float) -> Float {
        let q = min(1, max(0, (t - FilmPlan.opening * 0.85) / drawing))
        // Speeds up over the first part and slows over the last; `top` makes it end at 1.
        let start: Float = 0.08, stop: Float = 0.08, top = 1 / (1 - start / 2 - stop / 2), even: Float
        if q < start { even = top * q * q / (2 * start) } else if q > 1 - stop { even = 1 - top * (1 - q) * (1 - q) / (2 * stop) } else { even = top * (q - start / 2) }
        guard shares.count > 1 else { return even }
        let at = min(1, max(0, even)) * Float(shares.count - 1), i = min(shares.count - 2, Int(at))
        return shares[i] + (shares[i + 1] - shares[i]) * (at - Float(i))
    }

    /// How much of the line shows: all of it, wound back, then drawn.
    func drawn(_ t: Float) -> Float {
        let back = FilmPlan.opening * 0.85
        if t < 1.35 { return 1 }
        if t < back { return max(0.0001, 1 - FilmPlan.ease((t - 1.35) / (back - 1.35))) }
        let p = pace(t)
        return p >= 0.9999 ? 1 : max(0.0001, p)
    }

    /// The share of the line at even times where each place is given time by the story.
    private static func shares(_ story: [Float]) -> [Float] {
        guard story.count > 1 else { return [] }
        var times: [Float] = [0]
        for (a, b) in zip(story, story.dropFirst()) {
            let s = (a + b) / 2
            times.append(times[times.count - 1] + 1 + (s > 0 ? 0.4 : 0.25) * s)
        }
        let whole = times[times.count - 1], count = 600
        var i = 0
        return (0...count).map { k in
            let t = Float(k) / Float(count) * whole
            while i < times.count - 2, times[i + 1] < t { i += 1 }
            return (Float(i) + min(1, max(0, (t - times[i]) / (times[i + 1] - times[i])))) / Float(times.count - 1)
        }
    }

    /// The share of the line at even times, each leg in its own; what lies
    /// between two legs passes like a lift.
    private static func shares(_ legs: [SceneLine.Leg]) -> [Float] {
        guard !legs.isEmpty else { return [] }
        var marks: [(time: Float, share: Float)] = [(0, 0)]
        func go(_ to: Float, _ time: Float) {
            let last = marks[marks.count - 1]
            if to > last.share { marks.append((last.time + max(0.02, time), to)) }
        }
        let lifts = legs.filter { $0.kind == .lift }, quick = lifts.isEmpty ? 3 : lifts.reduce(0) { $0 + $1.seconds } / max(0.001, lifts.reduce(0) { $0 + $1.to - $1.from })
        for leg in legs {
            go(leg.from, (leg.from - marks[marks.count - 1].share) * quick)
            go(leg.to, leg.seconds)
        }
        go(1, (1 - marks[marks.count - 1].share) * quick)
        let whole = marks[marks.count - 1].time, count = 600
        var i = 0
        let even = (0...count).map { k -> Float in
            let t = Float(k) / Float(count) * whole
            while i < marks.count - 2, marks[i + 1].time < t { i += 1 }
            let a = marks[i], b = marks[i + 1]
            return a.share + (b.share - a.share) * min(1, max(0, (t - a.time) / max(1e-6, b.time - a.time)))
        }
        // From a lift's speed to a run's without a jolt.
        let reach = 5
        return even.indices.map { k in
            let near = min(reach, k, count - k)
            return (-near...near).reduce(0) { $0 + even[k + $1] } / Float(2 * near + 1)
        }
    }
}

extension RouteDrawing {
    /// How long a film gives each leg of a ski day. A run gets time for its
    /// length; one over the same ground as an earlier one gets less, and the
    /// longest a little more. A lift passes quickly.
    var filmSeconds: [Double] {
        func metres(_ leg: RouteLeg) -> Double { leg.on.reduce(0) { $0 + max(0, $1.to - $1.from) } }
        /// Three places on the way, to tell whether it was here before.
        func marks(_ leg: RouteLeg) -> [Point] {
            let all = leg.lines.flatMap { $0 }
            return all.isEmpty ? [] : [0.2, 0.5, 0.8].map { all[Int(Double(all.count - 1) * $0)] }
        }
        let long = legs.filter { $0.kind == .run }.map(metres).max() ?? 0
        var before: [[Point]] = []
        return legs.map { leg in
            let far = metres(leg)
            switch leg.kind {
            case .lift: return min(0.7, max(0.45, far / 2_200))
            case .climb: return min(1.2, max(0.4, far / 1_500))
            case .run:
                let own = marks(leg), again = before.contains { other in zip(own, other).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) * metresPerUnit < 90 } }
                before.append(own)
                let time = min(2.4, max(0.9, far / 900)) * (again ? 0.6 : 1)
                return far >= long && !again ? time * 1.3 : time
            }
        }
    }

    /// As long as a film of it should be. It is asked for before there is a
    /// model of the ground, so that the film's pieces are known from the start.
    public var filmLength: Double {
        let rest = Double(FilmPlan.opening + FilmPlan.closing - 0.7), least = Double(FilmPlan.seconds), most = Double(FilmPlan.longest)
        if !legs.isEmpty { return min(most, max(least, (filmSeconds.reduce(0, +) + rest).rounded(.up))) }
        // At an even pace, how fast the middle of a few seconds of it moves over the block it lies on.
        let (southWest, northEast) = corners
        guard let box = TerrainBox(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon) else { return least }
        let scale = metresPerUnit / (box.cell * box.metres * Double(max(box.columns, box.rows) - 1)) * Double(TerrainModel.size)
        var along: [Double] = [0], points: [Point] = []
        for l in lines {
            for (i, p) in l.enumerated() {
                if !points.isEmpty { along.append(along[along.count - 1] + (i == 0 ? 0 : hypot(p.x - l[i - 1].x, p.y - l[i - 1].y))) }
                points.append(p)
            }
        }
        guard let whole = along.last, whole > 0 else { return least }
        let count = 400
        var j = 0
        let even = (0...count).map { k -> SIMD2<Double> in
            let at = Double(k) / Double(count) * whole
            while j < along.count - 2, along[j + 1] < at { j += 1 }
            let u = points.count < 2 ? 0 : min(1, max(0, (at - along[j]) / max(1e-12, along[j + 1] - along[j]))), a = points[j], b = points[min(points.count - 1, j + 1)]
            return SIMD2(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u) * scale
        }
        for long in stride(from: least, to: most, by: 1) {
            let time = long - rest, wide = max(1, Int(1.6 / time * Double(count)))
            // A plain mean twice over does for a soft one.
            func soft(_ v: [SIMD2<Double>]) -> [SIMD2<Double>] {
                var sum = SIMD2<Double>(0, 0), out: [SIMD2<Double>] = []
                for k in 0..<v.count + wide {
                    if k < v.count { sum += v[k] }
                    if k > 2 * wide { sum -= v[k - 2 * wide - 1] }
                    if k >= wide { out.append(sum / Double(min(k, v.count - 1) - max(0, k - 2 * wide) + 1)) }
                }
                return out
            }
            let calm = soft(soft(even)), steps = zip(calm, calm.dropFirst()).map { a, b in let d = b - a; return (d * d).sum().squareRoot() }.sorted()
            if steps[steps.count * 9 / 10] * Double(count) / time < 1.15 { return long }
        }
        return most
    }
}
