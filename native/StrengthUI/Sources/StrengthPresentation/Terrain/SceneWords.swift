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
    /// How far to the upper side of its middle line the letters stand, so that
    /// neither the run nor the trail itself goes through them.
    var lift: Float
    /// An even sheet over the ground here, which the letters lie on: on the
    /// ground itself every fold would break them.
    var sheet: Sheet

    struct Sheet: Equatable, Sendable {
        /// Its height in the middle, how it rises along the word, how it bends,
        /// and how it rises across.
        var middle: Float
        var along: Float
        var bend: Float
        var across: Float

        /// `u` goes from -1 to 1 along the word, `v` is the way to its upper side.
        func height(_ u: Float, _ v: Float) -> Float { middle + u * (along + u * bend) + v * across }

        /// Nil where the ground is too rough or bent for it.
        init?(_ spine: [SIMD2<Float>], lift: Float, size: Float, _ model: TerrainModel) {
            var n: Float = 0, h: Float = 0, uh: Float = 0, uuh: Float = 0, uu: Float = 0, uuuu: Float = 0, rise: Float = 0
            var points: [(u: Float, v: Float, y: Float)] = []
            let top = lift + size * PaintedName.capital
            for i in stride(from: 0, to: spine.count, by: 4) {
                let d = spine[min(i + 1, spine.count - 1)] - spine[max(i - 1, 0)], ahead = d / max(flatLength(d), 1e-9), up = SIMD2(ahead.y, -ahead.x)
                let a = spine[i] + up * lift, b = spine[i] + up * top
                guard let low = model.height(x: a.x, z: a.y), let high = model.height(x: b.x, z: b.y) else { return nil }
                let u = Float(i) / Float(spine.count - 1) * 2 - 1, y = (low + high) / 2
                points += [(u, lift, low), (u, top, high)]
                (n, h, uh, uuh, uu, uuuu, rise) = (n + 1, h + y, uh + u * y, uuh + u * u * y, uu + u * u, uuuu + u * u * u * u, rise + high - low)
            }
            across = rise / n / (top - lift)
            along = uh / uu
            bend = (n * uuh - uu * h) / (n * uuuu - uu * uu)
            middle = (h - bend * uu) / n - across * (lift + top) / 2
            let off = points.map { $0.y - height($0.u, $0.v) }, most = off.max() ?? 0
            guard most < size * 0.4, (off.min() ?? 0) > -size * 0.4, abs(bend) < size * 1.5 else { return nil }
            middle += most + 0.004
        }
    }

    /// The same name is laid in several sizes and places, and both ways round;
    /// the view shows the first that can be read (NameSight), so it
    /// does not change while a larger one stays in view.
    static let sizes: [Float] = [0.34, 0.25, 0.19, 0.15, 0.12, 0.09]
    /// Trails that get their name, and places along each for one size.
    static let most = 12, places = 3
    /// Of a letter's size: how tall a capital is.
    static let capital: Float = 0.72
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
        let run = line.pieces.flatMap { $0 }.map { SIMD2($0.x, $0.z) }
        func rank(_ name: String) -> (Int, Float) { (followed.firstIndex(of: name) ?? followed.count, -lengths[name]!) }
        var out: [PaintedName] = []
        let order = longest.keys.sorted { a, b in
            let (i, m) = rank(a), (j, n) = rank(b)
            return i != j ? i < j : m != n ? m < n : a < b
        }
        var texts = 0
        for name in order where texts < most {
            let points = longest[name]!, far = measure(points), whole = far[far.count - 1], before = out.count
            for size in sizes {
                let wide = word(name, size, advance)
                guard wide < whole * 1.1, wide < 3.4 else { continue }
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
                let own = SceneStrip.spaced(points, 0.03)
                var found: [(names: [PaintedName], middle: SIMD2<Float>, cost: Float)] = []
                for share in stride(from: Float(0.06), through: 0.94, by: 0.04) {
                    let start = whole * share - wide / 2
                    guard start > -wide * 0.05, start + wide < whole + wide * 0.05 else { continue }
                    let a = soft(start), m = soft(start + wide / 2), b = soft(start + wide), chord = b - a, long = flatLength(chord)
                    guard long > wide * 0.62 else { continue }
                    let bow = abs(chord.x * (m.y - a.y) - chord.y * (m.x - a.x)) / long
                    guard bow < wide * 0.08, inside(a, cover), inside(b, cover) else { continue }
                    let spine = arc(a, m, b, wide)
                    let reach = wide / 2 + size * 2.5
                    let mine = beside(own.filter { flatLength($0 - m) < reach }, spine, size)
                    // Along a trail that winds under it a word belongs to nothing.
                    guard !mine.isEmpty, mine.allSatisfy({ abs($0) < size * 1.5 }) else { continue }
                    let across = mine + beside(run.filter { flatLength($0 - m) < reach }, spine, size)
                    let lift = room(across, size), turned = room(across.map { -$0 }, size)
                    let ways = [(spine, lift), (spine.reversed(), turned)].compactMap { spine, lift in
                        lift.flatMap { lift in
                            Sheet(spine, lift: lift, size: size, model).map { PaintedName(text: name, size: size, spine: spine, length: wide, lift: lift, sheet: $0) }
                        }
                    }
                    guard !ways.isEmpty else { continue }
                    let near = run.map { flatLength($0 - m) }.min() ?? 9
                    let cost = bow / wide + (ways.count == 1 ? 0.4 : 0) + near * 0.1
                    found.append((ways, spine[20], cost))
                }
                var kept: [SIMD2<Float>] = []
                for one in found.sorted(by: { $0.cost < $1.cost }) where kept.count < places {
                    // A little further along is no other place.
                    guard kept.allSatisfy({ flatLength($0 - one.middle) > wide * 0.8 }) else { continue }
                    kept.append(one.middle)
                    out += one.names
                }
            }
            if out.count > before { texts += 1 }
        }
        return Array(out.prefix(NameSight.most))
    }

    /// How far to the upper side of a word each of these points lies, of those
    /// that are beside it at all.
    private static func beside(_ points: [SIMD2<Float>], _ spine: [SIMD2<Float>], _ size: Float) -> [Float] {
        points.compactMap { p in
            var near = 0, least = Float.infinity
            for (i, s) in spine.enumerated() {
                let d = flatLength(p - s)
                if d < least { (near, least) = (i, d) }
            }
            let i = min(near, spine.count - 2), d = spine[i + 1] - spine[i], ahead = d / max(flatLength(d), 1e-9), to = p - spine[near]
            guard abs(to.x * ahead.x + to.y * ahead.y) < size * 0.4 else { return nil }
            return to.x * ahead.y - to.y * ahead.x
        }
    }

    /// The nearest place for the letters with nothing going through them.
    private static func room(_ across: [Float], _ size: Float) -> Float? {
        for share in stride(from: Float(0.7), through: 2.1, by: 0.1) {
            let low = (share - 0.6) * size, top = (share + capital + 0.35) * size
            if !across.contains(where: { $0 > low && $0 < top }) { return share * size }
        }
        return nil
    }

    private static func inside(_ p: SIMD2<Float>, _ cover: LandCover) -> Bool { max(abs(p.x) / cover.reach.x, abs(p.y) / cover.reach.y) < 0.86 }

    static func word(_ text: String, _ size: Float, _ advance: (WordItem) -> Float) -> Float {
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

    /// Six numbers a corner: east and south, where in the picture of words, how
    /// high, and which name it is (`SceneFrame.names` says how strongly it
    /// shows). Each letter is cut in pieces so it bends with its sheet.
    public static func letters(_ names: [PaintedName], words: SceneWords) -> [Float] {
        var out: [Float] = []
        let across = 3, down = 4
        for (index, name) in names.enumerated() {
            let spine = name.spine, far = measure(spine), whole = far[far.count - 1]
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
                    let right = (u - 0.5) * place.width * scale, below = (v * place.height - item.baseline) * scale - name.lift
                    let p = middle + ahead * right + down_ * below, y = name.sheet.height((at + step / 2 + right) / whole * 2 - 1, -below)
                    return [p.x, p.y, u0 + (u1 - u0) * u, v0 + (v1 - v0) * v, y, Float(index)]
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
        /// Points to the right, for a plate that would be cut at the picture's edge.
        var aside: Float = 0
    }

    /// The words of the labels that stand in the live view.
    public static func items(_ labels: [TerrainLabel]) -> [WordItem] { labels.flatMap(lines) }

    private static func lines(_ label: TerrainLabel) -> [WordItem] {
        let parts = label.text.components(separatedBy: "\n")
        switch label.kind {
        case .end: return [WordItem(label.text, size: 40, weight: 700, edge: 5, plate: true)]
        case .kilometre, .north: return [WordItem(label.text, size: 40, weight: 700, edge: 5)]
        // Quieter than a peak's: its shape already says most of it.
        case .landmark: return [WordItem(label.text, size: 38, weight: 700, edge: 5)]
        case .summit: return parts.enumerated().map { WordItem($1, size: $0 == 0 ? 44 : 34, weight: $0 == 0 ? 800 : 600, edge: 5) }
        }
    }

    /// Which labels stand in this view, and how strongly. `scale` follows the
    /// phone's text size.
    public static func standing(_ model: TerrainModel, camera: TerrainCamera, width: Float, height: Float, names: Bool, landmarks: Bool = true, line: SceneLine? = nil, scale: Float,
                                advance: (WordItem) -> Float) -> [Shown] {
        // With the ends of the way left off, nothing says where they were.
        let ends = line?.hidesEnds == true ? [model.line.first?.first, model.line.last?.last].compactMap { $0 } : [], hidden = SceneLine.hiddenM * model.unitsPerMetre
        let labels = model.labels.filter { l in
            if !ends.isEmpty, l.kind == .end || l.kind == .kilometre && ends.contains(where: { TerrainModel.flat($0, l.at) < hidden }) { return false }
            return l.kind == .summit ? names : l.kind == .landmark ? names && landmarks : true
        }, each = scale * 0.32
        func post(_ l: TerrainLabel) -> Float { l.kind == .summit ? 22 : l.kind == .landmark ? 7 : 9 }
        let sizes = labels.map { l -> (width: Float, height: Float) in
            let lines = lines(l)
            let wide = (lines.map { advance($0) + $0.pad }.max() ?? 0) * each
            return (wide, lines.reduce(0) { $0 + $1.size * 1.3 } * each + post(l))
        }
        let places = TerrainLabels.layout(labels, sizes: sizes, camera: camera, model: model, width: width, height: height)
        return zip(zip(labels, sizes), places).compactMap { sized, place in
            guard let place else { return nil }
            let (label, size) = sized
            // Half a peak's name at the edge of the screen says nothing, cut from the side or from above.
            if label.kind == .summit || label.kind == .landmark, let at = camera.screen(label.at, width: width, height: height) {
                let half = (lines(label).map(advance).max() ?? 0) * each / 2
                if at.x < half || at.x > width - half || at.y < size.height { return nil }
            }
            var shown = Shown(at: label.at, strength: place.hidden ? 0.35 : 1, lines: lines(label), post: post(label), scale: each)
            // Where the run begins stays readable while that place is in the picture.
            if label.kind == .end, let x = camera.screen(label.at, width: width, height: height)?.x, (0...width).contains(x) {
                let half = (lines(label).map { advance($0) + $0.pad * 2 }.max() ?? 0) * each / 2 + 6
                if half * 2 < width { shown.aside = min(max(x, half), width - half) - x }
            }
            return shown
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
                // A plate is the line's own colour, its words the line's edge. On
                // paper and on a model that is too loud: there only its rim is.
                let isQuiet = item.plate && !look.isLight
                if isQuiet {
                    let rim: Float = 1.6
                    quad((s.aside - wide / 2 - rim)...(s.aside + wide / 2 + rim), (foot - over - rim)...(foot - over + high + rim), words.uv(place), look.line, SIMD4(look.line, 1))
                }
                let ink = item.plate && !isQuiet ? look.plateInk : look.signInk
                var edge = item.plate && !isQuiet ? SIMD4(look.line, 0.95) : look.signEdge
                if isQuiet { edge.w = 1 }
                quad((s.aside - wide / 2)...(s.aside + wide / 2), (foot - over)...(foot - over + high), words.uv(place), ink, edge)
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
