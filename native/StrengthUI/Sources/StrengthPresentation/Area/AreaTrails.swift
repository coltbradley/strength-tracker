// The trails of an area, joined again from the closest street tiles, with where
// they meet and how far it is between: `trails` and `network` of
// scripts/map-pack/build.mjs, on the phone.

import Foundation

enum AreaTrails {
    /// What a runner looks for on a trail map: the other places are shops and trees.
    static let places: Set<String> = ["drinking_water", "spring", "toilets", "trailhead", "ranger_station", "viewpoint", "camp_site", "parking"]
    /// Metres. A shorter piece between two meetings needs no number.
    static let shortest = 400.0

    private struct Sort: Hashable {
        var name: String?
        var kind: String
        var isClosed: Bool
        var tags: [String: VectorTiles.Tag] {
            var out: [String: VectorTiles.Tag] = ["kind": .text(kind), "closed": .number(isClosed ? 1 : 0)]
            if let name { out["name"] = .text(name) }
            return out
        }
    }

    /// `closest` are street tiles of one zoom, unpacked.
    static func archive(_ area: MapArea, closest: [TileSpot: Data], detail: Int) throws -> Data {
        var tiles = VectorTiles(area), found: [Sort: [[SIMD2<Double>]]] = [:]
        // Whole metres of the projection, so the same corner is the same in two tiles.
        func snapped(_ p: SIMD2<Double>) -> SIMD2<Double> { (p * Mercator.around).rounded(.toNearestOrAwayFromZero) }
        for (spot, tile) in closest.sorted(by: { $0.key.id < $1.key.id }) {
            let low = SIMD2(spot.west, spot.north), high = low + spot.side
            for f in try VectorTile.read(tile, "roads", z: spot.z, x: spot.x, y: spot.y) where !f.isArea && f.tags["kind"]?.text == "path" {
                let detail = f.tags["kind_detail"]?.text ?? "", name = (f.tags["name:en"]?.text ?? f.tags["name"]?.text).flatMap { $0.isEmpty ? nil : $0 }
                let kind: String
                switch detail {
                case "path", "bridleway": kind = "trail"
                case "track": kind = "track"
                case "footway", "steps", "cycleway", "pedestrian":
                    guard name != nil else { continue }
                    kind = "foot"
                default: continue
                }
                let sort = Sort(name: name, kind: kind, isClosed: ["no", "private", "customers"].contains(f.tags["access"]?.text ?? ""))
                // Each tile cut to itself, so nothing comes twice.
                for line in f.lines.flatMap({ Polyline.clipped($0, from: low, to: high) }) {
                    var out: [SIMD2<Double>] = []
                    for p in line.map(snapped) where out.last != p { out.append(p) }
                    if out.count > 1 { found[sort, default: []].append(out) }
                }
            }
            for f in try VectorTile.read(tile, "pois", z: spot.z, x: spot.x, y: spot.y) {
                guard let kind = f.tags["kind"]?.text, places.contains(kind), let at = f.lines.first?.first, f.lines[0].count == 1, f.owns(at) else { continue }
                var tags: [String: VectorTiles.Tag] = ["kind": .text(kind)]
                if let name = f.name { tags["name"] = .text(name) }
                tiles.add("place", point: at, tags, zooms: 11...detail)
            }
        }
        func world(_ line: [SIMD2<Double>]) -> [SIMD2<Double>] { line.map { $0 / Mercator.around } }
        var open: [[SIMD2<Double>]] = []
        for (sort, lines) in found.sorted(by: { ($0.key.name ?? "", $0.key.kind, $0.key.isClosed ? 1 : 0) < ($1.key.name ?? "", $1.key.kind, $1.key.isClosed ? 1 : 0) }) {
            let joined = Network(lines).chains()
            for line in joined { tiles.add("trail", lines: [world(line)], sort.tags, zooms: 9...detail) }
            guard !sort.isClosed else { continue }
            if sort.kind != "foot" { open += joined }
            guard let name = sort.name, detail >= 12 else { continue }
            for line in joined {
                let calm = calm(line)
                if calm.count > 8 { tiles.add("trail_name", lines: [world(calm)], ["name": .text(name), "kind": .text(sort.kind)], zooms: 12...detail) }
            }
        }
        if detail >= 13 {
            let network = Network(open)
            for p in network.meetings { tiles.add("junction", point: p / Mercator.around, [:], zooms: 13...detail) }
            for line in network.chains() {
                let metres = length(line)
                guard metres >= shortest else { continue }
                tiles.add("leg", lines: [world(calm(line))], ["km": .text(String(format: "%.1f", metres / 1_000))], zooms: 13...detail)
            }
        }
        return try tiles.archive()
    }

