// What grows on the ground around a run and which trails cross it, read from
// the region's own files on this phone and drawn as small masks in the model's
// own frame.

import Foundation

/// A picture of one number a pixel over the whole block, north-west first.
struct Mask: Sendable {
    let columns: Int
    let rows: Int
    var values: [UInt8]

    init(_ columns: Int, _ rows: Int) {
        self.columns = columns
        self.rows = rows
        values = [UInt8](repeating: 0, count: columns * rows)
    }

    /// Fills an area. Rings inside it are holes: a place is in the area when an
    /// odd number of edges lies west of it.
    mutating func fill(_ rings: [[SIMD2<Float>]], _ value: UInt8) {
        let edges = rings.filter { $0.count > 2 }.flatMap { ring in zip(ring, ring.dropFirst() + ring.prefix(1)).map { ($0, $1) } }
        guard let low = edges.map({ min($0.0.y, $0.1.y) }).min(), let high = edges.map({ max($0.0.y, $0.1.y) }).max() else { return }
        let first = max(0, Int((low - 0.5).rounded(.up))), last = min(rows - 1, Int((high - 0.5).rounded(.down)))
        guard first <= last else { return }
        var crossings = [[Float]](repeating: [], count: last - first + 1)
        for (a, b) in edges where a.y != b.y {
            let (top, bottom) = a.y < b.y ? (a, b) : (b, a)
            let from = max(first, Int((top.y - 0.5).rounded(.up))), to = min(last, Int((bottom.y - 0.5).rounded(.up)) - 1)
            guard from <= to else { continue }
            for r in from...to {
                crossings[r - first].append(top.x + (bottom.x - top.x) * (Float(r) + 0.5 - top.y) / (bottom.y - top.y))
            }
        }
        for (i, xs) in crossings.enumerated() {
            let xs = xs.sorted()
            for k in stride(from: 0, to: xs.count - 1, by: 2) {
                let from = max(0, Int((xs[k] - 0.5).rounded(.up))), to = min(columns, Int((xs[k + 1] - 0.5).rounded(.up)))
                guard from < to else { continue }
                for c in from..<to { values[(first + i) * columns + c] = value }
            }
        }
    }

    /// A line this many pixels wide, with round ends.
    mutating func stroke(_ line: [SIMD2<Float>], _ wide: Float, _ value: UInt8) {
        let reach = max(0.5, wide / 2)
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a, length = (d * d).sum()
            let left = max(0, Int(min(a.x, b.x) - reach)), right = min(columns - 1, Int(max(a.x, b.x) + reach))
            let top = max(0, Int(min(a.y, b.y) - reach)), bottom = min(rows - 1, Int(max(a.y, b.y) + reach))
            guard left <= right, top <= bottom else { continue }
            for r in top...bottom {
                for c in left...right {
                    let p = SIMD2(Float(c) + 0.5, Float(r) + 0.5) - a
                    let t = length > 0 ? min(1, max(0, (p * d).sum() / length)) : 0
                    let off = p - d * t
                    if (off * off).sum() <= reach * reach { values[r * columns + c] = value }
                }
            }
        }
    }

    /// Softer edges, by averaging a square of `2 * reach + 1` twice over.
    func softened(_ reach: Int) -> Mask {
        var out = self
        func pass(_ count: Int, _ lines: Int, _ step: Int, _ jump: Int) {
            out.values.withUnsafeMutableBufferPointer { v in
                var line = [Int](repeating: 0, count: count)
                for l in 0..<lines {
                    for i in 0..<count { line[i] = Int(v[l * jump + i * step]) }
                    var sum = 0
                    for i in -reach..<reach { sum += line[min(count - 1, max(0, i))] }
                    for i in 0..<count {
                        sum += line[min(count - 1, i + reach)]
                        v[l * jump + i * step] = UInt8(sum / (2 * reach + 1))
                        sum -= line[max(0, i - reach)]
                    }
                }
            }
        }
        for _ in 0..<2 {
            pass(columns, rows, 1, columns)
            pass(rows, columns, columns, 1)
        }
        return out
    }
}

public struct LandCover: Sendable {
    public struct Trail: Sendable {
        /// A fire road, rather than a path.
        public var isTrack: Bool
        public var name: String?
        /// East and south on the model.
        var line: [SIMD2<Float>]
    }

    struct Lift: Sendable {
        var kind: String
        var line: [SIMD2<Float>]
    }

