// The ground a resort's painted map is made of: heights, woods, lakes, lifts
// and pistes, in metres east and north of the resort's middle. All of it is
// read from the map's own files on this phone (ST-177, ST-179).

import Foundation

/// Numbers on a square grid, read between its points.
final class Field: @unchecked Sendable {
    let columns: Int, rows: Int
    /// The place of the first number, and metres from one to the next. Rows go north.
    let x: Float, y: Float, step: Float
    let at: UnsafeMutablePointer<Float>

    init(x: Float, y: Float, step: Float, columns: Int, rows: Int, fill: Float = 0) {
        (self.x, self.y, self.step, self.columns, self.rows) = (x, y, step, max(2, columns), max(2, rows))
        at = .allocate(capacity: self.columns * self.rows)
        at.initialize(repeating: fill, count: self.columns * self.rows)
    }

    deinit { at.deallocate() }

    var count: Int { columns * rows }

    /// Past the edge it is as at the edge.
    @inline(__always) func read(_ px: Float, _ py: Float) -> Float {
        let u = min(max((px - x) / step, 0), Float(columns) - 1.001), v = min(max((py - y) / step, 0), Float(rows) - 1.001)
        let i = Int(u), j = Int(v), a = u - Float(i), b = v - Float(j), k = j * columns + i
        let low = at[k] + (at[k + 1] - at[k]) * a, high = at[k + columns] + (at[k + columns + 1] - at[k + columns]) * a
        return low + (high - low) * b
    }

    /// Metres to the nearest edge; below nothing outside.
    @inline(__always) func inside(_ px: Float, _ py: Float) -> Float {
        min(min(px - x, py - y), min(x + step * Float(columns - 1) - px, y + step * Float(rows - 1) - py))
    }

    func like(_ fill: Float = 0) -> Field { Field(x: x, y: y, step: step, columns: columns, rows: rows, fill: fill) }

    func copy() -> Field {
        let out = like()
        out.at.update(from: at, count: count)
        return out
    }

    /// Averaged over a square of `2 * reach + 1`, twice.
    func soften(_ reach: Int) {
        guard reach > 0 else { return }
        var line = [Float](repeating: 0, count: max(columns, rows))
        func pass(_ count: Int, _ lines: Int, _ step: Int, _ jump: Int) {
            for l in 0..<lines {
                for i in 0..<count { line[i] = at[l * jump + i * step] }
                var sum: Double = 0
                for i in -reach..<reach { sum += Double(line[min(count - 1, max(0, i))]) }
                for i in 0..<count {
                    sum += Double(line[min(count - 1, i + reach)])
                    at[l * jump + i * step] = Float(sum / Double(2 * reach + 1))
                    sum -= Double(line[max(0, i - reach)])
                }
            }
        }
        for _ in 0..<2 {
            pass(columns, rows, 1, columns)
            pass(rows, columns, columns, 1)
        }
    }

    /// Metres to the nearest number above a half, near enough for a picture.
    func distances() -> Field {
        let out = like(1e6), straight = step, across = step * 1.41421
        for i in 0..<count where at[i] > 0.5 { out.at[i] = 0 }
        let d = out.at
        for j in 0..<rows {
            for i in 0..<columns {
                let k = j * columns + i
                var v = d[k]
                if i > 0 { v = min(v, d[k - 1] + straight) }
                if j > 0 {
                    v = min(v, d[k - columns] + straight)
                    if i > 0 { v = min(v, d[k - columns - 1] + across) }
                    if i < columns - 1 { v = min(v, d[k - columns + 1] + across) }
                }
                d[k] = v
            }
        }
        for j in stride(from: rows - 1, through: 0, by: -1) {
            for i in stride(from: columns - 1, through: 0, by: -1) {
                let k = j * columns + i
                var v = d[k]
                if i < columns - 1 { v = min(v, d[k + 1] + straight) }
                if j < rows - 1 {
                    v = min(v, d[k + columns] + straight)
                    if i < columns - 1 { v = min(v, d[k + columns + 1] + across) }
                    if i > 0 { v = min(v, d[k + columns - 1] + across) }
                }
                d[k] = v
            }
        }
        return out
    }
}

