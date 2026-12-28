// A film of a run: what every picture of it shows. The finished line and its
// numbers come first and wind back, the line draws itself while a calm camera
// goes along, and it ends on the numbers. Everything is decided before the
// first picture is drawn, so any piece can be made at any time and fits.

import Foundation
import StrengthCore

/// Whose map a picture is made of. Their licences ask to be named on it.
public enum MapSource: String, CaseIterable, Sendable {
    case openStreetMap = "OpenStreetMap contributors (ODbL)"
    case protomaps = "Protomaps"
    case mapterhorn = "Mapterhorn"
    /// Only where a region's ski file is drawn.
    case overture = "Overture"
    // Only where a region's ground file is drawn.
    case worldCover = "ESA WorldCover project 2021"
    case ecoregions = "RESOLVE Ecoregions 2017 (CC BY 4.0)"

    /// What every run's scene is drawn from.
    public static let ground: [MapSource] = [.openStreetMap, .protomaps, .mapterhorn]

    /// Line by line, as each licence words it.
    public static func credit(_ sources: [MapSource]) -> [String] {
        func names(_ of: [MapSource]) -> String { of.filter(sources.contains).map(\.rawValue).joined(separator: ", ") }
        let map = ["Map © " + names([.openStreetMap, .protomaps, .mapterhorn, .overture])]
        guard sources.contains(.worldCover) else { return map }
        return map + ["Ground © " + names([.worldCover, .ecoregions]), "Contains modified Copernicus Sentinel data (2021) processed by ESA WorldCover consortium"]
    }
}

/// What a film says about a run.
public struct RunCard: Equatable, Sendable {
    public var activity: String
    public var title: String
    /// "Sat 5 Dec".
    public var day: String?
    public var metres: Double?
    public var climbed: Double?

    public init(activity: String, title: String, day: String?, metres: Double?, climbed: Double?) {
        self.activity = activity
        self.title = title
        self.day = day
        self.metres = metres
        self.climbed = climbed
    }
}

public struct FilmFrame: Equatable, Sendable {
    public var view: SceneView
    public var seconds: Float
    public var drawn: Float
    /// The end of the line, while it is being drawn.
    public var head: SIMD3<Float>?
    public var signs: [SceneSigns.Shown]
    /// How strongly the title, the running numbers and the last ones show.
    var title: Float
    var running: Float
    var totals: Float

    /// The picture itself, at the film's full size.
    public func scene(steps: Int) -> SceneFrame {
        var out = SceneFrame(view: view, width: FilmPlan.width * FilmPlan.scale, height: FilmPlan.height * FilmPlan.scale, pixelsPerPoint: FilmPlan.scale)
        out.seconds = seconds
        out.drawn = drawn
        out.head = head ?? out.head
        out.linePoints = 7.5
        out.airSteps = steps
        out.raySteps = steps
        return out
    }
}

public struct FilmPlan: Sendable {
    /// The picture in points; the film has two pixels to each.
    public static let width: Float = 540, height: Float = 960, scale: Float = 2
    public static let fps = 30
    /// As long as a film is unless a test shortens it.
    public static let seconds: Float = 19
    static let opening: Float = 2.6, closing: Float = 4.2
    static let view: Float = 47 * .pi / 180
    static let words: Float = 19

    public let frames: [FilmFrame]
    /// Every word the film needs.
    public let items: [WordItem]
    let texts: Texts
    let heights: [Float]
    /// Climbed up to each of `heights`, as a share of the whole.
    let climbs: [Float]

    struct Texts: Equatable, Sendable {
        var title: String
        var day: String?
        var metres: Double?
        var climbed: Double?
        var credit: [String]
        var unit = DistanceUnit.km
    }

