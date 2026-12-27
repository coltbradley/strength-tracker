// Words in the 3D view: names painted along trails, names standing over peaks,
// and the numbers on a film. The phone draws each word or letter once into one
// picture; where it lies in that picture, and in the scene, is decided here.

import Foundation

/// Something written once into the picture of words.
public struct WordItem: Hashable, Sendable {
    public var text: String
    /// The size of the type, in pixels of the picture.
    public var size: Float
    public var weight: Int
    /// How far the dark behind the letters reaches.
    public var edge: Float
    /// Fades out instead of ending.
    public var soft = false
    /// The dark is a rounded plate.
    public var plate = false

    public init(_ text: String, size: Float, weight: Int, edge: Float, soft: Bool = false, plate: Bool = false) {
        self.text = text
        self.size = size
        self.weight = weight
        self.edge = edge
        self.soft = soft
        self.plate = plate
    }

    /// Room around the letters.
    public var pad: Float { ((plate ? size * 0.35 : 0) + edge * (soft ? 2 : 1) + 2).rounded(.up) }
    public var height: Float { (size * 1.3).rounded(.up) + pad * 2 }
    /// From the top of its place to the line the letters stand on.
    public var baseline: Float { pad + size }
}

public struct SceneWords: Sendable {
    public struct Place: Equatable, Sendable {
        /// In pixels of the picture.
        public var x: Float
        public var y: Float
        public var width: Float
        public var height: Float
        /// How far the letters themselves reach.
        public var advance: Float
    }

    public static let width = 2_048
    public let height: Int
    public let places: [WordItem: Place]

    /// `advance` measures an item's letters, in pixels.
    public init(_ items: [WordItem], advance: (WordItem) -> Float) {
        var places: [WordItem: Place] = [:], x: Float = 0, y: Float = 0, row: Float = 0
        // By height, so a row wastes little; the text only makes the order one and the same every time.
        for item in Set(items).sorted(by: { ($0.height, $0.text, $0.size) > ($1.height, $1.text, $1.size) }) {
            let own = advance(item), wide = min(Float(Self.width), (own + item.pad * 2).rounded(.up))
            if x + wide > Float(Self.width) {
                x = 0
                y += row
                row = 0
            }
            places[item] = Place(x: x, y: y, width: wide, height: item.height, advance: own)
            x += wide
            row = max(row, item.height)
        }
        self.places = places
        height = max(4, (Int(y + row) + 3) / 4 * 4)
    }

    /// The corners of an item's place, 0 to 1.
    func uv(_ p: Place) -> (Float, Float, Float, Float) {
        let w = Float(Self.width), h = Float(height)
        return (p.x / w, p.y / h, (p.x + p.width) / w, (p.y + p.height) / h)
    }
}

/// A trail's name, painted on the ground along it.
public struct PaintedName: Equatable, Sendable {
    public var text: String
    /// The size of the letters on the model.
    var size: Float
    /// Along the middle of the word, from its start to its end.
    var spine: [SIMD2<Float>]
    /// The word's own length on the model.
    var length: Float

    static let size: Float = 0.12
    static let most = 6
    /// Space between letters: they lie flat, and are read at a slant.
    static let spacing: Float = 1.12

    static func letter(_ c: Character) -> WordItem { WordItem(String(c), size: 64, weight: 800, edge: 7) }

