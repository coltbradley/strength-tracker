// A run or ski day as one still picture: what can be said on it, how it is laid
// out and in which colours. The iPhone draws it (RoutePictureView) and keeps it
// nowhere. The map in it is placed by hand; everything around it is decided here.

import Foundation
import StrengthReads

/// What a picture can say about a run or a ski day.
public struct RoutePicture: Equatable, Sendable {
    public struct Figure: Equatable, Sendable, Identifiable {
        public enum Kind: String, CaseIterable, Sendable { case distance, skied, runs, time, climb, pace, heartRate, moving, descent, power }
        public var kind: Kind
        public var label: String
        public var value: String
        public var id: String { kind.rawValue }
    }

    public struct Split: Equatable, Sendable {
        public var label: String
        /// Longer took longer, 0 to 1; nil where part of it was not recorded.
        public var fill: Double?
        public var isFastest: Bool
    }

    public var title: String
    /// "Sat 5 Dec 2026".
    public var day: String?
    /// All there are, the most telling first.
    public var figures: [Figure]
    /// The way up and down, evenly along it, 0 to 1 from its lowest to its highest.
    public var heights: [Double] = []
    public var splits: [Split] = []
    /// "km" or "mi": what one split is.
    public var splitUnit = ""
    public var isSkiDay: Bool

    init(_ a: Activity, day: String?, card: [RunCard.Figure]) {
        title = ActivityListModel.title(a)
        self.day = day
        isSkiDay = a.sport == "ski"
        var all: [Figure] = []
        func add(_ kind: Figure.Kind, _ label: String, _ value: String?) {
            if let value { all.append(Figure(kind: kind, label: label, value: value)) }
        }
        if isSkiDay {
            // Distance and climb are partly lifts, so only what was skied or climbed on foot counts.
            for f in card {
                switch f.kind {
                case .descended: add(.skied, "Skied down", EnduranceText.height(f.total))
                case .climbed: add(.climb, "Climbed", EnduranceText.height(f.total))
                case .runs: add(.runs, "Runs", EnduranceText.whole(f.total))
                case .distance: add(.distance, "Distance", EnduranceText.distance(f.total))
                }
            }
        } else {
            add(.distance, "Distance", a.distanceM.map(EnduranceText.distance))
        }
        add(.time, "Time", (a.elapsedS ?? a.movingS).map(EnduranceText.duration))
        if !isSkiDay {
            add(.climb, "Climb", a.ascentM.map(EnduranceText.height))
            if Sport.isOnFoot(a.sport), let m = a.distanceM, let s = a.movingS ?? a.elapsedS, s > 0 { add(.pace, "Pace", EnduranceText.pace(m / s)) }
        }
        add(.heartRate, "Heart rate", a.avgHr.map { "\(EnduranceText.whole($0)) bpm" })
        if !isSkiDay {
            if let moving = a.movingS, let whole = a.elapsedS, whole - moving >= 60 { add(.moving, "Moving", EnduranceText.duration(moving)) }
            add(.descent, "Descent", a.descentM.map(EnduranceText.height))
            add(.power, "Power", a.avgPowerW.map { "\(EnduranceText.whole($0)) W" })
        }
        figures = all
    }

    mutating func add(_ timeline: RouteTimeline?, _ splits: RunSplits?) {
        heights = timeline.map(Self.heights) ?? []
        guard let splits, splits.rows.filter({ $0.fill != nil }).count > 1 else { return }
        self.splits = splits.rows.map { Split(label: $0.label, fill: $0.fill, isFastest: $0.mark == .fastest) }
        splitUnit = splits.heads.first ?? ""
    }

    static let steps = 160

    /// Evenly along the way, not in time: a long stop is no plain.
    private static func heights(_ timeline: RouteTimeline) -> [Double] {
        even(timeline.heights.compactMap { p in timeline.distance(at: p.t).map { ($0, p.value) } })
    }