    public init(model: TerrainModel, line: SceneLine, card: RunCard, sources: [MapSource] = MapSource.ground, unit: DistanceUnit = .current, seconds: Float = FilmPlan.seconds) {
        texts = Texts(title: card.title, day: card.day, metres: card.metres, climbed: card.climbed, credit: MapSource.credit(sources), unit: unit)
        heights = (0...240).map { line.point(Float($0) / 240).y }
        var up: [Float] = [0]
        for (a, b) in zip(heights, heights.dropFirst()) { up.append(up[up.count - 1] + max(0, b - a)) }
        let whole = max(up[up.count - 1], 1e-6)
        climbs = up.map { $0 / whole }

        let count = max(2, Int((seconds * Float(Self.fps)).rounded())), last = Self.seconds
        /// The film's own time, however short it is made.
        let times = (0..<count).map { Float($0) / Float(count) * last }
        let path = Self.path(model, line, times)
        let standing = model.labels.filter { $0.kind == .landmark || $0.kind == .summit }
        let peaks = standing.map { ($0.at, WordItem($0.text.components(separatedBy: "\n")[0], size: 40, weight: 800, edge: 5)) }
        var strength = [Float?](repeating: nil, count: peaks.count), frames: [FilmFrame] = []
        let quick = 1 - pow(1 - 0.16, 570 / Float(count))
        for (k, t) in times.enumerated() {
            let view = path[k], drawn = Self.drawn(t)
            let far = Self.mix(24, 9.5, Self.near(t, 0.5, 2.8, 0.4, 3))
            var signs: [SceneSigns.Shown] = []
            // Never over the title or the numbers, and never two over each other.
            var taken: [(SIMD2<Float>, SIMD2<Float>)] = t > 1.6 ? [(SIMD2(0, 520), SIMD2(540, 760))] : [(SIMD2(0, 100), SIMD2(540, 215)), (SIMD2(0, 520), SIMD2(540, 760))]
            let fixed = taken.count, few = t < Self.opening || t > last - Self.closing + 0.2
            // A hill's name is not written across a tower, nor a landmark's across the middle of a nearer one.
            let towers = standing.compactMap { l -> (SIMD2<Float>, SIMD2<Float>, far: Float)? in
                guard let foot = l.foot, let a = view.place(l.at, Self.width / Self.height), let b = view.place(SIMD3(l.at.x, foot, l.at.z), Self.width / Self.height) else { return nil }
                let half = l.half * abs(a.y - b.y) / max(1e-5, l.at.y - foot) * Self.height
                let d = l.at - view.eye
                return (SIMD2(min(a.x, b.x) * Self.width - half, min(a.y, b.y) * Self.height), SIMD2(max(a.x, b.x) * Self.width + half, max(a.y, b.y) * Self.height), (d * d).sum().squareRoot())
            }
            for (i, peak) in peaks.enumerated() {
                let d = peak.0 - view.eye, distance = (d * d).sum().squareRoot()
                let wide = Float(peak.1.text.count) * Self.words * 0.62, high = Self.words * 1.4, post: Float = 28
                var fits = false
                if let at = view.place(peak.0, Self.width / Self.height) {
                    let foot = SIMD2(at.x * Self.width, at.y * Self.height - post), low = SIMD2(foot.x - wide / 2, foot.y - high), top = SIMD2(foot.x + wide / 2, foot.y)
                    let isHill = standing[i].kind == .summit
                    let isAcross = towers.contains { t in
                        let middle = (t.0.x + t.1.x) / 2
                        return low.y < t.1.y && top.y > t.0.y && (isHill ? low.x < t.1.x && top.x > t.0.x : t.far < distance - 1e-3 && low.x < middle && top.x > middle)
                    }
                    fits = !isAcross && low.x > 8 && top.x < Self.width - 8 && low.y > 60 && far > distance && !(few && taken.count > fixed)
                        && !taken.contains { low.x < $0.1.x + 4 && top.x > $0.0.x - 4 && low.y < $0.1.y + 2 && top.y > $0.0.y - 2 }
                    if fits { taken.append((low, top)) }
                }
                let wanted: Float = fits ? 1 : 0, now = strength[i].map { $0 + (wanted - $0) * quick } ?? wanted
                strength[i] = now
                let shown = now * min(1, max(0, far - distance))
                if shown > 0.01 {
                    signs.append(SceneSigns.Shown(at: peak.0, strength: shown, lines: [peak.1], post: post, scale: Self.words / peak.1.size))
                }
            }
            let end = Self.ease((t - (last - Self.closing + 0.7)) / 0.7)
            frames.append(FilmFrame(view: view, seconds: t, drawn: drawn, head: drawn > 0 && drawn < 1 ? line.point(drawn) : nil, signs: signs,
                                    title: 1 - Self.ease((t - 1.7) / 0.6),
                                    running: Self.ease((t - 2.3) / 0.5) * (1 - Self.ease((t - (last - Self.closing + 0.2)) / 0.5)),
                                    totals: max(end, 1 - Self.ease((t - 1.6) / 0.4))))
        }
        // The light sits on the end of the line as it is drawn.
        for i in frames.indices where frames[i].head != nil { frames[i].head = line.tip(frames[i].drawn, radius: frames[i].scene(steps: 1).lineRadius) }
        self.frames = frames
        items = Self.items(texts) + peaks.map(\.1)
    }

    // MARK: time

    static func ease(_ x: Float) -> Float {
        let x = min(1, max(0, x))
        return x * x * x * (x * (x * 6 - 15) + 10)
    }

    static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

    /// 0 with the whole run in sight, 1 beside the runner.
    private static func near(_ t: Float, _ start: Float, _ long: Float, _ before: Float, _ back: Float) -> Float {
        ease((t - start) / long) * (1 - ease((t - (seconds - closing - before)) / back))
    }

    /// How far the runner is: an even pace that starts and ends gently.
    static func pace(_ t: Float) -> Float {
        let q = min(1, max(0, (t - opening * 0.85) / (seconds - opening - closing + 0.7)))
        // Speeds up over the first part and slows over the last; `top` makes it end at 1.
        let start: Float = 0.08, stop: Float = 0.08, top = 1 / (1 - start / 2 - stop / 2)
        if q < start { return top * q * q / (2 * start) }
        if q > 1 - stop { return 1 - top * (1 - q) * (1 - q) / (2 * stop) }
        return top * (q - start / 2)
    }

    /// How much of the line shows: all of it, wound back, then drawn.
    static func drawn(_ t: Float) -> Float {
        if t < 1.35 { return 1 }
        if t < opening * 0.85 { return max(0.0001, 1 - ease((t - 1.35) / (opening * 0.85 - 1.35))) }
        let p = pace(t)
        return p >= 0.9999 ? 1 : max(0.0001, p)
    }

    // MARK: the camera

    /// Where the sun is in sight and the run fits best: the sun hangs in the
    /// north-west, so the camera stands in the south-east.
    static let turns: [Float] = [0.74, 0.64, 0.84], sweep: Float = -0.36

    static func outward(_ turn: Float, _ tilt: Float) -> SIMD3<Float> {
        SIMD3(sine(turn) * cosine(tilt), sine(tilt), cosine(turn) * cosine(tilt))
    }

