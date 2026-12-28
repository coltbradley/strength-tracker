// What is written and drawn on the painted map: the day, the lifts with their
// towers and chairs, the trail signs and the names. Plain lines, shapes and
// letters, so the app only has to put them down in order. A lift never looks
// like a run: it is a dark cable with towers and a station at each end, and its
// name stands on a dark plate; a run is snow, a sign and a name in the sign's
// colour.

import Foundation

public enum PaintedInk: Sendable, Equatable, Codable {
    public typealias Point = SIMD2<Float>

    public struct Letter: Sendable, Equatable, Codable {
        public var text: String
        /// The middle of the letter, and radians it is turned.
        public var at: Point
        public var turn: Float
    }

    case line([Point], width: Float, colour: String, strength: Float)
    case shape([Point], colour: String, strength: Float)
    /// `halo` is the white edge around each letter; 0 for none.
    case word([Letter], size: Float, colour: String, halo: Float)
}

/// A part of the painted map that can be turned off. The landscape itself always shows.
public enum PaintedPart: String, CaseIterable, Sendable, Identifiable, Codable {
    case day, dayNames, lifts, runs, otherNames, chairs, peaks

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .day: "Where you skied"
        case .dayNames: "Names of your runs and lifts"
        case .lifts: "Lifts"
        case .runs: "Colours of the other runs"
        case .otherNames: "All the other names"
        case .chairs: "Towers and chairs"
        case .peaks: "Peaks"
        }
    }

    /// What nobody chose yet: the day, and the lifts to place it by.
    public static let usuallyOff: Set<PaintedPart> = [.runs, .otherNames, .chairs]

    /// Chairs go with the lifts they hang from.
    public static func shows(_ part: PaintedPart, off: Set<PaintedPart>) -> Bool {
        !off.contains(part) && !(part == .chairs && off.contains(.lifts))
    }

    /// The saved form, "otherNames,chairs". A part this build does not know is dropped.
    public static func read(_ saved: String) -> Set<PaintedPart> {
        Set(saved.split(separator: ",").compactMap { PaintedPart(rawValue: String($0)) })
    }

    public static func write(_ off: Set<PaintedPart>) -> String {
        allCases.filter(off.contains).map(\.rawValue).joined(separator: ",")
    }
}

/// One thing drawn on the painting, and the part it goes with.
public struct PaintedMark: Sendable, Equatable, Codable {
    public var part: PaintedPart
    public var ink: PaintedInk
}

/// Where the day's line lies in the picture, to mark one moment of it.
public struct PaintedWay: Sendable, Equatable, Codable {
    /// Neighbours on one line: where they are on the route, where in the picture, and whether a hill hides them.
    struct Stop: Sendable, Equatable, Codable {
        var x, y: Double
        var at: SIMD2<Float>
        var isSeen: Bool
    }

    var lines: [[Stop]]

    /// What to draw: the marks that are not turned off, and the day's line in the colours of `tint`
    /// instead of its own, still under the lifts and the names.
    /// `strands` moves the colours to where the day's line is drawn.
    public func shown(_ marks: [PaintedMark], off: Set<PaintedPart>, tint: RouteTint?, strands: RouteStrands? = nil) -> [PaintedMark] {
        let kept = marks.filter { PaintedPart.shows($0.part, off: off) }
        guard let tint, let place = marks.lastIndex(where: { $0.part == .day }) else { return kept }
        // The widest solid line of the day is its white edge.
        let edge = marks.compactMap { m -> Float? in
            if m.part == .day, case .line(_, let width, _, 1) = m.ink { width } else { nil }
        }.max() ?? 18
        let blocks = blocks(), pieces = tint.lines.flatMap { piece in
            seen(piece.line, blocks, strands.flatMap { s in piece.on.map(s.knots) }).flatMap { part in
                PaintedTrack(line: PaintedStrand.moved(part, by: edge * 0.68), wide: part.map(\.wide)).pieces.map { (band: piece.band, line: $0.line, wide: $0.wide) }
            }
        }
        let coloured = pieces.map { PaintedMark(part: .day, ink: .line($0.line, width: edge * (0.32 + 0.68 * $0.wide), colour: SkiSign.edge, strength: 1)) }
            + pieces.map { PaintedMark(part: .day, ink: .line($0.line, width: edge * 0.68 * $0.wide, colour: tint.bands[$0.band].hex(dark: false), strength: 1)) }
        let before = marks[...place].filter { PaintedPart.shows($0.part, off: off) }.count
        return Array(kept[..<before]) + coloured + Array(kept[before...])
    }

    /// The parts of a line that no hill hides, in the picture.
    private func seen(_ line: [RouteDrawing.Point], _ blocks: [Block], _ knots: [RouteStrands.Knot]?) -> [[PaintedStrand]] {
        var out: [[PaintedStrand]] = [[]]
        for k in knots ?? line.map({ .init(at: $0, along: 0, lane: 0, wide: 1) }) {
            if let at = Self.place(k.at, blocks), at.isSeen {
                out[out.count - 1].append(PaintedStrand(at: at.at, lane: Float(k.lane), wide: Float(k.wide)))
            } else if out.last?.isEmpty == false { out.append([]) }
        }
        return out.filter { $0.count > 1 }
    }