    static func even(_ points: [(metres: Double, height: Double)]) -> [Double] {
        guard let first = points.first, let last = points.last, last.metres > first.metres,
              let low = points.map(\.height).min(), let high = points.map(\.height).max(), high > low else { return [] }
        // A flat run is drawn flat: thirty metres fill the height at the least.
        let tall = max(30, high - low)
        var i = 0
        return (0..<steps).map { k in
            let at = first.metres + (last.metres - first.metres) * Double(k) / Double(steps - 1)
            while i < points.count - 2, points[i + 1].metres < at { i += 1 }
            let a = points[i], b = points[i + 1], long = b.metres - a.metres
            let height = long > 0 ? a.height + (b.height - a.height) * min(1, max(0, (at - a.metres) / long)) : b.height
            return (height - low) / tall
        }
    }

    /// The figures a person chose, in the picture's own order.
    public func shown(_ choice: PictureChoice) -> [Figure] {
        var chosen = figures.filter { choice.figures.contains($0.kind) }
        if choice.layout == .large, let i = chosen.firstIndex(where: { $0.kind == choice.large }) { chosen.insert(chosen.remove(at: i), at: 0) }
        return Array(chosen.prefix(frame(choice).figures))
    }

    /// What can be drawn under the numbers: nothing where this activity has no such thing.
    public func band(_ choice: PictureChoice) -> PictureChoice.Band {
        guard choice.layout != .map else { return .none }
        switch choice.band {
        case .heights: return heights.isEmpty ? .none : .heights
        case .splits: return splits.isEmpty ? .none : .splits
        case .none: return .none
        }
    }

    public func frame(_ choice: PictureChoice) -> PictureFrame {
        PictureFrame(choice, figures: figures.filter { choice.figures.contains($0.kind) }.count, hasBand: band(choice) != .none)
    }

    public func spoken(_ choice: PictureChoice) -> String {
        guard choice.layout != .map else { return "The route on its map" }
        return ([title, day].compactMap { $0 } + shown(choice).map { "\($0.label) \($0.value)" }).joined(separator: ". ")
    }

    /// "Long trail run Sat 5 Dec 2026": without what a file name cannot hold.
    public var fileName: String {
        let plain = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == " " ? Character($0) : " " }
        let words = String(plain).split(separator: " ").prefix(6).joined(separator: " ")
        return [words.isEmpty ? "Route" : words, day].compactMap { $0 }.joined(separator: " ")
    }
}