    /// The whole path, worked out and smoothed before the film starts. Nothing
    /// corrects it later, so the camera never jerks.
    static func path(_ model: TerrainModel, _ line: SceneLine, _ times: [Float]) -> [SceneView] {
        let points = line.pieces.flatMap { $0 }, sample = stride(from: 0, to: points.count, by: max(1, points.count / 160)).map { points[$0] }
        let far: Float = 0.30, close: Float = 0.31
        /// Where to stand so the whole line lies between the title and the
        /// numbers, and what to look at.
        func fitting(_ turn: Float) -> (target: SIMD3<Float>, distance: Float) {
            var target = sample.reduce(SIMD3<Float>(0, 0, 0), +) / Float(max(1, sample.count)), distance: Float = 12
            for _ in 0..<8 {
                let view = SceneView(eye: target + outward(turn, far) * distance, target: target, angle: Self.view, lift: lift)
                let at = sample.compactMap { view.place($0, width / height) }
                guard let left = at.map(\.x).min(), let right = at.map(\.x).max(), let top = at.map(\.y).min(), let foot = at.map(\.y).max() else { break }
                let window = view.window(width / height)
                target += window.right * ((left + right - 1) * distance) - window.up * ((top + foot - 0.86) * distance)
                distance = min(17, max(7, distance * max((right - left) / 0.88, (foot - top) / 0.27)))
            }
            return (target, distance)
        }
        var best = (turn: turns[0], from: fitting(turns[0]), to: fitting(turns[0] + sweep))
        for turn in turns.dropFirst() {
            let from = fitting(turn), to = fitting(turn + sweep)
            if from.distance + to.distance < best.from.distance + best.to.distance - 1.5 { best = (turn, from, to) }
        }

        let last = Self.seconds, steps = times.count
        let wanted = times.map { t -> (SIMD3<Float>, SIMD3<Float>) in
            // The runner over a few seconds, not every bend.
            var soft = SIMD3<Float>(0, 0, 0), weight: Float = 0
            for j in -20...20 {
                let w = Float(exp(-Double(j * j) / 120))
                soft += line.point(pace(t + Float(j) / 20 * 1.4)) * w
                weight += w
            }
            soft /= weight
            let z = near(t, 0.9, 3.4, 0.6, 3.4), turn = best.turn + sweep * ease(t / last)
            let distance = mix(mix(best.from.distance, best.to.distance, ease(t / last)), 5.6, z), tilt = mix(far, close, z)
            let beside = SIMD3(soft.x * 0.97, soft.y * 0.85 + 0.15, soft.z * 0.97)
            let home = best.from.target + (best.to.target - best.from.target) * ease(t / last), target = home + (beside - home) * z
            return (target + outward(turn, tilt) * distance, target)
        }
        let wide = max(1, Float(steps) * 0.6 / last), reach = Int((wide * 3).rounded(.up))
        func smooth(_ v: [SIMD3<Float>]) -> [SIMD3<Float>] {
            let weights = (-reach...reach).map { Float(exp(-Double($0 * $0) / Double(2 * wide * wide))) }, whole = weights.reduce(0, +)
            return v.indices.map { k in
                var sum = SIMD3<Float>(0, 0, 0)
                for j in -reach...reach { sum += v[min(v.count - 1, max(0, k + j))] * weights[j + reach] }
                return sum / whole
            }
        }
        var eyes = smooth(wanted.map(\.0))
        let targets = smooth(wanted.map(\.1))
        // Where a hill stands in the way the camera passes higher, and starts
        // rising long before it is there.
        for _ in 0..<4 {
            let short = zip(eyes, targets).map { eye, target -> Float in
                var most: Float = 0
                for q in 0...12 {
                    let a = Float(q) / 12 * 0.55, p = eye + (target - eye) * a
                    if let ground = model.height(x: p.x, z: p.z) { most = max(most, (ground + 0.35 - p.y) / (1 - a)) }
                }
                return most
            }
            guard short.contains(where: { $0 > 0 }) else { break }
            let span = max(1, Int(Float(steps) * 1.6 / last))
            let raise = short.indices.map { k -> SIMD3<Float> in
                var most: Float = 0
                for j in max(0, k - span)...min(steps - 1, k + span) { most = max(most, short[j]) }
                return SIMD3(0, most * 1.05, 0)
            }
            eyes = zip(eyes, smooth(raise)).map { $0 + $1 }
        }
        return zip(eyes, targets).map { SceneView(eye: $0, target: $1, angle: Self.view, lift: lift) }
    }

    /// The scene sits a little higher in the picture: the numbers are below it.
    static let lift: Float = 78 * 2 / 960

    // MARK: words over it

    static func big(_ s: String) -> WordItem { WordItem(s, size: 136, weight: 800, edge: 8, soft: true) }
    static func total(_ s: String) -> WordItem { WordItem(s, size: 92, weight: 800, edge: 8, soft: true) }
    static func small(_ s: String) -> WordItem { WordItem(s, size: 46, weight: 700, edge: 6, soft: true) }
    /// On every picture of the film: the map is what it shows.
    static func credit(_ s: String) -> WordItem { WordItem(s, size: 32, weight: 700, edge: 6, soft: true) }

    static func items(_ t: Texts) -> [WordItem] {
        var out = [title(t.title), small(t.unit.symbol), small(up(t.unit)), small("distance"), small("climbed")]
        out += t.credit.map(credit)
        if let day = t.day { out.append(small(day)) }
        out += "0123456789.,".flatMap { [big(String($0)), small(String($0)), total(String($0))] }
        return out + [total(t.unit.symbol), total(t.unit.heightSymbol)]
    }