    /// Names worth painting: of the trails the run followed first, then of the
    /// longest, each once, along a stretch that is nearly straight.
    public static func choose(_ cover: LandCover, _ model: TerrainModel, followed: [String], line: SceneLine, paths: Bool, tracks: Bool,
                              advance: (WordItem) -> Float) -> [PaintedName] {
        var longest: [String: [SIMD2<Float>]] = [:], lengths: [String: Float] = [:]
        for t in cover.trails where t.isTrack ? tracks : paths {
            guard let name = t.name else { continue }
            let length = measure(t.line).last ?? 0
            if length > lengths[name] ?? 0 { (longest[name], lengths[name]) = (t.line, length) }
        }
        let run = line.pieces.flatMap { $0 }.enumerated().filter { $0.offset % 12 == 0 }.map { SIMD2($0.element.x, $0.element.z) }
        func rank(_ name: String) -> (Int, Float) { (followed.firstIndex(of: name) ?? followed.count, -lengths[name]!) }
        var out: [PaintedName] = []
        let order = longest.keys.sorted { a, b in
            let (i, m) = rank(a), (j, n) = rank(b)
            return i != j ? i < j : m != n ? m < n : a < b
        }
        for name in order where out.count < most {
            let points = longest[name]!, far = measure(points), whole = far[far.count - 1]
            let wide = word(name, advance)
            guard wide < whole * 1.1, wide < 3 else { continue }
            func on(_ s: Float) -> SIMD2<Float> {
                let k = min(far.count - 1, max(1, far.firstIndex { $0 >= s } ?? far.count - 1))
                return points[k - 1] + (points[k] - points[k - 1]) * min(1, max(0, (s - far[k - 1]) / max(far[k] - far[k - 1], 1e-9)))
            }
            // Far smoother than the trail: letters must stand beside each other.
            func soft(_ s: Float) -> SIMD2<Float> {
                let step = max(wide * 0.10, 0.04)
                var sum = SIMD2<Float>(0, 0)
                for k in -5...5 { sum += on(min(whole, max(0, s + Float(k) * step))) }
                return sum / 11
            }
            var best: (spine: [SIMD2<Float>], cost: Float)?
            for share in stride(from: Float(0.06), through: 0.94, by: 0.04) {
                let start = whole * share - wide / 2
                guard start > -wide * 0.05, start + wide < whole + wide * 0.05 else { continue }
                let a = soft(start), m = soft(start + wide / 2), b = soft(start + wide), chord = b - a, long = flatLength(chord)
                guard long > wide * 0.62 else { continue }
                let bow = abs(chord.x * (m.y - a.y) - chord.y * (m.x - a.x)) / long
                guard bow < wide * 0.08, inside(a, cover), inside(b, cover) else { continue }
                // Beside the run, but not under it.
                let near = run.map { flatLength($0 - m) }.min() ?? 9
                let spine = arc(a, m, b, wide), rough = roughness(spine, model)
                guard rough < 0.055 else { continue }
                let cost = bow / wide + rough * 5 + (near < 0.15 ? 0.3 : 0) + near * 0.1
                if cost < best?.cost ?? .infinity { best = (spine, cost) }
            }
            guard let spine = best?.spine, !out.contains(where: { other in
                flatLength(other.spine[other.spine.count / 2] - spine[spine.count / 2]) < (other.length + wide) / 2 * 0.9
            }) else { continue }
            out.append(PaintedName(text: name, size: size, spine: spine, length: wide))
        }
        return out
    }

    private static func inside(_ p: SIMD2<Float>, _ cover: LandCover) -> Bool { max(abs(p.x) / cover.reach.x, abs(p.y) / cover.reach.y) < 0.86 }

    /// How sharply the ground folds under a word: letters lost in a gully
    /// cannot be read.
    private static func roughness(_ spine: [SIMD2<Float>], _ model: TerrainModel) -> Float {
        let h: [Float] = stride(from: 0, to: spine.count, by: 2).map { model.height(x: spine[$0].x, z: spine[$0].y) ?? 0 }
        var most: Float = 0
        for i in 1..<(h.count - 1) { most = max(most, abs(h[i - 1] + h[i + 1] - 2 * h[i])) }
        return most
    }

    static func word(_ text: String, _ advance: (WordItem) -> Float) -> Float {
        text.reduce(0) { sum, c in
            let item = letter(c)
            return sum + advance(item) / item.size * size * spacing
        }
    }

