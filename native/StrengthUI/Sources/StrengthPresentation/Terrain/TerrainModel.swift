// The 3D model of the ground around a run: the surface, the run's line on it,
// and what is named. Pure shapes in the model's own units; the phone only hands
// them to the graphics chip.
//
// x is east, y up, z south. The longer side of the block is `size` wide and
// its middle is the origin.

import Foundation
import StrengthCore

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
        /// Something people built that a city is known by.
        case landmark
        case north
    }

    public var kind: Kind
    public var text: String
    public var at: SIMD3<Float>
    /// What stands below a landmark's name: down to where, and how far to each side.
    var foot: Float?
    var half: Float = 0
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
    /// Where ground was gone over again, how `line` is drawn there, point for point; empty otherwise.
    let lanes: [[Lane]]
    /// The same for `tints`, piece for piece.
    let tintLanes: [TintKind: [[[Lane]]]]
    /// Most important first: a later one gives way where two would overlap.
    public let labels: [TerrainLabel]

    /// What clouds and fog keep clear of (`around`).
    let around: SIMD3<Float>
    /// The line, on the model.
    let lineLength: Float
    let box: TerrainBox
    /// Heights in the model's units; NaN in a gap.
    let tops: [Float]
    let lowest: Float
    /// What the place is known by, where there is any of it (`Landmark`).
    let landmarks: [Landed]
    /// Its bridges. A run over one is up there, not on the water.
    private(set) var decks: [Deck]
    /// A ski day's runs, lifts and climbs, where on `line` each begins and ends.
    let legs: [Leg]
    public var columns: Int { box.columns }
    public var rows: Int { box.rows }
    /// The top of the highest ground, in the model's units.
    let highest: Float
    let unitsPerMetre: Float
    let unitsPerCell: Float

    /// `bridges` are the map's own, in `Mercator` units: a run over one is held up there.
    public init?(route: RouteDrawing, grid: TerrainGrid, peaks: [Peak] = [], bridges: [[SIMD2<Double>]] = []) {
        let box = grid.box
        let measured = grid.heights.filter { !$0.isNaN }
        guard let low = measured.min() else { return nil }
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

        landmarks = Self.landmarks(box, spot: { let p = surface.spot($0, $1); return SIMD2(p.0, p.1) }, height: { surface.height($0.x, $0.y) })
        var decks = Self.decks(box, unit: unitsPerMetre, spot: { let p = surface.spot($0, $1); return SIMD2(p.0, p.1) }, up: { ($0 - low) * up }, height: { surface.height($0.x, $0.y) })
        let unit = unitsPerMetre
        /// The way over a bridge. A part of the line in one colour is too short
        /// to tell by itself: it goes where the whole line went.
        var crossing: [(on: SIMD3<Float>, was: SIMD2<Float>, isUp: Bool)] = []
        func lifted(_ all: [(line: [SIMD3<Float>], lanes: [Lane])]) -> [(line: [SIMD3<Float>], lanes: [Lane])] {
            guard !decks.isEmpty else { return all }
            return all.map { piece in
                var out = piece
                for k in decks.indices where decks[k].lift(&out.line, also: &out.lanes, unit: unit) { decks[k].isCrossed = true }
                // Only what is close to a bridge is ever asked for.
                for (was, on) in zip(piece.line, out.line) {
                    let p = SIMD2(was.x, was.z)
                    if was != on || decks.contains(where: { $0.near(p).off < Deck.besideM * unit * 2 + $0.half }) { crossing.append((on, p, was != on)) }
                }
                return out
            }
        }
        func followed(_ all: [(line: [SIMD3<Float>], lanes: [Lane])]) -> [(line: [SIMD3<Float>], lanes: [Lane])] {
            guard decks.contains(where: \.isCrossed) else { return all }
            return all.map { piece in
                var out = piece
                for i in piece.line.indices {
                    let p = SIMD2(piece.line[i].x, piece.line[i].z)
                    guard let deck = decks.first(where: { $0.isCrossed && $0.near(p).off < Deck.besideM * unit + $0.half }),
                          crossing.min(by: { flatLength($0.was - p) < flatLength($1.was - p) })?.isUp == true else { continue }
                    out.line[i] = deck.on(p, or: piece.line[i].y)
                    if i < out.lanes.count { let q = deck.on(out.lanes[i].at, or: 0); out.lanes[i].at = SIMD2(q.x, q.z) }
                }
                return out
            }
        }

        func spot(_ p: RouteDrawing.Point) -> SIMD2<Float> {
            let place = route.place(p), at = surface.spot(Mercator.x(place.lon), Mercator.y(place.lat))
            return SIMD2(at.0, at.1)
        }
        /// `on` is where on the route the points begin, to find how each is drawn.
        func laid(_ points: [RouteDrawing.Point], _ on: RouteSpan?) -> [(line: [SIMD3<Float>], lanes: [Lane])] {
            guard let on, let knots = route.strands?.lines[on.line], knots.count > 1 else { return Self.laid(points.map { (spot($0), nil) }, on: surface) }
            var along = max(0, on.from), before = points.first
            return Self.laid(points.map { p in
                if let b = before { along += hypot(p.x - b.x, p.y - b.y) * route.metresPerUnit }
                before = p
                let k = RouteStrands.knot(knots, along)
                return (spot(p), Lane(at: spot(k.at), lane: Float(k.lane), wide: Float(k.wide)))
            }, on: surface)
        }
        let onGround = route.lines.enumerated().flatMap { laid($1, RouteSpan(line: $0, from: 0, to: .infinity)) }
        for piece in onGround where !bridges.isEmpty {
            decks += Self.held(piece.line, bridges.map { $0.map { let p = surface.spot($0.x, $0.y); return SIMD2(p.0, p.1) } }, but: decks, unit: unit) { surface.height($0.x, $0.y) }
        }
        let whole = lifted(onGround), line = whole.map(\.line)
        guard let first = line.first?.first, let last = line.last?.last else { return nil }
        self.line = line
        around = Self.around(line) ?? SIMD3(0, 0, Self.size / 2)
        var sum: Float = 0
        for piece in line { for (a, b) in zip(piece, piece.dropFirst()) { sum += Self.flat(a, b) } }
        lineLength = sum
        lanes = route.strands == nil ? [] : whole.map(\.lanes)
        legs = Self.legs(route, line, spot: spot)
        var tints: [TintKind: [(band: TintBand, line: [[SIMD3<Float>]])]] = [:], tintLanes: [TintKind: [[[Lane]]]] = [:]
        for tint in route.tints where tints[tint.kind] == nil {
            let bands = tint.bands.enumerated().map { i, band in (band, followed(tint.lines.filter { $0.band == i }.flatMap { laid($0.line, $0.on) })) }.filter { !$0.1.isEmpty }
            tints[tint.kind] = bands.map { ($0.0, $0.1.map(\.line)) }
            tintLanes[tint.kind] = bands.map { $0.1.map(\.lanes) }
        }
        (self.tints, self.tintLanes) = (tints, tintLanes)
        self.decks = decks

        var labels: [TerrainLabel] = []
        if Self.flat(first, last) < Self.size * 0.03 {
            labels.append(TerrainLabel(kind: .end, text: "Start and finish", at: first))
        } else {
            labels += [TerrainLabel(kind: .end, text: "Start", at: first), TerrainLabel(kind: .end, text: "Finish", at: last)]
        }
        func label(_ kind: TerrainLabel.Kind, _ text: String, _ x: Double, _ y: Double) {
            let (x, z) = surface.spot(x, y)
            guard let y = surface.height(x, z) else { return }
            labels.append(TerrainLabel(kind: kind, text: text, at: kind == .kilometre ? Self.run(SIMD3(x, y, z), line, decks) : SIMD3(x, y, z)))
        }
        for d in decks where d.bridge.isNamed {
            guard let t = d.bridge.spans.first?.towers.first(where: { abs(surface.spot(Mercator.x($0.lon), Mercator.y($0.lat)).0) < Self.size / 2 }) else { continue }
            let at = surface.spot(Mercator.x(t.lon), Mercator.y(t.lat)), road = d.near(SIMD2(at.0, at.1)).at
            labels.append(TerrainLabel(kind: .landmark, text: d.bridge.name, at: SIMD3(road.x, road.y + ((d.bridge.top - low) * up - road.y) * SceneLandmarks.taller, road.z), foot: road.y, half: d.half))
        }
        for l in landmarks where l.landmark.isNamed {
            labels.append(TerrainLabel(kind: .landmark, text: l.landmark.name, at: l.at + SIMD3(0, l.landmark.tall * up * l.landmark.larger * l.landmark.taller, 0), foot: l.at.y, half: max(10, l.landmark.clears) * 0.7 * l.landmark.larger * unit))
        }
        label(.north, "N", box.west + box.width / 2, box.north)
        let known = labels.filter { $0.kind == .landmark }.map(\.at)
        for peak in peaks {
            // The name of the hill a tower stands on would be written across the tower.
            let p = surface.spot(peak.x, peak.y)
            guard !known.contains(where: { Self.flat($0, SIMD3(p.0, 0, p.1)) < 0.45 }) else { continue }
            label(.summit, peak.name + (peak.elevationM.map { "\n\(DistanceUnit.current.summit($0))" } ?? ""), peak.x, peak.y)
        }
        for marker in route.markers {
            let place = route.place(marker.at)
            label(.kilometre, "\(marker.number)", Mercator.x(place.lon), Mercator.y(place.lat))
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
        return height(x: at.x, z: at.y).map { Self.run(SIMD3(at.x, $0, at.y), line, decks) }
    }

    /// A place of the run, up on the bridge where the run is.
    private static func run(_ p: SIMD3<Float>, _ line: [[SIMD3<Float>]], _ decks: [Deck]) -> SIMD3<Float> {
        guard decks.contains(where: { $0.isCrossed && $0.near(SIMD2(p.x, p.z)).off < $0.half * 3 }) else { return p }
        var best = p, least = Float.infinity
        for q in line.joined() where flat(p, q) < least { (best, least) = (q, flat(p, q)) }
        return best
    }

    /// Whether this place of the run is on a bridge.
    func isUp(_ p: SIMD3<Float>) -> Bool { decks.contains(where: \.isCrossed) && p.y > (height(x: p.x, z: p.z) ?? p.y) + 0.006 }

    /// Whether the road of a bridge passes well above this place: what a map
    /// draws there is on the bridge, or hidden by it.
    func isUnderBridge(_ p: SIMD2<Float>) -> Bool {
        decks.contains { d in
            let n = d.near(p)
            return n.off < max(30 * unitsPerMetre, d.half + 10 * unitsPerMetre) && n.at.y > (height(x: p.x, z: p.y) ?? 0) + 8 * unitsPerMetre * Self.exaggeration
        }
    }

    /// Parts of a line that are not under a bridge.
    func clear(_ line: [SIMD2<Float>]) -> [[SIMD2<Float>]] {
        guard !decks.isEmpty, line.contains(where: isUnderBridge) || decks.contains(where: { d in line.contains { d.near($0).off < 60 * unitsPerMetre } }) else { return [line] }
        var out: [[SIMD2<Float>]] = [[]]
        for p in SceneStrip.spaced(line, 0.04) {
            if !isUnderBridge(p) { out[out.count - 1].append(p) } else if !out[out.count - 1].isEmpty { out.append([]) }
        }
        return out.filter { $0.count > 1 }
    }

    /// Where a place in `Mercator` units is on the model, east and south.
    func spot(_ x: Double, _ y: Double) -> SIMD2<Float> {
        let at = Surface(box: box, tops: [], cell: unitsPerCell).spot(x, y)
        return SIMD2(at.0, at.1)
    }

    /// Metres above the sea at a height of the model.
    func metres(_ y: Float) -> Double { Double(lowest + y / unitsPerMetre / Self.exaggeration) }

    /// The middle of a line on the ground, east and south, and how far it reaches from there.
    static func around(_ line: [[SIMD3<Float>]]) -> SIMD3<Float>? {
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for p in line.joined() {
            low = SIMD2(min(low.x, p.x), min(low.y, p.z))
            high = SIMD2(max(high.x, p.x), max(high.y, p.z))
        }
        guard low.x <= high.x else { return nil }
        let middle = (low + high) / 2
        return SIMD3(middle.x, middle.y, line.joined().reduce(0) { max($0, flatLength(SIMD2($1.x, $1.z) - middle)) })
    }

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

    struct Leg: Equatable, Sendable {
        var id: Int
        var kind: SkiKind
        /// A piece of `line` and a point of it.
        var from: SIMD2<Int>
        var to: SIMD2<Int>
        /// How long a film shows it.
        var seconds: Float
    }

    /// The ends of each leg on the drawn line: near where its share of the way says, the closest point.
    private static func legs(_ route: RouteDrawing, _ line: [[SIMD3<Float>]], spot: (RouteDrawing.Point) -> SIMD2<Float>) -> [Leg] {
        guard !route.legs.isEmpty else { return [] }
        var along: [Float] = [], places: [SIMD2<Int>] = [], far: Float = 0
        for (p, piece) in line.enumerated() {
            for i in piece.indices {
                if i > 0 { far += flat(piece[i - 1], piece[i]) }
                along.append(far)
                places.append(SIMD2(p, i))
            }
        }
        let lengths = route.lines.map { l in zip(l, l.dropFirst()).reduce(0.0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } * route.metresPerUnit }, whole = max(lengths.reduce(0, +), 1)
        func find(_ at: Int, _ metres: Double, _ p: RouteDrawing.Point) -> SIMD2<Int> {
            let share = Float((lengths.prefix(at).reduce(0, +) + metres) / whole) * far, near = far * 0.02 + 0.05, q = spot(p)
            var best = 0, least = Float.infinity
            for i in along.indices where abs(along[i] - share) < near {
                let o = Self.line(line, places[i]), d = flatLength(SIMD2(o.x, o.z) - q) + abs(along[i] - share) * 0.05
                if d < least { (best, least) = (i, d) }
            }
            return least < .infinity ? places[best] : places[along.indices.min { abs(along[$0] - share) < abs(along[$1] - share) }!]
        }
        return zip(route.legs, route.filmSeconds).compactMap { leg, seconds -> Leg? in
            guard let first = leg.on.first, let last = leg.on.last, let a = leg.lines.first?.first, let b = leg.lines.last?.last else { return nil }
            let from = find(first.line, first.from, a), to = find(last.line, last.to, b)
            guard from.x < to.x || from.x == to.x && from.y < to.y else { return nil }
            return Leg(id: leg.id, kind: leg.kind, from: from, to: to, seconds: Float(seconds))
        }
    }

    private static func line(_ line: [[SIMD3<Float>]], _ at: SIMD2<Int>) -> SIMD3<Float> { line[at.x][at.y] }

    /// Points close enough together that the line follows every fold of the
    /// ground, broken where there is no ground to lie on.
    private static func laid(_ spots: [(at: SIMD2<Float>, lane: Lane?)], on s: Surface) -> [(line: [SIMD3<Float>], lanes: [Lane])] {
        var out: [(line: [SIMD3<Float>], lanes: [Lane])] = [([], [])]
        func put(_ at: SIMD2<Float>, _ lane: Lane?) {
            let i = out.count - 1
            guard let y = s.height(at.x, at.y) else {
                if !out[i].line.isEmpty { out.append(([], [])) }
                return
            }
            let p = SIMD3(at.x, y, at.y)
            if let before = out[i].line.last, flat(before, p) < s.cell * 0.01 { return }
            out[i].line.append(p)
            if let lane { out[i].lanes.append(lane) }
        }
        if let first = spots.first { put(first.at, first.lane) }
        for (a, b) in zip(spots, spots.dropFirst()) {
            let steps = max(1, Int((flatLength(b.at - a.at) / (s.cell * 0.4)).rounded(.up)))
            for i in 1...steps {
                let f = Float(i) / Float(steps)
                put(a.at + (b.at - a.at) * f, a.lane.flatMap { l in b.lane.map { l.to($0, f) } })
            }
        }
        return out.filter { $0.line.count > 1 }
    }

    /// How a point of the line is drawn: on the track that was gone over
    /// before, and how far beside it, in widths of a single line.
    struct Lane: Equatable, Sendable {
        var at: SIMD2<Float>
        var lane: Float
        var wide: Float

        func to(_ b: Lane, _ f: Float) -> Lane { Lane(at: at + (b.at - at) * f, lane: lane + (b.lane - lane) * f, wide: wide + (b.wide - wide) * f) }
    }
}

func flatLength(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }
