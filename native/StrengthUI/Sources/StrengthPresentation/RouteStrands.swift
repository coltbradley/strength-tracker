// Going over the same ground again. From afar it is one line, a little wider
// each time; come close, where there is room, it opens into the passes side by
// side, as a skier's tracks lie. The first time over is the line the others lie
// along. Only what is drawn moves: the playhead, distances and times stay with
// the route itself. Pure geometry, made once with the route.

import Foundation

/// A part of the route: which line, and between which metres along it.
public struct RouteSpan: Equatable, Sendable {
    var line: Int
    var from: Double
    var to: Double
}

/// Which time over the same ground a place of the route is.
public struct RoutePass: Equatable, Sendable {
    /// The stretch of ground, counted from 1 along the route.
    public var ground: Int
    public var time: Int
    public var times: Int

    /// "2nd of 4 times here".
    public var words: String {
        let teen = (11...13).contains(time % 100), end = teen ? "th" : [1: "st", 2: "nd", 3: "rd"][time % 10] ?? "th"
        return "\(time)\(end) of \(times) times here"
    }
}

public struct RouteStrands: Equatable, Sendable {
    /// More times over one place than this only fill the band.
    static let most = 4
    /// How far apart two passes over one track may be recorded, in metres; a
    /// pass that has begun may stray a little further.
    static let near = 16.0, stray = 24.0
    /// Shorter than this is a crossing, and this near along the way is a bend.
    static let shortest = 80.0, bend = 150.0
    private static let step = 10.0, ramp = 45.0
    /// Gone from the track for less than this, a pass still counts there.
    private static let gap = 100.0
    /// The line they share, rounded so that strands beside it keep their distance in its bends.
    private static let fine = 5.0

    /// Metres in a point of the screen: from `shut` on they are one line, from `open` on side by side.
    static let shut = 4.0, open = 2.0

    /// How far the strands have opened, 0 to 1, at a scale.
    static func opened(metresPerPoint: Double) -> Double { min(1, max(0, log2(shut / metresPerPoint) / log2(shut / open))) }

    /// The one line's width where strands `wide` lie in it, of a single line; scene.wgsl says the same.
    public static func shutWidth(_ wide: Double) -> Double { 2.7 - 1.7 * wide }

    /// A point as it is drawn: on the track, and how far beside it, to the
    /// right of where it is heading, in widths of a single line.
    struct Knot: Equatable, Sendable {
        var at: RouteDrawing.Point
        var along: Double
        var lane: Double
        /// How wide this strand is, of a single line.
        var wide: Double
        /// From here to the next knot; nil on ground gone over once.
        var pass: RoutePass?
    }

    /// As the route's own lines, in the same order.
    var lines: [[Knot]]

    /// How wide one of `n` strands is, and from the middle of one to the next.
    static func measure(_ n: Double) -> (wide: Double, pitch: Double) {
        let known = [(1.0, 1.0), (0.78, 1.10), (0.64, 0.98), (0.54, 0.90)]
        let i = min(known.count - 2, max(0, Int(n - 1))), f = min(1, max(0, n - 1 - Double(i)))
        return (known[i].0 + (known[i + 1].0 - known[i].0) * f, known[i].1 + (known[i + 1].1 - known[i].1) * f)
    }

    // MARK: made

    private struct Step {
        var x, y, along: Double
        /// Metres since the start of the whole route.
        var far: Double
        var kind = 0
        var dx = 0.0, dy = 0.0
        /// The step of the first pass beside it, how far past it, and the same way along it or back.
        var on: (first: Int, past: Double, turn: Double)?
        var place = 0
    }