    /// Metres on the ground: the projection's own are longer away from the equator.
    static func length(_ line: [SIMD2<Double>]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { sum, p in
            let d = p.1 - p.0
            return sum + (d * d).sum().squareRoot() * cos(Mercator.lat(p.1.y / Mercator.around) * .pi / 180)
        }
    }

    /// A trail winds too much to bend a name along, so its name gets a calmer
    /// line: each point the mean of about 200 m.
    static func calm(_ line: [SIMD2<Double>], step: Double = 25, reach: Int = 4) -> [SIMD2<Double>] {
        guard var at = line.first else { return [] }
        var even = [at], left = step
        for to in line.dropFirst() {
            var d = to - at, far = (d * d).sum().squareRoot()
            while far >= left {
                at += d * (left / far)
                even.append(at)
                left = step
                d = to - at
                far = (d * d).sum().squareRoot()
            }
            left -= far
            at = to
        }
        func once(_ p: [SIMD2<Double>]) -> [SIMD2<Double>] {
            p.indices.map { i in
                let w = min(reach, i, p.count - 1 - i)
                return p[(i - w)...(i + w)].reduce(.zero, +) / Double(2 * w + 1)
            }
        }
        return once(once(even))
    }

    /// Lines joined where they touch. Two loose ends within 3 m are one place:
    /// that is where a tile's edge cut them.
    struct Network {
        private var at: [SIMD2<Double>] = []
        private var next: [[Int]] = []

        init(_ lines: [[SIMD2<Double>]]) {
            var known: [SIMD2<Double>: Int] = [:]
            func node(_ p: SIMD2<Double>) -> Int {
                if let i = known[p] { return i }
                known[p] = at.count
                at.append(p)
                next.append([])
                return at.count - 1
            }
            func join(_ a: Int, _ b: Int) {
                guard a != b, !next[a].contains(b) else { return }
                next[a].append(b)
                next[b].append(a)
            }
            for line in lines {
                for (a, b) in zip(line, line.dropFirst()) { join(node(a), node(b)) }
            }
            for i in at.indices where next[i].count == 1 {
                near: for dx in -3...3 {
                    for dy in -3...3 {
                        if let other = known[at[i] + SIMD2(Double(dx), Double(dy))], other != i, !next[i].contains(other) {
                            join(i, other)
                            break near
                        }
                    }
                }
            }
        }

        var meetings: [SIMD2<Double>] { at.indices.filter { next[$0].count > 2 }.map { at[$0] } }

        /// From one meeting or end to the next, and then the loops that have neither.
        func chains() -> [[SIMD2<Double>]] {
            var out: [[SIMD2<Double>]] = [], walked: Set<SIMD2<Int>> = [], seen = [Bool](repeating: false, count: at.count)
            func walk(_ start: Int, _ first: Int) {
                guard !walked.contains(SIMD2(start, first)) else { return }
                var line = [at[start]], before = start, here = first
                seen[start] = true
                while true {
                    line.append(at[here])
                    seen[here] = true
                    guard next[here].count == 2, here != start else { break }
                    (before, here) = (here, next[here][0] == before ? next[here][1] : next[here][0])
                }
                walked.insert(SIMD2(here, before))
                walked.insert(SIMD2(start, first))
                out.append(line)
            }
            for i in at.indices where next[i].count != 2 { for n in next[i] { walk(i, n) } }
            for i in at.indices where next[i].count == 2 && !seen[i] { walk(i, next[i][0]) }
            return out
        }
    }
}
