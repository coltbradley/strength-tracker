// From which side a film of a run by the water sets out. Seen from over the
// water, the lower half of the picture, where the numbers stand, is open; seen
// from inland it is full of roofs or trees. Where that makes no clear
// difference, a film goes as it would without this.

import Foundation

enum FilmShore {
    /// How much more of the picture has to be water, as a share of all of it.
    static let gain: Float = 0.10
    /// With this much there is enough already: more would only cost what else is in sight.
    static let enough: Float = 0.25
    /// The sides that are looked at, and how many of them may be planned in full.
    static let sides = 24, tries = 3
    /// How far from the best side one with the sun's glow may lie.
    static let beside: Float = 20 * .pi / 180
    /// The line at its thinnest 5% of the time, of its middle width.
    static let thin: Float = 0.70

    /// How much of the picture is water in its lower half, 0 to a half.
    static func water(_ view: SceneView, _ sight: SceneSight) -> Float {
        let shape = FilmPlan.width / FilmPlan.height, w = view.window(shape), across = 6, down = 6
        var wet = 0
        for i in 0..<across {
            for j in 0..<down {
                // From the middle of the picture: to the right, and up, in its lower half.
                let right: Float = (Float(i) + 0.5) / Float(across) * 2 - 1
                let up: Float = -(Float(j) + 0.5) / Float(down)
                let aside: SIMD3<Float> = w.right * right, above: SIMD3<Float> = w.up * up
                let way: SIMD3<Float> = w.middle + aside + above
                guard way.y < -0.02 else { continue }
                // Where it meets the ground, found from the height it had there a step before.
                var high = view.target.y, at = view.eye
                for _ in 0..<3 {
                    let far: Float = (high - view.eye.y) / way.y
                    at = view.eye + way * far
                    high = sight.ground(at.x, at.z) ?? high
                }
                if sight.isWater(at.x, at.z) { wet += 1 }
            }
        }
        return Float(wet) / Float(across * down) / 2
    }

    /// The times at which the first half of the film goes along with the dot.
    private static func times(_ shot: FollowShot) -> [Int] {
        let all = shot.dots.indices.filter { shot.isShown[$0] && shot.near[$0] > 0.9 && Float($0) / FollowShot.rate < shot.seconds / 2 }
        guard all.count > 8 else { return all }
        return (0..<8).map { all[$0 * (all.count - 1) / 7] }
    }

    /// `usual`, or the way that sets out from the side with the most water before the run.
    static func path(_ usual: FollowPath, _ shot: FollowShot, _ sight: SceneSight) -> FollowPath {
        let times = times(shot)
        guard sight.hasWater, !times.isEmpty else { return usual }
        func seen(_ path: FollowPath) -> Float {
            var sum: Float = 0
            for k in times { sum += water(shot.lens.view(path.camera(at: Float(k) / FollowShot.rate)), sight) }
            return sum / Float(times.count)
        }
        let now = seen(usual), least = now + gain
        guard now < enough else { return usual }
        // About how much there is from each side, without planning the way.
        let step: Float = 2 * .pi / Float(sides)
        let turns: [Float] = (0..<sides).map { Float($0) * step }
        let open: [Float] = turns.map { turn -> Float in
            var sum: Float = 0
            for k in times {
                let camera = TerrainCamera(target: shot.dots[k], turn: turn, tilt: 0.6, distance: usual.distance)
                sum += water(shot.lens.view(camera), sight)
            }
            return sum / Float(times.count)
        }
        let ranked = turns.indices.filter { open[$0] >= least }.sorted { open[$0] > open[$1] }
        guard let best = ranked.first else { return usual }
        func glows(_ i: Int) -> Bool {
            guard let sun = sight.sun else { return false }
            let c = shot.home.at(turns[i]), ahead = TerrainModel.unit(c.target - c.position)
            return (ahead * sun).sum() > 0.6
        }
        func apart(_ i: Int) -> Float { abs(sine((turns[i] - turns[best]) / 2)) * 2 }
        var order = ranked
        if let warm = ranked.first(where: { glows($0) && apart($0) <= beside }) { order = [warm] + ranked.filter { $0 != warm } }
        for i in order.prefix(tries) {
            var other = shot
            other.start = turns[i]
            let path = FollowPath(other, sight)
            if keeps(path, shot, sight), seen(path) >= least { return path }
        }
        return usual
    }

    /// Whether nobody would feel it, and the dot and the line are seen well all along.
    static func keeps(_ path: FollowPath, _ shot: FollowShot, _ sight: SceneSight) -> Bool {
        let fps: Float = 16, lens = FilmPlan.lens, high = 2 * tangent(lens.angle / 2), n = shot.dots.count
        var last: TerrainCamera?, speed: Float?, along = 0, amid = 0, shown = 0, gone = 0, run = 0, widths: [Float] = []
        for q in 0..<(n - 1) * 2 {
            let k = q / 2, camera = path.camera(at: Float(q) / fps)
            if let last {
                let turn = (camera.turn - last.turn) * fps, moved = camera.target - last.target
                if abs(turn) > Calm.turn || abs(camera.tilt - last.tilt) * fps > Calm.tilt * 1.01 { return false }
                if abs(camera.distance / last.distance - 1) * fps > Calm.zoom { return false }
                if let speed, abs(turn - speed) * fps > Calm.turnChange { return false }
                if shot.near[k] > 0.9, (moved * moved).sum().squareRoot() * fps > Calm.across * high * camera.distance * 1.05 { return false }
                speed = turn
            }
            last = camera
            guard shot.isShown[k], shot.isShown[min(n - 1, k + 1)] else { continue }
            let dot = q % 2 == 0 ? shot.dots[k] : (shot.dots[k] + shot.dots[k + 1]) / 2
            shown += 1
            run = sight.isClear(dot, from: camera.position) ? 0 : run + 1
            gone += run > 0 ? 1 : 0
            if Float(run) / fps > 0.34 { return false }
            guard shot.near[k] > 0.98 else { continue }
            let at = lens.view(camera).place(dot, lens.shape)
            if !lens.holds(at, slack: 0.015) { return false }
            along += 1
            if lens.core?.holds(at) != false { amid += 1 }
            let way = shot.dots[min(n - 1, k + 2)] - shot.dots[max(0, k - 2)], long = flatLength(SIMD2(way.x, way.z))
            if long > 0.0001 { widths.append(FollowPath.shown(SIMD2(way.x, way.z) / long, dot, camera)) }
        }
        widths.sort()
        guard along > 0, !widths.isEmpty else { return false }
        let isSeen = Float(gone) <= Float(shown) * 0.01, isAmid = Float(amid) >= Float(along) * FollowLens.Core.share
        return isSeen && isAmid && widths[widths.count / 20] >= thin * widths[widths.count / 2]
    }
}
