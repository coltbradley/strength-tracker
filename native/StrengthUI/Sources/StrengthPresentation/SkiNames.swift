// What a run or a lift is called: the piste or lift of the downloaded map that
// the stretch skied mostly lies on, however much longer the piste itself is. Worked out on this phone from the region's own file; the
// track goes nowhere (ST-177). Beside two pistes that are too close to tell
// apart there is no name, which beats a wrong one.

import Foundation

public struct SkiPlace: Equatable, Sendable {
    public var name: String?
    public var difficulty: SkiDifficulty?
    /// Most of the run was away from every piste of the map: in the trees or a bowl.
    public var isOffMarked: Bool

    public init(name: String?, difficulty: SkiDifficulty?, isOffMarked: Bool = false) {
        self.name = name
        self.difficulty = difficulty
        self.isOffMarked = isOffMarked
    }

    /// What the list calls it.
    var title: String? { isOffMarked ? "Off the marked runs" : name }
}

/// The lifts and pistes of a region file inside a box, in `Mercator` units.
public struct SkiMap: Sendable {
    /// The file's name in a map's folder. Not every region has one.
    public static let file = "ski.pmtiles"

    struct Way: Sendable {
        var name: String?
        var difficulty: SkiDifficulty?
        var lines: [[SIMD2<Double>]]
    }

    var pistes: [Way]
    var lifts: [Way]
    /// Metres on the ground in one unit.
    var metres: Double

    init(pistes: [Way], lifts: [Way], metres: Double) {
        self.pistes = pistes
        self.lifts = lifts
        self.metres = metres
    }

    /// Around the whole route.
    public init?(around route: RouteDrawing, from pack: PMTiles) throws {
        let (southWest, northEast) = route.corners
        guard let box = TerrainBox(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon) else { return nil }
        func ways(_ layer: String) throws -> [Way] {
            // Coarser than 11, a line is too rough to tell two pistes apart.
            try VectorTile.features(layer, in: box, of: pack, zooms: 11...14).map {
                Way(name: $0.name, difficulty: $0.tags["difficulty"]?.text.flatMap(SkiDifficulty.init), lines: $0.lines)
            }
        }
        self.init(pistes: try ways("pistes"), lifts: try ways("lifts"), metres: box.metres)
    }
}

public enum SkiNames {
    /// A piste is drawn as its middle and can be this wide to each side; a lift
    /// is a straight line, so only the GPS is off.
    static let nearRunM = 40.0, nearLiftM = 30.0
    /// Closer together than this, the GPS cannot say which of two it was.
    static let apartM = 12.0
    /// Away from the marked runs: more than the half of a very wide piste.
    static let offM = 60.0
    /// Of two lifts side by side, one must fit this many times as well.
    static let clearly = 3
    static let everyM = 10.0

    /// By the leg's index. A leg with nothing to say is not in it.
    public static func places(_ route: RouteDrawing, on map: SkiMap) -> [Int: SkiPlace] {
        let pistes = Ground(map.pistes, near: nearRunM, reach: offM, metres: map.metres)
        let lifts = Ground(map.lifts, near: nearLiftM, reach: nearLiftM, metres: map.metres)
        var out: [Int: SkiPlace] = [:]
        for leg in route.legs {
            let lines = leg.lines.map { $0.map { p -> SIMD2<Double> in
                let at = route.place(p)
                return SIMD2(Mercator.x(at.lon), Mercator.y(at.lat))
            } }
            // A map with no piste here at all cannot say that this was off them.
            switch leg.kind {
            case .run: out[leg.id] = pistes.mostly(lines, clearly: 1, off: !map.pistes.isEmpty)
            case .lift: out[leg.id] = lifts.mostly(lines, clearly: clearly, off: false)
            case .climb: break // up beside a piste is not on it, and nobody rode the lift
            }
        }
        return out
    }

    /// The ways cut into cells, so a point is only held against those near it.
    private struct Ground {
        struct Cell: Hashable { var x: Int, y: Int }
        struct Piece { var a: SIMD2<Double>, b: SIMD2<Double>, way: Int }

        let ways: [SkiMap.Way]
        let near: Double
        /// As far as a way is looked for at all.
        let reach: Double
        let apart: Double
        let step: Double
        private let side: Double
        private var cells: [Cell: [Piece]] = [:]

        init(_ ways: [SkiMap.Way], near: Double, reach: Double, metres: Double) {
            self.ways = ways
            self.near = near / metres
            self.reach = reach / metres
            apart = apartM / metres
            step = everyM / metres
            // A little over `reach`, so the cells around a point hold all within it.
            side = self.reach * 1.3
            for (i, way) in ways.enumerated() {
                for line in way.lines {
                    for (a, b) in zip(line, line.dropFirst()) {
                        let parts = max(1, Int((hypot(b.x - a.x, b.y - a.y) / (self.reach / 2)).rounded(.up)))
                        for cell in Set((0...parts).map { cell(a + (b - a) * (Double($0) / Double(parts))) }) {
                            cells[cell, default: []].append(Piece(a: a, b: b, way: i))
                        }
                    }
                }
            }
        }

        private func cell(_ p: SIMD2<Double>) -> Cell { Cell(x: Int((p.x / side).rounded(.down)), y: Int((p.y / side).rounded(.down))) }

        /// The nearest way of each name around a point. Those with no name are
        /// one: whichever it was, there is nothing to call it.
        private func around(_ p: SIMD2<Double>) -> [String: (way: Int, off: Double)] {
            let c = cell(p)
            var out: [String: (way: Int, off: Double)] = [:]
            for dx in -1...1 {
                for dy in -1...1 {
                    for piece in cells[Cell(x: c.x + dx, y: c.y + dy)] ?? [] {
                        let d = piece.b - piece.a, long = d.x * d.x + d.y * d.y
                        let f = long > 0 ? min(1, max(0, ((p.x - piece.a.x) * d.x + (p.y - piece.a.y) * d.y) / long)) : 0
                        let at = piece.a + d * f, off = hypot(at.x - p.x, at.y - p.y)
                        let name = ways[piece.way].name ?? ""
                        if off <= reach, off < out[name]?.off ?? .infinity { out[name] = (piece.way, off) }
                    }
                }
            }
            return out
        }

        /// The way at least half of the lines clearly lie on, and `clearly`
        /// times as much of them as on any other.
        func mostly(_ lines: [[SIMD2<Double>]], clearly: Int, off: Bool) -> SkiPlace? {
            var points = 0, away = 0, votes: [String: [Int]] = [:]
            for line in lines {
                for (a, b) in zip(line, line.dropFirst()) {
                    let n = max(1, Int((hypot(b.x - a.x, b.y - a.y) / step).rounded()))
                    for i in 0..<n {
                        points += 1
                        let found = around(a + (b - a) * (Double(i) / Double(n))).sorted { $0.value.off < $1.value.off }
                        guard let first = found.first else {
                            away += 1
                            continue
                        }
                        guard first.value.off <= near, found.count == 1 || found[1].value.off - first.value.off >= apart else { continue }
                        votes[first.key, default: []].append(first.value.way)
                    }
                }
            }
            if off, away * 2 > points { return SkiPlace(name: nil, difficulty: nil, isOffMarked: true) }
            let ranked = votes.sorted { $0.value.count > $1.value.count }
            guard let (name, on) = ranked.first, on.count * 2 >= points,
                  ranked.count == 1 || on.count >= ranked[1].value.count * clearly else { return nil }
            // One name can be easy at the top and harder below: what most of the leg was.
            let marks = Dictionary(grouping: on.compactMap { ways[$0].difficulty }, by: \.self)
            let most = marks.max { $0.value.count < $1.value.count }
            let difficulty = most.flatMap { $0.value.count * 2 >= on.count ? $0.key : nil }
            guard !name.isEmpty || difficulty != nil else { return nil }
            return SkiPlace(name: name.isEmpty ? nil : name, difficulty: difficulty)
        }
    }
}