    /// The place in the picture of a point of the route; nil when it is not in the picture.
    public func place(_ p: RouteDrawing.Point) -> (at: SIMD2<Float>, isSeen: Bool)? { Self.place(p, blocks()) }

    /// A few neighbours and the box round them, so that a long day is not walked for every point.
    private struct Block {
        var stops: ArraySlice<Stop>
        var west, east, north, south: Double

        /// No stop of it is nearer, squared.
        func away(_ p: RouteDrawing.Point) -> Double {
            let x = max(0, west - p.x, p.x - east), y = max(0, north - p.y, p.y - south)
            return x * x + y * y
        }
    }

    private func blocks() -> [Block] {
        lines.flatMap { line in
            stride(from: 0, to: max(0, line.count - 1), by: 40).map { i in
                let stops = line[i...min(i + 40, line.count - 1)], x = stops.map(\.x), y = stops.map(\.y)
                return Block(stops: stops, west: x.min()!, east: x.max()!, north: y.min()!, south: y.max()!)
            }
        }
    }

    private static func place(_ p: RouteDrawing.Point, _ blocks: [Block]) -> (at: SIMD2<Float>, isSeen: Bool)? {
        var best: (at: SIMD2<Float>, isSeen: Bool)?, nearest = Double.infinity
        for block in blocks where block.away(p) < nearest {
            for (a, b) in zip(block.stops, block.stops.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
                let along = (p.x - a.x) * dx + (p.y - a.y) * dy
                let f = length > 0 ? min(1, max(0, along / length)) : 0
                let offX = a.x + dx * f - p.x, offY = a.y + dy * f - p.y, off = offX * offX + offY * offY
                guard off < nearest else { continue }
                nearest = off
                best = (a.at + (b.at - a.at) * Float(f), f < 0.5 ? a.isSeen : b.isSeen)
            }
        }
        // The route is drawn in a square of side 1: further off than this it is another place.
        return nearest < 0.0004 ? best : nil
    }
}

/// A resort seen from its best side, ready to be painted.
public struct PaintedScene: Sendable {
    public static let width = 3_000, height = 2_116

    let ground: PaintedGround
    let view: PaintedView
    private let legs: [(id: Int, kind: SkiKind, lines: [[SIMD2<Float>]])]
    /// The legs gone over the same ground again, as they are drawn: on the first track, and how far beside it.
    private var beside: [Int: [[PaintedStrand]]] = [:]
    /// The whole route, each point with its place on the ground.
    private var way: [[(on: RouteDrawing.Point, at: SIMD2<Float>)]] = []

    /// Nil where the map has no piste or lift.
    public init?(_ route: RouteDrawing, folder: URL, decode: @escaping (Data) throws -> TilePixels) throws {
        guard let ground = try PaintedGround(route, folder: folder, decode: decode) else { return nil }
        self.init(ground, legs: route.legs.map { leg in
            (leg.id, leg.kind, leg.lines.map { $0.map { p in
                let at = route.place(p)
                return ground.spot(lat: at.lat, lon: at.lon)
            } })
        })
        if let strands = route.strands {
            for leg in route.legs where leg.kind != .lift {
                beside[leg.id] = leg.on.map { strands.knots($0).map { k in
                    let at = route.place(k.at)
                    return PaintedStrand(at: ground.spot(lat: at.lat, lon: at.lon), lane: Float(k.lane), wide: Float(k.wide))
                } }
            }
        }
        // Close together, so the marker follows the hill between two points.
        way = route.lines.map { line in
            zip(line, line.dropFirst()).flatMap { a, b -> [RouteDrawing.Point] in
                let n = max(1, Int((route.metres([a, b]) / 12).rounded(.up)))
                return (0..<n).map { RouteDrawing.Point(x: a.x + (b.x - a.x) * Double($0) / Double(n), y: a.y + (b.y - a.y) * Double($0) / Double(n)) }
            } + line.suffix(1)
        }.map { $0.map { p in
            let at = route.place(p)
            return (p, ground.spot(lat: at.lat, lon: at.lon))
        } }
    }

    init(_ ground: PaintedGround, legs: [(id: Int, kind: SkiKind, lines: [[SIMD2<Float>]])], width: Int = PaintedScene.width, height: Int = PaintedScene.height) {
        self.ground = ground
        self.legs = legs
        view = PaintedView.best(ground, width: width, height: height)
    }

