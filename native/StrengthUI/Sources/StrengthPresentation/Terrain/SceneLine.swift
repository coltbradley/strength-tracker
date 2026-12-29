// The run and the trails as shapes on the ground. How wide they look is up to
// the shader, so nothing here is made again when the camera moves.

import Foundation

/// The run's line as it is drawn: calm, on the ground, and with how far along
/// each point is.
public struct SceneLine: Sendable {
    /// One run of points per unbroken piece.
    public let pieces: [[SIMD3<Float>]]
    /// Of the whole line, 0 to 1, for each point.
    let along: [[Float]]
    /// The same points as they are drawn: beside each other where the same
    /// ground was gone over again, else right on `pieces`.
    let drawn: [[Drawn]]

    struct Drawn: Equatable, Sendable {
        var at: SIMD3<Float>
        /// To the right of the way it goes, in widths of a single line.
        var lane: Float = 0
        var wide: Float = 1
    }
    /// Metres on the ground.
    public let metres: Double
    /// A ski day's runs, lifts and climbs in order; none on any other.
    let legs: [Leg]
    private let unitsPerMetre: Float
    /// Its first and last part were left off.
    public private(set) var hidesEnds = false
    /// Where a film comes closer and where it stands back (FilmStory), -1 to 1 along it.
    private(set) var story: [Float] = []

    struct Leg: Equatable, Sendable {
        var id: Int
        var kind: SkiKind
        /// Of the whole line.
        var from: Float
        var to: Float
        /// How long a film shows it.
        var seconds: Float
    }

    init(pieces: [[SIMD3<Float>]], drawn: [[Drawn]] = [], unitsPerMetre: Float, legs: [Leg] = []) {
        self.legs = legs
        self.pieces = pieces.filter { $0.count > 1 }
        self.drawn = drawn.isEmpty ? self.pieces.map { $0.map { Drawn(at: $0) } } : drawn.filter { $0.count > 1 }
        var far: Float = 0, along: [[Float]] = []
        for piece in self.pieces {
            var own: [Float] = [far]
            for (a, b) in zip(piece, piece.dropFirst()) {
                far += TerrainModel.flat(a, b)
                own.append(far)
            }
            along.append(own)
        }
        self.along = along.map { $0.map { $0 / max(far, 1e-6) } }
        metres = Double(far / unitsPerMetre)
        self.unitsPerMetre = unitsPerMetre
    }

    /// The whole run, or with more of each end left off.
    public init?(_ model: TerrainModel, hideEnds: Bool = false) {
        let calm = model.line.map { Self.calm($0, model) }
        let drawn = zip(model.line, model.lanes).map { Self.drawn($0, $1, model) }
        var whole = SceneLine(pieces: calm, drawn: drawn, unitsPerMetre: model.unitsPerMetre)
        if !model.legs.isEmpty {
            let along = whole.along
            whole = SceneLine(pieces: calm, drawn: drawn, unitsPerMetre: model.unitsPerMetre,
                              legs: model.legs.map { Leg(id: $0.id, kind: $0.kind, from: along[$0.from.x][$0.from.y], to: along[$0.to.x][$0.to.y], seconds: $0.seconds) })
        }
        self = hideEnds ? whole.withoutEnds(model) : whole
        guard !pieces.isEmpty else { return nil }
        hidesEnds = hideEnds
        story = told(model)
    }

    /// Bends rounded off sideways, then laid back on the ground.
    static func calm(_ line: [SIMD3<Float>], _ model: TerrainModel) -> [SIMD3<Float>] {
        let reach = 5
        return line.indices.map { i in
            // Fewer neighbours near an end, so the ends stay where they are.
            let near = min(reach, i, line.count - 1 - i)
            var sum = SIMD3<Float>(0, 0, 0), weight: Float = 0
            for k in -near...near {
                let w = Float(reach + 1 - abs(k))
                sum += line[i + k] * w
                weight += w
            }
            let p = sum / weight
            // On a bridge the line keeps the road's own height.
            guard !model.isUp(line[i]) else { return p }
            return SIMD3(p.x, model.height(x: p.x, z: p.z) ?? p.y, p.z)
        }
    }