public struct PaintedGround: Sendable {
    typealias Point = SIMD2<Float>

    struct Piste: Sendable {
        var name: String?
        var difficulty: SkiDifficulty?
        var line: [Point]
        /// Skiing between the trees is just that: no gap is cut for it.
        var isGlade: Bool
    }

    struct Lift: Sendable {
        var name: String?
        var kind: String
        var line: [Point]
    }

    struct Summit: Sendable {
        var name: String
        var metres: Double
        var at: Point
    }

    /// The middle, in `Mercator` units, and metres in one of them.
    let middle: SIMD2<Double>, metres: Double
    let near: Field, far: Field
    /// Metres inside the shore of a large lake; below nothing on land.
    let shore: Field
    /// How open it is, from 0 in the woods to 1 on a piste or under a lift.
    let clear: Field
    /// The same with a wide edge: how much light gets past the trees beside a piste.
    let bank: Field
    /// How deep a place lies among what is around it: 1 in a gully or a valley, -1 on a crest, 0 on an even slope.
    let hollow: Field
    /// How far from everything skied, from 0 to 1.
    let away: Field
    /// Where trees grow, from 0 to 1, if the map says so.
    let woods: Field?
    /// No tree above this.
    let timberline: Float
    let pistes: [Piste]
    let lifts: [Lift]
    let summits: [Summit]
    /// Large resorts are drawn with larger trees: how large, with 1 for one 4 km across.
    let scale: Float
    let lowest: Float, highest: Float

    @inline(__always) func height(_ x: Float, _ y: Float) -> Float {
        let edge = near.inside(x, y) / 600
        if edge <= 0 { return far.read(x, y) }
        let h = near.read(x, y)
        return edge >= 1 ? h : h * edge + far.read(x, y) * (1 - edge)
    }

    func spot(_ x: Double, _ y: Double) -> Point { Point(Float((x - middle.x) * metres), Float((middle.y - y) * metres)) }

    func spot(lat: Double, lon: Double) -> Point { spot(Mercator.x(lon), Mercator.y(lat)) }

