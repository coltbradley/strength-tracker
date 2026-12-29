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

/// What a film says about a run or a ski day.
public struct RunCard: Equatable, Sendable {
    /// One of its numbers, which counts up with the line. Another kind of film is other figures.
    public struct Figure: Equatable, Sendable {
        /// What it counts along with: every metre of the way, or on a ski day
        /// only what is climbed on foot, skied down, or a run begun.
        public enum Kind: String, CaseIterable, Sendable { case distance, climbed, descended, runs }
        public var kind: Kind
        public var total: Double

        public init(_ kind: Kind, _ total: Double) {
            self.kind = kind
            self.total = total
        }
    }

    public var activity: String
    public var title: String
    /// "Sat 5 Dec".
    public var day: String?
    /// The first is the large one.
    public var figures: [Figure]

    public init(activity: String, title: String, day: String?, figures: [Figure]) {
        self.activity = activity
        self.title = title
        self.day = day
        self.figures = figures
    }

    /// A run's.
    public init(activity: String, title: String, day: String?, metres: Double?, climbed: Double?) {
        self.init(activity: activity, title: title, day: day, figures: [metres.map { Figure(.distance, $0) }, climbed.map { Figure(.climbed, $0) }].compactMap { $0 })
    }
}

public struct FilmFrame: Equatable, Sendable {
    public var view: SceneView
    public var seconds: Float
    public var drawn: Float
    /// The end of the line, while it is being drawn.
    public var head: SIMD3<Float>?
    /// How much larger than usual the light on it is: a ski day is seen from further away.
    var spark: Float = 0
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
        out.spark = spark
        out.airSteps = steps
        out.raySteps = steps
        return out
    }
}

public struct FilmPlan: Sendable {
    /// The picture in points; the film has two pixels to each.
    public static let width: Float = 540, height: Float = 960, scale: Float = 2
    public static let fps = 30
    /// The shortest and the longest film: a run with more to show is shown for
    /// longer, not faster. Only a test's is shorter, and tells the same story quicker.
    public static let seconds: Float = 21, longest: Float = 30
    static let opening: Float = 2.6, closing: Float = 5.8
    /// The last picture stands still for so long.
    static let hold: Float = 2.7
    static let view: Float = 47 * .pi / 180
    static let words: Float = 19

    public let frames: [FilmFrame]
    /// Every word the film needs.
    public let items: [WordItem]
    let texts: Texts
    let heights: [Float]
    /// How much of each figure is reached at each of `heights`, as a share of the whole.
    let grown: [RunCard.Figure.Kind: [Float]]
    /// Which of `heights` were ridden up.
    let ridden: [Bool]

    struct Texts: Equatable, Sendable {
        var title: String
        var day: String?
        var figures: [RunCard.Figure]
        var credit: [String]
        var unit = DistanceUnit.km
    }