    /// `advance` is how wide a letter is at size 1; `heights` writes a summit's metres.
    public func map(_ look: PaintedLook, signs: SkiSigns, heights: (Double) -> String, advance: @escaping (Character) -> Float) -> PaintedMap {
        let picture = PaintedPicture(ground, view, look, trail: legs.filter { $0.kind != .lift }.flatMap(\.lines))
        var pen = Pen(ground: ground, picture: picture, style: .of(look), signs: signs, advance: advance)
        pen.part = .runs
        for p in ground.pistes { pen.piste(p) }
        var day: [Int: [[SIMD2<Float>]]] = [:]
        var tracks: [PaintedTrack] = []
        for leg in legs where leg.kind != .lift {
            let own = (beside[leg.id] ?? leg.lines.map { $0.map { PaintedStrand(at: $0) } }).flatMap { pen.track($0) }
            day[leg.id] = own.map(\.line)
            tracks += own
        }
        pen.part = .day
        pen.day(tracks)
        // A watch that told no lift from a run leaves every lift as good as the next.
        let rode = legs.filter { $0.kind == .lift }.flatMap(\.lines)
        let ridden = Self.names(ground.lifts.map { ($0.name, $0.line) }, along: rode, near: 40)
        pen.ridden = ridden.isEmpty ? nil : ridden
        pen.lifts()
        pen.names(heights, skied: Self.names(ground.pistes.map { ($0.name, $0.line) }, along: legs.filter { $0.kind == .run }.flatMap(\.lines), near: 30))
        return PaintedMap(width: view.width, height: view.height, pixels: picture.pixels, front: picture.front, marks: pen.marks, day: day, way: PaintedWay(lines: way.map { $0.map(pen.stop) }))
    }

    /// The names of the pistes or lifts the day went over: most of one, or a good part of a run, lies on the other.
    static func names(_ ways: [(name: String?, line: [SIMD2<Float>])], along skied: [[SIMD2<Float>]], near: Float) -> Set<String> {
        // Squares as wide as `near`, so each point looks only around itself.
        func cell(_ p: SIMD2<Float>) -> SIMD2<Int32> { SIMD2(Int32((p.x / near).rounded(.down)), Int32((p.y / near).rounded(.down))) }
        var cells: Set<SIMD2<Int32>> = []
        for line in skied { for p in PaintedView.along(line, near / 2) { cells.insert(cell(p)) } }
        guard !cells.isEmpty else { return [] }
        var length: [String: (on: Int, all: Int)] = [:]
        for p in ways {
            guard let name = p.name else { continue }
            for q in PaintedView.along(p.line, near / 2) {
                let c = cell(q)
                let isOn = (-1...1).contains { x in (-1...1).contains { y in cells.contains(c &+ SIMD2(Int32(x), Int32(y))) } }
                length[name, default: (0, 0)].all += 1
                if isOn { length[name]!.on += 1 }
            }
        }
        // 300 m of a long piste count as skied; crossing one does not.
        return Set(length.filter { Double($0.value.on) > Double($0.value.all) * 0.5 || $0.value.on >= 20 }.keys)
    }
}

public struct PaintedMap: Sendable {
    public let width: Int
    public let height: Int
    /// Four bytes a pixel, before anything is drawn on it.
    public let pixels: [UInt8]
    /// In the order they are put down.
    /// What stands in front of the day's line (`PaintedPicture.front`), to be painted again over it.
    public let front: [UInt8]
    public let marks: [PaintedMark]
    /// Each run and climb of the day (`RouteLeg.id`) where it can be seen.
    public let day: [Int: [[SIMD2<Float>]]]
    public let way: PaintedWay
}

/// A point of the day's line, and how far beside the first time over the same ground.
struct PaintedStrand {
    var at: SIMD2<Float>
    var lane: Float = 0
    var wide: Float = 1

    /// Points `step` apart.
    static func along(_ line: [PaintedStrand], _ step: Float) -> [PaintedStrand] {
        guard let first = line.first, let last = line.last else { return [] }
        var out = [first], left = step
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b.at - a.at, long = (d * d).sum().squareRoot()
            var at = left
            while at < long {
                let f = at / long
                out.append(PaintedStrand(at: a.at + d * f, lane: a.lane + (b.lane - a.lane) * f, wide: a.wide + (b.wide - a.wide) * f))
                at += step
            }
            left = at - long
        }
        return out + [last]
    }

    /// Each point moved to its lane, `pitch` for one: to the right of the way it goes, where y runs down.
    static func moved(_ line: [PaintedStrand], by pitch: Float) -> [SIMD2<Float>] {
        line.indices.map { i in
            guard line[i].lane != 0 else { return line[i].at }
            let d = line[min(i + 3, line.count - 1)].at - line[max(i - 3, 0)].at, long = (d * d).sum().squareRoot()
            return long > 0 ? line[i].at + SIMD2(-d.y, d.x) / long * line[i].lane * pitch : line[i].at
        }
    }
}

/// One unbroken part of the day's line in the picture, and how wide it is at each point.
struct PaintedTrack {
    var line: [SIMD2<Float>]
    var wide: [Float]