    /// Nil where nothing was gone over twice, so such a route is drawn as it always was.
    /// Only the same kind of going counts as again: a run under a lift is no second run.
    init?(_ route: RouteDrawing, kinds: [(span: RouteSpan, kind: Int)] = []) {
        let m = route.metresPerUnit
        var steps: [Step] = [], ends: [Range<Int>] = [], far = 0.0
        for l in route.lines.indices {
            // Evenly spaced, whatever the route's own points are.
            let start = steps.count, long = route.lengths[l].last ?? 0, n = max(1, Int((long / Self.step).rounded(.up)))
            let spans = kinds.filter { $0.span.line == l }.sorted { $0.span.from < $1.span.from }
            var span = 0
            for i in 0...n {
                let along = long * Double(i) / Double(n), p = route.point(l, along)
                while span < spans.count, spans[span].span.to <= along { span += 1 }
                let kind = span < spans.count && spans[span].span.from <= along ? spans[span].kind : 0
                steps.append(Step(x: p.x * m, y: p.y * m, along: along, far: far + along, kind: kind))
            }
            far += long
            ends.append(start..<steps.count)
        }
        for range in ends {
            for i in range {
                let a = steps[max(range.lowerBound, i - 2)], b = steps[min(range.upperBound - 1, i + 2)], d = hypot(b.x - a.x, b.y - a.y)
                if d > 0 { (steps[i].dx, steps[i].dy) = ((b.x - a.x) / d, (b.y - a.y) / d) }
            }
        }

        var passes = [Int](repeating: 0, count: steps.count), again = false
        var firsts: [SIMD2<Int32>: [Int]] = [:]
        func cell(_ x: Double, _ y: Double) -> SIMD2<Int32> { SIMD2(Int32((x / Self.stray).rounded(.down)), Int32((y / Self.stray).rounded(.down))) }

        /// The nearest place of a first pass going the same way or straight back.
        func beside(_ s: Step, _ reach: Double) -> (first: Int, past: Double, turn: Double)? {
            var best: (first: Int, past: Double, turn: Double)?, nearest = reach
            let c = cell(s.x, s.y)
            for cx in Int32(-1)...1 {
                for cy in Int32(-1)...1 {
                    for i in firsts[c &+ SIMD2(cx, cy)] ?? [] {
                        let f = steps[i], way = f.dx * s.dx + f.dy * s.dy
                        guard f.kind == s.kind, abs(way) > 0.75, s.far - f.far > Self.bend else { continue }
                        // On the line through it, no further than halfway to its neighbours.
                        let t = min(Self.step, max(-Self.step, (s.x - f.x) * f.dx + (s.y - f.y) * f.dy)), x = f.x + f.dx * t, y = f.y + f.dy * t
                        let off = hypot(s.x - x, s.y - y)
                        if off < nearest { (nearest, best) = (off, (i, t, way < 0 ? -1 : 1)) }
                    }
                }
            }
            return best
        }

        for range in ends {
            /// One time over the ground, as far as it has come.
            var pass: [Int] = [], touched: [Int: Double] = [:], loose = 0
            func first(_ i: Int) {
                steps[i].on = nil
                firsts[cell(steps[i].x, steps[i].y), default: []].append(i)
            }
            func finish() {
                // What had already left the track is not of this pass.
                let tail = pass.suffix(loose), whole = pass.dropLast(loose)
                if let a = whole.first, let b = whole.last, steps[b].along - steps[a].along >= Self.shortest {
                    again = true
                    var over: Set<Int> = [], last: Int?
                    for i in whole {
                        guard let on = steps[i].on else { continue }
                        // Those passed between two steps too, on the same line only.
                        let from = last.flatMap { abs($0 - on.first) <= 6 ? $0 : nil } ?? on.first
                        for j in min(from, on.first)...max(from, on.first) where steps[j].on == nil { over.insert(j) }
                        last = on.first
                    }
                    for i in whole { if let on = steps[i].on { steps[i].place = passes[on.first] + 1 } }
                    // Between two that are on the track, along it.
                    let known = whole.filter { steps[$0].on != nil }
                    for (a, b) in zip(known, known.dropFirst()) where b - a > 1 {
                        for i in (a + 1)..<b {
                            let f = Double(i - a) / Double(b - a), p = steps[a].on!, q = steps[b].on!
                            let on = Int((Double(p.first) + Double(q.first - p.first) * f).rounded())
                            steps[i].on = abs(q.first - p.first) <= 2 * (b - a) && steps[on].on == nil ? (on, p.past + (q.past - p.past) * f, p.turn) : f < 0.5 ? p : q
                            steps[i].place = steps[f < 0.5 ? a : b].place
                        }
                    }
                    for j in over { passes[j] += 1 }
                } else {
                    for i in whole { first(i) }
                }
                for i in tail { first(i) }
                (pass, touched, loose) = ([], [:], 0)
            }
            for i in range {
                let s = steps[i]
                if let last = pass.last, steps[last].kind != s.kind { finish() }
                if let on = beside(s, pass.isEmpty ? Self.near : Self.stray) {
                    // Round to where this pass began: that is one more.
                    if let before = touched[on.first], s.along - before > Self.bend { finish() }
                    steps[i].on = on
                    pass.append(i)
                    touched[on.first] = touched[on.first] ?? s.along
                    loose = 0
                } else if !pass.isEmpty {
                    pass.append(i)
                    loose += 1
                    if loose > 4 { finish() }
                } else {
                    first(i)
                }
            }
            finish()
        }
        guard again else { return nil }

        // A short way without one of the passes is no end of them.
        for range in ends {
            for time in 1...max(1, passes[range].max() ?? 1) {
                var last: Int?
                for i in range {
                    guard steps[i].on == nil else { last = nil; continue }
                    guard passes[i] >= time else { continue }
                    if let last, i - last > 1, steps[i].along - steps[last].along < Self.gap, steps[last].kind == steps[i].kind {
                        for j in (last + 1)..<i { passes[j] = max(passes[j], time) }
                    }
                    last = i
                }
            }
        }
        var ground = [Int](repeating: 0, count: steps.count), grounds = 0
        for range in ends {
            for i in range where passes[i] > 0 {
                if i == range.lowerBound || passes[i - 1] == 0 { grounds += 1 }
                ground[i] = grounds
            }
        }

        let shared = route.lines.indices.map { l in Self.rounded(route, l) }, line = ends.enumerated().flatMap { l, range in range.map { _ in l } }
        lines = ends.enumerated().map { l, range in
            /// Where on the shared line each step lies, never back against its own way.
            var on: [(line: Int, along: Double, turn: Double)?] = []
            for i in range {
                let s = steps[i], first = s.on?.first ?? i
                guard ground[first] > 0 else { on.append(nil); continue }
                var here = (line: line[first], along: min(route.lengths[line[first]].last ?? 0, max(0, steps[first].along + (s.on?.past ?? 0))), turn: s.on?.turn ?? 1)
                if let before = on.last ?? nil, before.line == here.line, before.turn == here.turn, abs(before.along - here.along) < Self.gap / 2 {
                    here.along = here.turn > 0 ? max(before.along, here.along) : min(before.along, here.along)
                }
                on.append(here)
            }
            func joins(_ i: Int) -> Bool {
                guard i > 0, let a = on[i - 1], let b = on[i] else { return false }
                return a.line == b.line && a.turn == b.turn && abs(b.along - a.along) < Self.gap / 2
            }
            // Over to the shared line and off it again within the stretch it is shared.
            let along = steps[range].map(\.along)
            var near = on.indices.map { i in on[i] != nil && (i == 0 || joins(i)) && (i == on.count - 1 || joins(i + 1)) ? Double.infinity : 0 }
            for i in near.indices.dropFirst() { near[i] = min(near[i], near[i - 1] + along[i] - along[i - 1]) }
            for i in near.indices.dropLast().reversed() { near[i] = min(near[i], near[i + 1] + along[i + 1] - along[i]) }
            let share = near.map { d in let f = min(1, d / Self.ramp); return f * f * (3 - 2 * f) }
            let beside = Self.eased(range.map { i in
                let s = steps[i], first = s.on?.first ?? i, n = min(Self.most, 1 + passes[first])
                return SIMD2((Double(min(s.place, n - 1)) - Double(n - 1) / 2) * (s.on?.turn ?? 1), Double(n))
            }, along)
            let own = route.lines[l], far = route.lengths[l]
            var out: [Knot] = [], vertex = 0
            func put(_ i: Int, _ at: RouteDrawing.Point, _ metres: Double, _ f: Double) {
                let v = f == 0 ? beside[i] : beside[i] + (beside[i + 1] - beside[i]) * f, size = Self.measure(v.y)
                let s = steps[range.lowerBound + i], first = s.on?.first ?? range.lowerBound + i
                let pass = ground[first] > 0 ? RoutePass(ground: ground[first], time: min(s.place, passes[first]) + 1, times: passes[first] + 1) : nil
                out.append(Knot(at: at, along: metres, lane: v.x * size.pitch, wide: size.wide, pass: pass))
            }
            for i in along.indices {
                let s = steps[range.lowerBound + i], isOwn = share[i] == 0
                while vertex < far.count, far[vertex] <= along[i] + 1e-6 { vertex += 1 }
                // Ground gone over once needs no points but the route's own.
                let isPlain = isOwn && beside[i] == SIMD2(0, 1) && i > 0 && i < along.count - 1 && on[i] == nil && on[i - 1] == nil
                if !isPlain {
                    var at = RouteDrawing.Point(x: s.x / m, y: s.y / m)
                    if let place = on[i], !isOwn {
                        let q = Self.at(shared[place.line], place.along)
                        at = .init(x: at.x + (q.x - at.x) * share[i], y: at.y + (q.y - at.y) * share[i])
                    }
                    put(i, at, along[i], 0)
                }
                guard i + 1 < along.count else { continue }
                if isOwn, share[i + 1] == 0 {
                    while vertex < far.count, far[vertex] < along[i + 1] - 1e-6 {
                        put(i, own[vertex], far[vertex], (far[vertex] - along[i]) / (along[i + 1] - along[i]))
                        vertex += 1
                    }
                } else if share[i] == 1, share[i + 1] == 1, let a = on[i], let b = on[i + 1], a.along != b.along {
                    let low = Int((min(a.along, b.along) / Self.fine).rounded(.down)) + 1, high = Int((max(a.along, b.along) / Self.fine).rounded(.up)) - 1
                    guard low <= high else { continue }
                    for k in a.turn > 0 ? Array(low...high) : (low...high).reversed() where k < shared[a.line].count {
                        let f = (Double(k) * Self.fine - a.along) / (b.along - a.along)
                        put(i, shared[a.line][k], along[i] + (along[i + 1] - along[i]) * f, f)
                    }
                }
            }
            return Self.thinned(out, m)
        }
    }