    /// The points of a line where they are drawn, as calm as the line itself.
    static func drawn(_ line: [SIMD3<Float>], _ lanes: [TerrainModel.Lane], _ model: TerrainModel) -> [Drawn] {
        guard lanes.count == line.count else { return calm(line, model).map { Drawn(at: $0) } }
        let on = calm(zip(line, lanes).map { SIMD3($1.at.x, model.isUp($0) ? $0.y : model.height(x: $1.at.x, z: $1.at.y) ?? $0.y, $1.at.y) }, model)
        return smooth(zip(on, lanes).map { Drawn(at: $0, lane: $1.lane, wide: $1.wide) }, model)
    }

    /// Strands beside each other go round a tight bend closer together. Else the
    /// inner one would have to turn within less than nothing, and shows as a spike.
    static func smooth(_ line: [Drawn], _ model: TerrainModel) -> [Drawn] {
        guard line.contains(where: { $0.wide < 1 }) else { return line }
        // Half as wide as the line is where its strands are fully apart (RouteStrands.open).
        let half = max(0.010, Float(RouteStrands.open * 2.8) * model.unitsPerMetre), reach = half * 1.5
        var far: [Float] = [0]
        // Never nothing from one point to the next, so that each has a way ahead.
        for (a, b) in zip(line, line.dropFirst()) { far.append(far[far.count - 1] + max(2e-4, TerrainModel.flat(a.at, b.at))) }
        /// The points at most so far to both sides, no further to the one than there are to the other.
        func near(_ i: Int, _ reach: Float) -> ClosedRange<Int> {
            let reach = min(reach, far[i], far[far.count - 1] - far[i]) + 1e-6
            var a = i, b = i
            while a > 0, far[i] - far[a - 1] <= reach { a -= 1 }
            while b < line.count - 1, far[b + 1] - far[i] <= reach { b += 1 }
            return a...b
        }
        var out = line
        for i in line.indices where line[i].wide < 1 {
            let around = near(i, reach * min(1, (1 - line[i].wide) / 0.15)), sum = around.reduce(SIMD3<Float>(0, 0, 0)) { $0 + line[$1].at }
            let p = sum / Float(around.count)
            out[i].at = model.isUp(line[i].at) ? SIMD3(p.x, line[i].at.y, p.z) : SIMD3(p.x, model.height(x: p.x, z: p.z) ?? line[i].at.y, p.z)
        }
        // How much of its way to the side each may go: as far as the bend is wide.
        var room = line.indices.map { i -> Float in
            guard line[i].lane != 0 else { return 1 }
            let around = near(i, reach), a = out[i].at - out[around.lowerBound].at, b = out[around.upperBound].at - out[i].at
            let turn = abs(atan2(Double(a.x * b.z - a.z * b.x), Double(a.x * b.x + a.z * b.z)))
            let bend = (far[around.upperBound] - far[around.lowerBound]) / 2 / Float(max(turn, 1e-4))
            return min(1, max(0, bend * 0.8 - line[i].wide * half) / (abs(line[i].lane) * 2 * half))
        }
        // The least of those close by, and gently there and back.
        let least = room
        for i in room.indices where line[i].wide < 1 { room[i] = near(i, reach * 2).reduce(1) { min($0, least[$1]) } }
        for i in room.indices {
            let around = near(i, reach * 2)
            out[i].lane *= around.reduce(0) { $0 + room[$1] } / Float(around.count)
        }
        return out
    }

    // MARK: hidden ends

    /// A film may be seen by anyone, so it starts and ends this far from where
    /// the run did, measured straight across: a loop near a door says nothing.
    static let hiddenM: Float = 400
    /// What is always left of a short run.
    static let leastShare: Float = 0.5

