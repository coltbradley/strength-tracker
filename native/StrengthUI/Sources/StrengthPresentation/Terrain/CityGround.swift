// What people built on the ground around a run: streets, buildings and how
// close together they stand, from the region's own street tiles on this phone.
// How built-up it is is said place by place, so one run may cross a town, a
// park and a hill and each looks like itself.

import Foundation

struct CityGround: Sendable {
    struct Street: Sendable {
        /// Metres from side to side as it is drawn.
        var wide: Float
        /// East and south on the model.
        var line: [SIMD2<Float>]
        /// For each point: 1 between houses, less in a park, 0 where the town ends.
        var strength: [Float]
    }

    struct Building: Sendable {
        /// Its outline, without the last corner repeated.
        var ring: [SIMD2<Float>]
        var metres: Float
        /// Away from any town: it is drawn no smaller than can be seen.
        var isLone = false
    }

    var streets: [Street] = []
    var buildings: [Building] = []
    /// How built-up each place is, 255 between houses that stand side by side.
    var built: Mask
    /// The same, felt a few hundred metres further: a park in a town is near it.
    var near: Mask
    /// Lawns of the parks in a town.
    var lawn: Mask

    /// Where a tree may not stand so that a house in the woods is seen.
    var lone: [SIMD2<Float>] { buildings.lazy.filter(\.isLone).map { Self.middle($0.ring) } }
    static let clearing: Float = 0.045

    /// Whether houses stand side by side anywhere, with streets between them.
    var isTown: Bool { !streets.isEmpty }
    var isEmpty: Bool { buildings.isEmpty && streets.isEmpty }

    /// Nothing built: the ground as it is without people.
    init(_ columns: Int, _ rows: Int) {
        built = Mask(columns, rows)
        near = built
        lawn = built
    }

    /// Further than this from any place with houses it is country, with its
    /// roads left out as before.
    static let nearM: Float = 160
    /// Of the ground around, how much is under roofs before it counts at all,
    /// and where it counts fully. A farm or a trailhead is under the first.
    static let sparse: Float = 0.10, dense: Float = 0.30

    init(model: TerrainModel, streets pack: PMTiles, columns: Int, rows: Int, isSnowy: Bool = false, stations: [SIMD2<Float>] = []) throws {
        self.init(columns, rows)
        let reach = SIMD2(model.reach.x, model.reach.z), pixelM = 2 * reach.x / Float(columns) / model.unitsPerMetre
        let still = Mask(columns, rows)
        func pixels(_ ring: [SIMD2<Float>]) -> [SIMD2<Float>] { ring.map { LandCover.pixel($0, reach, still) } }

        func buildings(_ found: [VectorTile.Feature]) -> [Building] {
            found.filter { $0.isArea && $0.tags["kind"]?.text == "building" }.flatMap { f in
                f.lines.compactMap { line in
                    // Tiles overlap a little; cut at their edge, no wall is there twice.
                    let ring = Self.cut(line, f).map { model.spot($0.x, $0.y) }
                    guard ring.count > 2, !LandCover.isHole(ring) else { return nil }
                    return Building(ring: ring, metres: min(400, max(4, Float(f.tags["height"]?.number ?? 8))))
                }
            }
        }
        // Closer tiles than these have no more in them; further ones have no houses.
        let finest = VectorTile.zoom(in: model.box, of: pack, zooms: 13...14)
        var roofs = still, all = buildings(try VectorTile.features("buildings", in: model.box, of: pack, zooms: 13...14))
        // On a long run only the closest tiles have a hut in them, and only
        // those the run goes through are read.
        let huts = finest == 14 || pack.maxZoom < 14 ? [] : buildings(try VectorTile.features("buildings", along: model.line.map { $0.map { SIMD2($0.x, $0.z) } }, in: model, of: pack, zoom: 14))
        for b in all { roofs.fill([pixels(b.ring)], 255) }
        let dense = roofs.softened(max(1, Int(35 / pixelM)))
        for i in dense.values.indices {
            let share = (Float(dense.values[i]) / 255 - Self.sparse) / (Self.dense - Self.sparse)
            built.values[i] = UInt8(255 * min(1, max(0, share)))
        }
        near = built.softened(max(1, Int(Self.nearM / pixelM)))
        func at(_ p: SIMD2<Float>) -> Int {
            let q = LandCover.pixel(p, reach, still)
            return min(rows - 1, max(0, Int(q.y))) * columns + min(columns - 1, max(0, Int(q.x)))
        }
        /// What is a landmark or a lift's house is not drawn again as a block.
        func isElse(_ p: SIMD2<Float>) -> Bool {
            model.landmarks.contains { flatLength(SIMD2($0.at.x, $0.at.z) - p) < $0.landmark.clears * model.unitsPerMetre }
                || stations.contains { flatLength($0 - p) < 0.07 }
        }
        /// At the block's rim the ground goes into cloud, and a house by itself would hang in it.
        func isInside(_ p: SIMD2<Float>) -> Bool { abs(p.x) < model.reach.x * 0.86 && abs(p.y) < model.reach.z * 0.86 }
        func isNear(_ b: Building) -> Bool { near.values[at(Self.middle(b.ring))] > 40 }
        self.buildings = all.filter { isNear($0) && !isElse(Self.middle($0.ring)) } + Self.apart((all + huts).filter { !isNear($0) && isInside(Self.middle($0.ring)) && !isElse(Self.middle($0.ring)) })
        if isSnowy || !near.values.contains(where: { $0 > 40 }) {
            // No street, lawn or paving; and among the hills none was before.
            (built, near) = (still, still)
            return
        }

        for f in try VectorTile.features("landuse", in: model.box, of: pack, zooms: 0...14) where f.isArea {
            guard let kind = f.tags["kind"]?.text, Self.lawns.contains(kind) else { continue }
            let rings = f.lines.map { $0.map { model.spot($0.x, $0.y) } }, all = rings.joined()
            // A park with houses around it is watered; open hills beside a town are not.
            guard all.reduce(0, { $0 + (near.values[at($1)] > 24 ? 1 : 0) }) * 2 > all.count else { continue }
            lawn.fill(rings.map(pixels), 255)
        }
        lawn = lawn.softened(1)

        for f in try VectorTile.features("roads", in: model.box, of: pack, zooms: 12...14) where !f.isArea {
            guard f.tags["is_tunnel"] == nil, let wide = Self.width(f.tags["kind"]?.text, f.tags["kind_detail"]?.text) else { continue }
            for line in f.lines.flatMap({ $0.count > 1 ? model.clear($0.map { model.spot($0.x, $0.y) }) : [] }) {
                // In the country a road is not drawn, as it never was.
                var part: [SIMD2<Float>] = [], strength: [Float] = []
                func end() {
                    if part.count > 1 { streets.append(Street(wide: wide, line: part, strength: strength)) }
                    (part, strength) = ([], [])
                }
                for p in SceneStrip.spaced(line, 0.06) {
                    let i = at(p)
                    guard near.values[i] > 24 else {
                        end()
                        continue
                    }
                    part.append(p)
                    strength.append(min(1, Float(near.values[i] - 24) / 70) * (0.45 + 0.55 * min(1, Float(built.values[i]) / 128)))
                }
                end()
            }
        }
    }