    /// Without the points that a straight way says as well: a map is given every one of them.
    private static func thinned(_ all: [Knot], _ m: Double) -> [Knot] {
        guard var last = all.first else { return all }
        var out = [last], from = 0
        for i in all.indices.dropFirst().dropLast() {
            let k = all[i], next = all[i + 1], dx = next.at.x - last.at.x, dy = next.at.y - last.at.y, long = hypot(dx, dy)
            let isStraight = long > 0 && next.along - last.along < 40 && all[(from + 1)...i].allSatisfy { p in
                p.lane == last.lane && p.wide == last.wide && p.pass == last.pass
                    && abs((p.at.x - last.at.x) * dy - (p.at.y - last.at.y) * dx) / long * m < 0.25
            } && next.lane == k.lane && next.wide == k.wide
            if isStraight { continue }
            out.append(k)
            (last, from) = (k, i)
        }
        return out + (all.count > 1 ? [all[all.count - 1]] : [])
    }

    /// A line of the route every few metres, its bends a little rounded.
    private static func rounded(_ route: RouteDrawing, _ l: Int) -> [RouteDrawing.Point] {
        let n = Int(((route.lengths[l].last ?? 0) / fine).rounded(.up))
        var line = (0...max(1, n)).map { route.point(l, Double($0) * fine) }
        for _ in 0..<2 {
            let from = line
            for i in from.indices {
                let reach = min(2, i, from.count - 1 - i), near = from[(i - reach)...(i + reach)], count = Double(near.count)
                line[i] = .init(x: near.reduce(0) { $0 + $1.x } / count, y: near.reduce(0) { $0 + $1.y } / count)
            }
        }
        return line
    }

