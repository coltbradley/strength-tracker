// What covers the ground around a run, and the colour of bare ground, from the
// region's ground file on this phone (scripts/map-pack/ground.mjs). A region
// may have none: OpenStreetMap's own areas then say it alone.

import Foundation

/// The kind of country a place lies in (RESOLVE Ecoregions 2017). It says which
/// plants may stand there, never whether any do.
public struct Ecoregion: Equatable, Sendable {
    public var name: String
    /// 1 to 14, as the source numbers them.
    public var biome: Int

    public init(name: String, biome: Int) {
        self.name = name
        self.biome = biome
    }

    /// Deserts and dry scrub.
    var isDry: Bool { biome == 13 }
    /// Wet winters and dry summers: oaks on golden grass.
    var hasDrySummers: Bool { biome == 12 || Self.dryCoast.contains(name) }
    /// The coast's own forests are counted with the conifers, and the valley
    /// between with the prairies.
    private static let dryCoast: Set = ["Northern California coastal forests", "California Central Valley grasslands"]
    /// The one country saguaros grow in.
    var hasSaguaro: Bool { name == "Sonoran desert" }
    /// Conifer woods, or land above and beyond the trees.
    var isHigh: Bool { [5, 6, 10, 11].contains(biome) }

    /// Of a wood's trees, how many are conifers.
    var conifers: Float {
        if isDry { return 0 }
        if hasDrySummers { return biome == 12 ? 0.12 : 0.72 }
        return isHigh ? 1 : 0.2
    }
}

/// The classes of ESA WorldCover that are told apart here; the numbers are its own.
enum CoverClass {
    static let trees: UInt8 = 10, scrub: UInt8 = 20, grass: UInt8 = 30, bare: UInt8 = 60, snow: UInt8 = 70, water: UInt8 = 80, mangrove: UInt8 = 95, moss: UInt8 = 100
}

/// Over the whole block, row by row from the north-west.
public struct GroundData: Sendable {
    public let columns: Int
    public let rows: Int
    /// `CoverClass`, 0 for not known.
    public var classes: [UInt8]
    /// A number in `names`, 0 for not known.
    public var regions: [UInt8]
    /// Red, green and blue of the bare ground nearby; black for not known.
    public var tint: [UInt8]
    public var names: [UInt8: Ecoregion]

    public init(columns: Int, rows: Int, classes: [UInt8], regions: [UInt8], tint: [UInt8], names: [UInt8: Ecoregion]) {
        precondition(classes.count == columns * rows && regions.count == classes.count && tint.count == classes.count * 3)
        self.columns = columns
        self.rows = rows
        self.classes = classes
        self.regions = regions
        self.tint = tint
        self.names = names
    }

    func region(_ i: Int) -> Ecoregion? { names[regions[i]] }
}

/// Wherever it comes from.
public protocol GroundSource {
    /// nil where it has nothing.
    func ground(_ box: TerrainBox, columns: Int, rows: Int) throws -> GroundData?
}

/// ground.pmtiles: two pictures of numbers, told apart by zoom.
public struct GroundPack: GroundSource {
    private struct About: Decodable {
        struct Ground: Decodable {
            struct Region: Decodable {
                var index: UInt8
                var name: String
                var biome: Int
            }

            var cover_zoom: Int
            var tint_zoom: Int
            var ecoregions: [Region]
        }

        var ground: Ground
    }

    private let file: PMTiles
    private let about: About.Ground
    private let decode: (Data) throws -> TilePixels

    /// `decode` turns the file's WebP into pixels, untouched by colour matching.
    public init(_ file: PMTiles, decode: @escaping (Data) throws -> TilePixels) throws {
        self.file = file
        self.decode = decode
        about = try JSONDecoder().decode(About.self, from: file.metadata()).ground
    }

    public func ground(_ box: TerrainBox, columns: Int, rows: Int) throws -> GroundData? {
        let count = columns * rows
        var classes = [UInt8](repeating: 0, count: count), regions = classes, tint = [UInt8](repeating: 0, count: count * 3)
        try read(about.cover_zoom, box, columns, rows) { i, p, at in
            classes[i] = p[at]
            regions[i] = p[at + 1]
        }
        guard classes.contains(where: { $0 > 0 }) else { return nil }
        try read(about.tint_zoom, box, columns, rows) { i, p, at in
            for k in 0..<3 { tint[i * 3 + k] = p[at + k] }
        }
        let names = Dictionary(about.ecoregions.map { ($0.index, Ecoregion(name: $0.name, biome: $0.biome)) }, uniquingKeysWith: { a, _ in a })
        return GroundData(columns: columns, rows: rows, classes: classes, regions: regions, tint: tint, names: names)
    }

    /// The file's pixel under the middle of each of ours. Between two classes
    /// there is nothing, so none is ever mixed.
    private func read(_ zoom: Int, _ box: TerrainBox, _ columns: Int, _ rows: Int, _ each: (Int, UnsafeBufferPointer<UInt8>, Int) -> Void) throws {
        guard (0...20).contains(zoom) else { throw PMTiles.Failure.damaged }
        let side = TerrainGrid.side, tiles = 1 << zoom, world = Double(tiles * side)
        let xs = (0..<columns).map { Int((box.west + box.width * (Double($0) + 0.5) / Double(columns)) * world) }
        let ys = (0..<rows).map { Int((box.north + box.height * (Double($0) + 0.5) / Double(rows)) * world) }
        for (ty, down) in Dictionary(grouping: ys.indices, by: { ys[$0] / side }) {
            for (tx, across) in Dictionary(grouping: xs.indices, by: { xs[$0] / side }) {
                guard let data = try file.tile(z: zoom, x: tx, y: ty) else { continue }
                let image = try decode(data)
                guard image.side == side, image.rgba.count == side * side * 4 else { throw PMTiles.Failure.damaged }
                image.rgba.withUnsafeBufferPointer { p in
                    for r in down { for c in across { each(r * columns + c, p, ((ys[r] % side) * side + xs[c] % side) * 4) } }
                }
            }
        }
    }
}