    /// Cut where the width changes.
    var pieces: [(line: [SIMD2<Float>], wide: Float)] {
        var out: [(line: [SIMD2<Float>], wide: Float)] = []
        for i in line.indices.dropFirst() {
            let share = ((wide[i - 1] + wide[i]) * 8).rounded() / 16
            if let last = out.last, last.wide == share { out[out.count - 1].line.append(line[i]) } else { out.append(([line[i - 1], line[i]], share)) }
        }
        return out
    }
}

private struct Pen {
    typealias Point = SIMD2<Float>

    let ground: PaintedGround, picture: PaintedPicture, style: PaintedStyle, signs: SkiSigns
    let advance: (Character) -> Float
    private(set) var marks: [PaintedMark] = []
    /// The lifts of the day; nil where that is not known.
    var ridden: Set<String>?
    /// What is being drawn.
    var part = PaintedPart.runs
    /// Where something is already written, in squares of 8 pixels.
    private var used: Set<Int> = []

    init(ground: PaintedGround, picture: PaintedPicture, style: PaintedStyle, signs: SkiSigns, advance: @escaping (Character) -> Float) {
        (self.ground, self.picture, self.style, self.signs, self.advance) = (ground, picture, style, signs, advance)
    }

    private var view: PaintedView { picture.view }
    /// The design was drawn 3,400 pixels wide.
    private var unit: Float { Float(view.width) / 3_400 }

    private mutating func put(_ ink: PaintedInk) { marks.append(PaintedMark(part: part, ink: ink)) }

    // MARK: places

    func stop(_ p: (on: RouteDrawing.Point, at: Point)) -> PaintedWay.Stop {
        let s = spot(p.at)
        return .init(x: p.on.x, y: p.on.y, at: s.at, isSeen: s.isSeen)
    }

    private struct Spot { var at: Point, d: Float, isSeen: Bool }

    /// `up` is in pixels at the front of the picture.
    private func spot(_ p: Point, up: Float = 0, slack: Float = 45) -> Spot {
        let to = view.seen(p), q = view.pixel(to.u, to.d, ground.height(p.x, p.y)), i = Int(q.x), j = Int(q.y)
        let at = Point(q.x, q.y - up * near(to.d)), k = min(view.height - 1, max(0, Int(at.y)))
        let seen = i >= 0 && i < view.width && j >= 0 && k < view.height && j < view.height + 40 && picture.far[k * view.width + min(view.width - 1, max(0, i))] >= to.d - slack * view.scale
        return Spot(at: at, d: to.d, isSeen: seen)
    }

    /// Things further away are drawn smaller, but never too small to make out.
    private func near(_ d: Float) -> Float { max(0.55, view.depth(d).size / view.size) }

    /// The parts of a line that no hill hides.
    private func parts(_ line: [Point], step: Float, up: Float = 0, ends: Float? = nil, smooth: Int, slack: Float = 45) -> [[Point]] {
        guard line.count > 1 else { return [] }
        var out: [[Point]] = [], now: [Point] = []
        let points = PaintedView.along(line, step * view.scale)
        for (i, p) in points.enumerated() {
            let s = spot(p, up: ends.map { Self.rise(i, points.count, $0, up) } ?? up, slack: slack)
            if s.isSeen { now.append(s.at) } else {
                if now.count > 3 { out.append(now) }
                now = []
            }
        }
        if now.count > 3 { out.append(now) }
        return out.map { Self.smooth($0, smooth) }
    }

    /// A cable comes down to its houses over the last few points.
    private static let descent = 7
    private static func rise(_ i: Int, _ count: Int, _ ends: Float, _ up: Float) -> Float {
        let t = min(1, Float(min(i, count - 1 - i)) / Float(descent))
        return ends + (up - ends) * t * (2 - t)
    }

    /// Without the ends that lie on a house.
    private func outside(_ line: [Point]) -> [Point] {
        func isIn(_ p: Point) -> Bool { picture.houses.contains { $0.covers(p) } }
        let kept = Array(line.drop(while: isIn).reversed().drop(while: isIn).reversed())
        return kept.count > 1 ? kept : []
    }

    /// Averaged along itself; the ends stay.
    private static func smooth(_ line: [Point], _ reach: Int) -> [Point] {
        guard reach > 0, line.count > 4 else { return line }
        var out = line
        for _ in 0..<2 {
            let from = out
            for i in 1..<(from.count - 1) {
                let r = min(reach, i, from.count - 1 - i)
                out[i] = from[(i - r)...(i + r)].reduce(.zero, +) / Float(2 * r + 1)
            }
        }
        return out
    }

    private static func long(_ line: [Point]) -> Float {
        zip(line, line.dropFirst()).reduce(0) { sum, ab in
            let d = ab.1 - ab.0
            return sum + (d * d).sum().squareRoot()
        }
    }

    // MARK: runs

    private func colour(_ d: SkiDifficulty?) -> String { d.flatMap(signs.sign)?.hex ?? style.ink }

