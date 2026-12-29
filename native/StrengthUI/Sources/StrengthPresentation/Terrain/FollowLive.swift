// The 3D view going along with the playhead. Played, its whole way is planned
// at once, as a film's is; dragged by hand, the view stands still until the dot
// would leave it, and then comes after it slowly. A finger on the map ends it.

import Foundation

/// The playhead moving by itself: where on the route it will be.
public struct RoutePlay: Equatable, Sendable {
    /// The whole day takes this long.
    public static let whole: Double = 30
    /// How long is left of it.
    public let seconds: Double
    public let started: ContinuousClock.Instant
    /// `FollowShot.rate` times a second.
    let places: [RouteDrawing.Place?]

    public init(_ timeline: RouteTimeline, from: Double, started: ContinuousClock.Instant) {
        seconds = max(0, timeline.end - from) / max(timeline.end, 1) * Self.whole
        self.started = started
        places = (0..<FollowShot.count(Float(seconds))).map { timeline.place(at: min(timeline.end, from + timeline.end * Double($0) / Double(FollowShot.rate) / Self.whole)).map(timeline.route.place) }
    }

    init(places: [RouteDrawing.Place?], seconds: Double, started: ContinuousClock.Instant) {
        (self.places, self.seconds, self.started) = (places, seconds, started)
    }

    /// Two are the same if they started together.
    public static func == (a: RoutePlay, b: RoutePlay) -> Bool { a.started == b.started }
}

public enum FollowLive {
    /// Clear of the edges, the names above it and what lies on the map below.
    static func lens(_ width: Float, _ height: Float) -> FollowLens {
        FollowLens(angle: TerrainCamera.view, shape: width / max(1, height), low: SIMD2(0.18, 0.20), top: SIMD2(0.82, 0.70))
    }

    /// From where the view stands now, for the rest of the day. `gone` seconds
    /// of it are over; the way counts from then. None for the last moment of a day.
    public static func path(_ play: RoutePlay, _ model: TerrainModel, _ sight: SceneSight, from camera: TerrainCamera, gone: Double, width: Float, height: Float) -> FollowPath? {
        let left = Float(play.seconds - gone), first = Int(gone * Double(FollowShot.rate))
        guard left > 1.5, first < play.places.count else { return nil }
        var last: SIMD3<Float>?, dots: [SIMD3<Float>?] = []
        for p in play.places[first...] {
            last = p.flatMap { model.ground(at: $0) } ?? last
            dots.append(last)
        }
        guard let start = dots.compactMap({ $0 }).first else { return nil }
        let count = min(dots.count, FollowShot.count(left)), close = min(7, max(2, camera.distance))
        guard count > 8 else { return nil }
        let near = (0..<count).map { FilmPlan.ease(Float($0) / FollowShot.rate / 3) }
        return FollowPath(FollowShot(seconds: Float(count - 1) / FollowShot.rate, dots: dots.prefix(count).map { $0 ?? start }, isShown: near.map { $0 > 0.5 }, near: near,
                                     home: ViewRound(all: [camera]), start: camera.turn, best: camera.turn, closest: close, farthest: max(close, 11), lens: lens(width, height)), sight)
    }

    /// The nearest view in which the dot can be seen well, or nil where it is seen already.
    public static func seeing(_ dot: SIMD3<Float>, from camera: TerrainCamera, _ sight: SceneSight, width: Float, height: Float) -> TerrainCamera? {
        let lens = lens(width, height)
        guard !lens.sees(dot, camera, sight) else { return nil }
        var inner = lens
        inner.low += SIMD2(0.08, 0.08)
        inner.top -= SIMD2(0.08, 0.08)
        /// The same view moved over until the dot is well inside it.
        func over(_ c: TerrainCamera) -> TerrainCamera {
            var c = c
            for _ in 0..<4 {
                guard let at = lens.view(c).place(dot, lens.shape) else {
                    c.target = dot
                    continue
                }
                let to = SIMD2(min(inner.top.x, max(inner.low.x, at.x)), min(inner.top.y, max(inner.low.y, at.y))), window = lens.view(c).window(lens.shape)
                let away = dot - c.position, deep = (away * away).sum().squareRoot()
                c.target += (window.right * ((at.x - to.x) * 2) - window.up * ((at.y - to.y) * 2)) * deep
            }
            return c
        }
        var best: (camera: TerrainCamera, cost: Float)?
        for round in 0...18 {
            for side in round == 0 ? [Float(1)] : [1, -1] {
                for up in 0..<6 {
                    let cost = Float(round) * 10 * .pi / 180 + Float(up) * 0.16
                    guard cost < best?.cost ?? .infinity else { break }
                    var c = camera
                    c.turn += side * Float(round) * 10 * .pi / 180
                    c.tilt = min(TerrainCamera.highest, c.tilt + Float(up) * 0.12)
                    c = over(c)
                    if let ground = sight.ground(c.position.x, c.position.z), c.position.y < ground + 0.3 { continue }
                    // Lower by a little it must be seen too, or the next step hides it again.
                    var lower = c
                    lower.tilt -= 0.04
                    if sight.isClear(dot, from: c.position), sight.isClear(dot, from: lower.position) { best = (c, cost) }
                }
            }
        }
        return best?.camera ?? over(camera)
    }
}

/// A view that comes slowly after where it should be, and stops as softly.
public struct SlowCamera: Sendable {
    public private(set) var camera: TerrainCamera
    private var pace = SIMD3<Float>(0, 0, 0), slide = SIMD3<Float>(0, 0, 0)

    public init(_ camera: TerrainCamera) { self.camera = camera }

    /// Whether it has nothing more to do.
    public private(set) var isStill = false

    public mutating func step(to goal: TerrainCamera, _ seconds: Float) {
        // In small steps, so that a late picture is not a leap.
        var left = min(0.1, max(0, seconds))
        while left > 0 {
            let dt = min(left, 1 / 120)
            left -= dt
            let whole = 2 * Float.pi
            var round = (goal.turn - camera.turn).truncatingRemainder(dividingBy: whole)
            if round > .pi { round -= whole } else if round < -.pi { round += whole }
            let off = SIMD3(round, goal.tilt - camera.tilt, Float(log(Double(goal.distance / camera.distance)))), w: Float = 1.8
            pace += (off * (w * w) - pace * (2 * w)) * dt
            for (i, most) in [Calm.turn, Calm.tilt * 2, Calm.zoom].enumerated() { pace[i] = min(most, max(-most, pace[i])) }
            slide += ((goal.target - camera.target) * (w * w) - slide * (2 * w)) * dt
            camera.turn += pace.x * dt
            camera.tilt += pace.y * dt
            camera.distance *= Float(exp(Double(pace.z * dt)))
            camera.target += slide * dt
            let away = goal.target - camera.target
            isStill = (off * off).sum() < 1e-5 && (away * away).sum() < 1e-5 && (pace * pace).sum() < 1e-5 && (slide * slide).sum() < 1e-5
        }
    }
}
