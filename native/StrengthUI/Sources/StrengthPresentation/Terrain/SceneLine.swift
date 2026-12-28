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
    /// Metres on the ground.
    public let metres: Double

    init(pieces: [[SIMD3<Float>]], unitsPerMetre: Float) {
        self.pieces = pieces.filter { $0.count > 1 }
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
    }

    /// The whole run, or with more of each end left off.
    public init?(_ model: TerrainModel, hideEnds: Bool = false) {
        let calm = model.line.map { Self.calm($0, model) }
        let whole = SceneLine(pieces: calm, unitsPerMetre: model.unitsPerMetre)
        self = hideEnds ? whole.withoutEnds(model) : whole
        guard !pieces.isEmpty else { return nil }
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
            return SIMD3(p.x, model.height(x: p.x, z: p.z) ?? p.y, p.z)
        }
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
        let kept = zip(pieces, along).map { piece, along in zip(piece, along).filter { $0.1 >= from && $0.1 <= to }.map(\.0) }
        return SceneLine(pieces: kept, unitsPerMetre: model.unitsPerMetre)
    }

    /// The point this share of the way along.
    func point(_ share: Float) -> SIMD3<Float> {
        for (piece, along) in zip(pieces, along) where share <= along[along.count - 1] {
            var low = 0, high = along.count - 1
            if share <= along[0] { return piece[0] }
            while high - low > 1 {
                let middle = (low + high) / 2
                if along[middle] < share { low = middle } else { high = middle }
            }
            let f = (share - along[low]) / max(along[high] - along[low], 1e-9)
            return piece[low] + (piece[high] - piece[low]) * min(1, max(0, f))
        }
        return pieces[pieces.count - 1][pieces[pieces.count - 1].count - 1]
    }

    // MARK: shapes

    static let around = 8

    /// The run as a rounded band, sixteen numbers a corner: the middle and how
    /// far along; the direction across and how much of it; the direction up and
    /// how much; the colour and the size. Parts painted by steepness lie over it.
    public func band(_ colour: SceneLook.Colour, over parts: [(SceneLook.Colour, [[SIMD3<Float>]])] = []) -> (corners: [Float], triangles: [UInt32]) {
        var corners: [Float] = [], triangles: [UInt32] = []
        func add(_ points: [SIMD3<Float>], _ along: [Float], _ colour: SceneLook.Colour, _ size: Float) {
            guard points.count > 1 else { return }
            let first = UInt32(corners.count / 16), last = points.count - 1
            // One ring more at each end, drawn together to a point.
            for i in -1...points.count {
                let at = min(last, max(0, i)), p = points[at]
                let ahead = TerrainModel.unit(points[min(at + 1, last)] - points[max(at - 1, 0)])
                var side = TerrainModel.cross(ahead, SIMD3(0, 1, 0))
                side = (side * side).sum() > 1e-6 ? TerrainModel.unit(side) : SIMD3(1, 0, 0)
                let up = TerrainModel.unit(TerrainModel.cross(side, ahead))
                for k in 0..<Self.around {
                    let a = 2 * Float.pi * Float(k) / Float(Self.around)
                    corners += [p.x, p.y, p.z, along[at], side.x, side.y, side.z, cosine(a), up.x, up.y, up.z, sine(a),
                                colour.x, colour.y, colour.z, i < 0 || i > last ? 0 : size]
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
        for (piece, along) in zip(pieces, along) { add(piece, along, colour, 1) }
        for (colour, lines) in parts { for line in lines { add(line, [Float](repeating: 0, count: line.count), colour, 1.1) } }
        return (corners, triangles)
    }

    /// The strip that darkens the ground beside the run.
    public var touch: (corners: [Float], triangles: [UInt32]) {
        SceneStrip.build(zip(pieces, along).map { piece, along in (piece.map { SIMD2($0.x, $0.z) }, 0, along) })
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
            guard !run.isEmpty || !cover.city.isEmpty else {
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
        return build(lines.filter { run.isEmpty && cover.city.isEmpty || $0.points.count > 4 })
    }

    /// Eight numbers a corner: the middle, the direction across, which side,
    /// how wide, how far along, and nothing.
    static func build(_ lines: [(points: [SIMD2<Float>], wide: Float, along: [Float])]) -> (corners: [Float], triangles: [UInt32]) {
        var corners: [Float] = [], triangles: [UInt32] = []
        for (points, wide, along) in lines where points.count > 1 {
            let first = UInt32(corners.count / 8)
            for (i, p) in points.enumerated() {
                let d = points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)], length = flatLength(d)
                let across = length > 0 ? SIMD2(-d.y, d.x) / length : SIMD2(1, 0)
                for side in [Float(-1), 1] { corners += [p.x, p.y, across.x, across.y, side, wide, i < along.count ? along[i] : 0, 0] }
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