    /// Nil where the map has no piste or lift by the day's line.
    public init?(_ route: RouteDrawing, folder: URL, decode: @escaping (Data) throws -> TilePixels) throws {
        let (sw, ne) = route.corners
        guard let box = TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon) else { return nil }
        try self.init(box, day: route.lines.flatMap { $0 }.map { p in
            let at = route.place(p)
            return SIMD2(Mercator.x(at.lon), Mercator.y(at.lat))
        }, folder: folder, decode: decode)
    }

    /// `day` is where someone skied: a valley can hold four resorts.
    init?(_ box: TerrainBox, day: [SIMD2<Double>], folder: URL, decode: @escaping (Data) throws -> TilePixels) throws {
        func pack(_ name: String) throws -> PMTiles? {
            let file = folder.appendingPathComponent("\(name).pmtiles")
            return FileManager.default.fileExists(atPath: file.path) ? try PMTiles(file: file) : nil
        }
        guard let ski = try pack("ski"), let terrain = try pack("terrain") else { return nil }
        let metres = box.metres
        // The whole resort, not only what was skied that day.
        var wide = box
        let more = max(max(box.width, box.height) * 0.45, 1_600 / metres)
        wide.columns += 2 * Int(more / box.cell)
        wide.rows += 2 * Int(more / box.cell)
        wide.west -= more
        wide.north -= more
        let ways = try Self.ways(ski, wide).around(day, metres: metres)
        let all = ways.pistes.flatMap(\.line) + ways.lifts.flatMap(\.line)
        guard all.count > 1 else { return nil }
        let low = SIMD2(all.map(\.x).min()!, all.map(\.y).min()!), high = SIMD2(all.map(\.x).max()!, all.map(\.y).max()!)
        let middle = (low + high) / 2, reach = SIMD2(Float((high.x - low.x) * metres / 2), Float((high.y - low.y) * metres / 2))
        self.middle = middle
        self.metres = metres
        func place(_ p: SIMD2<Double>) -> Point { Point(Float((p.x - middle.x) * metres), Float((middle.y - p.y) * metres)) }
        pistes = ways.pistes.map { Piste(name: $0.name, difficulty: $0.difficulty, line: $0.line.map(place), isGlade: $0.isGlade) }
        lifts = ways.lifts.map { Lift(name: $0.name, kind: $0.kind, line: $0.line.map(place)) }
        scale = min(3, max(0.45, max(reach.x, reach.y) * 2 / 4_600))

        let room: Float = 1_900 * max(1, scale), step = max(5, max(reach.x + room, reach.y + room) / 560)
        near = Field(x: -reach.x - room, y: -reach.y - room, step: step, columns: Int((reach.x + room) * 2 / step) + 1, rows: Int((reach.y + room) * 2 / step) + 1)
        far = Field(x: -52_000, y: -52_000, step: 100, columns: 1_041, rows: 1_041)
        let frame = Frame(middle: middle, metres: metres)
        try frame.heights(terrain, into: far, zooms: 5...10, decode)
        near.fill(from: far)
        try frame.heights(terrain, into: near, zooms: 10...min(terrain.maxZoom, 13), decode)
        near.soften(1)

        let streets = try pack("streets")
        let water = far.like()
        if let streets { try frame.areas(streets, "water", into: water, zooms: 5...10) { _ in 1 } }
        shore = Self.shore(water)

        let ground = near
        var heights: [Float] = []
        for l in pistes.map(\.line) + lifts.map(\.line) { for p in l { heights.append(ground.read(p.x, p.y)) } }
        lowest = heights.min()!
        highest = heights.max()!

        // The woods.
        let seen = Field(x: near.x, y: near.y, step: near.step * 2, columns: near.columns / 2, rows: near.rows / 2)
        if let cover = try? pack("ground"), let pack = try? GroundPack(cover, decode: decode),
           let found = try? pack.ground(frame.box(seen, box), columns: seen.columns, rows: seen.rows) {
            for j in 0..<seen.rows {
                for i in 0..<seen.columns where found.classes[(seen.rows - 1 - j) * seen.columns + i] == CoverClass.trees { seen.at[j * seen.columns + i] = 1 }
            }
        } else if let streets {
            try frame.areas(streets, "landcover", into: seen, zooms: 5...7) { $0 == "forest" ? 1 : nil }
            try frame.areas(streets, "landuse", into: seen, zooms: 10...14) { ["forest", "wood"].contains($0) ? 1 : ["grassland", "meadow", "farmland", "bare_rock", "scree", "glacier"].contains($0) ? 0 : nil }
        }
        var tall: [Float] = []
        for k in stride(from: 0, to: seen.count, by: 7) where seen.at[k] > 0.5 {
            tall.append(near.read(seen.x + Float(k % seen.columns) * seen.step, seen.y + Float(k / seen.columns) * seen.step))
        }
        tall.sort()
        let share = Float(tall.count * 7) / Float(seen.count), usual = Self.timberline(Mercator.lat(middle.y))
        timberline = share > 0.08 ? min(usual + 400, tall[tall.count * 98 / 100] + 60) : usual
        // Where hardly a wood is drawn, nobody drew them: height tells instead.
        if share > 0.2 { seen.soften(1) }
        woods = share > 0.2 ? seen : nil

        let cut = near.like(), under = near.like(), s = scale.squareRoot()
        for p in pistes where !p.isGlade { cut.draw(p.line, 1) }
        for l in lifts { under.draw(l.line, 1) }
        let off = cut.distances(), below = under.distances(), grain = Grain(5)
        let open = near.like(), gone = near.like()
        for k in 0..<near.count {
            let x = Float(k % near.columns), y = Float(k / near.columns)
            let half = (36 + 19 * (grain.at(x * near.step / 160, y * near.step / 160) + grain.at(x * near.step / 72, y * near.step / 72) / 2)) * s
            open.at[k] = max(min(1, max(0, (half - off.at[k]) / 9 + 0.5)), min(0.8, max(0, (11 * s - below.at[k]) / 9 + 0.5)))
            gone.at[k] = min(1, max(0, (min(off.at[k], below.at[k]) - 650 * scale) / (2_000 * scale)))
        }
        gone.soften(Int(110 * scale / near.step))
        (clear, away) = (open, gone)
        bank = open.copy()
        bank.soften(max(1, Int(11 * s / near.step)))
        hollow = Self.hollow(near, scale)

        var peaks: [Summit] = []
        if let streets {
            peaks = try Peak.inside(wide, streets: streets).map { Summit(name: $0.name, metres: $0.elevationM ?? 0, at: place(SIMD2($0.x, $0.y))) }
        }
        summits = peaks
    }

    /// How far the ground around a place stands over it, close by and wide, on average.
    static func hollow(_ ground: Field, _ scale: Float) -> Field {
        let out = ground.like()
        for (far, share) in [(Float(45), Float(0.35)), (170, 0.65)] {
            let around = ground.copy(), cells = max(1, Int(far * scale / ground.step))
            around.soften(cells)
            let usual = Float(cells) * ground.step * 0.14
            for k in 0..<out.count { out.at[k] += tanh((around.at[k] - ground.at[k]) / usual) * share }
        }
        return out
    }

    // MARK: what is read

    private struct Ways {
        var pistes: [(name: String?, difficulty: SkiDifficulty?, line: [SIMD2<Double>], isGlade: Bool)] = []
        var lifts: [(name: String?, kind: String, line: [SIMD2<Double>])] = []

        /// Those joined to where the day went, by no more than this between
        /// one and the next.
        static let gapM = 450.0

        func around(_ day: [SIMD2<Double>], metres: Double) -> Ways {
            struct Cell: Hashable { var x: Int, y: Int }
            let side = Self.gapM / metres
            func cells(_ line: [SIMD2<Double>]) -> Set<Cell> {
                var out: Set<Cell> = []
                for (a, b) in zip(line, line.dropFirst()) {
                    let d = b - a, n = max(1, Int(((d * d).sum().squareRoot() / side * 3).rounded(.up)))
                    for k in 0...n {
                        let p = a + d * (Double(k) / Double(n))
                        out.insert(Cell(x: Int((p.x / side).rounded(.down)), y: Int((p.y / side).rounded(.down))))
                    }
                }
                return out
            }
            let all = pistes.map { cells($0.line) } + lifts.map { cells($0.line) }
            var reached = Set(day.map { Cell(x: Int(($0.x / side).rounded(.down)), y: Int(($0.y / side).rounded(.down))) }), kept = [Bool](repeating: false, count: all.count), grows = true
            while grows {
                grows = false
                for (i, own) in all.enumerated() where !kept[i] {
                    guard own.contains(where: { c in (-1...1).contains { dx in (-1...1).contains { reached.contains(Cell(x: c.x + dx, y: c.y + $0)) } } }) else { continue }
                    kept[i] = true
                    reached.formUnion(own)
                    grows = true
                }
            }
            guard kept.contains(true) else { return self }
            return Ways(pistes: pistes.enumerated().filter { kept[$0.offset] }.map(\.element), lifts: lifts.enumerated().filter { kept[pistes.count + $0.offset] }.map(\.element))
        }
    }

    /// The lifts in a box, each whole.
    static func lifts(_ ski: PMTiles, _ box: TerrainBox) throws -> [(kind: String, line: [SIMD2<Double>])] { try ways(ski, box).lifts.map { ($0.kind, $0.line) } }

    /// Whole ways: the tiles cut them, and a lift is one thing from foot to top.
    private static func ways(_ ski: PMTiles, _ box: TerrainBox) throws -> Ways {
        var out = Ways()
        let near = 6 / box.metres
        func whole(_ layer: String) throws -> [(tags: VectorTile.Feature, line: [SIMD2<Double>])] {
            var groups: [String: [(VectorTile.Feature, [SIMD2<Double>])]] = [:]
            for f in try VectorTile.features(layer, in: box, of: ski, zooms: 10...14) where !f.isArea {
                for l in f.lines where l.count > 1 { groups["\(f.name ?? "")|\(f.tags["difficulty"]?.text ?? "")|\(f.tags["kind"]?.text ?? "")", default: []].append((f, l)) }
            }
            return groups.sorted { $0.key < $1.key }.flatMap { _, parts in joined(parts, near) }
        }
        for (f, line) in try whole("pistes") {
            out.pistes.append((f.name ?? f.tags["ref"]?.text, f.tags["difficulty"]?.text.flatMap(SkiDifficulty.init), line, f.name?.localizedCaseInsensitiveContains("glade") == true))
        }
        for (f, line) in try whole("lifts") { out.lifts.append((f.name, f.tags["kind"]?.text ?? "chair_lift", line)) }
        return out
    }

    /// Parts that a tile's edge cut, end to end again. Tiles overlap, so an end
    /// can lie a little inside the next part.
    private static func joined<T>(_ parts: [(T, [SIMD2<Double>])], _ near: Double) -> [(T, [SIMD2<Double>])] {
        var left = parts, out: [(T, [SIMD2<Double>])] = []
        func off(_ p: SIMD2<Double>, _ line: [SIMD2<Double>]) -> (Double, Int, Double) {
            var best = (Double.infinity, 0, 0.0)
            for i in 0..<(line.count - 1) {
                let d = line[i + 1] - line[i], long = (d * d).sum(), t = long > 0 ? min(1, max(0, ((p - line[i]) * d).sum() / long)) : 0
                let q = p - line[i] - d * t, far = (q * q).sum().squareRoot()
                if far < best.0 { best = (far, i, t) }
            }
            return best
        }
        while let part = left.popLast() {
            let what = part.0
            var line = part.1
            var again = true
            while again {
                again = false
                for (k, other) in left.enumerated() {
                    for next in [other.1, other.1.reversed()] {
                        // This line's end lies on the other: go on along the other from there.
                        let a = off(line[line.count - 1], next)
                        if a.0 < near, off(next[next.count - 1], line).0 > near {
                            line += next[(a.1 + 1)...]
                        } else {
                            let b = off(line[0], next)
                            guard b.0 < near, off(next[0], line).0 > near else { continue }
                            line = next[...b.1] + line
                        }
                        left.remove(at: k)
                        again = true
                        break
                    }
                    if again { break }
                }
            }
            // What lies wholly on a line already there is the overlap itself.
            if !out.contains(where: { o in line.allSatisfy { off($0, o.1).0 < near } }) { out.append((what, line)) }
        }
        return out
    }

    /// Lakes of more than about a square kilometre and a half; a pond is snow.
    private static func shore(_ water: Field) -> Field {
        var mark = [Int32](repeating: 0, count: water.count), next: Int32 = 0, stack: [Int] = []
        let c = water.columns
        for start in 0..<water.count where water.at[start] > 0.5 && mark[start] == 0 {
            next += 1
            mark[start] = next
            stack = [start]
            var all = [start]
            while let k = stack.popLast() {
                for n in [k - 1, k + 1, k - c, k + c] where n >= 0 && n < water.count && abs(n % c - k % c) <= 1 && water.at[n] > 0.5 && mark[n] == 0 {
                    mark[n] = next
                    stack.append(n)
                    all.append(n)
                }
            }
            if all.count < 150 { for k in all { water.at[k] = 0 } }
        }
        let land = water.like()
        for k in 0..<water.count { land.at[k] = 1 - water.at[k] }
        let inside = land.distances(), outside = water.distances()
        for k in 0..<water.count { inside.at[k] = min(4_000, inside.at[k]) - min(4_000, outside.at[k]) }
        return inside
    }

    /// Roughly where trees end, for a map that does not say.
    static func timberline(_ lat: Double) -> Float {
        let stops: [(Double, Double)] = [(0, 3_700), (30, 3_500), (39, 2_850), (46, 2_100), (52, 1_700), (60, 1_000), (68, 500), (90, 0)]
        let at = abs(lat), i = stops.lastIndex { $0.0 <= at }!, a = stops[i], b = stops[min(i + 1, stops.count - 1)]
        return Float(b.0 > a.0 ? a.1 + (b.1 - a.1) * (at - a.0) / (b.0 - a.0) : a.1)
    }
}