    /// Between trees the snow itself is the run. On open snow it needs a line.
    mutating func piste(_ p: PaintedGround.Piste) {
        var open: [[Point]] = [], now: [Point] = []
        for q in PaintedView.along(p.line, 15 * view.scale) {
            let bare = !hasTrees(q)
            if bare { now.append(q) } else {
                if now.count > 5 { open.append(now) }
                now = []
            }
        }
        if now.count > 5 { open.append(now) }
        for part in open.flatMap({ parts($0, step: 15, smooth: 2) }) {
            put(.line(part, width: 9 * unit, colour: SkiSign.edge, strength: 0.75))
            put(.line(part, width: 5 * unit, colour: colour(p.difficulty), strength: 0.8))
        }
    }

    private func hasTrees(_ p: Point) -> Bool {
        guard let woods = ground.woods else { return ground.height(p.x, p.y) < ground.timberline - 40 }
        // A piste through a wood has trees somewhere beside it.
        let r = 70 * view.scale
        return [Point(r, 0), Point(-r, 0), Point(0, r), Point(0, -r)].contains { woods.read(p.x + $0.x, p.y + $0.y) > 0.5 }
    }

    // MARK: the day

    /// The day's line is this wide in the design.
    private static let track: Float = 13.5

    func track(_ line: [PaintedStrand]) -> [PaintedTrack] {
        guard line.count > 1 else { return [] }
        var out: [[PaintedStrand]] = [[]]
        for p in PaintedStrand.along(line, 8 * view.scale) {
            let s = spot(p.at)
            if s.isSeen { out[out.count - 1].append(PaintedStrand(at: s.at, lane: p.lane, wide: p.wide)) } else if out.last?.isEmpty == false { out.append([]) }
        }
        return out.filter { $0.count > 3 }.map { part in
            let calm = zip(Self.smooth(part.map(\.at), 2), part).map { PaintedStrand(at: $0, lane: $1.lane, wide: $1.wide) }
            return PaintedTrack(line: PaintedStrand.moved(calm, by: Self.track * unit), wide: part.map(\.wide))
        }
    }

    mutating func day(_ tracks: [PaintedTrack]) {
        let all = tracks.map(\.line)
        // Its shade on the snow: dark against it, and fading out below.
        for (off, width, strength) in [(Point(5, 11), Float(33), Float(0.16)), (Point(3.5, 7.5), 23, 0.34)] {
            for l in all { put(.line(l.map { $0 + off * unit }, width: width * unit, colour: style.ink, strength: strength)) }
        }
        // Names keep off it.
        for p in all.joined() { used.formUnion(cells(p, 9 * unit) ?? []) }
        // The edge stays as wide on a narrow strand, so there is always snow between two.
        // Its lighter middle lies towards the light, so that it reads as round.
        for (wide, edge, up, colour) in [(Self.track, Float(6.5), Float(0), SkiSign.edge), (Self.track, 0, 0, style.track), (4.5, 0, 2, style.trackCore)] {
            for (l, share) in tracks.flatMap(\.pieces) {
                put(.line(up == 0 ? l : l.map { $0 - Point(0.5, 1) * (up * share * unit) }, width: (wide * share + edge) * unit, colour: colour, strength: 1))
            }
        }
    }

    // MARK: lifts

    /// How high the cable hangs, and how high it goes into a house.
    private static let post: Float = 46, gate: Float = 17

    mutating func lifts() {
        // From the back, so a near lift stands in front of a far one.
        for l in ground.lifts.sorted(by: { depth($0) > depth($1) }) { lift(l) }
    }

    private func depth(_ l: PaintedGround.Lift) -> Float { l.line.map { view.seen($0).d }.reduce(0, +) / Float(l.line.count) }