    func withoutEnds(_ model: TerrainModel) -> SceneLine {
        guard let first = pieces.first?.first, let last = pieces.last?.last else { return self }
        let hidden = Self.hiddenM * model.unitsPerMetre, most = (1 - Self.leastShare) / 2
        var from: Float = 0, to: Float = 1
        search: for (piece, along) in zip(pieces, along) {
            for (p, a) in zip(piece, along) {
                from = min(a, most)
                if a >= most || TerrainModel.flat(p, first) >= hidden { break search }
            }
        }
        search: for (piece, along) in zip(pieces, along).reversed() {
            for (p, a) in zip(piece, along).reversed() {
                to = max(a, 1 - most)
                if a <= 1 - most || TerrainModel.flat(p, last) >= hidden { break search }
            }
        }
        func kept<T>(_ parts: [[T]]) -> [[T]] { zip(parts, along).map { part, along in zip(part, along).filter { $0.1 >= from && $0.1 <= to }.map(\.0) } }
        let left = legs.compactMap { leg -> Leg? in
            let a = max(leg.from, from), b = min(leg.to, to)
            guard b > a else { return nil }
            var out = leg
            (out.from, out.to) = ((a - from) / (to - from), (b - from) / (to - from))
            out.seconds *= (b - a) / (leg.to - leg.from)
            return out
        }
        return SceneLine(pieces: kept(pieces), drawn: kept(drawn), unitsPerMetre: model.unitsPerMetre, legs: left)
    }

    func kind(_ share: Float) -> SkiKind? { legs.first { $0.from <= share && share <= $0.to }?.kind }

    /// The point this share of the way along.
    func point(_ share: Float) -> SIMD3<Float> {
        let at = place(share), piece = pieces[at.piece]
        return piece[at.low] + (piece[at.low + 1] - piece[at.low]) * at.f
    }

    /// Where the drawn line ends when it is drawn this far, `radius` wide to
    /// each side: beside `point` where the same ground was gone over again.
    func tip(_ share: Float, radius: Float) -> SIMD3<Float> {
        let at = place(share), a = drawn[at.piece][at.low], b = drawn[at.piece][at.low + 1], ahead = b.at - a.at, long = flatLength(SIMD2(ahead.x, ahead.z))
        let across = long > 0 ? SIMD3(-ahead.z, 0, ahead.x) / long : SIMD3<Float>(0, 0, 0)
        return a.at + ahead * at.f + across * ((a.lane + (b.lane - a.lane) * at.f) * 2 * radius * SceneFrame.opened(radius, unitsPerMetre))
    }

    private func place(_ share: Float) -> (piece: Int, low: Int, f: Float) {
        for (i, along) in along.enumerated() where share <= along[along.count - 1] {
            var low = 0, high = along.count - 1
            if share <= along[0] { return (i, 0, 0) }
            while high - low > 1 {
                let middle = (low + high) / 2
                if along[middle] < share { low = middle } else { high = middle }
            }
            return (i, low, min(1, max(0, (share - along[low]) / max(along[high] - along[low], 1e-9))))
        }
        return (pieces.count - 1, pieces[pieces.count - 1].count - 2, 1)
    }

    // MARK: shapes

    static let around = 8
    /// How wide a lift is, of a single line.
    static let thin: Float = 0.55