/// How a person likes their pictures; kept on this phone. Where a run starts and
/// ends is not in it: that is asked anew for each picture.
public struct PictureChoice: Codable, Equatable, Sendable {
    public enum Layout: String, Codable, CaseIterable, Sendable, Identifiable {
        /// The same quiet card whatever the map looks like.
        case plain
        /// Over the foot of the map.
        case over
        /// One number large.
        case large
        /// A frame in the map's own colours.
        case poster
        case map
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .plain: "Plain"
            case .over: "On the map"
            case .large: "Big number"
            case .poster: "Poster"
            case .map: "Map only"
            }
        }
        /// The map fills the picture, and words stand on it.
        public var fills: Bool { self != .plain && self != .poster }
    }

    public enum Shape: String, Codable, CaseIterable, Sendable, Identifiable {
        case upright, square, story
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .upright: "4:5"
            case .square: "Square"
            case .story: "Story"
            }
        }
        public var height: Double {
            switch self {
            case .upright: 500
            case .square: 400
            case .story: 711
            }
        }
    }

    public enum Band: String, Codable, CaseIterable, Sendable, Identifiable {
        case none, heights, splits
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .none: "Nothing"
            case .heights: "Height"
            case .splits: "Splits"
            }
        }
    }

    public var layout = Layout.over
    public var shape = Shape.upright
    /// The 3D look the map wears; nil is the line alone, on plain paper.
    public var look: MapLook? = .standard
    /// Of plain paper.
    public var isDark = false
    public var figures: Set<RoutePicture.Figure.Kind> = [.distance, .time, .climb, .skied, .runs]
    /// The one that is large where one is; the first there is when this activity has none such.
    public var large = RoutePicture.Figure.Kind.distance
    public var band = Band.heights
    public var tint: TintKind?

    public init() {}

    /// The looks a picture can have: sunlight's is the flat map's alone.
    public static let looks = MapLook.allCases.filter { $0 != .sunlight }

    // A choice saved by another build keeps what this one knows.
    enum CodingKeys: String, CodingKey { case layout, shape, look, isLine, isDark, figures, large, band, tint }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func word(_ key: CodingKeys) -> String? { try? c.decodeIfPresent(String.self, forKey: key) }
        layout = word(.layout).flatMap(Layout.init) ?? layout
        shape = word(.shape).flatMap(Shape.init) ?? shape
        let isLine = (try? c.decodeIfPresent(Bool.self, forKey: .isLine)) ?? false
        look = isLine ? nil : word(.look).flatMap(MapLook.init).flatMap { Self.looks.contains($0) ? $0 : nil } ?? .standard
        isDark = (try? c.decodeIfPresent(Bool.self, forKey: .isDark)) ?? isDark
        band = word(.band).flatMap(Band.init) ?? band
        large = word(.large).flatMap(RoutePicture.Figure.Kind.init) ?? large
        tint = word(.tint).flatMap(TintKind.init)
        if let known = try? c.decodeIfPresent([String].self, forKey: .figures) { figures = Set(known.compactMap(RoutePicture.Figure.Kind.init)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(layout.rawValue, forKey: .layout)
        try c.encode(shape.rawValue, forKey: .shape)
        try c.encodeIfPresent(look?.rawValue, forKey: .look)
        try c.encode(look == nil, forKey: .isLine)
        try c.encode(isDark, forKey: .isDark)
        try c.encode(large.rawValue, forKey: .large)
        try c.encode(band.rawValue, forKey: .band)
        try c.encodeIfPresent(tint?.rawValue, forKey: .tint)
        try c.encode(RoutePicture.Figure.Kind.allCases.filter(figures.contains).map(\.rawValue), forKey: .figures)
    }

    public static func read(_ saved: String) -> PictureChoice { (try? JSONDecoder().decode(PictureChoice.self, from: Data(saved.utf8))) ?? PictureChoice() }
    public var saved: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    /// The colours around the map.
    public func ink(skis: Bool) -> PictureInk {
        // The neutral card is the same beside every map, and a line alone has no map to take after.
        guard layout != .plain, let look else { return isDark ? .dark : .light }
        return layout == .poster ? .poster(look) : .over(look, skis: skis)
    }
}

/// Where everything is, in points of a picture 400 wide.
public struct PictureFrame: Equatable, Sendable {
    public static let width = 400.0, margin = 22.0
    public var height: Double
    /// The map's own place.
    public var map: (x: Double, y: Double, width: Double, height: Double)
    /// How high the words stand from the foot of the picture.
    public var foot: Double
    /// How many figures there is room for.
    public var figures: Int

    /// One or two figures are larger, so that they do not look lost.
    public var isLarger: Bool
    /// Below the last of the words. A story's foot is where other apps put their own buttons.
    public var under: Double

    static let row = 46.0, larger = 56.0, band = 58.0
    /// How far the shade begins above the words.
    public static let shade = 40.0