    private mutating func lift(_ l: PaintedGround.Lift) {
        part = .lifts
        let step = 12 * view.scale, points = PaintedView.along(l.line, step)
        guard points.count > 3, let first = points.first, let last = points.last else { return }
        let isBelt = ["magic_carpet", "rope_tow"].contains(l.kind), isDrag = ["drag_lift", "platter", "t-bar", "j-bar"].contains(l.kind), isCabin = ["gondola", "cable_car", "mixed_lift"].contains(l.kind)
        let up = isBelt ? 5 : Self.post
        // Those of the day in full; the rest only to find one's way by.
        let isRidden = ridden.map { l.name.map($0.contains) ?? false } ?? true
        for part in parts(l.line, step: 12, smooth: 3).map(outside) where isRidden && !part.isEmpty { put(.line(part, width: 6 * unit, colour: style.ink, strength: 0.28)) }
        // A lift's own way across the picture, to hold its two cables apart.
        let a = spot(first).at, b = spot(last).at, way = b - a, length = max(1, (way * way).sum().squareRoot())
        let side = Point(-way.y, way.x) / length * (isBelt ? 0 : 6.5 * unit)
        let low = Self.gate * unit, cables = parts(l.line, step: 12, up: up * unit, ends: isBelt ? nil : low, smooth: 5, slack: 25).map(outside).filter { !$0.isEmpty }
        if isBelt {
            part = .chairs
            for c in cables {
                put(.line(c, width: 11 * unit, colour: SkiSign.edge, strength: 1))
                put(.line(c, width: 7 * unit, colour: style.cable, strength: 1))
            }
        }
        // Towers, spaced by what the picture has room for.
        let gap = max(3, Int((124 * unit / (length / Float(points.count))).rounded()))
        var hung: [Spot] = []
        if !isBelt {
            part = .chairs
            for i in stride(from: gap, to: points.count - gap / 2, by: gap) {
                let foot = spot(points[i]), top = spot(points[i], up: Self.rise(i, points.count, low, up * unit), slack: 25)
                guard top.isSeen else { continue }
                let n = near(foot.d) * unit, arm = side / max(0.001, 6.5 * unit) * 13 * n
                put(.line([foot.at, top.at], width: 11 * n, colour: SkiSign.edge, strength: 0.9))
                put(.line([foot.at, top.at], width: 6 * n, colour: style.cable, strength: 1))
                put(.line([top.at - arm, top.at + arm], width: 6.5 * n, colour: style.cable, strength: 1))
            }
            part = .lifts
            for c in cables where !isRidden {
                put(.line(c, width: 6.5 * unit, colour: SkiSign.edge, strength: 0.55))
                put(.line(c, width: 3 * unit, colour: style.cable, strength: 0.75))
            }
            for c in cables where isRidden {
                for s in [side, -side] {
                    put(.line(c.map { $0 + s }, width: 7 * unit, colour: SkiSign.edge, strength: 0.8))
                }
                for s in [side, -side] { put(.line(c.map { $0 + s }, width: 3.2 * unit, colour: style.cable, strength: 1)) }
            }
            for (n, i) in stride(from: gap / 2, to: points.count, by: max(2, isCabin ? gap : gap / 2 + gap / 4)).enumerated() {
                // None on the way into the house.
                guard min(i, points.count - 1 - i) >= Self.descent else { continue }
                var s = spot(points[i], up: up * unit, slack: 25)
                guard s.isSeen else { continue }
                s.at += n % 2 == 0 ? side : -side
                hung.append(s)
            }
            part = .chairs
            for s in hung.sorted(by: { $0.d > $1.d }) { isCabin ? cabin(s) : isDrag ? bar(s) : chair(s) }
        }
    }

    /// A small bench under the cable, with two to sit on it.
    private mutating func chair(_ s: Spot) {
        let n = 1.9 * near(s.d) * unit, at = s.at
        func p(_ x: Float, _ y: Float) -> Point { at + Point(x, y) * n }
        put(.shape([p(-9, 5), p(9, 5), p(9, 21), p(-9, 21)], colour: SkiSign.edge, strength: 0.9))
        put(.line([p(0, 0), p(0, 9)], width: 2.4 * n, colour: style.cable, strength: 1))
        put(.shape([p(-7, 7), p(7, 7), p(7, 14), p(-7, 14)], colour: style.plate, strength: 1))
        put(.shape([p(-7, 14), p(7, 14), p(5, 19), p(-9, 19)], colour: style.cable, strength: 1))
    }

    private mutating func cabin(_ s: Spot) {
        let n = 1.9 * near(s.d) * unit, at = s.at
        func box(_ x: Float, _ y0: Float, _ y1: Float) -> [Point] {
            [Point(-x + 3, y0), Point(x - 3, y0), Point(x, y0 + 3), Point(x, y1 - 3), Point(x - 3, y1), Point(-x + 3, y1), Point(-x, y1 - 3), Point(-x, y0 + 3)].map { at + $0 * n }
        }
        put(.shape(box(13, 5, 27), colour: SkiSign.edge, strength: 0.95))
        put(.line([at, at + Point(0, 9) * n], width: 2.6 * n, colour: style.cable, strength: 1))
        put(.shape(box(11, 7, 25), colour: style.plate, strength: 1))
        put(.shape([Point(-8, 10), Point(8, 10), Point(8, 16), Point(-8, 16)].map { at + $0 * n }, colour: "#dff1ff", strength: 1))
    }

    private mutating func bar(_ s: Spot) {
        let n = 1.9 * near(s.d) * unit, at = s.at
        put(.line([at, at + Point(0, 17) * n], width: 2.2 * n, colour: style.cable, strength: 1))
        put(.line([at + Point(-6, 17) * n, at + Point(6, 17) * n], width: 4 * n, colour: style.plate, strength: 1))
    }

