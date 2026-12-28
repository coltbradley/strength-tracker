// Going over the same ground again, as a skier's tracks show it: side by side.
// The first time over is the line the others lie along, each a little beside
// the last. Only what is drawn moves: the playhead, distances and times stay
// with the route itself. Pure geometry, made once with the route.

import Foundation

/// A part of the route: which line, and between which metres along it.
public struct RouteSpan: Equatable, Sendable {
    var line: Int
    var from: Double
    var to: Double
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

    /// A point as it is drawn: on the track, and how far beside it, to the
    /// right of where it is heading, in widths of a single line.
    struct Knot: Equatable, Sendable {
        var at: RouteDrawing.Point
        var along: Double
        var lane: Double
        /// How wide this strand is, of a single line.
        var wide: Double
    }

    /// As the route's own lines, in the same order.
    var lines: [[Knot]]

    /// How wide one of `n` strands is, and from the middle of one to the next.
    static func measure(_ n: Double) -> (wide: Double, pitch: Double) {
        let known = [(1.0, 1.0), (0.74, 1.08), (0.64, 0.98), (0.56, 0.90)]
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
        /// The step of the first pass beside it, and the same way along it or back.
        var on: (first: Int, x: Double, y: Double, turn: Double)?
        var place = 0
    }

    /// Nil where nothing was gone over twice, so such a route is drawn as it always was.
    /// Only the same kind of going counts as again: a run under a lift is no second run.
    init?(_ route: RouteDrawing, kinds: [(span: RouteSpan, kind: Int)] = []) {
        let m = route.metresPerUnit
        var steps: [Step] = [], ends: [Range<Int>] = [], far = 0.0
        for (l, line) in route.lines.enumerated() {
            let start = steps.count
            var along = 0.0
            func put(_ p: RouteDrawing.Point) {
                let kind = kinds.first { $0.span.line == l && along >= $0.span.from && along < $0.span.to }?.kind ?? 0
                steps.append(Step(x: p.x * m, y: p.y * m, along: along, far: far + along, kind: kind))
            }
            if let first = line.first { put(first) }
            for (a, b) in zip(line, line.dropFirst()) {
                let length = hypot(b.x - a.x, b.y - a.y) * m
                guard length > 0 else { continue }
                let n = max(1, Int((length / Self.step).rounded(.up))), before = along
                for i in 1...n {
                    let f = Double(i) / Double(n)
                    along = before + length * f
                    put(.init(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
                }
            }
            far += along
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
        func beside(_ s: Step, _ reach: Double) -> (first: Int, x: Double, y: Double, turn: Double)? {
            var best: (first: Int, x: Double, y: Double, turn: Double)?, nearest = reach
            let c = cell(s.x, s.y)
            for cx in Int32(-1)...1 {
                for cy in Int32(-1)...1 {
                    for i in firsts[c &+ SIMD2(cx, cy)] ?? [] {
                        let f = steps[i], way = f.dx * s.dx + f.dy * s.dy
                        guard f.kind == s.kind, abs(way) > 0.75, s.far - f.far > Self.bend else { continue }
                        // On the line through it, no further than halfway to its neighbours.
                        let t = min(Self.step, max(-Self.step, (s.x - f.x) * f.dx + (s.y - f.y) * f.dy)), x = f.x + f.dx * t, y = f.y + f.dy * t
                        let off = hypot(s.x - x, s.y - y)
                        if off < nearest { (nearest, best) = (off, (i, x, y, way < 0 ? -1 : 1)) }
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
                            let f = (steps[i].along - steps[a].along) / max(steps[b].along - steps[a].along, 1e-9), p = steps[a].on!, q = steps[b].on!
                            steps[i].on = (f < 0.5 ? p.first : q.first, p.x + (q.x - p.x) * f, p.y + (q.y - p.y) * f, f < 0.5 ? p.turn : q.turn)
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

        lines = ends.map { range in
            var shift: [SIMD4<Double>] = range.map { i in
                let s = steps[i], n = min(Self.most, 1 + passes[s.on?.first ?? i])
                let slot = Double(min(s.place, n - 1)) - Double(n - 1) / 2
                return SIMD4((s.on?.x ?? s.x) - s.x, (s.on?.y ?? s.y) - s.y, slot * (s.on?.turn ?? 1), Double(n))
            }
            shift = Self.eased(shift, steps[range].map(\.along))
            return zip(range, shift).map { i, d in
                let size = Self.measure(d.w)
                return Knot(at: .init(x: (steps[i].x + d.x) / m, y: (steps[i].y + d.y) / m), along: steps[i].along, lane: d.z * size.pitch, wide: size.wide)
            }
        }
    }

    /// Averaged along the way, so a strand moves over and never jumps.
    private static func eased(_ v: [SIMD4<Double>], _ along: [Double]) -> [SIMD4<Double>] {
        var out = v
        for _ in 0..<2 {
            let from = out
            var sum = SIMD4<Double>.zero, low = 0, high = 0
            for i in from.indices {
                // The same reach to both sides, so the ends stay where they are.
                let reach = min(ramp / 2, along[i] - along[0], along[along.count - 1] - along[i]) + 1e-6
                if reach < ramp / 2 {
                    let near = from.indices.filter { abs(along[$0] - along[i]) <= reach }
                    out[i] = near.reduce(.zero) { $0 + from[$1] } / Double(near.count)
                    continue
                }
                if high <= low { (low, high, sum) = (i, i, .zero) }
                while high < from.count, along[high] <= along[i] + reach { sum += from[high]; high += 1 }
                while along[low] < along[i] - reach { sum -= from[low]; low += 1 }
                while low > 0, along[low - 1] >= along[i] - reach { low -= 1; sum += from[low] }
                out[i] = sum / Double(high - low)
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
                    lane: a.lane + (b.lane - a.lane) * f, wide: a.wide + (b.wide - a.wide) * f)
    }

    /// A part cut where its lane or width changes, for a map that draws each
    /// piece one distance to the side. The steps are too small to see.
    public struct Piece: Equatable, Sendable {
        public var line: [RouteDrawing.Point]
        public var lane: Double
        public var wide: Double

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
            let lane = ((a.lane + b.lane) * 4).rounded() / 8, wide = ((a.wide + b.wide) * 8).rounded() / 16
            if let last = out.last, last.lane == lane, last.wide == wide { out[out.count - 1].line.append(b.at) } else {
                out.append(Piece(line: [a.at, b.at], lane: lane, wide: wide))
            }
        }
        return out
    }

    public var pieces: [Piece] { lines.indices.flatMap { pieces(RouteSpan(line: $0, from: 0, to: .infinity)) } }

    /// The map's style with every line of the route's source moved to its lane.
    /// `lane` and `wide` come with the features; without them nothing moves.
    public static func worn(_ layers: [[String: Any]]) -> [[String: Any]] {
        func width(_ id: String) -> Double? {
            (layers.first { $0["id"] as? String == id }?["paint"] as? [String: Any])?["line-width"] as? Double
        }
        // One distance for them all, so what lies under a line stays under it.
        let ids = layers.filter { $0["source"] as? String == "route" }.compactMap { $0["id"] as? String }
        let pitch = ids.filter { !$0.hasSuffix("-edge") }.compactMap(width).max() ?? 4
        return layers.map { layer in
            guard layer["source"] as? String == "route", layer["type"] as? String == "line", let id = layer["id"] as? String,
                  let own = width(id) else { return layer }
            var layer = layer, paint = layer["paint"] as? [String: Any] ?? [:]
            let core = id.hasSuffix("-edge") ? width(String(id.dropLast(5))) ?? own : own
            // Thin lines keep their width: a lift ridden twice is two cables.
            paint["line-offset"] = ["*", ["number", ["get", "lane"], 0] as [Any], pitch] as [Any]
            if core >= 3 { paint["line-width"] = ["+", ["*", ["number", ["get", "wide"], 1] as [Any], core] as [Any], own - core] as [Any] }
            layer["paint"] = paint
            return layer
        }
    }
}

extension RouteDrawing {
    /// Its passes over the same ground, told apart by what the day was doing.
    func passes() -> RouteStrands? {
        RouteStrands(self, kinds: legs.flatMap { leg in leg.on.map { ($0, leg.kind == .run ? 1 : leg.kind == .lift ? 2 : 3) } })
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
