// The piece of map around one run or ski day, anywhere in the world. The phone
// fetches only that piece, by itself (docs/decisions.md, 2026-12-27 "The map
// comes with the run").

import Foundation

/// A block of the world's own map tiles, so two runs from one door share it.
public struct MapArea: Equatable, Hashable, Sendable {
    /// The zoom the block is counted in: tiles of 3 to 5 km.
    static let zoom = 13
    /// More tiles than this and the map gives up a zoom of detail, up to three times.
    static let fullDetail = 100
    static let coarsest = 3

    var columns: ClosedRange<Int>
    var rows: ClosedRange<Int>

    init(columns: ClosedRange<Int>, rows: ClosedRange<Int>) {
        (self.columns, self.rows) = (columns, rows)
    }

    /// The tiles under the run and the ground its 3D view shows. Nil across the
    /// date line, by the poles, or for a line longer than a map can be fetched for.
    public init?(around route: RouteDrawing) {
        let (sw, ne) = route.corners
        guard let box = TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon) else { return nil }
        self.init(box)
        guard drop <= Self.coarsest else { return nil }
    }

    init(_ box: TerrainBox) {
        let n = Double(1 << Self.zoom), last = 1 << Self.zoom - 1
        func range(_ from: Double, _ size: Double) -> ClosedRange<Int> {
            let low = min(last, max(0, Int(from * n)))
            return low...max(low, min(last, Int((from + size) * n)))
        }
        columns = range(box.west, box.width)
        rows = range(box.north, box.height)
    }

    /// The folder it is kept in.
    public var id: String { "\(columns.lowerBound)-\(columns.upperBound)-\(rows.lowerBound)-\(rows.upperBound)" }

    public init?(id: String) {
        let n = id.split(separator: "-").compactMap { Int($0) }
        guard n.count == 4, n[0] <= n[1], n[2] <= n[3], n.allSatisfy({ (0..<(1 << Self.zoom)).contains($0) }) else { return nil }
        self.init(columns: n[0]...n[1], rows: n[2]...n[3])
    }

    public func holds(_ other: MapArea) -> Bool {
        drop <= other.drop && columns.lowerBound <= other.columns.lowerBound && columns.upperBound >= other.columns.upperBound
            && rows.lowerBound <= other.rows.lowerBound && rows.upperBound >= other.rows.upperBound
    }

    public func touches(_ other: MapArea) -> Bool { columns.overlaps(other.columns) && rows.overlaps(other.rows) }

    /// How many zooms of detail a large area does without.
    var drop: Int {
        let count = Double(columns.count * rows.count) / Double(Self.fullDetail)
        return count <= 1 ? 0 : Int((log2(count) / 2).rounded(.up))
    }

    /// West, north and size, with the whole world 1 wide (`Mercator`).
    var frame: (west: Double, north: Double, width: Double, height: Double) {
        let n = Double(1 << Self.zoom)
        return (Double(columns.lowerBound) / n, Double(rows.lowerBound) / n, Double(columns.count) / n, Double(rows.count) / n)
    }

    /// West, south, east, north in degrees.
    public var bbox: [Double] {
        let f = frame
        return [Mercator.lon(f.west), Mercator.lat(f.north + f.height), Mercator.lon(f.west + f.width), Mercator.lat(f.north)]
    }

    /// Metres on the ground in one unit of `frame`.
    var metres: Double { Mercator.around * cos(Mercator.lat(frame.north + frame.height / 2) * .pi / 180) }

    /// The tiles of a zoom that touch it.
    func tiles(_ zoom: Int) -> [TileSpot] {
        func range(_ r: ClosedRange<Int>) -> ClosedRange<Int> {
            zoom <= Self.zoom ? (r.lowerBound >> (Self.zoom - zoom))...(r.upperBound >> (Self.zoom - zoom))
                : (r.lowerBound << (zoom - Self.zoom))...((r.upperBound + 1) << (zoom - Self.zoom) - 1)
        }
        let across = range(columns)
        return range(rows).flatMap { y in across.map { TileSpot(z: zoom, x: $0, y: y) } }
    }
}

struct TileSpot: Hashable, Sendable {
    var z, x, y: Int
    var id: UInt64 { PMTiles.id(z: z, x: x, y: y) ?? 0 }
    var side: Double { 1 / Double(1 << z) }
    var west: Double { Double(x) * side }
    var north: Double { Double(y) * side }
}

extension SkiSigns {
    /// The trail signs used at a place, so that nobody has to choose. Words where
    /// that is not known well enough: a wrong colour is worse than none.
    public init(lat: Double, lon: Double) {
        switch (lat, lon) {
        case (24...46, 122...146) where !(33...43 ~= lat && lon < 130): self = .japan
        case (14..., -170 ... -50): self = .northAmerica
        // Australia and New Zealand sign as North America does.
        case (-48 ... -28, 140...179): self = .northAmerica
        case (34...72, -25...45), (-56 ... -20, -76 ... -64): self = .europe
        default: self = .words
        }
    }
}