    mutating func names(_ heights: (Double) -> String, skied: Set<String>) {
        part = .peaks
        for s in ground.summits {
            let at = spot(s.at, slack: 120)
            guard at.isSeen else { continue }
            let words = s.metres > 0 ? [(s.name, Float(54), Float(100)), (heights(s.metres), 31, 56)] : [(s.name, 54, 66)]
            // Together, a little aside where the day's line is in the way.
            let places = [(0, 0), (0, -45), (150, 0), (-150, 0), (0, -90), (260, -20), (-260, -20)] as [(Float, Float)]
            guard let off = places.first(where: { p in words.allSatisfy { fits($0.0, $0.1 * unit, at.at + Point(p.0, p.1 - $0.2) * unit) } }) else { continue }
            for (text, size, up) in words { flat(text, size * unit, at.at + Point(off.0, off.1 - up) * unit) }
        }
        // What matters most takes its place first, so no switch moves another's names.
        var runs: [String: (Float, [Point], SkiDifficulty?)] = [:]
        for p in ground.pistes {
            guard let name = p.name else { continue }
            for part in parts(p.line, step: 12, smooth: 3) {
                let long = Self.long(part)
                if long > runs[name]?.0 ?? 0 { runs[name] = (long, part, p.difficulty) }
            }
        }
        let ordered = runs.sorted { ($0.value.0, $1.key) > ($1.value.0, $0.key) }
        part = .dayNames
        for (name, run) in ordered where skied.contains(name) {
            // Beside the day's line, on whichever side there is room.
            _ = [36, 31, 27].contains { size in
                [1, -1, 1.6, -1.6].contains { along(run.1, name, size * unit, plate: false, run.2, aside: $0 * (13 + size * 0.72) * unit) }
            }
        }
        var named: Set<String> = []
        let lifts = ground.lifts.compactMap { l in l.name.map { (Self.short($0).uppercased(), ridden?.contains($0) ?? true, parts(l.line, step: 12, up: Self.post * unit, smooth: 5, slack: 25).max { Self.long($0) < Self.long($1) }) } }
        for (name, isRidden, line) in lifts.sorted(by: { ($0.1 ? 1 : 0, Self.long($0.2 ?? [])) > ($1.1 ? 1 : 0, Self.long($1.2 ?? [])) }) where !named.contains(name) {
            part = isRidden ? .dayNames : .otherNames
            guard let line else { continue }
            // One that was ridden is named beside its cable when there is no room on it.
            let sides: [Float] = isRidden ? [0, 2, -2, 3, -3] : [0]
            let isNamed = sides.contains { aside in
                [23, 20].contains { (size: Float) in along(line, name, size * unit, plate: true, nil, aside: aside * size * unit) }
            }
            if isNamed { named.insert(name) }
        }
        part = .otherNames
        for (name, run) in ordered where !skied.contains(name) {
            _ = [31, 27, 24].contains { along(run.1, name, $0 * unit, plate: false, run.2) }
        }
    }

    /// "Express" and the like are said by the picture of the lift.
    private static func short(_ name: String) -> String {
        var out = name
        for word in [" Express", " Gondola", " Quad", " Chairlift"] where out.hasSuffix(word) && out.count > word.count + 2 { out.removeLast(word.count) }
        return out
    }

    private func cells(_ at: Point, _ half: Float) -> [Int]? {
        let x0 = Int(at.x - half) / 8, x1 = Int(at.x + half) / 8, y0 = Int(at.y - half) / 8, y1 = Int(at.y + half) / 8
        guard at.x - half > 8, at.y - half > 8, at.x + half < Float(view.width) - 8, at.y + half < Float(view.height) - 8 else { return nil }
        return (y0...y1).flatMap { y in (x0...x1).map { y * 1_000 + $0 } }
    }

    private func fits(_ text: String, _ size: Float, _ middle: Point) -> Bool {
        let half = text.map { advance($0) * size }.reduce(0, +) / 2
        return stride(from: -half, through: half, by: size * 0.5).allSatisfy { x in
            let at = Point(min(max(middle.x + x, size), Float(view.width) - size), max(size, middle.y))
            return cells(at, size * 0.5).map { used.isDisjoint(with: $0) } ?? false
        }
    }

    private mutating func flat(_ text: String, _ size: Float, _ middle: Point) {
        let wide = text.map { advance($0) * size }, all = wide.reduce(0, +)
        var x = min(max(middle.x, all / 2 + 12), Float(view.width) - all / 2 - 12) - all / 2, letters: [PaintedInk.Letter] = [], taken: [Int] = []
        for (c, w) in zip(text, wide) {
            let at = Point(x + w / 2, max(size, middle.y))
            guard let cells = cells(at, size * 0.5), used.isDisjoint(with: cells) else { return }
            taken += cells
            letters.append(.init(text: String(c), at: at, turn: 0))
            x += w
        }
        used.formUnion(taken)
        put(.word(letters, size: size, colour: style.ink, halo: size * 0.12))
    }