    public init(model: TerrainModel, line: SceneLine, card: RunCard, sources: [MapSource] = MapSource.ground, unit: DistanceUnit = .current, sight: SceneSight? = nil, seconds: Float = FilmPlan.seconds) {
        texts = Texts(title: card.title, day: card.day, figures: card.figures, credit: MapSource.credit(sources), unit: unit)
        // A day of many runs up and down needs more points than one run.
        let parts = line.legs.isEmpty ? 240 : 480, shares = (0...parts).map { Float($0) / Float(parts) }, kinds = shares.map(line.kind)
        heights = shares.map { line.point($0).y }
        ridden = kinds.map { $0 == .lift }
        grown = Self.grown(line, heights, shares, kinds)

        let pace = FilmPace(line, seconds: max(seconds, Self.seconds)), last = pace.seconds
        let count = max(2, Int((seconds * Float(Self.fps)).rounded()))
        /// The film's own time, however short it is made.
        let times = (0..<count).map { Float($0) / Float(count) * last }
        let path = Self.path(model, line, sight ?? SceneSight(model), pace)
        let standing = model.labels.filter { $0.kind == .landmark || $0.kind == .summit }
        let peaks = standing.map { ($0.at, WordItem($0.text.components(separatedBy: "\n")[0], size: 40, weight: 800, edge: 5)) }
        var strength = [Float?](repeating: nil, count: peaks.count), frames: [FilmFrame] = []
        let way = (0...400).map { line.point(Float($0) / 400) }
        let quick = 1 - pow(1 - 0.16, last * Float(Self.fps) / Float(count))
        for t in times {
            let view = Self.lens.view(path.camera(at: t)), drawn = pace.drawn(t)
            let far = Self.mix(24, max(9.5, path.distance * 1.7), pace.near(t, 0.5, 2.8, 0.4, 3))
            var signs: [SceneSigns.Shown] = []
            // Never over the title or the numbers, and never two over each other.
            var taken: [(SIMD2<Float>, SIMD2<Float>)] = t > 1.6 ? (t > last - Self.closing ? [Self.titled] : []) + [Self.numbered] : [Self.titled, Self.numbered]
            // Nor, in the two pictures of the whole run, across the run.
            let whole = t < Self.opening * 0.6 || t > last - Self.hold - 1 ? view.places(way, Self.width / Self.height).map { SIMD2($0.x * Self.width, $0.y * Self.height) } : []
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
                        && !whole.contains { $0.x > low.x - 6 && $0.x < top.x + 6 && $0.y > low.y - 6 && $0.y < top.y + 6 }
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
                                    title: max(1 - Self.ease((t - 1.7) / 0.6), Self.ease((t - (last - Self.hold - 0.9)) / 0.8)),
                                    running: Self.ease((t - 2.3) / 0.5) * (1 - Self.ease((t - (last - Self.closing + 0.2)) / 0.5)),
                                    totals: max(end, 1 - Self.ease((t - 1.6) / 0.4))))
        }
        // The light sits on the end of the line as it is drawn.
        for i in frames.indices where frames[i].head != nil {
            frames[i].head = line.tip(frames[i].drawn, radius: frames[i].scene(steps: 1).lineRadius)
            frames[i].spark = line.legs.isEmpty ? 0 : 0.6
        }
        self.frames = frames
        items = Self.items(texts) + peaks.map(\.1)
    }

    // MARK: the figures

    private static func grown(_ line: SceneLine, _ heights: [Float], _ shares: [Float], _ kinds: [SkiKind?]) -> [RunCard.Figure.Kind: [Float]] {
        /// Metres one way, on a ski day only where they are its own work.
        func sum(_ on: SkiKind, _ step: (Float) -> Float) -> [Float] {
            var out: [Float] = [0]
            for i in heights.indices.dropFirst() {
                let counts = line.legs.isEmpty || kinds[i] == on
                out.append(out[i - 1] + (counts ? max(0, step(heights[i] - heights[i - 1])) : 0))
            }
            let whole = out[out.count - 1]
            // Nothing found to count along with: it grows with the way.
            return whole > 1e-6 ? out.map { $0 / whole } : shares
        }
        let runs = line.legs.filter { $0.kind == .run }
        return [.distance: shares, .climbed: sum(.climb) { $0 }, .descended: sum(.run) { -$0 },
                .runs: runs.isEmpty ? shares : shares.map { s in Float(runs.filter { $0.from < s || s >= 1 }.count) / Float(runs.count) }]
    }

    /// How much of a figure's total is reached with this much of the line.
    func reached(_ figure: RunCard.Figure, _ share: Float) -> Double {
        guard let all = grown[figure.kind] else { return figure.total }
        if share >= 1 { return figure.total }
        let q = max(0, share) * Float(all.count - 1), i = min(all.count - 2, Int(q))
        // A run is counted whole as it begins.
        if figure.kind == .runs { return (figure.total * Double(all[i]) - 0.001).rounded(.up) }
        return figure.total * Double(all[i] + (all[i + 1] - all[i]) * (q - Float(i)))
    }

    /// The number, what follows it while it counts and once it is the total, and its name.
    static func words(_ figure: RunCard.Figure.Kind, _ value: Double, _ unit: DistanceUnit) -> (number: String, counting: String, symbol: String?, name: String) {
        switch figure {
        case .distance: (kilometres(value, unit), unit.symbol, unit.symbol, "distance")
        case .climbed: (metres(value, unit), up(unit), unit.heightSymbol, "climbed")
        case .descended: (metres(value, unit), "\(unit.heightSymbol) down", unit.heightSymbol, "descent")
        case .runs: ("\(Int(value))", Int(value) == 1 ? "run" : "runs", nil, Int(value) == 1 ? "run" : "runs")
        }
    }

    // MARK: time

    static func ease(_ x: Float) -> Float {
        let x = min(1, max(0, x))
        return x * x * x * (x * (x * 6 - 15) + 10)
    }

    static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

    // MARK: the camera

    /// The whole path, worked out before the film starts (`FollowPath`): the
    /// whole run at both ends, and in between along with the dot, which is
    /// always in sight.
    static func path(_ model: TerrainModel, _ line: SceneLine, _ sight: SceneSight, _ pace: FilmPace) -> FollowPath {
        // Evenly along it, however its points lie.
        let sample = (0...150).map { line.point(Float($0) / 150) }
        let middle = sample.reduce(SIMD3<Float>(0, 0, 0), +) / Float(max(1, sample.count))
        /// Where to stand so the whole line lies between the title and the
        /// numbers, and what to look at: between the middle of its room and where
        /// most of it lies, or a day with one long way out would hang to a side.
        func fitting(_ turn: Float, _ tilt: Float) -> TerrainCamera {
            var c = TerrainCamera(target: middle, turn: turn, tilt: tilt, distance: 12)
            for _ in 0..<8 {
                let view = lens.view(c), at = view.places(sample, width / height)
                guard let left = at.map(\.x).min(), let right = at.map(\.x).max(), let top = at.map(\.y).min(), let foot = at.map(\.y).max() else { break }
                // In small steps: the Mac's compiler gives up on these as one.
                let window = view.window(width / height)
                let most: Float = at.reduce(Float(0)) { $0 + $1.x } / Float(at.count)
                let x: Float = (left + right) / 4 + most / 2
                let across: Float = (2 * x - 1) * c.distance
                let down: Float = (top + foot - room.low.y - room.top.y) * c.distance
                c.target += window.right * across
                c.target -= window.up * down
                let wide: Float = 2 * max(right - x, x - left) / (room.top.x - room.low.x)
                let tall: Float = (foot - top) / (room.top.y - room.low.y)
                c.distance = min(26, max(5, c.distance * max(wide, tall)))
            }
            // Never from inside a hill.
            while c.tilt < 1, let ground = sight.ground(c.position.x, c.position.z), c.position.y < ground + 0.35 { c.tilt += 0.03 }
            return c
        }
        let around = 24, all = (0..<around).map { fitting(Float($0) / Float(around) * 2 * .pi, far) }
        // Without the corners it has where another end of the run becomes the outermost.
        let round = ViewRound(all: all.indices.map { i in
            var c = all[i]
            let a = all[(i + around - 1) % around], b = all[(i + 1) % around]
            c.target = (a.target + c.target * 2 + b.target) / 4
            c.distance = max(c.distance, (a.distance + c.distance * 2 + b.distance) / 4) * 1.02
            c.tilt = max(c.tilt, (a.tilt + c.tilt * 2 + b.tilt) / 4)
            return c
        })
        let few = stride(from: 0, to: sample.count, by: 4).map { sample[$0] }
        func veiled(_ c: TerrainCamera, _ points: [SIMD3<Float>]) -> Float { Float(points.filter { !sight.isClear($0, from: c.position) }.count) / Float(max(1, points.count)) }

        // The last picture, from thirty sides and a few heights.
        let summit = model.labels.first { $0.kind == .summit }?.at ?? sample.max { $0.y < $1.y }!
        func fault(_ c: TerrainCamera) -> Float {
            let view = lens.view(c), at = view.places(sample, width / height), front = SIMD3<Float>(sine(c.turn), 0, cosine(c.turn))
            guard let left = at.map(\.x).min(), let right = at.map(\.x).max(), let top = at.map(\.y).min(), let foot = at.map(\.y).max() else { return 100 }
            // None of the line behind a hill, if any side allows it; then large, and spread out.
            let filled = min(1, (right - left) / (room.top.x - room.low.x)) * min(1, (foot - top) / (room.top.y - room.low.y))
            var out = 40 * veiled(c, sample) + 3 * (1 - filled) + 0.25 * c.distance
            // Up the slope, with its main summit in the picture and behind the run, and the light from the side.
            out -= 2 * (model.fall * front).sum()
            if let p = view.place(summit, width / height), p.x > 0.08, p.x < 0.92, p.y > 0.05, p.y < room.top.y { out -= 0.8 * min(1, max(-1, ((middle - summit) * front).sum())) } else { out += 1 }
            return out + 1.0 * (1 - cosine(c.turn - 0.74)) + 8 * abs(c.tilt - heroTilt)
        }
        let heroes = (0..<30).map { i in
            [-0.1, 0, 0.1].map { fitting(Float(i) / 30 * 2 * .pi, heroTilt + $0) }.map { ($0, fault($0)) }.min { $0.1 < $1.1 }!
        }
        let best = heroes.map(\.1).min()!

        let count = FollowShot.count(pace.seconds), times = (0..<count).map { Float($0) / FollowShot.rate }, least = round.all.map(\.distance).min()!
        // How it is told, without what is the same all along.
        let told = times.map { t -> Float in
            guard line.story.count > 1 else { return 0 }
            let q = pace.pace(t) * Float(line.story.count - 1), i = min(line.story.count - 2, Int(q))
            return line.story[i] + (line.story[i + 1] - line.story[i]) * (q - Float(i))
        }
        let usual = told.reduce(0, +) / Float(count), story = FollowPath.soft(told.map { min(1, max(-1, $0 - usual)) }, 1.3)
        // Its strands lie as far apart as they do from there.
        let radius = 7.5 / 2 * 2 * tangent(view / 2) / height * close
        let shot = FollowShot(seconds: pace.seconds, dots: times.map { line.tip(max(0.0001, pace.pace($0)), radius: radius) },
                                     isShown: times.map { let p = pace.drawn($0); return $0 > opening * 0.85 && p < 1 }, near: times.map(pace.near),
                                     home: round, veiled: round.all.map { veiled($0, few) }, closest: min(close, least * 0.9), farthest: max(close, least * 0.94), lens: lens.inner,
                                     story: story, last: ViewRound(all: heroes.map(\.0)), faults: heroes.map { min(30, 4 * ($0.1 - best)) }, hold: hold,
                                     turnedTo: times.map { ease(($0 - 6) / (pace.seconds - closing - 8)) })
        return FilmShore.path(FollowPath(shot, sight), shot, sight)
    }

    /// How low the camera stands with the whole run in sight, and how near it comes.
    static let far: Float = 0.42, close: Float = 5.6
    /// How high it stands at the end: the shape of the run is plain and the hills still have sides.
    static let heroTilt: Float = 46 * .pi / 180
    /// Where the whole run lies: clear of the title above it and the numbers below.
    static let room = (low: SIMD2<Float>(0.055, 0.20), top: SIMD2<Float>(0.945, 0.665))
    /// The title and the numbers, in points: no name stands there.
    static let titled = (SIMD2<Float>(0, 50), SIMD2<Float>(540, 158)), numbered = (SIMD2<Float>(0, 678), SIMD2<Float>(540, 890))
    /// The dot stays clear of the title, the numbers and the edges.
    static let lens = FollowLens(angle: view, shape: width / height, lift: lift, low: SIMD2(0.16, 0.13), top: SIMD2(0.84, 0.64), core: .init(low: SIMD2(0.25, 0.35), top: SIMD2(0.75, 0.60)))

    /// The scene sits a little higher in the picture: the numbers are below it.
    static let lift: Float = 52 * 2 / 960

    // MARK: words over it

    static func big(_ s: String) -> WordItem { WordItem(s, size: 136, weight: 800, edge: 8, soft: true) }
    static func total(_ s: String) -> WordItem { WordItem(s, size: 92, weight: 800, edge: 8, soft: true) }
    static func small(_ s: String) -> WordItem { WordItem(s, size: 46, weight: 700, edge: 6, soft: true) }
    /// On every picture of the film: the map is what it shows. As small as it can still be read on a phone.
    static func credit(_ s: String) -> WordItem { WordItem(s, size: 18, weight: 500, edge: 4, soft: true) }

    static func items(_ t: Texts) -> [WordItem] {
        var out = [title(t.title)]
        for f in t.figures {
            // One and many are different words.
            for value in [1, f.total] {
                let w = words(f.kind, value, t.unit)
                out += [small(w.counting), small(w.name)] + (w.symbol.map { [total($0)] } ?? [])
            }
        }
        out += t.credit.map(credit)
        if let day = t.day { out.append(small(day)) }
        out += "0123456789.,".flatMap { [big(String($0)), small(String($0)), total(String($0))] }
        return out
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
        let top: Float = Self.height - 400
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
            _ = write([item], left, 116, f.title, shrink: min(1, (Self.width - left * 2) / max(wide, 1)))
            if let day = texts.day { _ = write([Self.small(day)], left, 150, f.title) }
        }
        if f.running > 0.005 {
            for (i, figure) in texts.figures.enumerated() {
                let w = Self.words(figure.kind, reached(figure, f.drawn), unit), y: Float = 744 + Float(i) * 36
                let end = write(w.number.map { i == 0 ? Self.big(String($0)) : Self.small(String($0)) }, left, y, f.running)
                _ = write([Self.small(w.counting)], end + (i == 0 ? 7 : 6), y, f.running)
            }
        }
        if f.totals > 0.005 {
            var x = left
            for figure in texts.figures {
                let w = Self.words(figure.kind, figure.total, unit), end = write(w.number.map { Self.total(String($0)) }, x, 746, f.totals)
                let whole = w.symbol.map { write([Self.total($0)], end + 9, 746, f.totals) } ?? end
                x = max(whole, write([Self.small(w.name)], x, 780, f.totals)) + 30
            }
        }
        for (i, line) in texts.credit.enumerated() {
            let credit = Self.credit(line), span = (words.places[credit]?.advance ?? 0) / Self.scale
            _ = write([credit], left, 946 - Float(texts.credit.count - 1 - i) * 12, 1, shrink: min(1, (Self.width - left * 2) / max(span, 1)))
        }

        // The heights of the run, coloured up to where it is.
        let low = heights.min()!, high = max(heights.max()!, low + 1e-4)
        let across: Float = Self.width - left * 2, foot: Float = 868, tall: Float = 56
        func at(_ share: Float) -> SIMD2<Float> {
            let q = min(1, max(0, share)) * Float(heights.count - 1), i = min(heights.count - 2, Int(q)), h = heights[i] + (heights[i + 1] - heights[i]) * (q - Float(i))
            return SIMD2(left + across * min(1, max(0, share)), foot - (h - low) / (high - low) * tall)
        }
        /// The runs, or the lifts between them: thinner and paler, so the eye follows the skiing.
        func stroke(_ to: Float, _ wide: Float, _ c: SceneLook.Colour, _ a: Float, lifts: Bool) {
            let shares = heights.indices.map { Float($0) / Float(heights.count - 1) }, points = shares.filter { $0 < to }.map(at) + [at(to)], reach = wide / 2 + 1
            let normals = points.indices.map { i -> SIMD2<Float> in
                let d = points[min(points.count - 1, i + 1)] - points[max(0, i - 1)], length = flatLength(d)
                return length > 0 ? SIMD2(-d.y, d.x) / length : SIMD2(0, 1)
            }
            for i in points.indices.dropLast() where ridden[min(ridden.count - 1, i + 1)] == lifts {
                func end(_ i: Int, _ side: Float) -> [Float] {
                    let p = points[i] + normals[i] * (reach * side)
                    return corner(p.x, p.y, reach * side, wide / 2, c, a, 3)
                }
                out += end(i, -1) + end(i, 1) + end(i + 1, -1) + end(i + 1, -1) + end(i, 1) + end(i + 1, 1)
            }
        }
        stroke(1, 2.5, ink, 0.38, lifts: false)
        stroke(1, 1.5, ink, 0.22, lifts: true)
        stroke(f.drawn, 2, ink, 0.75, lifts: true)
        stroke(f.drawn, 4.5, look.line, 1, lifts: false)
        let dot = at(f.drawn)
        for (radius, colour) in [(Float(8.2), look.line), (4.8, look.line == SIMD3(1, 1, 1) ? look.lineEdge : SIMD3(1, 1, 1))] {
            let r = radius + 1
            func p(_ x: Float, _ y: Float) -> [Float] { corner(dot.x + x * r, dot.y + y * r, x * r, y * r, colour, 1, 4, radius) }
            out += p(-1, -1) + p(-1, 1) + p(1, -1) + p(1, -1) + p(-1, 1) + p(1, 1)
        }
        return out
    }
}

extension SceneLook {
    /// The dark under a film's numbers.
    var filmShade: Colour {
        // On white cloud and pale air a film's words stand on the look's own deep blue.
        if isSummer { return Self.colour("#122c49") }
        let c = Self.colour("#24160e")
        return land.snow > 0 ? Self.colour("#162246") : c
    }
}