    private static func at(_ line: [RouteDrawing.Point], _ along: Double) -> RouteDrawing.Point {
        let k = min(Double(line.count - 1), max(0, along / fine)), i = min(line.count - 2, Int(k)), f = k - Double(i), a = line[i], b = line[i + 1]
        return .init(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    /// Averaged along the way, so a strand moves over and never jumps.
    private static func eased(_ v: [SIMD2<Double>], _ along: [Double]) -> [SIMD2<Double>] {
        // The steps of one line are all as long.
        guard along.count > 1 else { return v }
        let most = max(1, Int((ramp / 2 / (along[1] - along[0])).rounded()))
        var out = v
        for _ in 0..<2 {
            let from = out
            out = from.indices.map { i in
                // The same reach to both sides, so the ends stay where they are.
                let reach = min(most, i, from.count - 1 - i)
                return from[(i - reach)...(i + reach)].reduce(.zero, +) / Double(2 * reach + 1)
            }
        }
        return out
    }

    // MARK: drawn

    /// The knots of one part of the route, with one at each end of it.
    func knots(_ span: RouteSpan) -> [Knot] {
        guard lines.indices.contains(span.line), let last = lines[span.line].last else { return [] }
        let line = lines[span.line], from = max(0, span.from), to = min(last.along, span.to)
        guard to > from else { return [] }
        return [Self.knot(line, from)] + line.filter { $0.along > from + 0.01 && $0.along < to - 0.01 } + [Self.knot(line, to)]
    }

    static func knot(_ line: [Knot], _ along: Double) -> Knot {
        var low = 0, high = line.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if line[middle].along <= along { low = middle } else { high = middle }
        }
        let a = line[low], b = line[high], f = min(1, max(0, (along - a.along) / max(b.along - a.along, 1e-9)))
        return Knot(at: .init(x: a.at.x + (b.at.x - a.at.x) * f, y: a.at.y + (b.at.y - a.at.y) * f), along: along,
                    lane: a.lane + (b.lane - a.lane) * f, wide: a.wide + (b.wide - a.wide) * f, pass: f < 1 ? a.pass : b.pass)
    }

    /// A part cut where its lane or width changes, for a map that draws each
    /// piece one distance to the side. The steps are too small to see.
    public struct Piece: Equatable, Sendable {
        public var line: [RouteDrawing.Point]
        public var lane: Double
        public var wide: Double
        public var pass: RoutePass?

        /// As a feature of the map's route tells it (`worn`, `faded`).
        public var properties: [String: Any] { ["lane": lane, "wide": wide, "ground": pass?.ground ?? 0, "time": pass?.time ?? 0] }

        /// Drawn in its lane, `pitch` for one, in the route's own square.
        public func moved(by pitch: Double) -> [RouteDrawing.Point] {
            guard lane != 0 else { return line }
            return line.indices.map { i in
                let a = line[max(0, i - 1)], b = line[min(line.count - 1, i + 1)], d = hypot(b.x - a.x, b.y - a.y)
                guard d > 0 else { return line[i] }
                return .init(x: line[i].x - (b.y - a.y) / d * lane * pitch, y: line[i].y + (b.x - a.x) / d * lane * pitch)
            }
        }
    }

    public func pieces(_ span: RouteSpan) -> [Piece] {
        let all = knots(span)
        var out: [Piece] = []
        for (a, b) in zip(all, all.dropFirst()) {
            let lane = ((a.lane + b.lane) * 4).rounded() / 8, wide = ((a.wide + b.wide) * 16).rounded() / 32
            if let last = out.last, last.lane == lane, last.wide == wide, last.pass == a.pass { out[out.count - 1].line.append(b.at) } else {
                out.append(Piece(line: [a.at, b.at], lane: lane, wide: wide, pass: a.pass))
            }
        }
        return out
    }

    public var pieces: [Piece] { lines.indices.flatMap { pieces(RouteSpan(line: $0, from: 0, to: .infinity)) } }

    /// The map's style with every line of the route's source as one line from
    /// afar and in its lane from close by, growing from the one to the other.
    /// `lane` and `wide` come with the features; without them nothing changes.
    public static func worn(_ layers: [[String: Any]], latitude: Double) -> [[String: Any]] {
        func width(_ id: String) -> Double? {
            (layers.first { $0["id"] as? String == id }?["paint"] as? [String: Any])?["line-width"] as? Double
        }
        // One distance for them all, so what lies under a line stays under it.
        let ids = layers.filter { $0["source"] as? String == "route" }.compactMap { $0["id"] as? String }
        let pitch = ids.filter { !$0.hasSuffix("-edge") }.compactMap(width).max() ?? 4
        let (shut, open) = zooms(latitude)
        func grows(_ from: Any, _ to: Any, by end: Double) -> [Any] { ["interpolate", ["linear"], ["zoom"], shut, from, end, to] }
        let lane: [Any] = ["number", ["get", "lane"], 0], wide: [Any] = ["number", ["get", "wide"], 1]
        return layers.map { layer in
            guard layer["source"] as? String == "route", layer["type"] as? String == "line", let id = layer["id"] as? String,
                  let own = width(id) else { return layer }
            var layer = layer, paint = layer["paint"] as? [String: Any] ?? [:]
            let core = id.hasSuffix("-edge") ? width(String(id.dropLast(5))) ?? own : own
            paint["line-offset"] = grows(0, ["*", lane, pitch] as [Any], by: open)
            // Thin lines keep their width: a lift ridden twice is one cable, or two.
            if core >= 3 {
                // Thin before they are apart, so that the whole never swells on the way.
                paint["line-width"] = grows(["-", 2.7 * core + own - core, ["*", wide, 1.7 * core] as [Any]] as [Any], ["+", ["*", wide, core] as [Any], own - core] as [Any], by: (shut + open) / 2)
            }
            layer["paint"] = paint
            return layer
        }
    }

    /// The zooms up to which they are one line, and from which they lie side by side.
    private static func zooms(_ latitude: Double) -> (shut: Double, open: Double) {
        func zoom(_ metres: Double) -> Double { log2(78_271.517 * cos(latitude * .pi / 180) / metres) }
        return (zoom(shut), zoom(open))
    }

    /// How strongly they show behind something brought out of the day: evenly,
    /// so while they lie on one another only the first time over is drawn.
    public static func behind(latitude: Double) -> Any {
        let (shut, open) = zooms(latitude)
        return ["interpolate", ["linear"], ["zoom"], shut, ["case", [">", ["get", "time"], 1] as [Any], 0.0, 0.35] as [Any], open, 0.35] as [Any]
    }

    /// How strongly the route's lines show while the playhead is on `pass`: the
    /// other times over the same ground stand back, which is seen where they lie apart.
    public static func faded(_ pass: RoutePass?) -> Any {
        guard let pass else { return 1.0 }
        return ["case", ["all", ["==", ["get", "ground"], pass.ground] as [Any], ["!=", ["get", "time"], pass.time] as [Any]] as [Any], 0.3, 1.0] as [Any]
    }
}

extension RouteDrawing {
    /// Its passes over the same ground, told apart by what the day was doing.
    func passes() -> RouteStrands? {
        RouteStrands(self, kinds: legs.flatMap { leg in leg.on.map { ($0, leg.kind == .run ? 1 : leg.kind == .lift ? 2 : 3) } })
    }