    private static func measure(_ line: [SIMD2<Float>]) -> [Float] {
        var out: [Float] = [0]
        for (a, b) in zip(line, line.dropFirst()) {
            out.append(out[out.count - 1] + flatLength(b - a))
        }
        return out
    }

    /// One even bend through three points, `long` from end to end.
    private static func arc(_ a: SIMD2<Float>, _ m: SIMD2<Float>, _ b: SIMD2<Float>, _ long: Float) -> [SIMD2<Float>] {
        let handle = m * 2 - (a + b) / 2
        let points = (0...40).map { i -> SIMD2<Float> in
            let u = Float(i) / 40
            return a * ((1 - u) * (1 - u)) + handle * (2 * u * (1 - u)) + b * (u * u)
        }
        let length = measure(points)[40], middle = points[20]
        return points.map { middle + ($0 - middle) * (long / max(length, 1e-6)) }
    }

    /// Four numbers a corner, east and south and where in the picture of words,
    /// with each letter cut in pieces so it follows the ground. `face` is the
    /// way the camera looks at it, so a word is never upside down.
    public static func letters(_ names: [PaintedName], words: SceneWords, face: Float) -> [Float] {
        var out: [Float] = []
        let across = 3, down = 4
        for name in names {
            let flip = isAway(name, face)
            let spine = flip ? name.spine.reversed() : name.spine, far = measure(spine), whole = far[far.count - 1]
            func on(_ s: Float) -> (SIMD2<Float>, SIMD2<Float>) {
                let k = min(far.count - 1, max(1, far.firstIndex { $0 >= s } ?? far.count - 1))
                let d = spine[k] - spine[k - 1], length = max(flatLength(d), 1e-9)
                return (spine[k - 1] + d / length * (s - far[k - 1]), d / length)
            }
            var at = (whole - name.length) / 2
            for c in name.text {
                let item = letter(c), scale = name.size / item.size
                guard let place = words.places[item] else { continue }
                let step = place.advance * scale * spacing
                defer { at += step }
                guard c != " " else { continue }
                let (middle, ahead) = on(at + step / 2)
                // The letters stand beside the trail, on its upper side as seen.
                let down_ = SIMD2(-ahead.y, ahead.x), (u0, v0, u1, v1) = words.uv(place)
                func corner(_ i: Int, _ j: Int) -> [Float] {
                    let u = Float(i) / Float(across), v = Float(j) / Float(down)
                    let p = middle + ahead * ((u - 0.5) * place.width * scale) + down_ * ((v * place.height - item.baseline) * scale - name.size * 0.7)
                    return [p.x, p.y, u0 + (u1 - u0) * u, v0 + (v1 - v0) * v]
                }
                for i in 0..<across {
                    for j in 0..<down {
                        let a = corner(i, j), b = corner(i + 1, j), c = corner(i, j + 1), d = corner(i + 1, j + 1)
                        out += a + c + b + b + c + d
                    }
                }
            }
        }
        return out
    }

    /// Which names are turned round, seen from here: when this changes their
    /// letters are laid again.
    public static func turned(_ names: [PaintedName], face: Float) -> [Bool] { names.map { isAway($0, face) } }

    /// Whether a name would be upside down from here.
    static func isAway(_ name: PaintedName, _ face: Float) -> Bool {
        let d = name.spine[name.spine.count - 1] - name.spine[0]
        return d.x * cosine(face) - d.y * sine(face) < 0
    }
}

/// A name standing on a thin post, and the plates at the line's ends.
public struct SceneSigns: Sendable {
    public struct Shown: Equatable, Sendable {
        var at: SIMD3<Float>
        /// 0 to 1.
        var strength: Float
        var lines: [WordItem]
        /// Points from its place up to the words.
        var post: Float
        /// Of the item's own size.
        var scale: Float
    }

    /// The words of the labels that stand in the live view.
    public static func items(_ labels: [TerrainLabel]) -> [WordItem] { labels.flatMap(lines) }