/// Smooth chance from -0.5 to 0.5, the same every time.
struct Grain: Sendable {
    private let values: [Float]
    private static let side = 256

    init(_ seed: UInt64) {
        var dice = Dice(seed)
        values = (0..<(Self.side * Self.side)).map { _ in dice.next() - 0.5 }
    }

    @inline(__always) func at(_ x: Float, _ y: Float) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down), n = Self.side - 1
        let i = Int(fx) & n, j = Int(fy) & n, k = (i + 1) & n, l = (j + 1) & n
        var a = x - fx, b = y - fy
        a = a * a * (3 - 2 * a)
        b = b * b * (3 - 2 * b)
        return values.withUnsafeBufferPointer { v in
            let low = v[j * Self.side + i] + (v[j * Self.side + k] - v[j * Self.side + i]) * a
            let high = v[l * Self.side + i] + (v[l * Self.side + k] - v[l * Self.side + i]) * a
            return low + (high - low) * b
        }
    }
}

extension Field {
    func fill(from other: Field) {
        for j in 0..<rows { for i in 0..<columns { at[j * columns + i] = other.read(x + Float(i) * step, y + Float(j) * step) } }
    }

    func draw(_ line: [SIMD2<Float>], _ value: Float) {
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a, n = max(1, Int((d * d).sum().squareRoot() / step * 1.5))
            for k in 0...n {
                let p = a + d * (Float(k) / Float(n)), i = Int((p.x - x) / step + 0.5), j = Int((p.y - y) / step + 0.5)
                if i >= 0, j >= 0, i < columns, j < rows { at[j * columns + i] = value }
            }
        }
    }
}