    /// The run as a rounded band, sixteen numbers a corner: the middle and how
    /// far along; the direction across, along the slope, and how far beside the
    /// middle its strand lies; the direction up and the angle round the band;
    /// the colour and how wide, of a single line: 0 at the very ends, 2 more in
    /// the parts painted by steepness, which lie over it. What was ridden up on a
    /// ski day is thin and in the colour `lift`, and 4 more: one cable however
    /// often it was ridden.
    public func band(_ colour: SceneLook.Colour, lift: SceneLook.Colour? = nil, over parts: [Part] = [], on model: TerrainModel) -> (corners: [Float], triangles: [UInt32]) {
        var corners: [Float] = [], triangles: [UInt32] = []
        let lifts = lift == nil ? [] : legs.filter { $0.kind == .lift }
        func add(_ line: [Drawn], _ along: [Float], _ own: SceneLook.Colour, over: Float) {
            let points = line.map(\.at)
            guard points.count > 1 else { return }
            let first = UInt32(corners.count / 16), last = points.count - 1
            // One ring more at each end, drawn together to a point.
            for i in -1...points.count {
                let at = min(last, max(0, i)), p = points[at], isRidden = lifts.contains { $0.from < along[at] && along[at] < $0.to }
                let colour = isRidden ? lift ?? own : own, wide = isRidden ? 4 + Self.thin : over + line[at].wide
                let ahead = TerrainModel.unit(points[min(at + 1, last)] - points[max(at - 1, 0)])
                var side = TerrainModel.cross(ahead, SIMD3(0, 1, 0))
                side = (side * side).sum() > 1e-6 ? TerrainModel.unit(side) : SIMD3(1, 0, 0)
                // Tilted with the slope, so neither edge of it sinks in.
                let reach: Float = 0.03, a = p + side * reach, b = p - side * reach
                if !model.isUp(p), let high = model.height(x: a.x, z: a.z), let low = model.height(x: b.x, z: b.z) {
                    side = TerrainModel.unit(SIMD3(side.x, (high - low) / (2 * reach), side.z))
                }
                let up = TerrainModel.unit(TerrainModel.cross(side, ahead))
                for k in 0..<Self.around {
                    let a = 2 * Float.pi * Float(k) / Float(Self.around)
                    corners += [p.x, p.y, p.z, along[at], side.x, side.y, side.z, line[at].lane, up.x, up.y, up.z, a,
                                colour.x, colour.y, colour.z, i < 0 || i > last ? 0 : wide]
                }
            }
            let n = UInt32(Self.around)
            for ring in 0..<UInt32(points.count + 1) {
                for k in 0..<n {
                    let a = first + ring * n + k, b = first + ring * n + (k + 1) % n
                    triangles += [a, b + n, b, a, a + n, b + n]
                }
            }
        }
        for (piece, along) in zip(drawn, along) { add(piece, along, colour, over: 0) }
        for part in parts { for line in part.lines { add(line, [Float](repeating: 0, count: line.count), part.colour, over: 2) } }
        return (corners, triangles)
    }

    /// The route painted by one thing known of it, in the colours of `colour`.
    /// Only where this line goes: with its ends left off, the paint leaves them off too.
    public func parts(_ model: TerrainModel, _ kind: TintKind, _ colour: (TintBand) -> SceneLook.Colour) -> [Part] {
        let all = Self.parts(model, kind, colour)
        guard hidesEnds, let first = model.line.first?.first, let last = model.line.last?.last else { return all }
        // Nothing farther than this from an end was left off, so only what is nearer is looked for.
        let near = Self.hiddenM * model.unitsPerMetre * 1.05, beside = 8 * model.unitsPerMetre
        func isNear(_ p: SIMD3<Float>) -> Bool { TerrainModel.flat(p, first) <= near || TerrainModel.flat(p, last) <= near }
        let kept = pieces.flatMap { zip($0, $0.dropFirst()).filter { isNear($0) || isNear($1) } }
        func isKept(_ p: SIMD3<Float>) -> Bool {
            !isNear(p) || kept.contains { a, b in
                let way = SIMD2(b.x - a.x, b.z - a.z), to = SIMD2(p.x - a.x, p.z - a.z), long = (way * way).sum()
                let f = long > 0 ? min(1, max(0, (way * to).sum() / long)) : 0, off = to - way * f
                return (off * off).sum() <= beside * beside
            }
        }
        return all.map { part in
            Part(colour: part.colour, lines: part.lines.flatMap { line in line.split { !isKept($0.at) }.filter { $0.count > 1 }.map(Array.init) })
        }
    }

    static func parts(_ model: TerrainModel, _ kind: TintKind, _ colour: (TintBand) -> SceneLook.Colour) -> [Part] {
        zip(model.tints[kind] ?? [], model.tintLanes[kind] ?? []).map { band, lanes in
            Part(colour: colour(band.band), lines: zip(band.line, lanes).map { line, lanes in
                lanes.count == line.count ? drawn(line, lanes, model) : line.map { Drawn(at: $0) }
            })
        }
    }

    public struct Part: Sendable {
        var colour: SceneLook.Colour
        var lines: [[Drawn]]
    }

