// The ground around a run as a grid of heights, read from the map pack on this
// device: which box, which tiles, and the height at every corner of the mesh.

import Foundation

/// Web mercator, the maps' own projection, with the whole world 1 wide.
/// y grows to the south.
enum Mercator {
    /// Metres around the equator.
    static let around = 40_075_016.685578488

    static func x(_ lon: Double) -> Double { (lon + 180) / 360 }
    static func y(_ lat: Double) -> Double { (1 - asinh(tan(lat * .pi / 180)) / .pi) / 2 }
    static func lon(_ x: Double) -> Double { x * 360 - 180 }
    static func lat(_ y: Double) -> Double { atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi }
}

/// The piece of ground that is modelled: the run with room around it, cut into
/// square cells.
public struct TerrainBox: Equatable, Sendable {
    /// The north-west corner and the side of a cell, in `Mercator` units.
    var west: Double
    var north: Double
    var cell: Double
    /// Corners of cells, not cells.
    public var columns: Int
    public var rows: Int
    /// Metres on the ground in one mercator unit, at the middle of the box.
    /// Across a run the difference from edge to edge is far below a percent.
    var metres: Double

    /// Room on each side, as a share of the longer side of the run.
    static let margin = 0.15
    static let smallestM = 1_500.0
    static let mostCorners = 256
    /// Finer cells than this only draw the elevation data's own steps.
    static let smallestCellM = 12.0

    public init?(south: Double, west: Double, north: Double, east: Double) {
        guard south <= north, west <= east, north < 85, south > -85 else { return nil }
        let left = Mercator.x(west), right = Mercator.x(east), top = Mercator.y(north), bottom = Mercator.y(south)
        let middleX = (left + right) / 2, middleY = (top + bottom) / 2
        metres = Mercator.around * cos(Mercator.lat(middleY) * .pi / 180)
        let room = max(right - left, bottom - top) * Self.margin * 2
        var width = max(right - left + room, Self.smallestM / metres), height = max(bottom - top + room, Self.smallestM / metres)
        // A line along one street still gets ground to stand on.
        let long = max(width, height)
        width = max(width, long * 0.6)
        height = max(height, long * 0.6)
        let cells = min(Double(Self.mostCorners - 1), (long * metres / Self.smallestCellM).rounded(.up))
        cell = long / cells
        columns = Int((width / cell - 1e-6).rounded(.up)) + 1
        rows = Int((height / cell - 1e-6).rounded(.up)) + 1
        self.west = middleX - cell * Double(columns - 1) / 2
        self.north = middleY - cell * Double(rows - 1) / 2
    }

    var width: Double { cell * Double(columns - 1) }
    var height: Double { cell * Double(rows - 1) }

    /// The picture of the map that covers the box: its middle, its size in
    /// points and the map's zoom, so that one side fits exactly. The other side
    /// may be up to a point longer than the box (`TerrainModel` allows for it).
    public struct Picture: Equatable, Sendable {
        public var lat: Double
        public var lon: Double
        public var zoom: Double
        public var width: Int
        public var height: Int
        public var scale: Double
    }

    /// Lines are drawn in points and seen on a phone about 400 points wide, so a
    /// picture much wider than that makes paths too thin to see.
    public func picture(pixels: Double = 3_072) -> Picture {
        // The zoom where paths and contours are drawn, as long as the picture can hold it.
        let wanted = width * 512 * pow(2, 13.6)
        let points = max(700, min(1_400, wanted.rounded()))
        let wide = Int(points)
        let high = Int((points * height / width - 1e-6).rounded(.up))
        return Picture(lat: Mercator.lat(north + height / 2), lon: Mercator.lon(west + width / 2),
                       zoom: log2(points / (width * 512)), width: wide, height: high,
                       scale: max(1, pixels / Double(max(wide, high))))
    }
}

/// One tile of the elevation layer as plain pixels, four bytes each.
public struct TilePixels: Sendable {
    public var side: Int
    public var rgba: [UInt8]

    public init(side: Int, rgba: [UInt8]) {
        self.side = side
        self.rgba = rgba
    }
}