/// Reads tiles into fields. A map has its finest tiles only for its own place,
/// and coarser ones reach further: each zoom is laid over the one before.
private struct Frame {
    var middle: SIMD2<Double>
    var metres: Double

    /// The tiles of a zoom that touch a field, and for each the field's columns
    /// and rows in it.
    private func tiles(_ zoom: Int, _ f: Field, _ each: (Int, Int, Range<Int>, Range<Int>) throws -> Void) rethrows {
        let n = 1 << zoom, side = 1 / Double(n)
        let west = middle.x + Double(f.x) / metres, east = west + Double(f.step) * Double(f.columns - 1) / metres
        let south = middle.y - Double(f.y) / metres, north = south - Double(f.step) * Double(f.rows - 1) / metres
        let step = Double(f.step) / metres
        for ty in max(0, Int(north / side))...min(n - 1, Int(south / side)) {
            for tx in max(0, Int(west / side))...min(n - 1, Int(east / side)) {
                let i0 = max(0, Int(((Double(tx) * side - west) / step).rounded(.up))), i1 = min(f.columns, Int(((Double(tx + 1) * side - west) / step).rounded(.up)))
                let j0 = max(0, Int(((south - Double(ty + 1) * side) / step).rounded(.up))), j1 = min(f.rows, Int(((south - Double(ty) * side) / step).rounded(.up)))
                if i0 < i1, j0 < j1 { try each(tx, ty, i0..<i1, j0..<j1) }
            }
        }
    }

