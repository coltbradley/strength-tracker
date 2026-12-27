// The 3D model of the ground around a run: the surface, the sides that close it
// into a block, the run's line on it, and what is named. Pure shapes in the
// model's own units; the phone only hands them to the graphics chip.
//
// x is east, y up, z south. The longer side of the block is `size` wide and
// its middle is the origin.

import Foundation

public struct TerrainMesh: Equatable, Sendable {
    /// Three numbers a corner.
    public var positions: [Float] = []
    public var normals: [Float] = []
    /// Two numbers a corner, 0 to 1 from the picture's top left. Empty without a picture.
    public var texture: [Float] = []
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
        case trail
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
    public let sides: TerrainMesh
    /// The line on the ground, one run of points per unbroken piece.
    public let line: [[SIMD3<Float>]]
    /// The same ground by how steep the run was; empty where that is not known.
    public let bands: [Band]
    /// Most important first: a later one gives way where two would overlap.
    public let labels: [TerrainLabel]

    public struct Band: Sendable {
        public var band: GradeBand
        public var line: [[SIMD3<Float>]]
    }

    private let box: TerrainBox
    /// Heights in the model's units; NaN in a gap.
    private let tops: [Float]
    private let lowest: Float
    private let unitsPerMetre: Float
    private let unitsPerCell: Float

    public init?(route: RouteDrawing, grid: TerrainGrid, peaks: [Peak] = [], trails: [FollowedTrail] = [], picture: TerrainBox.Picture) {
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
        let surface = Surface(box: box, tops: tops, cell: unitsPerCell)
        ground = Self.ground(surface, picture)
        sides = Self.sides(surface)

        func laid(_ points: [RouteDrawing.Point]) -> [[SIMD3<Float>]] {
            Self.laid(points.map { p in
                let place = route.place(p)
                return surface.spot(Mercator.x(place.lon), Mercator.y(place.lat))
            }, on: surface)
        }
        let line = route.lines.flatMap(laid)
        guard let first = line.first?.first, let last = line.last?.last else { return nil }
        self.line = line
        bands = GradeBand.allCases.compactMap { band in
            let pieces = (route.grades?.lines ?? []).filter { $0.band == band }.flatMap { laid($0.line) }
            return pieces.isEmpty ? nil : Band(band: band, line: pieces)
        }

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
        for trail in trails { label(.trail, trail.name, trail.x, trail.y) }
        self.labels = labels
    }

    /// The height of the model's ground, or nil off its edge and in a gap.
    public func height(x: Float, z: Float) -> Float? {
        Surface(box: box, tops: tops, cell: unitsPerCell).height(x, z)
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

    private static func ground(_ s: Surface, _ picture: TerrainBox.Picture) -> TerrainMesh {
        let box = s.box
        // Where the box lies in the picture, from the picture's own middle and zoom.
        let world = 512 * pow(2, picture.zoom)
        let left = Mercator.x(picture.lon) - Double(picture.width) / 2 / world
        let top = Mercator.y(picture.lat) - Double(picture.height) / 2 / world
        var mesh = TerrainMesh()
        let count = box.columns * box.rows
        mesh.positions.reserveCapacity(count * 3)
        mesh.normals.reserveCapacity(count * 3)
        mesh.texture.reserveCapacity(count * 2)
        mesh.triangles.reserveCapacity(count * 6)
        for row in 0..<box.rows {
            for column in 0..<box.columns {
                var p = s.corner(column, row)
                // No triangle uses a corner without a height; a graphics chip
                // still must not be handed "not a number".
                let known = !p.y.isNaN
                if !known { p.y = 0 }
                mesh.add(p, known ? s.normal(column, row) : SIMD3(0, 1, 0))
                mesh.texture.append(Float((box.west + box.cell * Double(column) - left) * world / Double(picture.width)))
                mesh.texture.append(Float((box.north + box.cell * Double(row) - top) * world / Double(picture.height)))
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

    /// A wall wherever a drawn cell has no drawn neighbour: around the block,
    /// and around a gap in the data.
    private static func sides(_ s: Surface) -> TerrainMesh {
        var mesh = TerrainMesh()
        let foot = -size * 0.05
        func wall(_ a: (Int, Int), _ b: (Int, Int), _ out: SIMD3<Float>) {
            let from = s.corner(a.0, a.1), to = s.corner(b.0, b.1), first = UInt32(mesh.count)
            for p in [from, SIMD3(from.x, foot, from.z), SIMD3(to.x, foot, to.z), to] { mesh.add(p, out) }
            mesh.triangles += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        for r in 0..<(s.box.rows - 1) {
            for c in 0..<(s.box.columns - 1) where s.has(c, r) {
                if !s.has(c, r + 1) { wall((c, r + 1), (c + 1, r + 1), SIMD3(0, 0, 1)) }
                if !s.has(c + 1, r) { wall((c + 1, r + 1), (c + 1, r), SIMD3(1, 0, 0)) }
                if !s.has(c, r - 1) { wall((c + 1, r), (c, r), SIMD3(0, 0, -1)) }
                if !s.has(c - 1, r) { wall((c, r), (c, r + 1), SIMD3(-1, 0, 0)) }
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

    /// The run as a tube resting on the ground. Its thickness follows the
    /// camera, so it is made again as the view closes in; `rise` lifts its
    /// middle off the ground.
    public static func tube(_ line: [[SIMD3<Float>]], radius: Float, rise: Float) -> TerrainMesh {
        let around = 8
        var mesh = TerrainMesh()
        for points in line where points.count > 1 {
            let first = UInt32(mesh.count)
            for (i, p) in points.enumerated() {
                let along = Self.unit(points[min(i + 1, points.count - 1)] - points[max(i - 1, 0)])
                // A turn straight back leaves no direction along; any will do.
                var side = Self.cross(along, SIMD3(0, 1, 0))
                side = (side * side).sum() > 1e-6 ? Self.unit(side) : SIMD3(1, 0, 0)
                let up = Self.unit(Self.cross(side, along))
                for k in 0..<around {
                    let a = 2 * Float.pi * Float(k) / Float(around)
                    let out = side * Float(cos(Double(a))) + up * Float(sin(Double(a)))
                    mesh.add(SIMD3(p.x, p.y + rise, p.z) + out * radius, out)
                }
            }
            for i in 0..<UInt32(points.count - 1) {
                for k in 0..<UInt32(around) {
                    let a = first + i * UInt32(around) + k, b = first + i * UInt32(around) + (k + 1) % UInt32(around)
                    let c = a + UInt32(around), d = b + UInt32(around)
                    mesh.triangles += [a, d, b, a, c, d]
                }
            }
            // Closed at both ends.
            let last = points.count - 1
            for (end, near, ring) in [(points[0], points[1], first), (points[last], points[last - 1], first + UInt32(last * around))] {
                let middle = UInt32(mesh.count), out = Self.unit(end - near)
                mesh.add(SIMD3(end.x, end.y + rise, end.z), out)
                for k in 0..<UInt32(around) {
                    let a = ring + k, b = ring + (k + 1) % UInt32(around)
                    mesh.triangles += ring == first ? [middle, a, b] : [middle, b, a]
                }
            }
        }
        return mesh
    }
}