    init(_ choice: PictureChoice, figures wanted: Int, hasBand: Bool) {
        height = choice.shape.height
        let isLarger = choice.layout != .large && wanted <= 2, high = isLarger ? Self.larger : Self.row, under = choice.shape == .story ? 64.0 : 24.0
        (self.isLarger, self.under) = (isLarger, under)
        /// The least of its height a picture leaves to the map.
        let least = height * 0.44
        func foot(_ rows: Int) -> Double {
            let title = switch choice.layout {
            case .poster: 74.0
            case .large: wanted == 0 ? 34.0 : 110.0
            default: 56.0
            }
            return title + Double(rows) * high + (hasBand ? Self.band : 0) + under + 2
        }
        /// The large one stands above the row of the others.
        let first = choice.layout == .large ? 1 : 0
        var rows = min(2, (max(0, wanted - first) + 2) / 3)
        while rows > 1, height - foot(rows) < least { rows -= 1 }
        figures = first + rows * 3
        self.foot = choice.layout == .map ? 0 : foot(rows)
        switch choice.layout {
        case .plain: map = (Self.margin, Self.margin, Self.width - Self.margin * 2, height - self.foot - Self.margin)
        case .poster: map = (14, 14, Self.width - 28, height - self.foot - 14)
        default: map = (0, 0, Self.width, height)
        }
    }

    /// Of the map's own height, how much of its foot is under words.
    public var covered: Double { map.height == height && foot > 0 ? (foot + Self.shade / 2) / height : 0 }

    public static func == (a: PictureFrame, b: PictureFrame) -> Bool { a.height == b.height && a.map == b.map && a.foot == b.foot && a.figures == b.figures }
}

/// The colours of the words and of what is around the map, as "#rrggbb".
public struct PictureInk: Equatable, Sendable {
    /// Behind the words: the card's, or the shade over the foot of the map.
    public var paper: String
    public var text: String
    public var dim: String
    /// The profile, the splits and, without a map, the route.
    public var line: String

    static let light = PictureInk(paper: "#fafafa", text: "#17171a", dim: "#5c5c64", line: "#17171a")
    static let dark = PictureInk(paper: "#141416", text: "#f6f6f7", dim: "#a9a9b2", line: "#f6f6f7")

    /// The margins of a poster are the look's own table, paper or sky.
    static func poster(_ look: MapLook) -> PictureInk {
        switch look {
        case .standard, .sunlight: PictureInk(paper: "#241a16", text: "#fff4dc", dim: "#d0b596", line: "#ff8a4c")
        case .tabletop: PictureInk(paper: "#e9dccd", text: "#3a271b", dim: "#6d5443", line: "#b8340f")
        case .ink: PictureInk(paper: "#f8f3e6", text: "#15130f", dim: "#5f594c", line: "#b30d26")
        case .painted: PictureInk(paper: "#2b2440", text: "#ffe9cf", dim: "#cbb2b8", line: "#ff8558")
        case .summer: PictureInk(paper: "#fdf8ea", text: "#17405c", dim: "#4a6b7c", line: "#c62a1b")
        case .paper: PictureInk(paper: "#f3e8d6", text: "#22423a", dim: "#55695f", line: "#bd2e18")
        }
    }

    /// On the map itself the words stand on the look's own shade.
    static func over(_ look: MapLook, skis: Bool) -> PictureInk {
        switch look {
        case .standard, .sunlight: PictureInk(paper: skis ? "#162246" : "#24160e", text: "#fffaf0", dim: "#e2d3bd", line: "#ff8a4c")
        case .tabletop, .ink, .paper: poster(look)
        case .painted: PictureInk(paper: "#1f1a33", text: "#fff1dc", dim: "#dcc6c4", line: "#ff8558")
        case .summer: PictureInk(paper: "#122c49", text: "#fffbef", dim: "#cfe0ea", line: "#ffb38f")
        }
    }
}

/// How the line alone was placed by hand.
public struct LinePlacement: Equatable, Sendable {
    /// Points of the picture, from where it fits by itself.
    public var x = 0.0, y = 0.0
    public var zoom = 1.0
    public var turn = 0.0

    public init() {}

    public mutating func move(_ dx: Double, _ dy: Double) {
        x = min(400, max(-400, x + dx))
        y = min(700, max(-700, y + dy))
    }

