// The 3D model of the ground around a run: the surface, the run's line on it,
// and what is named. Pure shapes in the model's own units; the phone only hands
// them to the graphics chip.
//
// x is east, y up, z south. The longer side of the block is `size` wide and
// its middle is the origin.

import Foundation

public struct TerrainMesh: Equatable, Sendable {
    /// Three numbers a corner.
    public var positions: [Float] = []
    public var normals: [Float] = []
    /// Three corners a triangle, anticlockwise seen from outside.
    public var triangles: [UInt32] = []

    public var count: Int { positions.count / 3 }

    mutating func add(_ p: SIMD3<Float>, _ normal: SIMD3<Float>) {
        positions += [p.x, p.y, p.z]
        normals += [normal.x, normal.y, normal.z]
    }
}

public struct TerrainLabel: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// The end of the drawn line, in its own colour.
        case end
        case kilometre
        case summit
        case north
    }

    public var kind: Kind
    public var text: String
    public var at: SIMD3<Float>
    public var id: String { "\(kind) \(text)" }
}

public struct TerrainModel: Sendable {
    public static let size: Float = 10
    /// Heights are drawn a little taller than they are: at true scale a hill
    /// seen from far above looks flatter than it felt. The screen says so.
    public static let exaggeration: Float = 1.3

    public let ground: TerrainMesh
    /// The line on the ground, one run of points per unbroken piece.
    public let line: [[SIMD3<Float>]]
    /// The line on the ground in each way to colour it, a run of points for each `TintBand`.
    public let tints: [TintKind: [(band: TintBand, line: [[SIMD3<Float>]])]]
    /// Most important first: a later one gives way where two would overlap.
    public let labels: [TerrainLabel]

    let box: TerrainBox
    /// Heights in the model's units; NaN in a gap.
    let tops: [Float]
    let lowest: Float
    public var columns: Int { box.columns }
    public var rows: Int { box.rows }
    /// The top of the highest ground, in the model's units.
    let highest: Float
    let unitsPerMetre: Float
    let unitsPerCell: Float

    public init?(route: RouteDrawing, grid: TerrainGrid, peaks: [Peak] = []) {
        let box = grid.box
        let known = grid.heights.filter { !$0.isNaN }
        guard let low = known.min() else { return nil }
        self.box = box
        lowest = low
        let long = Double(max(box.columns, box.rows) - 1)
        unitsPerCell = Self.size / Float(long)
        unitsPerMetre = Self.size / Float(long * box.cell * box.metres)
        let up = unitsPerMetre * Self.exaggeration
        tops = grid.heights.map { ($0 - low) * up }
        highest = tops.reduce(0) { $1.isNaN ? $0 : max($0, $1) }
        let surface = Surface(box: box, tops: tops, cell: unitsPerCell)
        ground = Self.ground(surface)

        func laid(_ points: [RouteDrawing.Point]) -> [[SIMD3<Float>]] {
            Self.laid(points.map { p in
                let place = route.place(p)
                return surface.spot(Mercator.x(place.lon), Mercator.y(place.lat))
            }, on: surface)
        }
        let line = route.lines.flatMap(laid)
        guard let first = line.first?.first, let last = line.last?.last else { return nil }
        self.line = line
        tints = Dictionary(route.tints.map { tint in
            (tint.kind, tint.bands.enumerated().compactMap { i, band in
                let pieces = tint.lines.filter { $0.band == i }.flatMap { laid($0.line) }
                return pieces.isEmpty ? nil : (band, pieces)
            })
        }, uniquingKeysWith: { a, _ in a })

        var labels: [TerrainLabel] = []
        if Self.flat(first, last) < Self.size * 0.03 {
            labels.append(TerrainLabel(kind: .end, text: "Start and finish", at: first))
        } else {
            labels += [TerrainLabel(kind: .end, text: "Start", at: first), TerrainLabel(kind: .end, text: "Finish", at: last)]
        }
        func label(_ kind: TerrainLabel.Kind, _ text: String, _ x: Double, _ y: Double) {
            let (x, z) = surface.spot(x, y)
            guard let y = surface.height(x, z) else { return }
            labels.append(TerrainLabel(kind: kind, text: text, at: SIMD3(x, y, z)))
        }
        label(.north, "N", box.west + box.width / 2, box.north)
        for peak in peaks {
            label(.summit, peak.name + (peak.elevationM.map { "\n\(Int($0.rounded())) m" } ?? ""), peak.x, peak.y)
        }
        for marker in route.markers {
            let place = route.place(marker.at)
            label(.kilometre, "\(marker.km)", Mercator.x(place.lon), Mercator.y(place.lat))
        }
        self.labels = labels
    }

    /// The height of the model's ground, or nil off its edge and in a gap.
    public func height(x: Float, z: Float) -> Float? {
        Surface(box: box, tops: tops, cell: unitsPerCell).height(x, z)
    }

    /// A place on the model's ground; nil off its edge.
    public func ground(at place: RouteDrawing.Place) -> SIMD3<Float>? {
        let at = spot(Mercator.x(place.lon), Mercator.y(place.lat))
        return height(x: at.x, z: at.y).map { SIMD3(at.x, $0, at.y) }
    }

    /// Where a place in `Mercator` units is on the model, east and south.
    func spot(_ x: Double, _ y: Double) -> SIMD2<Float> {
        let at = Surface(box: box, tops: [], cell: unitsPerCell).spot(x, y)
        return SIMD2(at.0, at.1)
    }