    static let longSide = 768

    var wood: Mask
    var bare: Mask
    var water: Mask
    var snow: Mask
    var sand: Mask
    var scrub: Mask
    public var trails: [Trail]
    /// A ski day's lifts, foot to top as the map has them.
    var lifts: [Lift] = []
    /// Streets and buildings, where people built.
    private(set) var city: CityGround
    let reach: SIMD2<Float>
    /// What the region's ground file says, if there is one.
    let ground: GroundData?
    /// The colour of bare ground, three bytes and how sure: a quarter as fine.
    let tint: Tint

    struct Tint: Sendable {
        var columns = 1
        var rows = 1
        /// The colour is already weighed by how sure it is.
        var pixels: [UInt8] = [0, 0, 0, 0]
    }

    public init(model: TerrainModel, streets: PMTiles?, trails pack: PMTiles?, ground source: (any GroundSource)? = nil, ski: PMTiles? = nil) throws {
        let reach = SIMD2(model.reach.x, model.reach.z), long = max(reach.x, reach.y)
        self.reach = reach
        let columns = max(2, Int((Float(Self.longSide) * reach.x / long).rounded())), rows = max(2, Int((Float(Self.longSide) * reach.y / long).rounded()))
        var wood = Mask(columns, rows), bare = wood, water = wood, snow = wood, sand = wood, scrub = wood
        let ground = try source?.ground(model.box, columns: columns, rows: rows)
        func pixel(_ p: SIMD2<Double>) -> SIMD2<Float> { Self.pixel(model.spot(p.x, p.y), reach, wood) }
        func areas(_ layer: String, _ zooms: ClosedRange<Int>, _ each: (String, [[SIMD2<Float>]]) -> Void) throws {
            guard let streets else { return }
            for f in try VectorTile.features(layer, in: model.box, of: streets, zooms: zooms) where f.isArea {
                each(f.tags["kind"]?.text ?? "", f.lines.map { $0.map(pixel) })
            }
        }
        // From space first; then what people drew, which wins.
        if let ground {
            for (i, seen) in ground.classes.enumerated() {
                switch seen {
                case CoverClass.trees, CoverClass.mangrove: wood.values[i] = 255
                case CoverClass.scrub: scrub.values[i] = 255
                case CoverClass.bare: bare.values[i] = 255
                case CoverClass.snow: snow.values[i] = 255
                // In dry country a shadow between two dunes looks like water.
                case CoverClass.water: water.values[i] = ground.region(i)?.isDry == true ? 0 : 255
                default: break
                }
            }
            for (i, isSmooth) in Self.smooth(model, columns, rows).enumerated() where isSmooth && bare.values[i] > 0 && ground.region(i)?.isDry == true {
                (bare.values[i], sand.values[i]) = (0, 255)
            }
        } else {
            try areas("landcover", 0...7) { kind, rings in
                switch kind {
                case "forest": wood.fill(rings, 255)
                case "barren": bare.fill(rings, 255)
                case "glacier": snow.fill(rings, 255)
                default: break
                }
            }
        }
        var open: [[[SIMD2<Float>]]] = [], woods = open, low = open, sands = open
        try areas("landuse", 0...14) { kind, rings in
            switch kind {
            // Many a "forest" is the outline of who looks after the land, rock
            // and lakes and all: seen from space is better where there is that.
            case "forest", "residential": if ground == nil { kind == "forest" ? woods.append(rings) : open.append(rings) }
            case "wood": woods.append(rings)
            case "grassland", "grass", "meadow", "farmland": open.append(rings)
            case "scrub": low.append(rings)
            case "beach", "sand": sands.append(rings)
            case "bare_rock", "scree", "rock": bare.fill(rings, 255)
            case "glacier": snow.fill(rings, 255)
            default: break
            }
        }
        // A gap someone drew in a wood is a clearing, whatever it looks like from space.
        for hole in woods.joined() where Self.isHole(hole) { wood.fill([hole], 0) }
        func only(_ rings: [[SIMD2<Float>]], _ wooded: UInt8, _ low: UInt8, _ sandy: UInt8) {
            wood.fill(rings, wooded)
            scrub.fill(rings, low)
            sand.fill(rings, sandy)
        }
        for rings in woods { only(rings, 255, 0, 0) }
        for rings in open { only(rings, 0, 0, 0) }
        for rings in low { only(rings, 0, 255, 0) }
        for rings in sands { only(rings, 0, 0, 255) }
        try areas("water", 0...14) { _, rings in water.fill(rings, 255) }
        if let ground {
            for (i, seen) in ground.classes.enumerated() {
                // No tree above the woods, however roughly someone drew them.
                if [CoverClass.bare, CoverClass.moss, CoverClass.snow].contains(seen) { wood.values[i] = 0 }
                // A wash or a pan in dry country is drawn as a lake by many, and is seldom one.
                if water.values[i] > 0, seen != CoverClass.water, ground.region(i)?.isDry == true { water.values[i] = 0 }
                if wood.values[i] > 0 || sand.values[i] > 0 || scrub.values[i] > 0 { bare.values[i] = 0 }
            }
        }
        for i in water.values.indices where water.values[i] > 0 { wood.values[i] = 0 }
        lifts = try ski.map { try Self.lifts(model, $0) } ?? []
        let pistes = try ski.map { try Self.pistes(model, $0, wood: &wood, scrub: &scrub, reach) }

        var trails: [Trail] = []
        if let pistes {
            trails = pistes
        } else if let pack {
            for f in try VectorTile.features("trail", in: model.box, of: pack, zooms: 0...14) where !f.isArea && f.tags["closed"]?.number != 1 {
                for line in f.lines where line.count > 1 {
                    for part in model.clear(line.map({ model.spot($0.x, $0.y) })) { trails.append(Trail(isTrack: f.tags["kind"]?.text == "track", name: f.name, line: part)) }
                }
            }
        }
        (self.wood, self.bare, self.water, self.snow, self.trails) = (wood.softened(2), bare.softened(2), water.softened(1), snow.softened(2), trails)
        (self.sand, self.scrub, self.ground) = (sand.softened(2), scrub.softened(2), ground)
        tint = ground.map(Self.tint) ?? Tint()
        // On a ski day streets and lawns stay under the snow; what stands on it is drawn.
        // Tiles that cannot be read as a town are no reason to show nothing.
        let stations = lifts.flatMap { [$0.line.first, $0.line.last].compactMap { $0 } }, isSnowy = ski != nil
        let town = try? streets.map { try CityGround(model: model, streets: $0, columns: columns, rows: rows, isSnowy: isSnowy, stations: stations) }
        city = town ?? CityGround(columns, rows)
    }