    public mutating func scale(_ by: Double) {
        guard by > 0, by.isFinite else { return }
        let next = min(8, max(0.4, zoom * by)), real = next / zoom
        (x, y, zoom) = (x * real, y * real, next)
    }
}

/// The route cut and sorted for a picture of the line alone.
public struct RouteStrokes: Sendable {
    public var plain: [[RouteDrawing.Point]] = []
    public var colours: [(band: TintBand, line: [RouteDrawing.Point])] = []
    /// A ski day's runs, lifts and climbs; empty on any other.
    public var legs: [(kind: SkiKind, line: [RouteDrawing.Point])] = []
}

extension RouteDrawing {
    /// Without its first and last part where they are to be hidden, cut as a
    /// film's is (`SceneLine.withoutEnds`).
    public func pictured(_ tint: TintKind?, hidesEnds: Bool) -> RouteStrokes {
        let bounds = hidesEnds ? kept() : (0, Double.infinity)
        var before = [0.0]
        for own in lengths { before.append(before[before.count - 1] + (own.last ?? 0)) }
        func cut(_ on: RouteSpan) -> [Point]? {
            let a = max(min(on.from, on.to), bounds.0 - before[on.line]), b = min(max(on.from, on.to), bounds.1 - before[on.line])
            guard b > a else { return nil }
            let line = piece(on.line, a, b)
            return line.count > 1 ? line : nil
        }
        var out = RouteStrokes()
        out.plain = lines.indices.compactMap { cut(RouteSpan(line: $0, from: 0, to: lengths[$0].last ?? 0)) }
        out.legs = legs.flatMap { leg in leg.on.compactMap(cut).map { (leg.kind, $0) } }
        if let t = tints.first(where: { $0.kind == tint }) {
            out.colours = t.lines.compactMap { l in
                guard t.bands.indices.contains(l.band), let line = l.on.flatMap(cut) else { return nil }
                return (t.bands[l.band], line)
            }
        }
        return out
    }

    /// From where to where along the whole of it is shown.
    private func kept() -> (Double, Double) {
        guard let first = lines.first?.first, let last = lines.last?.last else { return (0, .infinity) }
        let whole = lengths.reduce(0) { $0 + ($1.last ?? 0) }, most = whole * Double(1 - SceneLine.leastShare) / 2, hidden = Double(SceneLine.hiddenM)
        func far(_ p: Point, _ q: Point) -> Double { ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot() * metresPerUnit }
        var places: [(at: Double, p: Point)] = [], gone = 0.0
        for (line, own) in zip(lines, lengths) {
            places += zip(line, own).map { (gone + $1, $0) }
            gone += own.last ?? 0
        }
        let from = min(most, places.first { far($0.p, first) >= hidden }?.at ?? most)
        let to = max(whole - most, places.last { far($0.p, last) >= hidden }?.at ?? whole - most)
        return (from, to)
    }
}

/// What the picture's page says.
public enum PictureText {
    public static let share = "Share picture"
    public static let ask = "Make a picture"
    public static let placeLine = "Drag, pinch or turn to place it"
    public static let placeMap = "One finger turns, two move, pinch to zoom"
    public static let large = "Large number"
    public static let whole = "Show the whole route"
    public static let lineOnly = "Line only"
    public static let noMap = "The 3D looks need this area’s map on the phone. The line alone works without it."
    public static let hideMore = "Leaves the first and last part of the way off the picture. The numbers stay those of all of it."
    public static let failed = "The picture could not be made. Try again."
    public static func room(_ shown: Int) -> String { "There is room for \(shown) numbers in this layout." }
}

extension RoutePicture.Figure {
    /// "26.2" and "mi", for a number that stands large; a time has no unit.
    public var parted: (number: String, unit: String?) {
        guard let gap = value.lastIndex(where: { $0 == " " || $0 == "\u{00a0}" || $0 == "\u{202f}" }) else { return (value, nil) }
        return (String(value[..<gap]), String(value[value.index(after: gap)...]))
    }
}