    /// Metres above the sea at a height of the model.
    func metres(_ y: Float) -> Double { Double(lowest + y / unitsPerMetre / Self.exaggeration) }

    /// Half the block, east and south of its middle.
    public var reach: (x: Float, z: Float) {
        (Float(box.columns - 1) / 2 * unitsPerCell, Float(box.rows - 1) / 2 * unitsPerCell)
    }

    static func flat(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let d = a - b
        return (d.x * d.x + d.z * d.z).squareRoot()
    }

    // MARK: the surface

    private struct Surface {
        let box: TerrainBox
        let tops: [Float]
        let cell: Float

        func spot(_ x: Double, _ y: Double) -> (Float, Float) {
            (Float((x - box.west - box.width / 2) / box.cell) * cell, Float((y - box.north - box.height / 2) / box.cell) * cell)
        }

        func top(_ column: Int, _ row: Int) -> Float { tops[row * box.columns + column] }

        func corner(_ column: Int, _ row: Int) -> SIMD3<Float> {
            SIMD3((Float(column) - Float(box.columns - 1) / 2) * cell, top(column, row), (Float(row) - Float(box.rows - 1) / 2) * cell)
        }

        /// A cell is drawn when all four corners are known.
        func has(_ column: Int, _ row: Int) -> Bool {
            guard column >= 0, row >= 0, column < box.columns - 1, row < box.rows - 1 else { return false }
            return !(top(column, row) + top(column + 1, row) + top(column, row + 1) + top(column + 1, row + 1)).isNaN
        }

        /// On the very triangles that are drawn, so a line never sinks into them.
        func height(_ x: Float, _ z: Float) -> Float? {
            let c = x / cell + Float(box.columns - 1) / 2, r = z / cell + Float(box.rows - 1) / 2
            guard c > -0.001, r > -0.001, c < Float(box.columns) - 0.999, r < Float(box.rows) - 0.999 else { return nil }
            let column = min(max(0, Int(c)), box.columns - 2), row = min(max(0, Int(r)), box.rows - 2)
            guard has(column, row) else { return nil }
            let u = min(1, max(0, c - Float(column))), v = min(1, max(0, r - Float(row)))
            let nw = top(column, row), se = top(column + 1, row + 1)
            if v >= u {
                let sw = top(column, row + 1)
                return nw + v * (sw - nw) + u * (se - sw)
            }
            let ne = top(column + 1, row)
            return nw + u * (ne - nw) + v * (se - ne)
        }

        func normal(_ column: Int, _ row: Int) -> SIMD3<Float> {
            let here = top(column, row)
            func slope(_ before: Float?, _ after: Float?) -> Float {
                switch (before.flatMap { $0.isNaN ? nil : $0 }, after.flatMap { $0.isNaN ? nil : $0 }) {
                case let (b?, a?): (a - b) / (2 * cell)
                case let (b?, nil): (here - b) / cell
                case let (nil, a?): (a - here) / cell
                case (nil, nil): 0
                }
            }
            let east = slope(column > 0 ? top(column - 1, row) : nil, column < box.columns - 1 ? top(column + 1, row) : nil)
            let south = slope(row > 0 ? top(column, row - 1) : nil, row < box.rows - 1 ? top(column, row + 1) : nil)
            return TerrainModel.unit(SIMD3(-east, 1, -south))
        }
    }

    static func unit(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let length = (v * v).sum().squareRoot()
        return length > 0 ? v / length : SIMD3(0, 1, 0)
    }

    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    private static func ground(_ s: Surface) -> TerrainMesh {
        let box = s.box
        var mesh = TerrainMesh()
        let count = box.columns * box.rows
        mesh.positions.reserveCapacity(count * 3)
        mesh.normals.reserveCapacity(count * 3)
        mesh.triangles.reserveCapacity(count * 6)
        for row in 0..<box.rows {
            for column in 0..<box.columns {
                var p = s.corner(column, row)
                // No triangle uses a corner without a height; a graphics chip
                // still must not be handed "not a number".
                let known = !p.y.isNaN
                if !known { p.y = 0 }
                mesh.add(p, known ? s.normal(column, row) : SIMD3(0, 1, 0))
            }
        }
        for row in 0..<(box.rows - 1) {
            for column in 0..<(box.columns - 1) where s.has(column, row) {
                let nw = UInt32(row * box.columns + column), sw = nw + UInt32(box.columns)
                mesh.triangles += [nw, sw, sw + 1, nw, sw + 1, nw + 1]
            }
        }
        return mesh
    }

    // MARK: the run

    /// Points close enough together that the line follows every fold of the
    /// ground, broken where there is no ground to lie on.
    private static func laid(_ spots: [(Float, Float)], on s: Surface) -> [[SIMD3<Float>]] {
        var out: [[SIMD3<Float>]] = [[]]
        func put(_ x: Float, _ z: Float) {
            guard let y = s.height(x, z) else {
                if !out[out.count - 1].isEmpty { out.append([]) }
                return
            }
            let p = SIMD3(x, y, z)
            if let before = out[out.count - 1].last, flat(before, p) < s.cell * 0.01 { return }
            out[out.count - 1].append(p)
        }
        if let first = spots.first { put(first.0, first.1) }
        for (a, b) in zip(spots, spots.dropFirst()) {
            let steps = max(1, Int((hypot(b.0 - a.0, b.1 - a.1) / (s.cell * 0.4)).rounded(.up)))
            for i in 1...steps {
                let f = Float(i) / Float(steps)
                put(a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
            }
        }
        return out.filter { $0.count > 1 }
    }
}

func flatLength(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }
