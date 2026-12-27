// Everything the 3D view and the film of a run hand to the graphics chip, made
// from the region's own files on this phone (ST-177, ST-179).

import Foundation

/// The ground of one run. It is read once and stays while the look changes.
public struct RunScene: Sendable {
    public enum Failure: Error { case noBox, noGround }

    public let model: TerrainModel
    public let cover: LandCover
    /// The trails the run followed, longest first.
    let followed: [String]

    public init(_ route: RouteDrawing, folder: URL, decode: (Data) throws -> TilePixels) throws {
        let (southWest, northEast) = route.corners
        guard let box = TerrainBox(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon) else { throw Failure.noBox }
        func pack(_ name: String) throws -> PMTiles? {
            let file = folder.appendingPathComponent("\(name).pmtiles")
            return FileManager.default.fileExists(atPath: file.path) ? try PMTiles(file: file) : nil
        }
        guard let terrain = try pack("terrain") else { throw Failure.noGround }
        let grid = try TerrainGrid.load(box, from: terrain, decode: decode), streets = try pack("streets"), trails = try pack("trails")
        let peaks = try streets.map { try Peak.inside(box, streets: $0) } ?? []
        guard let model = TerrainModel(route: route, grid: grid, peaks: peaks) else { throw Failure.noGround }
        self.model = model
        cover = try LandCover(model: model, streets: streets, trails: trails)
        followed = try trails.map { try FollowedTrail.along(route, in: box, trails: $0).map(\.name) } ?? []
    }

    /// Changes when the pictures of this run would: put into a film's mark, so
    /// that pieces of two different films are never joined.
    public static func content(_ route: RouteDrawing, map: String) -> [String] {
        let card = route.card
        return [card?.title ?? "", card?.day ?? "", "\(card?.metres ?? -1)", "\(card?.climbed ?? -1)", "\(route.lines.map(\.count))", map]
    }
}

/// What lies on that ground in one look, as numbers for the graphics chip.
public struct SceneDressing: Sendable {
    /// Trees in the view a finger turns, and in a film.
    public static let liveTrees = 12_000, filmTrees = 30_000

    public let look: SceneLook
    public let line: SceneLine
    public let names: [PaintedName]
    public let trees: [Float]
    let model: TerrainModel
    /// The run's line, only as fine as names need it.
    let route: [SIMD3<Float>]
    public let trails: (corners: [Float], triangles: [UInt32])

    /// `off` are the parts of the map someone turned off. `hidesFollowed`
    /// leaves out trails under a run that is all drawn.
    public init(_ scene: RunScene, look: SceneLook, line: SceneLine, off: Set<MapPart>, trees most: Int, hidesFollowed: Bool, advance: (WordItem) -> Float) {
        self.look = look
        self.line = line
        model = scene.model
        route = SceneDressing.thin(line)
        let paths = !off.contains(.trails), tracks = !off.contains(.tracks)
        names = off.contains(.names) ? [] : PaintedName.choose(scene.cover, scene.model, followed: scene.followed, line: line, paths: paths, tracks: tracks, advance: advance)
        trails = SceneStrip.trails(scene.cover, paths: paths, tracks: tracks, without: hidesFollowed ? route : [])
        trees = SceneGround.trees(scene.model, scene.cover, look, clear: SceneClearing(scene.cover, line: line, names: names), most: most)
    }

    static func thin(_ line: SceneLine) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        for piece in line.pieces {
            for p in piece where out.isEmpty || TerrainModel.flat(p, out[out.count - 1]) > 0.05 { out.append(p) }
        }
        return out
    }

    /// The words of the painted names.
    public var letters: [WordItem] { names.flatMap { $0.text.map(PaintedName.letter) } }
}