    /// The same ground as if nobody had built on it.
    var withoutCity: LandCover {
        var out = self
        out.city = CityGround(columns, rows)
        return out
    }

    /// A ski day's ground: every piste and lift is cut out of the woods, and the
    /// pistes are the lines and the names on it. Summer's trails lie under snow.
    static func pistes(_ model: TerrainModel, _ ski: PMTiles, wood: inout Mask, scrub: inout Mask, _ reach: SIMD2<Float>) throws -> [Trail] {
        let wide = Float(model.unitsPerMetre) * Float(wood.columns) / (2 * reach.x)
        var out: [Trail] = []
        for (layer, metres) in [("lifts", Float(14)), ("pistes", 46)] {
            for f in try VectorTile.features(layer, in: model.box, of: ski, zooms: 11...14) where !f.isArea {
                // Skiing between the trees is just that.
                let isGlade = f.name?.localizedCaseInsensitiveContains("glade") == true
                for line in f.lines where line.count > 1 {
                    let on = line.map { model.spot($0.x, $0.y) }
                    if !isGlade {
                        let cut = on.map { pixel($0, reach, wood) }
                        wood.stroke(cut, metres * wide, 0)
                        scrub.stroke(cut, metres * wide, 0)
                    }
                    if layer == "pistes" { out.append(Trail(isTrack: false, name: f.name, line: on)) }
                }
            }
        }
        return out
    }

    static func lifts(_ model: TerrainModel, _ ski: PMTiles) throws -> [Lift] {
        // One zoom has a lift in several tiles, each with a little of the next.
        try PaintedGround.lifts(ski, model.box).map { lift in Lift(kind: lift.kind, line: lift.line.map { model.spot($0.x, $0.y) }) }
    }