    /// Houses in the country, each large enough to be seen: of a farm's many
    /// sheds the largest few stand for all of them.
    static func apart(_ all: [Building]) -> [Building] {
        let least: Float = 0.030, room: Float = 0.055
        var taken: [SIMD2<Int32>: [SIMD2<Float>]] = [:], out: [Building] = []
        for b in all.map({ ($0, abs(SceneCity.size($0.ring))) }).sorted(by: { $0.1 > $1.1 }) {
            let p = middle(b.0.ring), k = SIMD2(Int32((p.x / room).rounded(.down)), Int32((p.y / room).rounded(.down)))
            let side = b.1.squareRoot(), larger = side < least ? min(6, least / max(side, 1e-6)) : 1
            var isFree = true
            for x in Int32(-1)...1 { for y in Int32(-1)...1 where taken[SIMD2(k.x &+ x, k.y &+ y)]?.contains(where: { flatLength($0 - p) < room }) == true { isFree = false } }
            guard isFree else { continue }
            taken[k, default: []].append(p)
            out.append(Building(ring: b.0.ring.map { p + ($0 - p) * larger }, metres: b.0.metres, isLone: true))
        }
        return out
    }

    private static let lawns: Set = ["park", "garden", "grass", "golf_course", "pitch", "playground", "recreation_ground", "cemetery", "meadow", "village_green"]

    /// Nil for what is no street: paths have their own lines, and rails and
    /// ferries would only be more of them.
    static func width(_ kind: String?, _ detail: String?) -> Float? {
        switch kind {
        case "highway": 30
        case "major_road": ["trunk", "primary", "secondary"].contains(detail) ? 25 : detail?.hasSuffix("_link") == true ? 12 : 20
        case "minor_road": detail == "service" ? nil : 13
        default: nil
        }
    }

    static func middle(_ ring: [SIMD2<Float>]) -> SIMD2<Float> { ring.reduce(SIMD2(0, 0), +) / Float(max(1, ring.count)) }

    /// The part of an area that lies in its own tile.
    static func cut(_ ring: [SIMD2<Double>], _ f: VectorTile.Feature) -> [SIMD2<Double>] {
        var out = ring
        if out.count > 1, out[0] == out[out.count - 1] { out.removeLast() }
        let edges: [(Int, Double, Bool)] = [(0, f.west, true), (0, f.west + f.side, false), (1, f.north, true), (1, f.north + f.side, false)]
        for (axis, edge, over) in edges {
            func inside(_ p: SIMD2<Double>) -> Bool { over ? p[axis] >= edge : p[axis] <= edge }
            guard !out.allSatisfy(inside) else { continue }
            var kept: [SIMD2<Double>] = []
            for (i, b) in out.enumerated() {
                let a = out[(i + out.count - 1) % out.count]
                if inside(a) != inside(b) { kept.append(a + (b - a) * ((edge - a[axis]) / (b[axis] - a[axis]))) }
                if inside(b) { kept.append(b) }
            }
            out = kept
            guard out.count > 2 else { return [] }
        }
        return out
    }
}