    static func title(_ s: String) -> WordItem { WordItem(s, size: 108, weight: 800, edge: 9, soft: true) }

    /// "m up".
    static func up(_ unit: DistanceUnit) -> String { "\(unit.heightSymbol) up" }

    /// "24.3" and "1,221", however the phone writes numbers elsewhere.
    static func kilometres(_ m: Double, _ unit: DistanceUnit = .km) -> String {
        let tenths = Int((unit.far(m) * 10).rounded())
        return "\(tenths / 10).\(tenths % 10)"
    }

    static func metres(_ m: Double, _ unit: DistanceUnit = .km) -> String {
        let n = Int(unit.high(m).rounded())
        return n < 1000 ? "\(n)" : "\(n / 1000)," + String(repeating: "0", count: 3 - "\(n % 1000)".count) + "\(n % 1000)"
    }

    /// Ten numbers a corner: points across and down, and where its letters are;
    /// the colour and how strong; what kind it is.
    public func cards(_ k: Int, words: SceneWords, look: SceneLook) -> [Float] {
        let f = frames[k], ink = SceneLook.colour("#fffaf0"), shade = look.filmShade
        var out: [Float] = []
        func corner(_ x: Float, _ y: Float, _ u: Float, _ v: Float, _ c: SceneLook.Colour, _ a: Float, _ kind: Float, _ more: Float = 0) -> [Float] {
            [x, y, u, v, c.x, c.y, c.z, a, kind, more]
        }
        // The dark at the foot that the numbers stand on.
        let top: Float = Self.height - 500
        out += corner(0, top, 0, 0, shade, 0, 2) + corner(0, Self.height, 0, 0, shade, 0.62, 2) + corner(Self.width, top, 0, 0, shade, 0, 2)
        out += corner(Self.width, top, 0, 0, shade, 0, 2) + corner(0, Self.height, 0, 0, shade, 0.62, 2) + corner(Self.width, Self.height, 0, 0, shade, 0.62, 2)

        func quad(_ item: WordItem, _ x: Float, _ y: Float, _ scale: Float, _ a: Float, _ kind: Float) {
            guard a > 0.005, let p = words.places[item] else { return }
            let l = x - item.pad * scale, t = y - item.baseline * scale, r = l + p.width * scale, b = t + p.height * scale
            let (u0, v0, u1, v1) = words.uv(p), c = kind == 0 ? ink : shade
            out += corner(l, t, u0, v0, c, a, kind) + corner(l, b, u0, v1, c, a, kind) + corner(r, t, u1, v0, c, a, kind)
            out += corner(r, t, u1, v0, c, a, kind) + corner(l, b, u0, v1, c, a, kind) + corner(r, b, u1, v1, c, a, kind)
        }
        /// Writes from `x` on and says where it ended. Figures are all as wide
        /// as the widest, so a number does not shiver while it counts.
        func write(_ parts: [WordItem], _ x: Float, _ y: Float, _ a: Float, shrink: Float = 1) -> Float {
            var end = x
            for kind in [Float(1), 0] {
                end = x
                for item in parts {
                    let own = words.places[item]?.advance ?? 0, scale = shrink / Self.scale
                    let figure = item.text.count == 1 && item.text.first!.isNumber
                    let wide = figure ? (0...9).map { words.places[WordItem("\($0)", size: item.size, weight: item.weight, edge: item.edge, soft: true)]?.advance ?? 0 }.max()! : own
                    quad(item, end + (wide - own) / 2 * scale, y, scale, kind == 1 ? a * 0.75 : a, kind)
                    end += wide * scale
                }
            }
            return end
        }

        let left: Float = 36, unit = texts.unit
        if f.title > 0.005 {
            let item = Self.title(texts.title), wide = (words.places[item]?.advance ?? 0) / Self.scale
            _ = write([item], left, 176, f.title, shrink: min(1, (Self.width - left * 2) / max(wide, 1)))
            if let day = texts.day { _ = write([Self.small(day)], left, 210, f.title) }
        }
        if f.running > 0.005 {
            let climbed = texts.climbed.map { $0 * Double(climb(f.drawn)) }
            if let all = texts.metres {
                let end = write(Self.kilometres(all * Double(f.drawn), unit).map { Self.big(String($0)) }, left, 596, f.running)
                _ = write([Self.small(unit.symbol)], end + 7, 596, f.running)
                if let climbed {
                    let end = write(Self.metres(climbed, unit).map { Self.small(String($0)) }, left, 632, f.running)
                    _ = write([Self.small(Self.up(unit))], end + 6, 632, f.running)
                }
            } else if let climbed {
                let end = write(Self.metres(climbed, unit).map { Self.big(String($0)) }, left, 596, f.running)
                _ = write([Self.small(Self.up(unit))], end + 7, 596, f.running)
            }
        }
        if f.totals > 0.005 {
            var x = left
            for (number, symbol, label) in [(texts.metres.map { Self.kilometres($0, unit) }, unit.symbol, "distance"), (texts.climbed.map { Self.metres($0, unit) }, unit.heightSymbol, "climbed")] {
                guard let number else { continue }
                let end = write(number.map { Self.total(String($0)) }, x, 598, f.totals)
                let whole = write([Self.total(symbol)], end + 9, 598, f.totals)
                x = max(whole, write([Self.small(label)], x, 632, f.totals)) + 30
            }
        }
        for (i, line) in texts.credit.enumerated() {
            let credit = Self.credit(line), span = (words.places[credit]?.advance ?? 0) / Self.scale
            _ = write([credit], left, 758 + Float(i) * 19, 1, shrink: min(1, (Self.width - left * 2) / max(span, 1)))
        }

        // The heights of the run, coloured up to where it is.
        let low = heights.min()!, high = max(heights.max()!, low + 1e-4), across: Float = 410, foot: Float = 720, tall: Float = 56
        func at(_ share: Float) -> SIMD2<Float> {
            let q = min(1, max(0, share)) * Float(heights.count - 1), i = min(heights.count - 2, Int(q)), h = heights[i] + (heights[i + 1] - heights[i]) * (q - Float(i))
            return SIMD2(left + across * min(1, max(0, share)), foot - (h - low) / (high - low) * tall)
        }
        func stroke(_ to: Float, _ wide: Float, _ c: SceneLook.Colour, _ a: Float) {
            let shares = heights.indices.map { Float($0) / Float(heights.count - 1) }, points = shares.filter { $0 < to }.map(at) + [at(to)], reach = wide / 2 + 1
            let normals = points.indices.map { i -> SIMD2<Float> in
                let d = points[min(points.count - 1, i + 1)] - points[max(0, i - 1)], length = flatLength(d)
                return length > 0 ? SIMD2(-d.y, d.x) / length : SIMD2(0, 1)
            }
            for i in points.indices.dropLast() {
                func end(_ i: Int, _ side: Float) -> [Float] {
                    let p = points[i] + normals[i] * (reach * side)
                    return corner(p.x, p.y, reach * side, wide / 2, c, a, 3)
                }
                out += end(i, -1) + end(i, 1) + end(i + 1, -1) + end(i + 1, -1) + end(i, 1) + end(i + 1, 1)
            }
        }
        stroke(1, 2.5, ink, 0.38)
        stroke(f.drawn, 4.5, look.line, 1)
        let dot = at(f.drawn)
        for (radius, colour) in [(Float(8.2), look.line), (4.8, look.line == SIMD3(1, 1, 1) ? look.lineEdge : SIMD3(1, 1, 1))] {
            let r = radius + 1
            func p(_ x: Float, _ y: Float) -> [Float] { corner(dot.x + x * r, dot.y + y * r, x * r, y * r, colour, 1, 4, radius) }
            out += p(-1, -1) + p(-1, 1) + p(1, -1) + p(1, -1) + p(-1, 1) + p(1, 1)
        }
        return out
    }

    func climb(_ share: Float) -> Float {
        let q = min(1, max(0, share)) * Float(climbs.count - 1), i = min(climbs.count - 2, Int(q))
        return climbs[i] + (climbs[i + 1] - climbs[i]) * (q - Float(i))
    }
}

extension SceneLook {
    /// The dark under a film's numbers.
    var filmShade: Colour {
        let c = Self.colour("#24160e")
        return land.snow > 0 ? Self.colour("#162246") : c
    }
}