    /// Where no slope for half a kilometre around is steeper than sand can lie.
    /// Bare ground there is dunes or flats; beside a cliff it is rock.
    static func smooth(_ model: TerrainModel, _ columns: Int, _ rows: Int) -> [Bool] {
        var steep = Mask(model.columns, model.rows)
        // Heights are drawn taller than they are, and so are slopes.
        let level = Float(1 / (1 + pow(Double(TerrainModel.exaggeration) * tan(30 * Double.pi / 180), 2)).squareRoot())
        for i in steep.values.indices where model.ground.normals[i * 3 + 1] < level { steep.values[i] = 255 }
        // Averaged twice, one steep place is felt this far away on each side.
        let near = steep.softened(max(1, Int(250 * model.unitsPerMetre / model.unitsPerCell)))
        var out: [Bool] = []
        out.reserveCapacity(columns * rows)
        for r in 0..<rows {
            for c in 0..<columns { out.append(near.values[r * model.rows / rows * model.columns + c * model.columns / columns] < 3) }
        }
        return out
    }

    static func tint(_ ground: GroundData) -> Tint {
        let columns = max(1, ground.columns / 4), rows = max(1, ground.rows / 4)
        var parts = [Mask](repeating: Mask(columns, rows), count: 4)
        for r in 0..<rows {
            for c in 0..<columns {
                let from = (r * ground.rows / rows * ground.columns + c * ground.columns / columns) * 3
                let known = ground.tint[from] > 0 || ground.tint[from + 1] > 0 || ground.tint[from + 2] > 0
                for k in 0..<3 { parts[k].values[r * columns + c] = ground.tint[from + k] }
                parts[3].values[r * columns + c] = known ? 255 : 0
            }
        }
        parts = parts.map { $0.softened(2) }
        var out = Tint(columns: columns, rows: rows, pixels: [])
        out.pixels.reserveCapacity(columns * rows * 4)
        for i in 0..<(columns * rows) { for part in parts { out.pixels.append(part.values[i]) } }
        return out
    }

    /// How high woods go here; above every hill where there are none to tell by.
    func topOfWoods(_ model: TerrainModel) -> Float {
        var heights: [Float] = []
        for r in stride(from: 0, to: rows, by: 6) {
            for c in stride(from: 0, to: columns, by: 6) where wood.values[r * columns + c] > 150 {
                let x = ((Float(c) + 0.5) / Float(columns) * 2 - 1) * reach.x, z = ((Float(r) + 0.5) / Float(rows) * 2 - 1) * reach.y
                if let y = model.height(x: x, z: z) { heights.append(y) }
            }
        }
        guard heights.count > 40 else { return .infinity }
        heights.sort()
        return heights[heights.count * 99 / 100]
    }

    /// Vector tiles wind an area's holes the other way.
    static func isHole(_ ring: [SIMD2<Float>]) -> Bool {
        var area: Float = 0
        for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) { area += a.x * b.y - b.x * a.y }
        return area < 0
    }

    static func pixel(_ p: SIMD2<Float>, _ reach: SIMD2<Float>, _ m: Mask) -> SIMD2<Float> {
        SIMD2((p.x / reach.x + 1) / 2 * Float(m.columns), (p.y / reach.y + 1) / 2 * Float(m.rows))
    }

    func index(_ x: Float, _ z: Float) -> Int {
        let c = min(wood.columns - 1, max(0, Int((x / reach.x + 1) / 2 * Float(wood.columns))))
        let r = min(wood.rows - 1, max(0, Int((z / reach.y + 1) / 2 * Float(wood.rows))))
        return r * wood.columns + c
    }

    public var columns: Int { wood.columns }
    public var rows: Int { wood.rows }

    /// Woods, bare rock, water and snow, four bytes a pixel, for the shader.
    public var pixels: [UInt8] {
        var out = [UInt8](repeating: 0, count: wood.values.count * 4)
        for i in wood.values.indices {
            out[i * 4] = wood.values[i]
            out[i * 4 + 1] = bare.values[i]
            out[i * 4 + 2] = water.values[i]
            out[i * 4 + 3] = snow.values[i]
        }
        return out
    }

    /// Sand, scrub, how built-up it is and the lawns of its parks, four bytes a pixel.
    public var more: [UInt8] {
        var out = [UInt8](repeating: 0, count: sand.values.count * 4)
        for i in sand.values.indices {
            out[i * 4] = sand.values[i]
            out[i * 4 + 1] = scrub.values[i]
            out[i * 4 + 2] = city.built.values[i]
            out[i * 4 + 3] = city.lawn.values[i]
        }
        return out
    }
    public var tintPixels: [UInt8] { tint.pixels }
    public var tintColumns: Int { tint.columns }
    public var tintRows: Int { tint.rows }
}
