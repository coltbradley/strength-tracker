// Fetches and makes the map of one area: the folder it leaves is a map region
// like any other (`MapPacks`), so the flat map, the 3D view and the films need
// not know where it came from.

import Foundation

public struct AreaMaker: Sendable {
    public enum Failure: Error, Equatable {
        /// The map's servers did not have what they list.
        case unavailable
        case noGround
    }

    static let builds = URL(string: "https://build-metadata.protomaps.dev/builds.json")!
    static let streets = URL(string: "https://build.protomaps.com/")!
    static let terrain = URL(string: "https://download.mapterhorn.com/planet.pmtiles")!
    static let fine = URL(string: "https://download.mapterhorn.com/")!
    static let streetsZoom = 14, closestZoom = 15, terrainZoom = 12, fineZoom = 13, fineFileZoom = 6

    /// The streets one zoom closer than the map draws, which hold every trail:
    /// kept so that a map made beside this one need not ask for them again.
    static let near = "closest.pmtiles"

    let fetch: MapFetch
    let decode: @Sendable (Data) throws -> TilePixels
    /// Folders of maps already here. What they hold of the area is not asked for again.
    let here: [URL]

    public init(fetch: @escaping MapFetch, here: [URL] = [], decode: @escaping @Sendable (Data) throws -> TilePixels) {
        (self.fetch, self.here, self.decode) = (fetch, here, decode)
    }

    /// The tiles that the maps here have. One that cannot be read is no reason
    /// for no map: its tiles are asked for.
    private func held(_ spots: [TileSpot], in files: [String], zipped: Bool? = nil) -> [TileSpot: Data] {
        var out: [TileSpot: Data] = [:]
        for folder in here {
            for name in files {
                guard let pack = try? PMTiles(file: folder.appendingPathComponent(name)), zipped == nil || pack.zippedTiles == zipped else { continue }
                for s in spots where out[s] == nil { out[s] = try? pack.stored(z: s.z, x: s.x, y: s.y) }
            }
        }
        return out
    }

    /// Writes the area's files into `folder`, which must be new, and names the
    /// place. `skis` asks for the lifts and pistes too.
    public func make(_ area: MapArea, in folder: URL, skis: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> String? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let drop = area.drop, share = Share(progress)
        async let ground = heights(area, drop, in: folder) { share.set(0, $0) }
        async let roads = roads(area, drop, in: folder) { share.set(1, $0) }
        async let ski: Void = skis ? pistes(area, in: folder) : ()
        let (heights, closest) = try await (ground, roads)
        let detail = Self.streetsZoom - drop, file = try PMTiles(file: folder.appendingPathComponent("streets.pmtiles"))
        try Task.checkCancellation()
        let rock = try AreaContours.rock(area, file, zoom: min(12, detail))
        try AreaContours.archive(heights, rock: rock, detail: detail).write(to: folder.appendingPathComponent("contours.pmtiles"))
        try Task.checkCancellation()
        try AreaTrails.archive(area, closest: closest, detail: detail).write(to: folder.appendingPathComponent("trails.pmtiles"))
        _ = try? await ski
        progress(1)
        return try Self.name(area, file, zoom: min(12, detail))
    }

    /// The lifts and pistes alone, for a map made for a run. `ski-none` says that
    /// there are none, which is not the same as a server that did not answer.
    public func pistes(_ area: MapArea, in folder: URL) async throws {
        let ask = AreaSki.questions(area)
        for (i, url) in (ask + ask).enumerated() {
            if i == ask.count { try await Task.sleep(for: .seconds(AreaSki.pause)) }
            guard let data = try? await fetch(url, nil), let answer = try? JSONDecoder().decode(AreaSki.Answer.self, from: data), answer.remark == nil else {
                try Task.checkCancellation()
                continue
            }
            if let ski = try AreaSki.archive(area, answer, detail: Self.streetsZoom - area.drop) {
                try ski.write(to: folder.appendingPathComponent(SkiMap.file), options: .atomic)
            } else {
                try Data().write(to: folder.appendingPathComponent(Self.noSki))
            }
            return
        }
        throw Failure.unavailable
    }

    public static let noSki = "ski-none"

    private final class Share: @unchecked Sendable {
        private let lock = NSLock()
        private var parts = [0.0, 0.0]
        private let tell: @Sendable (Double) -> Void
        init(_ tell: @escaping @Sendable (Double) -> Void) { self.tell = tell }
        // The last tenth is the work on the phone.
        func set(_ i: Int, _ v: Double) {
            tell(lock.withLock {
                parts[i] = max(parts[i], v)
                return (parts[0] + parts[1]) / 2 * 0.9
            })
        }
    }

    // MARK: heights