public struct TerrainGrid: Sendable {
    public enum Failure: Error, Equatable {
        /// A tile that is not what the pack promises.
        case damaged
        /// The pack holds no heights here.
        case empty
    }

    public let box: TerrainBox
    /// Metres above the sea, row by row from the north-west. NaN where the pack
    /// has nothing: a gap, never a guess.
    var heights: [Float]

    public init(box: TerrainBox, heights: [Float]) {
        precondition(heights.count == box.columns * box.rows)
        self.box = box
        self.heights = heights
    }

    static let side = 512

    /// Red and green count metres, blue parts of one ("terrarium").
    static func metres(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Float {
        let h = Float(r) * 256 + Float(g) + Float(b) / 256 - 32_768
        // Nothing on land is outside this; a marker for "no data" is.
        return h > -500 && h < 9_000 ? h : .nan
    }

    /// `decode` turns the pack's WebP into pixels, untouched by colour matching.
    public static func load(_ box: TerrainBox, from pack: PMTiles, decode: (Data) throws -> TilePixels) throws -> TerrainGrid {
        // The first zoom whose pixels are no larger than a cell.
        let fine = log2(1 / (box.cell * Double(side))).rounded(.up)
        let zoom = max(0, min(pack.maxZoom, Int(fine)))
        let tiles = 1 << zoom, world = Double(tiles * side)
        // A height belongs to the middle of its pixel.
        func pixel(_ at: Double) -> Double { at * world - 0.5 }
        var loaded: [Int: [Float]] = [:]
        let columns = tileRange(pixel(box.west), pixel(box.west + box.width)), rows = tileRange(pixel(box.north), pixel(box.north + box.height))
        for ty in rows where (0..<tiles).contains(ty) {
            for tx in columns where (0..<tiles).contains(tx) {
                guard let data = try pack.tile(z: zoom, x: tx, y: ty) else { continue }
                let image = try decode(data)
                guard image.side == side, image.rgba.count == side * side * 4 else { throw Failure.damaged }
                loaded[ty * tiles + tx] = image.rgba.withUnsafeBufferPointer { p in
                    (0..<(side * side)).map { metres(p[$0 * 4], p[$0 * 4 + 1], p[$0 * 4 + 2]) }
                }
            }
        }
        guard !loaded.isEmpty else { throw Failure.empty }
        func height(_ px: Int, _ py: Int) -> Float {
            guard px >= 0, py >= 0, let tile = loaded[(py / side) * tiles + px / side] else { return .nan }
            return tile[(py % side) * side + px % side]
        }
        var out: [Float] = []
        out.reserveCapacity(box.columns * box.rows)
        for row in 0..<box.rows {
            let y = pixel(box.north + box.cell * Double(row)), top = y.rounded(.down), fy = Float(y - top)
            for column in 0..<box.columns {
                let x = pixel(box.west + box.cell * Double(column)), left = x.rounded(.down), fx = Float(x - left)
                let px = Int(left), py = Int(top)
                // Between the four pixels around it, wherever their tiles are.
                // Pixels without a height do not pull the others down.
                var sum: Float = 0, weight: Float = 0
                for (dx, dy, w) in [(0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)] {
                    let h = height(px + dx, py + dy)
                    if w > 0, !h.isNaN {
                        sum += h * w
                        weight += w
                    }
                }
                out.append(weight >= 0.5 ? sum / weight : .nan)
            }
        }
        guard out.contains(where: { !$0.isNaN }) else { throw Failure.empty }
        return TerrainGrid(box: box, heights: out)
    }

    private static func tileRange(_ from: Double, _ to: Double) -> ClosedRange<Int> {
        Int((from / Double(side)).rounded(.down))...Int(((to + 1) / Double(side)).rounded(.down))
    }

    /// nil where the pack has nothing.
    public func height(column: Int, row: Int) -> Float? {
        guard (0..<box.columns).contains(column), (0..<box.rows).contains(row) else { return nil }
        let h = heights[row * box.columns + column]
        return h.isNaN ? nil : h
    }
}