    /// Along its line where there is room, a letter at a time.
    private mutating func along(_ line: [Point], _ text: String, _ size: Float, plate: Bool, _ difficulty: SkiDifficulty?, aside: Float = 0) -> Bool {
        var line = line
        guard line.count > 2 else { return false }
        if line[line.count - 1].x < line[0].x { line.reverse() }
        var lengths: [Float] = [0]
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a
            lengths.append(lengths[lengths.count - 1] + (d * d).sum().squareRoot())
        }
        let whole = lengths[lengths.count - 1], sign = plate ? nil : difficulty.flatMap(signs.sign)
        // The plate of a lift begins with a small chair, a run's name with its sign.
        let head: Float = plate || sign != nil ? size * (sign?.mark == .doubleDiamond ? 1.75 : 1.25) : 0
        let wide = (head > 0 ? [head] : []) + text.map { advance($0) * size + size * 0.05 }, all = wide.reduce(0, +)
        guard whole > all * 1.06 else { return false }
        func at(_ s: Float) -> Point {
            let s = min(whole, max(0, s)), i = min(lengths.count - 2, max(0, (lengths.firstIndex { $0 >= s } ?? 1) - 1)), d = lengths[i + 1] - lengths[i]
            return line[i] + (line[i + 1] - line[i]) * (d > 0 ? (s - lengths[i]) / d : 0)
        }
        for share in [0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8] as [Float] {
            let from = whole * share - all / 2
            guard from >= 0, from + all <= whole else { continue }
            // On the line the letters follow it; beside it the word is straight, or its letters would bunch in a bend.
            let middle = from + all / 2, chord = at(from + all) - at(from), straight = chord / max(0.001, (chord * chord).sum().squareRoot())
            let centre = at(middle) + Point(straight.y, -straight.x) * -aside
            func spot(_ m: Float) -> (Point, Float) {
                if aside != 0 { return (centre + straight * (m - middle), atan2(straight.y, straight.x)) }
                let d = at(m + size * 0.8) - at(m - size * 0.8)
                return (at(m), atan2(d.y, d.x))
            }
            var s = from, spots: [(Point, Float)] = [], taken: [Int] = [], fits = true
            for w in wide {
                let (p, turn) = spot(s + w / 2)
                if let last = spots.last?.1, abs(last - turn) > 0.35 { fits = false }
                guard fits, let free = cells(p, size * 0.4), used.isDisjoint(with: free), let mine = cells(p, size * 0.52) else {
                    fits = false
                    break
                }
                taken += mine
                spots.append((p, turn))
                s += w
            }
            guard fits else { continue }
            used.formUnion(taken)
            if plate {
                let base = (0...24).map { spot(from - size * 0.3 + (all + size * 0.6) * Float($0) / 24).0 }
                put(.line(base, width: size * 1.62, colour: SkiSign.edge, strength: 1))
                put(.line(base, width: size * 1.34, colour: style.plate, strength: 1))
            }
            if head > 0 {
                let (p, turn) = spots.removeFirst()
                if let sign { mark(sign, p, size) } else { seat(p, turn, size) }
            }
            let letters = zip(text, spots).map { PaintedInk.Letter(text: String($0), at: $1.0, turn: $1.1) }
            put(.word(letters, size: size, colour: plate ? SkiSign.edge : colour(difficulty), halo: plate ? 0 : size * 0.17))
            return true
        }
        return false
    }

    private mutating func seat(_ at: Point, _ turn: Float, _ size: Float) {
        let c = cos(turn), s = sin(turn), n = size / 26
        func p(_ x: Float, _ y: Float) -> Point { at + Point(x * c - y * s, x * s + y * c) * n }
        put(.line([p(-11, -10), p(11, -10)], width: 3 * n, colour: SkiSign.edge, strength: 1))
        put(.line([p(0, -10), p(0, -2)], width: 3 * n, colour: SkiSign.edge, strength: 1))
        put(.shape([p(-8, -3), p(8, -3), p(8, 5), p(-8, 5)], colour: SkiSign.edge, strength: 1))
        put(.line([p(-10, 9), p(10, 9)], width: 4 * n, colour: SkiSign.edge, strength: 1))
    }

    private mutating func mark(_ sign: SkiSign, _ at: Point, _ size: Float) {
        func shape(_ corners: [SIMD2<Double>], _ box: Point) -> [Point] {
            corners.map { c in
                let off = Point(Float(c.x), Float(c.y)) - Point(0.5, 0.5)
                return at + off * box
            }
        }
        for (high, colour) in [(size * 1.04, SkiSign.edge), (size * 0.82, sign.hex)] {
            let box = Point(high * Float(sign.aspect), high)
            for corners in sign.corners.isEmpty ? [Self.round] : sign.corners {
                put(.shape(shape(corners, box), colour: colour, strength: 1))
            }
        }
        guard sign.mark == .ring else { return }
        let dot: Float = size * 0.82 * Float(SkiSign.dot)
        put(.shape(shape(Self.round, Point(dot, dot)), colour: SkiSign.edge, strength: 1))
    }

    private static let round: [SIMD2<Double>] = (0..<28).map { SIMD2(0.5 + 0.5 * Foundation.cos(Double($0) * .pi / 14), 0.5 + 0.5 * Foundation.sin(Double($0) * .pi / 14)) }
}
