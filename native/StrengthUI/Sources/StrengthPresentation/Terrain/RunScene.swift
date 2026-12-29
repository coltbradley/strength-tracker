// Everything the 3D view and the film of a run hand to the graphics chip, made
// from the region's own files on this phone (ST-177, ST-179).

import Foundation

extension TerrainGrid {
    /// Surveys disagree on the sea's height by a metre or two, which draws as
    /// steps in the water. A deep basin on land is left as it is.
    var withLevelSea: TerrainGrid { TerrainGrid(box: box, heights: heights.map { $0 > -3 && $0 < 0 ? 0 : $0 }) }
}

/// The ground of one run. It is read once and stays while the look changes.
public struct RunScene: Sendable {
    public enum Failure: Error { case noBox, noGround }

    public let model: TerrainModel
    public private(set) var cover: LandCover
    /// The trails the run followed, longest first.
    let followed: [String]
    /// The place its ground chooses.
    public let automatic: Setting
    private let isSnowy: Bool
    /// Whose data it is made of, for the credit on its pictures.
    public let sources: [MapSource]

    public init(_ route: RouteDrawing, folder: URL, decode: @escaping (Data) throws -> TilePixels) throws {
        let (southWest, northEast) = route.corners
        guard let box = TerrainBox(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon) else { throw Failure.noBox }
        func pack(_ name: String) throws -> PMTiles? {
            let file = folder.appendingPathComponent("\(name).pmtiles")
            return FileManager.default.fileExists(atPath: file.path) ? try PMTiles(file: file) : nil
        }
        guard let terrain = try pack("terrain") else { throw Failure.noGround }
        let grid = try TerrainGrid.load(box, from: terrain, decode: decode).withLevelSea, streets = try pack("streets"), trails = try pack("trails")
        let peaks = try streets.map { try Peak.inside(box, streets: $0) } ?? []
        guard let model = TerrainModel(route: route, grid: grid, peaks: peaks, bridges: (try? streets.map { try Bridge.known(box, streets: $0) }) ?? []) else { throw Failure.noGround }
        self.model = model
        // Older regions have no ground file, and one that cannot be read is no
        // reason to show nothing: the streets' own areas are there either way.
        let ground = try? pack("ground").map { try GroundPack($0, decode: decode) }
        isSnowy = !route.legs.isEmpty
        // The pistes of a region that has them; without the file it is snow and woods.
        let ski = isSnowy ? try? pack("ski") : nil
        let cover = try (try? LandCover(model: model, streets: streets, trails: trails, ground: ground, ski: ski)) ?? LandCover(model: model, streets: streets, trails: trails)
        self.cover = cover
        var found = cover.ground.map { PlaceNearby($0, model).setting } ?? Setting()
        found.isSnowy = isSnowy
        automatic = found
        sources = MapSource.ground + (cover.ground == nil ? [] : [.worldCover, .ecoregions])
        followed = try trails.map { try FollowedTrail.along(route, in: box, trails: $0).map(\.name) } ?? []
    }

    /// Whether anyone built here, as far as it is drawn.
    public var hasCity: Bool { !cover.city.isEmpty || !isPlain && (!model.landmarks.isEmpty || !model.decks.isEmpty) }
    private var isPlain = false

    /// With streets and buildings turned off it is the ground alone.
    public func dressed(for off: Set<MapPart>) -> RunScene {
        guard off.contains(.buildings), hasCity else { return self }
        var out = self
        out.cover = cover.withoutCity
        out.isPlain = true
        return out
    }

    /// `chosen` is a place someone picked for this run. It changes light, plants
    /// and colours; what lies on the ground stays what the map says.
    public func setting(_ chosen: Place?) -> Setting {
        chosen.map { Setting($0, isPale: $0 == automatic.place && automatic.isPale, isSnowy: isSnowy) } ?? automatic
    }

    /// A look on this ground: in its place's colours, or in those of one that was chosen.
    public func light(_ look: MapLook, dark: Bool, _ chosen: Place? = nil) -> SceneLook {
        SceneLook.of(look, dark: dark, setting(chosen)).lit(for: model)
    }