    func heights(_ pack: PMTiles, into f: Field, zooms: ClosedRange<Int>, _ decode: @escaping (Data) throws -> TilePixels) throws {
        let side = TerrainGrid.side
        for zoom in zooms where zoom <= pack.maxZoom {
            let world = Double((1 << zoom) * side)
            try tiles(zoom, f) { tx, ty, columns, rows in
                guard let data = try pack.tile(z: zoom, x: tx, y: ty) else { return }
                let image = try decode(data)
                guard image.side == side, image.rgba.count == side * side * 4 else { throw TerrainGrid.Failure.damaged }
                image.rgba.withUnsafeBufferPointer { p in
                    func one(_ x: Int, _ y: Int) -> Float { TerrainGrid.metres(p[(y * side + x) * 4], p[(y * side + x) * 4 + 1], p[(y * side + x) * 4 + 2]) }
                    for j in rows {
                        let my = middle.y - (Double(f.y) + Double(j) * Double(f.step)) / metres
                        let v = min(Double(side) - 1.001, max(0, my * world - Double(ty * side) - 0.5)), y = Int(v), b = Float(v - Double(y))
                        for i in columns {
                            let mx = middle.x + (Double(f.x) + Double(i) * Double(f.step)) / metres
                            let u = min(Double(side) - 1.001, max(0, mx * world - Double(tx * side) - 0.5)), x = Int(u), a = Float(u - Double(x))
                            let h = (one(x, y) * (1 - a) + one(x + 1, y) * a) * (1 - b) + (one(x, y + 1) * (1 - a) + one(x + 1, y + 1) * a) * b
                            if !h.isNaN { f.at[j * f.columns + i] = h > -40 ? max(0, h) : h }
                        }
                    }
                }
            }
        }
    }

