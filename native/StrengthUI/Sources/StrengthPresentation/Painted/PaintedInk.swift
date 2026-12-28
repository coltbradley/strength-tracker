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
    case day, dayNames, runs, runNames, lifts, chairs, liftNames, peaks

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .day: "Where you skied"
        case .dayNames: "Names of runs you skied"
        case .runs: "Colours of the runs"
        case .runNames: "Names of the other runs"
        case .lifts: "Lifts"
        case .chairs: "Towers and chairs"
        case .liftNames: "Lift names"
        case .peaks: "Peaks"
        }
    }

    /// What nobody chose yet: the day and how to get around, without the rest.
    public static let usuallyOff: Set<PaintedPart> = [.runNames, .chairs]

    /// Chairs and names go with the lifts they belong to.
    public static func shows(_ part: PaintedPart, off: Set<PaintedPart>) -> Bool {
        !off.contains(part) && !((part == .chairs || part == .liftNames) && off.contains(.lifts))
    }

    /// The saved form, "runNames,chairs". A part this build does not know is dropped.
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
    public func shown(_ marks: [PaintedMark], off: Set<PaintedPart>, tint: RouteTint?) -> [PaintedMark] {
        let kept = marks.filter { PaintedPart.shows($0.part, off: off) }
        guard let tint, let place = marks.lastIndex(where: { $0.part == .day }) else { return kept }
        // The widest solid line of the day is its white edge.
        let edge = marks.compactMap { m -> Float? in
            if m.part == .day, case .line(_, let width, _, 1) = m.ink { width } else { nil }
        }.max() ?? 18
        let pieces = tint.lines.flatMap { piece in seen(piece.line).map { (piece.band, $0) } }
        let coloured = pieces.map { PaintedMark(part: .day, ink: .line($0.1, width: edge, colour: SkiSign.edge, strength: 1)) }
            + pieces.map { PaintedMark(part: .day, ink: .line($0.1, width: edge * 0.68, colour: tint.bands[$0.0].hex(dark: false), strength: 1)) }
        let before = marks[...place].filter { PaintedPart.shows($0.part, off: off) }.count
        return Array(kept[..<before]) + coloured + Self.beside(Array(kept[before...]), edge)
    }

    /// The names of the runs skied lie on the day's line: with colours on it they stand just above.
    private static func beside(_ marks: [PaintedMark], _ edge: Float) -> [PaintedMark] {
        /// One move for a whole word, so its letters keep their distances.
        func above(_ word: [PaintedInk.Letter], _ size: Float) -> SIMD2<Float> {
            guard !word.isEmpty else { return .zero }
            let turn = word[word.count / 2].turn
            return SIMD2(sin(turn), -cos(turn)) * (edge / 2 + size * 0.75)
        }
        var letters: [(at: SIMD2<Float>, move: SIMD2<Float>)] = []
        for m in marks where m.part == .dayNames {
            guard case .word(let word, let size, _, _) = m.ink else { continue }
            let move = above(word, size)
            for l in word { letters.append((l.at, move)) }
        }
        func apart(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { ((a - b) * (a - b)).sum() }
        // A sign goes with the letter next to it.
        func moved(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
            guard let first = points.first, let near = letters.min(by: { apart($0.at, first) < apart($1.at, first) }) else { return points }
            return points.map { $0 + near.move }
        }
        return marks.map { m in
            guard m.part == .dayNames else { return m }
            switch m.ink {
            case .word(let word, let size, let colour, let halo):
                let move = above(word, size)
                return PaintedMark(part: m.part, ink: .word(word.map { .init(text: $0.text, at: $0.at + move, turn: $0.turn) }, size: size, colour: colour, halo: halo))
            case .shape(let points, let colour, let strength): return PaintedMark(part: m.part, ink: .shape(moved(points), colour: colour, strength: strength))
            case .line(let points, let width, let colour, let strength): return PaintedMark(part: m.part, ink: .line(moved(points), width: width, colour: colour, strength: strength))
            }
        }
    }

    /// The parts of a line that no hill hides, in the picture.
    private func seen(_ line: [RouteDrawing.Point]) -> [[SIMD2<Float>]] {
        var out: [[SIMD2<Float>]] = [[]]
        for p in line {
            if let at = place(p), at.isSeen { out[out.count - 1].append(at.at) } else if out.last?.isEmpty == false { out.append([]) }
        }
        return out.filter { $0.count > 1 }
    }

    /// The place in the picture of a point of the route; nil when it is not in the picture.
    public func place(_ p: RouteDrawing.Point) -> (at: SIMD2<Float>, isSeen: Bool)? {
        var best: (at: SIMD2<Float>, isSeen: Bool)?, nearest = Double.infinity
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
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
        let picture = PaintedPicture(ground, view, look)
        var pen = Pen(ground: ground, picture: picture, style: .of(look), signs: signs, advance: advance)
        pen.part = .runs
        for p in ground.pistes { pen.piste(p) }
        var day: [Int: [[SIMD2<Float>]]] = [:]
        for leg in legs where leg.kind != .lift { day[leg.id] = leg.lines.flatMap { pen.track($0) } }
        pen.part = .day
        pen.day(legs.compactMap { leg in day[leg.id].map { (leg.kind, $0) } })
        pen.lifts()
        pen.names(heights, skied: Self.names(ground.pistes, skied: legs.filter { $0.kind == .run }.flatMap(\.lines), near: 30))
        return PaintedMap(width: view.width, height: view.height, pixels: picture.pixels, marks: pen.marks, day: day, way: PaintedWay(lines: way.map { $0.map(pen.stop) }))
    }

    /// The names of the pistes the day's runs went down: most of a piste, or a good part of a run, lies on the other.
    static func names(_ pistes: [PaintedGround.Piste], skied: [[SIMD2<Float>]], near: Float) -> Set<String> {
        // Squares as wide as `near`, so each point looks only around itself.
        func cell(_ p: SIMD2<Float>) -> SIMD2<Int32> { SIMD2(Int32((p.x / near).rounded(.down)), Int32((p.y / near).rounded(.down))) }
        var cells: Set<SIMD2<Int32>> = []
        for line in skied { for p in PaintedView.along(line, near / 2) { cells.insert(cell(p)) } }
        guard !cells.isEmpty else { return [] }
        var length: [String: (on: Int, all: Int)] = [:]
        for p in pistes {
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
    public let marks: [PaintedMark]
    /// Each run and climb of the day (`RouteLeg.id`) where it can be seen.
    public let day: [Int: [[SIMD2<Float>]]]
    public let way: PaintedWay
}

private struct Pen {
    typealias Point = SIMD2<Float>

    let ground: PaintedGround, picture: PaintedPicture, style: PaintedStyle, signs: SkiSigns
    let advance: (Character) -> Float
    private(set) var marks: [PaintedMark] = []
    /// What is being drawn.
    var part = PaintedPart.runs
    /// Where something is already written, in squares of 8 pixels.
    private var used: Set<Int> = []
    private var houses: [Point] = []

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
    private func parts(_ line: [Point], step: Float, up: Float = 0, smooth: Int, slack: Float = 45) -> [[Point]] {
        guard line.count > 1 else { return [] }
        var out: [[Point]] = [], now: [Point] = []
        for p in PaintedView.along(line, step * view.scale) {
            let s = spot(p, up: up, slack: slack)
            if s.isSeen { now.append(s.at) } else {
                if now.count > 3 { out.append(now) }
                now = []
            }
        }
        if now.count > 3 { out.append(now) }
        return out.map { Self.smooth($0, smooth) }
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

    func track(_ line: [Point]) -> [[Point]] { parts(line, step: 8, smooth: 2) }

    mutating func day(_ legs: [(SkiKind, [[Point]])]) {
        let all = legs.flatMap { $0.1 }
        for l in all { put(.line(l.map { $0 + Point(3, 7) * unit }, width: 21 * unit, colour: style.ink, strength: 0.25)) }
        for (wide, colour) in [(Float(20), SkiSign.edge), (13.5, style.track), (4.5, style.trackCore)] {
            for l in all { put(.line(l, width: wide * unit, colour: colour, strength: 1)) }
        }
    }

    // MARK: lifts

    private static let post: Float = 46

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
        for part in parts(l.line, step: 12, smooth: 3) { put(.line(part, width: 6 * unit, colour: style.ink, strength: 0.28)) }
        // A lift's own way across the picture, to hold its two cables apart.
        let a = spot(first).at, b = spot(last).at, way = b - a, length = max(1, (way * way).sum().squareRoot())
        let side = Point(-way.y, way.x) / length * (isBelt ? 0 : 6.5 * unit)
        let cables = parts(l.line, step: 12, up: up * unit, smooth: 5, slack: 25)
        if isBelt {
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
                let foot = spot(points[i]), top = spot(points[i], up: up * unit, slack: 25)
                guard top.isSeen else { continue }
                let n = near(foot.d) * unit, arm = side / max(0.001, 6.5 * unit) * 13 * n
                put(.line([foot.at, top.at], width: 11 * n, colour: SkiSign.edge, strength: 0.9))
                put(.line([foot.at, top.at], width: 6 * n, colour: style.cable, strength: 1))
                put(.line([top.at - arm, top.at + arm], width: 6.5 * n, colour: style.cable, strength: 1))
            }
            part = .lifts
            for c in cables {
                for s in [side, -side] {
                    put(.line(c.map { $0 + s }, width: 7 * unit, colour: SkiSign.edge, strength: 0.8))
                }
                for s in [side, -side] { put(.line(c.map { $0 + s }, width: 3.2 * unit, colour: style.cable, strength: 1)) }
            }
            for (n, i) in stride(from: gap / 2, to: points.count, by: max(2, isCabin ? gap : gap / 2 + gap / 4)).enumerated() {
                var s = spot(points[i], up: up * unit, slack: 25)
                guard s.isSeen else { continue }
                s.at += n % 2 == 0 ? side : -side
                hung.append(s)
            }
            part = .chairs
            for s in hung.sorted(by: { $0.d > $1.d }) { isCabin ? cabin(s) : isDrag ? bar(s) : chair(s) }
        }
        part = .lifts
        for p in [first, last].sorted(by: { view.seen($0).d > view.seen($1).d }) {
            let s = spot(p)
            // Two lifts that meet share a house.
            if s.isSeen, !houses.contains(where: { let d = $0 - s.at; return (d * d).sum().squareRoot() < 34 * unit }) {
                houses.append(s.at)
                station(s)
            }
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

    /// A little house at each end.
    private mutating func station(_ s: Spot) {
        let n = 1.15 * near(s.d) * unit, at = s.at
        func q(_ points: (Float, Float)...) -> [Point] { points.map { at + Point($0.0, $0.1) * n } }
        put(.shape(q((-21, 7), (-21, -14), (-15, -29), (15, -33), (25, -18), (25, 3), (8, 10)), colour: SkiSign.edge, strength: 1))
        put(.shape(q((-17, 4), (-17, -13), (6, -10), (6, 7)), colour: style.plate, strength: 1))
        put(.shape(q((6, 7), (6, -10), (21, -16), (21, 1)), colour: style.cable, strength: 1))
        put(.shape(q((-20, -13), (-11, -26), (13, -29), (6, -9)), colour: "#f4f7fb", strength: 1))
        put(.shape(q((6, -9), (13, -29), (24, -16)), colour: "#c9d3e6", strength: 1))
        put(.shape(q((-10, 5), (-10, -6), (-1, -5), (-1, 6)), colour: "#ffd98a", strength: 1))
    }

    // MARK: words

    mutating func names(_ heights: (Double) -> String, skied: Set<String>) {
        part = .peaks
        for s in ground.summits {
            let at = spot(s.at, slack: 120)
            guard at.isSeen else { continue }
            let words = s.metres > 0 ? [(s.name, Float(54), Float(100)), (heights(s.metres), 31, 56)] : [(s.name, 54, 66)]
            for (text, size, up) in words { flat(text, size * unit, at.at - Point(0, up * unit)) }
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
            _ = [38, 33, 28].contains { along(run.1, name, $0 * unit, plate: false, run.2) }
        }
        part = .liftNames
        var named: Set<String> = []
        let lifts = ground.lifts.compactMap { l in l.name.map { (Self.short($0).uppercased(), parts(l.line, step: 12, up: Self.post * unit, smooth: 5, slack: 25).max { Self.long($0) < Self.long($1) }) } }
        for (name, line) in lifts.sorted(by: { Self.long($0.1 ?? []) > Self.long($1.1 ?? []) }) where !named.contains(name) {
            if let line, [23, 20].contains(where: { along(line, name, $0 * unit, plate: true, nil) }) { named.insert(name) }
        }
        part = .runNames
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
    private mutating func along(_ line: [Point], _ text: String, _ size: Float, plate: Bool, _ difficulty: SkiDifficulty?) -> Bool {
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
            var s = from, spots: [(Point, Float)] = [], taken: [Int] = [], fits = true
            for w in wide {
                let m = s + w / 2, d = at(m + size * 0.8) - at(m - size * 0.8), turn = atan2(d.y, d.x), p = at(m)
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
                let base = (0...24).map { at(from - size * 0.3 + (all + size * 0.6) * Float($0) / 24) }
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