    /// Changes when the pictures of this run would: put into a film's mark, so
    /// that pieces of two different films are never joined.
    public static func content(_ route: RouteDrawing, map: String) -> [String] {
        let card = route.card
        return [card?.title ?? "", card?.day ?? "", (card?.figures ?? []).map { "\($0.kind.rawValue) \($0.total)" }.joined(separator: " "), "\(route.lines.map(\.count))", map]
    }
}

/// What lies on that ground in one look, as numbers for the graphics chip.
public struct SceneDressing: Sendable {
    /// Plants and stones of every shape together, in the view a finger turns and
    /// in a film.
    public static let livePlants = 12_000, filmPlants = 30_000

    public let look: SceneLook
    public let line: SceneLine
    public let names: [PaintedName]
    /// What stands on the ground (`SceneGround.plants`).
    public let plants: [Float]
    let water: Mask
    /// The corners each is drawn with: a wood of conifers alone needs fewer.
    public var plantCorners: Int { stride(from: 7, to: plants.count, by: 8).contains { plants[$0] >= 1 } ? 54 : 36 }
    let model: TerrainModel
    /// The run's line, only as fine as names need it.
    let route: [SIMD3<Float>]
    public let trails: (corners: [Float], triangles: [UInt32])
    /// The lifts, landmarks and bridges, as solid things (`SceneLift`, `SceneLandmarks`).
    public let solids: (corners: [Float], triangles: [UInt32])

    /// Streets as strips and buildings as blocks (`SceneCity`).
    public let streets: (corners: [Float], triangles: [UInt32])
    public let blocks: (corners: [Float], triangles: [UInt32])

    /// `off` are the parts of the map someone turned off. `hidesFollowed`
    /// leaves out trails under a run that is all drawn.
    public init(_ scene: RunScene, look: SceneLook, line: SceneLine, off: Set<MapPart>, plants most: Int, hidesFollowed: Bool, advance: (WordItem) -> Float) {
        let scene = scene.dressed(for: off)
        self.look = look
        self.line = line
        model = scene.model
        water = scene.cover.water
        route = SceneDressing.thin(line)
        let paths = !off.contains(.trails), tracks = !off.contains(.tracks)
        names = off.contains(.names) ? [] : PaintedName.choose(scene.cover, scene.model, followed: scene.followed, line: line, paths: paths, tracks: tracks, advance: advance)
        trails = SceneStrip.trails(scene.cover, paths: paths, tracks: tracks, without: hidesFollowed ? route : [])
        var solids: (corners: [Float], triangles: [UInt32]) = off.contains(.ski) ? ([], []) : SceneLift.build(scene.cover.lifts, scene.model)
        let known = SceneLandmarks.build(scene.model, look, all: !off.contains(.buildings)), first = UInt32(solids.corners.count / 9)
        solids.corners += known.corners
        solids.triangles += known.triangles.map { $0 + first }
        self.solids = solids
        streets = SceneCity.streets(scene.cover.city, scene.model)
        blocks = SceneCity.blocks(scene.cover.city, scene.model, line: line)
        let all = SceneGround.plants(scene.model, scene.cover, look, clear: SceneClearing(scene.cover, line: line, names: names, around: off.contains(.buildings) ? nil : scene.model), most: most)
        plants = switch look.style {
        case .paint: ScenePaint.beside(all, line)
        case .summer: ScenePaint.beside(SceneGrove.grown(all, scene.model, scene.cover, look), line, few: 0)
        case .paper: Self.few(all)
        default: all
        }
    }

    /// On paper three in ten stand for all of them: the sheets are the picture,
    /// and a wood is dark by itself.
    static func few(_ plants: [Float]) -> [Float] {
        (0..<plants.count / 8).filter { $0 * 7 % 10 < 3 }.flatMap { plants[$0 * 8..<$0 * 8 + 8] }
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