    private func heights(_ area: MapArea, _ drop: Int, in folder: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> AreaHeights {
        let zoom = Self.terrainZoom - drop, spots = (0...zoom).flatMap(area.tiles)
        var tiles = held(spots, in: ["terrain.pmtiles"])
        let missing = spots.filter { tiles[$0] == nil }
        if !missing.isEmpty {
            tiles.merge(try await RemoteTiles(Self.terrain, fetch: fetch).tiles(missing) { progress($0 * 0.5) }) { $1 }
        }
        var used = zoom
        // Twice as fine where a country has measured it, and only where that is
        // the whole area: half of it would leave holes at the closest zoom.
        if drop == 0, let fine = try await finest(area) {
            tiles.merge(fine) { $1 }
            used = Self.fineZoom
        }
        progress(1)
        guard !tiles.isEmpty else { throw Failure.noGround }
        try PMTiles.archive(tiles, .webp, zipped: false, bbox: area.bbox).write(to: folder.appendingPathComponent("terrain.pmtiles"))
        var out = AreaHeights(area, zoom: used)
        for spot in area.tiles(used) {
            if let data = tiles[spot] { try out.put(try decode(data), at: spot) }
        }
        return out
    }

    private func finest(_ area: MapArea) async throws -> [TileSpot: Data]? {
        let wanted = area.tiles(Self.fineZoom), shift = Self.fineZoom - Self.fineFileZoom
        var out = held(wanted, in: ["terrain.pmtiles"])
        for (file, spots) in Dictionary(grouping: wanted.filter { out[$0] == nil }, by: { TileSpot(z: Self.fineFileZoom, x: $0.x >> shift, y: $0.y >> shift) }) {
            // Most of the world has no such file.
            guard let pack = try? await RemoteTiles(Self.fine.appendingPathComponent("\(file.z)-\(file.x)-\(file.y).pmtiles"), fetch: fetch) else {
                try Task.checkCancellation()
                return nil
            }
            out.merge(try await pack.tiles(spots)) { $1 }
        }
        return out.count == wanted.count ? out : nil
    }

    // MARK: streets

    private struct Build: Decodable { var key: String }

    /// The newest build of the world's streets. Each is kept for about a week.
    private func newest() async throws -> RemoteTiles {
        let builds = try JSONDecoder().decode([Build].self, from: try await fetch(Self.builds, nil))
        for key in builds.map(\.key).filter({ $0.range(of: #"^\d{8}\.pmtiles$"#, options: .regularExpression) != nil }).sorted().suffix(3).reversed() {
            if let pack = try? await RemoteTiles(Self.streets.appendingPathComponent(key), fetch: fetch) { return pack }
            try Task.checkCancellation()
        }
        throw Failure.unavailable
    }

    /// Writes the streets, and gives their closest tiles, unpacked, which alone hold every trail.
    private func roads(_ area: MapArea, _ drop: Int, in folder: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> [TileSpot: Data] {
        let pack = try await newest(), last = Self.closestZoom - drop
        let spots = (0...last).flatMap(area.tiles)
        var tiles = held(spots, in: ["streets.pmtiles", Self.near], zipped: pack.isZipped)
        let lent = tiles.isEmpty ? [] : here
        tiles.merge(try await pack.tiles(spots.filter { tiles[$0] == nil }, progress: progress)) { $1 }
        guard !tiles.isEmpty else { throw Failure.unavailable }
        var closest: [TileSpot: Data] = [:]
        try PMTiles.archive(tiles.filter { $0.key.z == last }, .vector, zipped: pack.isZipped, bbox: area.bbox)
            .write(to: folder.appendingPathComponent(Self.near))
        for (spot, data) in tiles where spot.z == last {
            closest[spot] = pack.isZipped ? Data(try Inflate.gunzip(data)) : data
            tiles[spot] = nil
        }
        try PMTiles.archive(tiles, .vector, zipped: pack.isZipped, bbox: area.bbox,
                            layers: ["boundaries", "buildings", "earth", "landcover", "landuse", "places", "pois", "roads", "water"])
            .write(to: folder.appendingPathComponent("streets.pmtiles"))
        // As old as the oldest it took from, or a piece could be handed on for ever.
        let oldest = lent.compactMap { try? $0.appendingPathComponent("streets.pmtiles").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.min()
        if let oldest { try? FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: folder.appendingPathComponent("streets.pmtiles").path) }
        return closest
    }

    /// The largest place in or beside the area, the nearest of equals.
    static func name(_ area: MapArea, _ streets: PMTiles, zoom: Int) throws -> String? {
        let f = area.frame, middle = SIMD2(f.west + f.width / 2, f.north + f.height / 2)
        var best: (rank: Double, far: Double, name: String)?
        for spot in area.tiles(zoom) {
            guard let tile = try streets.tile(z: spot.z, x: spot.x, y: spot.y) else { continue }
            for p in try VectorTile.read(tile, "places", z: spot.z, x: spot.x, y: spot.y) where p.tags["kind"]?.text == "locality" {
                guard let name = p.name, let at = p.lines.first?.first else { continue }
                let d = at - middle, new = (rank: p.tags["population_rank"]?.number ?? 0, far: (d * d).sum(), name: name)
                if best.map({ new.rank > $0.rank || new.rank == $0.rank && new.far < $0.far }) ?? true { best = new }
            }
        }
        return best?.name
    }
}