    /// Which time over the same ground the athlete was on after `metres`.
    func pass(atMetres metres: Double) -> RoutePass? {
        guard let strands, let at = position(atMetres: metres) else { return nil }
        return RouteStrands.knot(strands.lines[at.line], at.along).pass
    }

    /// Parts of the route as they are drawn: each beside the last time over the same ground.
    public func pieces(_ spans: [RouteSpan], or lines: [[Point]]) -> [RouteStrands.Piece] {
        guard let strands, !spans.isEmpty else { return lines.map { .init(line: $0, lane: 0, wide: 1) } }
        return spans.flatMap(strands.pieces)
    }

    public var pieces: [RouteStrands.Piece] { strands?.pieces ?? lines.map { .init(line: $0, lane: 0, wide: 1) } }
}

extension RouteLeg {
    public func pieces(_ route: RouteDrawing) -> [RouteStrands.Piece] { route.pieces(on, or: lines) }
}

extension RouteTint.Line {
    public func pieces(_ route: RouteDrawing) -> [RouteStrands.Piece] { route.pieces(on.map { [$0] } ?? [], or: [line]) }
}

extension RouteTimeline {
    /// Which time over the same ground that moment is; nil where it was the only one.
    public func pass(at t: Double) -> RoutePass? { distance(at: t).flatMap(route.pass) }
}