    /// The strip that darkens the ground beside the run. High on a bridge there is none.
    public func touch(on model: TerrainModel) -> (corners: [Float], triangles: [UInt32]) {
        var parts: [(points: [SIMD2<Float>], wide: Float, along: [Float])] = [], lanes: [[Float]] = []
        for (piece, along) in zip(drawn, along) {
            for part in piece.indices.split(whereSeparator: { model.isUp(piece[$0].at) }) {
                parts.append((part.map { SIMD2(piece[$0].at.x, piece[$0].at.z) }, 0, part.map { along[$0] }))
                lanes.append(part.map { piece[$0].lane })
            }
        }
        return SceneStrip.build(parts, lanes: lanes)
    }
}

public enum SceneStrip {
    /// How wide a trail and a fire road are painted, in the model's units.
    static let path: Float = 0.012, track: Float = 0.017

    /// Every trail as a strip on the ground. Where `run` is given and follows
    /// one, only the run is drawn: the map's trail beside it reads as crumbs.
    public static func trails(_ cover: LandCover, paths: Bool, tracks: Bool, without run: [SIMD3<Float>] = []) -> (corners: [Float], triangles: [UInt32]) {
        let cell: Float = 0.05
        func key(_ p: SIMD2<Float>) -> SIMD2<Int32> { SIMD2(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down))) }
        let near = Dictionary(grouping: run.map { SIMD2($0.x, $0.z) }, by: key)
        func follows(_ p: SIMD2<Float>) -> Bool {
            let k = key(p)
            for x in Int32(-1)...1 {
                for y in Int32(-1)...1 {
                    if near[SIMD2(k.x + x, k.y + y)]?.contains(where: { flatLength($0 - p) < cell }) == true { return true }
                }
            }
            return false
        }
        var lines: [(points: [SIMD2<Float>], wide: Float, along: [Float])] = []
        for t in cover.trails where t.isTrack ? tracks : paths {
            // Between houses a footway beside a street is one line too many.
            let points = spaced(t.line, 0.05), wide = t.isTrack ? track : path
            guard !run.isEmpty || cover.city.isTown else {
                lines.append((points, wide, []))
                continue
            }
            var part: [SIMD2<Float>] = []
            for p in points {
                let isBetweenHouses = cover.city.built.values[cover.index(p.x, p.y)] > 90
                if !isBetweenHouses, !follows(p) {
                    part.append(p)
                    continue
                }
                // Up to the run, so a trail that leaves it still starts there.
                if !part.isEmpty { lines.append((part + [p], wide, [])) }
                part = [p]
            }
            lines.append((part, wide, []))
        }
        // A short piece between two touches of the run is a crumb too.
        return build(lines.filter { run.isEmpty && !cover.city.isTown || $0.points.count > 4 })
    }

    /// Eight numbers a corner: the middle, the direction across, which side,
    /// how wide, how far along, and how far beside the middle its strand lies.
    static func build(_ lines: [(points: [SIMD2<Float>], wide: Float, along: [Float])], lanes: [[Float]] = []) -> (corners: [Float], triangles: [UInt32]) {
        var corners: [Float] = [], triangles: [UInt32] = []
        for (n, (points, wide, along)) in lines.enumerated() where points.count > 1 {
            let lanes = n < lanes.count ? lanes[n] : []
            let first = UInt32(corners.count / 8)
            for (i, p) in points.enumerated() {
                let d = points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)], length = flatLength(d)
                let across = length > 0 ? SIMD2(-d.y, d.x) / length : SIMD2(1, 0)
                for side in [Float(-1), 1] { corners += [p.x, p.y, across.x, across.y, side, wide, i < along.count ? along[i] : 0, i < lanes.count ? lanes[i] : 0] }
            }
            for i in 0..<UInt32(points.count - 1) {
                let a = first + i * 2
                triangles += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
            }
        }
        return (corners, triangles)
    }

    /// Points no further apart than `step`, so a strip follows the ground.
    static func spaced(_ line: [SIMD2<Float>], _ step: Float) -> [SIMD2<Float>] {
        var out = Array(line.prefix(1))
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a, n = max(1, Int((flatLength(d) / step).rounded(.up)))
            for i in 1...n { out.append(a + d * (Float(i) / Float(n))) }
        }
        return out
    }
}