    /// `value` is what an area of a kind sets, or nil to leave it.
    func areas(_ pack: PMTiles, _ layer: String, into f: Field, zooms: ClosedRange<Int>, value: (String) -> Float?) throws {
        for zoom in zooms where zoom <= pack.maxZoom {
            // Finer tiles than the field can show say nothing more.
            guard metres / Double(1 << zoom) > Double(f.step) * 40 else { continue }
            try tiles(zoom, f) { tx, ty, columns, rows in
                guard let tile = try pack.tile(z: zoom, x: tx, y: ty) else { return }
                var mask = Mask(columns.count, rows.count)
                if layer != "water" {
                    for j in 0..<rows.count { for i in 0..<columns.count { mask.values[j * columns.count + i] = UInt8(f.at[(rows.lowerBound + j) * f.columns + columns.lowerBound + i] * 255) } }
                }
                for a in try VectorTile.read(tile, layer, z: zoom, x: tx, y: ty) where a.isArea {
                    guard let v = value(a.tags["kind"]?.text ?? "") else { continue }
                    mask.fill(a.lines.map { $0.map { p in
                        SIMD2(Float((p.x - middle.x) * metres - Double(f.x)) / f.step - Float(columns.lowerBound) + 0.5,
                              Float((middle.y - p.y) * metres - Double(f.y)) / f.step - Float(rows.lowerBound) + 0.5)
                    } }, UInt8(v * 255))
                }
                for j in 0..<rows.count { for i in 0..<columns.count { f.at[(rows.lowerBound + j) * f.columns + columns.lowerBound + i] = Float(mask.values[j * columns.count + i]) / 255 } }
            }
        }
    }

    /// The same piece of ground as a box of cells.
    func box(_ f: Field, _ like: TerrainBox) -> TerrainBox {
        var out = like
        out.cell = Double(f.step) / metres
        (out.columns, out.rows) = (f.columns + 1, f.rows + 1)
        out.west = middle.x + Double(f.x) / metres
        out.north = middle.y - (Double(f.y) + Double(f.rows) * Double(f.step)) / metres
        return out
    }
}