    private static func lines(_ label: TerrainLabel) -> [WordItem] {
        let parts = label.text.components(separatedBy: "\n")
        switch label.kind {
        case .end: return [WordItem(label.text, size: 40, weight: 700, edge: 5, plate: true)]
        case .kilometre, .north: return [WordItem(label.text, size: 40, weight: 700, edge: 5)]
        case .summit: return parts.enumerated().map { WordItem($1, size: $0 == 0 ? 44 : 34, weight: $0 == 0 ? 800 : 600, edge: 5) }
        }
    }

    /// Which labels stand in this view, and how strongly. `scale` follows the
    /// phone's text size.
    public static func standing(_ model: TerrainModel, camera: TerrainCamera, width: Float, height: Float, names: Bool, scale: Float,
                                advance: (WordItem) -> Float) -> [Shown] {
        let labels = model.labels.filter { names || $0.kind != .summit }, each = scale * 0.32
        func post(_ l: TerrainLabel) -> Float { l.kind == .summit ? 22 : 9 }
        let sizes = labels.map { l -> (width: Float, height: Float) in
            let lines = lines(l)
            let wide = (lines.map { advance($0) + $0.pad }.max() ?? 0) * each
            return (wide, lines.reduce(0) { $0 + $1.size * 1.3 } * each + post(l))
        }
        let places = TerrainLabels.layout(labels, sizes: sizes, camera: camera, model: model, width: width, height: height)
        return zip(labels, places).compactMap { label, place in
            guard let place else { return nil }
            // Half a peak's name at the edge of the screen says nothing.
            if label.kind == .summit, let x = camera.screen(label.at, width: width, height: height)?.x {
                let half = (lines(label).map(advance).max() ?? 0) * each / 2
                if x < half || x > width - half { return nil }
            }
            return Shown(at: label.at, strength: place.hidden ? 0.35 : 1, lines: lines(label), post: post(label), scale: each)
        }
    }

    /// Sixteen numbers a corner: where it stands and how strong; points across
    /// and up, and where its letters are; the ink; the dark behind it.
    public static func corners(_ shown: [Shown], words: SceneWords, look: SceneLook) -> [Float] {
        var out: [Float] = []
        for s in shown where s.strength > 0.01 {
            func quad(_ x: ClosedRange<Float>, _ y: ClosedRange<Float>, _ uv: (Float, Float, Float, Float), _ ink: SceneLook.Colour, _ edge: SIMD4<Float>) {
                func corner(_ right: Bool, _ top: Bool) -> [Float] {
                    [s.at.x, s.at.y, s.at.z, s.strength, right ? x.upperBound : x.lowerBound, top ? y.upperBound : y.lowerBound,
                     right ? uv.2 : uv.0, top ? uv.1 : uv.3, ink.x, ink.y, ink.z, 1, edge.x, edge.y, edge.z, edge.w]
                }
                out += corner(false, false) + corner(true, false) + corner(false, true) + corner(false, true) + corner(true, false) + corner(true, true)
            }
            quad(-0.75...0.75, 0...s.post, (-1, -1, -1, -1), look.signInk, look.signEdge)
            var foot = s.post
            for item in s.lines.reversed() {
                guard let place = words.places[item] else { continue }
                let wide = place.width * s.scale, high = place.height * s.scale, over = item.pad * s.scale * 0.75
                // A plate is the line's own colour, its words the line's edge.
                let ink = item.plate ? look.plateInk : look.signInk
                let edge = item.plate ? SIMD4(look.line, 0.95) : look.signEdge
                quad((-wide / 2)...(wide / 2), (foot - over)...(foot - over + high), words.uv(place), ink, edge)
                foot += high - over * 2
            }
        }
        return out
    }
}

extension SceneLook {
    /// Black or white, whichever reads on the line's colour.
    var plateInk: Colour {
        let bright = line.x * 0.2126 + line.y * 0.7152 + line.z * 0.0722
        return bright > 0.18 ? Colour(0.012, 0.008, 0.006) : Colour(1, 1, 1)
    }
}
