// What a city is known by, as plain solids at their true places. A table and
// nothing else: another city is more rows. How they are drawn is `SceneLandmarks`.
//
// Places, outlines and bearings are OpenStreetMap's (© OpenStreetMap
// contributors, ODbL, read from the street tiles); heights and spans are from
// Wikipedia's article of each. Nothing here is copied from another 3D model.

import Foundation

/// A named thing that stands in one spot.
struct Landmark: Sendable {
    enum Ink: CaseIterable, Sendable { case orange, white, stone, glass, terracotta, dark }

    /// Metres: to the right, up, and ahead, which is where `bearing` points.
    typealias P = SIMD3<Float>

    enum Part: Sendable {
        /// Straight up at (right, ahead), from half as wide as `low` to half as wide as `high`.
        case prism(at: SIMD2<Float>, from: Float, to: Float, low: SIMD2<Float>, high: SIMD2<Float>, sides: Int, Ink)
        /// From one point to another, this thick to each side.
        case bar(P, P, Float, Ink)
    }

    var name: String
    var lat: Double
    var lon: Double
    var bearing: Float = 0
    /// How much larger than it is: a slim tower is lost from a hill away.
    var larger: Float
    /// Plain blocks whose middle is this near, in metres, are this very thing.
    var clears: Float
    /// Its own top, in metres.
    var tall: Float
    /// Smaller ones have a shape but no name.
    var isNamed = true
    var parts: [Part]

    /// Most telling first: the first keep their names where there is no room for all.
    static let all: [Landmark] = [sutro, pyramid, salesforce, coit, ferryTower, palace, alcatraz, windmill, southWindmill, conservatory, ferryHall, cellhouse]

    /// 298 m: three legs that draw together and part again, painted in bands.
    static let sutro: Landmark = {
        // How far the legs stand from the middle, by height.
        let shape: [(up: Float, out: Float)] = [(0, 30), (55, 23), (115, 17), (185, 10), (232, 21)]
        func out(_ up: Float) -> Float {
            for (a, b) in zip(shape, shape.dropFirst()) where up <= b.up { return a.out + (b.out - a.out) * (up - a.up) / (b.up - a.up) }
            return shape[shape.count - 1].out
        }
        func leg(_ k: Int, _ up: Float) -> P {
            // One points west, as the bearing does.
            let a = Float(k) * 2 * .pi / 3
            return P(sine(a) * out(up), up, cosine(a) * out(up))
        }
        var parts: [Part] = []
        let bands: [Float] = [0, 28, 55, 85, 115, 150, 185, 208, 232]
        for k in 0..<3 {
            for (i, (a, b)) in zip(bands, bands.dropFirst()).enumerated() { parts.append(.bar(leg(k, a), leg(k, b), 3.4, i % 2 == 0 ? .orange : .white)) }
            let foot = leg(k, 232)
            for (a, b, thick, ink) in [(232, 265, 2.4, .orange), (265, 283, 1.9, .white), (283, 298, 1.4, .orange)] as [(Float, Float, Float, Landmark.Ink)] {
                parts.append(.bar(P(foot.x, a, foot.z), P(foot.x, b, foot.z), thick, ink))
            }
            for up in [55, 115, 185, 232] as [Float] { parts.append(.bar(leg(k, up), leg((k + 1) % 3, up), up == 232 ? 3 : 1.9, up == 115 ? .white : .orange)) }
        }
        return Landmark(name: "Sutro Tower", lat: 37.75524, lon: -122.45286, bearing: 270, larger: 1.35, clears: 45, tall: 298, parts: parts)
    }()

    /// 260 m, with its two wings; turned as downtown's streets are.
    static let pyramid = Landmark(name: "Transamerica Pyramid", lat: 37.79517, lon: -122.40279, bearing: -9.4, larger: 1.4, clears: 32, tall: 260, parts: [
        .prism(at: [0, 0], from: 0, to: 195, low: [27, 27], high: [7, 7], sides: 4, .white),
        .prism(at: [0, 0], from: 195, to: 260, low: [7, 7], high: [0.4, 0.4], sides: 4, .stone),
        .prism(at: [-12, 0], from: 95, to: 207, low: [4.5, 4], high: [3.5, 3], sides: 4, .white),
        .prism(at: [12, 0], from: 95, to: 207, low: [4.5, 4], high: [3.5, 3], sides: 4, .white),
    ])

    /// 326 m, round-cornered and drawn in towards its top.
    static let salesforce = Landmark(name: "Salesforce Tower", lat: 37.78977, lon: -122.39693, bearing: 45, larger: 1.25, clears: 30, tall: 326, parts: [
        .prism(at: [0, 0], from: 0, to: 95, low: [26, 26], high: [25.5, 25.5], sides: 12, .glass),
        .prism(at: [0, 0], from: 95, to: 98, low: [26, 26], high: [26, 26], sides: 12, .white),
        .prism(at: [0, 0], from: 98, to: 190, low: [25.5, 25.5], high: [25, 25], sides: 12, .glass),
        .prism(at: [0, 0], from: 190, to: 193, low: [25.4, 25.4], high: [25.4, 25.4], sides: 12, .white),
        .prism(at: [0, 0], from: 193, to: 262, low: [25, 25], high: [20, 20], sides: 12, .glass),
        .prism(at: [0, 0], from: 262, to: 296, low: [20, 20], high: [16, 16], sides: 12, .glass),
        .prism(at: [0, 0], from: 296, to: 326, low: [16.6, 16.6], high: [10.5, 10.5], sides: 12, .white),
    ])

    /// 64 m, on its own hill.
    static let coit = Landmark(name: "Coit Tower", lat: 37.80237, lon: -122.40585, larger: 2, clears: 16, tall: 64, parts: [
        .prism(at: [0, 0], from: 0, to: 7, low: [13, 13], high: [13, 13], sides: 4, .white),
        .prism(at: [0, 0], from: 7, to: 52, low: [7.5, 7.5], high: [6.8, 6.8], sides: 12, .white),
        .prism(at: [0, 0], from: 52, to: 58, low: [5.6, 5.6], high: [5.6, 5.6], sides: 12, .dark),
        .prism(at: [0, 0], from: 58, to: 64, low: [6.8, 6.8], high: [6, 6], sides: 12, .white),
    ])

    /// 75 m over the hall along the water.
    static let ferryTower = Landmark(name: "Ferry Building", lat: 37.79548, lon: -122.39352, bearing: -36.4, larger: 1.8, clears: 0, tall: 75, parts: [
        .prism(at: [0, 0], from: 0, to: 43, low: [5.2, 5.2], high: [5, 5], sides: 4, .white),
        // The clock, darker on each side.
        .prism(at: [0, 0], from: 33, to: 41, low: [5.5, 3.4], high: [5.5, 3.4], sides: 4, .dark),
        .prism(at: [0, 0], from: 33, to: 41, low: [3.4, 5.5], high: [3.4, 5.5], sides: 4, .dark),
        .prism(at: [0, 0], from: 43, to: 45, low: [6, 6], high: [6, 6], sides: 4, .stone),
        .prism(at: [0, 0], from: 45, to: 54, low: [4.2, 4.2], high: [4, 4], sides: 4, .white),
        .prism(at: [0, 0], from: 54, to: 62, low: [3.2, 3.2], high: [3, 3], sides: 8, .white),
        .prism(at: [0, 0], from: 62, to: 68, low: [2.8, 2.8], high: [1, 1], sides: 8, .stone),
        .prism(at: [0, 0], from: 68, to: 75, low: [0.5, 0.5], high: [0.3, 0.3], sides: 4, .dark),
    ])

    static let ferryHall = Landmark(name: "Ferry Building", lat: 37.79553, lon: -122.39343, bearing: -36.4, larger: 1, clears: 70, tall: 18, isNamed: false, parts: [
        .prism(at: [0, 0], from: 0, to: 13, low: [23, 100], high: [23, 100], sides: 4, .stone),
        .prism(at: [0, 0], from: 13, to: 19, low: [14, 98], high: [7, 94], sides: 4, .terracotta),
    ])

    /// The rotunda: eight piers, a drum and a dome 50 m high.
    static let palace: Landmark = {
        var parts: [Part] = (0..<8).map { k in
            let a = (Float(k) + 0.5) * .pi / 4
            return .prism(at: [sine(a) * 17, cosine(a) * 17], from: 0, to: 24, low: [4, 4], high: [3.6, 3.6], sides: 8, .terracotta)
        }
        parts += [
            .prism(at: [0, 0], from: 23, to: 29, low: [22.5, 22.5], high: [22.5, 22.5], sides: 8, .stone),
            .prism(at: [0, 0], from: 29, to: 35, low: [18.5, 18.5], high: [18, 18], sides: 8, .terracotta),
        ]
        let dome: [(up: Float, out: Float)] = [(35, 17.5), (40, 16), (45, 11.5), (48.5, 6), (50, 0.5)]
        for (a, b) in zip(dome, dome.dropFirst()) { parts.append(.prism(at: [0, 0], from: a.up, to: b.up, low: [a.out, a.out], high: [b.out, b.out], sides: 12, .terracotta)) }
        return Landmark(name: "Palace of Fine Arts", lat: 37.80292, lon: -122.44840, larger: 1.7, clears: 12, tall: 50, parts: parts)
    }()

    /// 26 m, on top of the island.
    static let alcatraz = Landmark(name: "Alcatraz", lat: 37.82625, lon: -122.42217, larger: 2.6, clears: 0, tall: 26, parts: [
        .prism(at: [0, 0], from: 0, to: 21, low: [3, 3], high: [2.2, 2.2], sides: 8, .white),
        .prism(at: [0, 0], from: 21, to: 22, low: [3.4, 3.4], high: [3.4, 3.4], sides: 8, .dark),
        .prism(at: [0, 0], from: 22, to: 26, low: [1.8, 1.8], high: [0.4, 0.4], sides: 8, .dark),
    ])

    /// The prison, along the top of the island beside its lighthouse.
    static let cellhouse = Landmark(name: "Alcatraz", lat: 37.82683, lon: -122.42300, bearing: -57.6, larger: 1.25, clears: 30, tall: 18, isNamed: false, parts: [
        .prism(at: [0, 0], from: 0, to: 14, low: [19, 63], high: [19, 63], sides: 4, .stone),
        .prism(at: [0, 0], from: 14, to: 18, low: [11, 56], high: [10, 55], sides: 4, .white),
    ])

    /// At the park's end by the sea; its sails face the wind off it.
    static let windmill = mill("Dutch Windmill", 37.77044, -122.50941, larger: 2.4)
    /// The other corner's, a third as large again as the first.
    static let southWindmill = mill("Murphy Windmill", 37.76500, -122.50870, larger: 2.8)

    private static func mill(_ name: String, _ lat: Double, _ lon: Double, larger: Float) -> Landmark {
        var parts: [Part] = [
            .prism(at: [0, 0], from: 0, to: 16, low: [6, 6], high: [3.6, 3.6], sides: 8, .stone),
            .prism(at: [0, 0], from: 16, to: 20, low: [4, 4], high: [1.2, 1.2], sides: 8, .dark),
        ]
        for k in 0..<4 {
            let a = (Float(k) + 0.35) * .pi / 2
            parts.append(.bar(P(0, 17, 5), P(sine(a) * 14, 17 + cosine(a) * 14, 5), 1, .white))
        }
        return Landmark(name: name, lat: lat, lon: lon, bearing: 270, larger: larger, clears: 14, tall: 23, parts: parts)
    }

    /// A white glass house: two long wings with rounded roofs, a pavilion at each end and a dome.

    static let conservatory: Landmark = {
        var parts: [Part] = [
            .prism(at: [0, 0], from: 0, to: 1.5, low: [37, 6.5], high: [37, 6.5], sides: 4, .stone),
            .prism(at: [0, 0], from: 1.5, to: 5, low: [36, 6], high: [36, 6], sides: 4, .white),
            .prism(at: [0, 0], from: 5, to: 7.5, low: [36, 6], high: [36, 3.4], sides: 4, .white),
            .prism(at: [0, 0], from: 7.5, to: 8.5, low: [36, 3.4], high: [36, 0.3], sides: 4, .white),
        ]
        for x in [-33, 33] as [Float] {
            parts += [
                .prism(at: [x, 3], from: 0, to: 6, low: [6, 9], high: [6, 9], sides: 4, .white),
                .prism(at: [x, 3], from: 6, to: 9, low: [6, 9], high: [3.4, 5], sides: 4, .white),
                .prism(at: [x, 3], from: 9, to: 10.5, low: [3.4, 5], high: [0.3, 1.5], sides: 4, .white),
            ]
        }
        // A band of darker panes parts the dome from the hall under it.
        let dome: [(up: Float, out: Float)] = [(8.5, 9), (12, 8.4), (15, 6), (17, 3), (18, 1.2)]
        parts += [
            .prism(at: [0, 0], from: 0, to: 7, low: [11, 11], high: [11, 11], sides: 8, .white),
            .prism(at: [0, 0], from: 7, to: 8.5, low: [9.2, 9.2], high: [9.2, 9.2], sides: 12, .glass),
            .prism(at: [0, 0], from: 18, to: 20, low: [1.2, 1.2], high: [0.2, 0.2], sides: 8, .stone),
        ]
        for (a, b) in zip(dome, dome.dropFirst()) { parts.append(.prism(at: [0, 0], from: a.up, to: b.up, low: [a.out, a.out], high: [b.out, b.out], sides: 12, .white)) }
        return Landmark(name: "Conservatory of Flowers", lat: 37.77259, lon: -122.46020, bearing: 180, larger: 1.7, clears: 25, tall: 20, isNamed: false, parts: parts)
    }()
}

/// A bridge large enough to be seen from a hill away.
struct Bridge: Sendable {
    struct Stop: Sendable {
        var lat: Double
        var lon: Double
        /// Of the road above the sea; nil where it comes to the ground.
        var metres: Float?

        init(_ lat: Double, _ lon: Double, _ metres: Float?) { (self.lat, self.lon, self.metres) = (lat, lon, metres) }
    }

    /// One pair of cables: from one end over its towers to the other end.
    struct Span: Sendable {
        var ends: [(lat: Double, lon: Double)]
        var towers: [(lat: Double, lon: Double)]
    }

    var name: String
    var isNamed = true
    var road: [Stop]
    var spans: [Span]
    /// Of a tower's top above the sea.
    var top: Float
    /// Half the road's own width, in metres.
    var half: Float
    var ink: Landmark.Ink
    /// Two legs with struts between them, or one mast.
    var hasLegs = true
    /// Where a pier stands under the road although no cable is there.
    var piers: [(lat: Double, lon: Double)] = []

    static let all: [Bridge] = [goldenGate, bayWest, bayEast]

    /// Towers 227 m above the water and 1,280 m apart, the road about 67 m over it.
    static let goldenGate = Bridge(name: "Golden Gate Bridge", road: [
        Stop(37.80812, -122.47652, nil), Stop(37.80880, -122.47706, 62), Stop(37.80915, -122.47724, 65), Stop(37.80957, -122.47737, 68), Stop(37.81402, -122.47789, 75),
        Stop(37.81976, -122.47856, 80), Stop(37.82550, -122.47923, 75), Stop(37.82855, -122.47960, 72), Stop(37.83071, -122.47985, 69), Stop(37.83120, -122.48000, 68), Stop(37.83170, -122.48030, 68), Stop(37.83226, -122.48080, nil),
    ], spans: [Span(ends: [(37.81095, -122.47753), (37.82857, -122.47960)], towers: [(37.81402, -122.47789), (37.82550, -122.47923)])], top: 227, half: 13.7, ink: .orange,
        piers: [(37.80985, -122.47741), (37.82950, -122.47971), (37.83060, -122.47984)])

    /// Two bridges end to end with an anchorage between them, spans of 704 m and 354 m.
    static let bayWest = Bridge(name: "Bay Bridge", road: [
        Stop(37.78240, -122.39592, nil), Stop(37.78547, -122.39183, 40), Stop(37.78650, -122.39037, 50), Stop(37.78865, -122.38804, 60), Stop(37.79100, -122.38550, 68),
        Stop(37.79830, -122.37770, 74), Stop(37.80557, -122.36993, 68), Stop(37.80806, -122.36726, 62), Stop(37.80898, -122.36632, nil),
    ], spans: [
        Span(ends: [(37.78865, -122.38804), (37.79830, -122.37770)], towers: [(37.79100, -122.38550), (37.79587, -122.38030)]),
        Span(ends: [(37.79830, -122.37770), (37.80806, -122.36726)], towers: [(37.80073, -122.37510), (37.80557, -122.36993)]),
    ], top: 160, half: 10, ink: .stone, piers: [(37.78547, -122.39183), (37.78650, -122.39037), (37.78865, -122.38804), (37.79830, -122.37770)])

    /// One white mast beside the island, and a long low road to the other shore.
    static let bayEast = Bridge(name: "Bay Bridge", isNamed: false, road: [
        Stop(37.81131, -122.36378, nil), Stop(37.81194, -122.36313, 52), Stop(37.81329, -122.36143, 52), Stop(37.81414, -122.36020, 51), Stop(37.81737, -122.35480, 46), Stop(37.81842, -122.35172, 40), Stop(37.81895, -122.34999, 36),
        Stop(37.81990, -122.34341, 25), Stop(37.82145, -122.33300, 12), Stop(37.82190, -122.32840, 6), Stop(37.82200, -122.32770, nil),
    ], spans: [Span(ends: [(37.81414, -122.36020), (37.81720, -122.35508)], towers: [(37.81513, -122.35855)])], top: 160, half: 25, ink: .white, hasLegs: false,
        // A pier about every 160 m.
        piers: [(37.81849, -122.35150), (37.81901, -122.34960), (37.81928, -122.34770), (37.81955, -122.34580), (37.81983, -122.34390), (37.82011, -122.34200), (37.82039, -122.34010), (37.82068, -122.33820), (37.82096, -122.33630), (37.82124, -122.33440), (37.82150, -122.33250), (37.82168, -122.33060)])
}

extension TerrainModel {
    /// A landmark on this ground.
    struct Landed: Sendable {
        var landmark: Landmark
        var at: SIMD3<Float>
    }

    /// The road of a bridge on this ground, on its true way above it.
    struct Deck: Sendable {
        var bridge: Bridge
        var points: [SIMD3<Float>]
        var along: [Float]
        /// Half its width as it is drawn.
        var half: Float
        /// Whether the run goes over it. Then it is the ground there, and is drawn whatever is turned off.
        var isCrossed = false

        /// Nearest place on it, how far that is along and how far to the side.
        func near(_ p: SIMD2<Float>) -> (at: SIMD3<Float>, along: Float, off: Float) {
            var best = (at: points[0], along: Float(0), off: Float.infinity)
            for i in 1..<points.count {
                let a = points[i - 1], d = points[i] - a, flat = SIMD2(d.x, d.z), long = (flat * flat).sum()
                let t = min(1, max(0, long > 0 ? ((p - SIMD2(a.x, a.z)) * flat).sum() / long : 0)), q = a + d * t, off = flatLength(SIMD2(q.x, q.z) - p)
                if off < best.off { best = (q, along[i - 1] + (along[i] - along[i - 1]) * t, off) }
            }
            return best
        }

        /// The place this far along it.
        func at(_ far: Float) -> SIMD3<Float> {
            let i = min(points.count - 1, max(1, along.firstIndex { $0 >= far } ?? points.count - 1)), whole = along[i] - along[i - 1]
            return points[i - 1] + (points[i] - points[i - 1]) * min(1, max(0, whole > 0 ? (far - along[i - 1]) / whole : 0))
        }
    }

    /// Nothing at all anywhere but near one of them: only boxes are compared.
    static func landmarks(_ box: TerrainBox, spot: (Double, Double) -> SIMD2<Float>, height: (SIMD2<Float>) -> Float?) -> [Landed] {
        Landmark.all.compactMap { l in
            let x = Mercator.x(l.lon), y = Mercator.y(l.lat)
            // The block's rim is cloud.
            guard abs(x - box.west - box.width / 2) < box.width * 0.46, abs(y - box.north - box.height / 2) < box.height * 0.46 else { return nil }
            let p = spot(x, y)
            return height(p).map { Landed(landmark: l, at: SIMD3(p.x, $0, p.y)) }
        }
    }

    /// Metres that a bridge is drawn wider to each side, so that a run on it has room.
    static let deckWider: Float = 18

    static func deckHalf(_ bridge: Bridge, _ unit: Float) -> Float { max((bridge.half + min(deckWider, bridge.half * 1.3)) * unit, 0.012) }

    static func decks(_ box: TerrainBox, unit: Float, spot: (Double, Double) -> SIMD2<Float>, up: (Float) -> Float, height: (SIMD2<Float>) -> Float?) -> [Deck] {
        Bridge.all.compactMap { bridge in
            guard bridge.road.contains(where: { s in
                abs(Mercator.x(s.lon) - box.west - box.width / 2) < box.width * 0.46 && abs(Mercator.y(s.lat) - box.north - box.height / 2) < box.height * 0.46
            }) else { return nil }
            let on = bridge.road.map { spot(Mercator.x($0.lon), Mercator.y($0.lat)) }
            let known = bridge.road.compactMap(\.metres)
            // An end beyond the block is as high as the road before it.
            var tops = zip(bridge.road, on).map { s, p in s.metres.map(up) ?? height(p).map { $0 + 0.003 } }
            if tops[0] == nil { tops[0] = known.first.map(up) }
            if tops[tops.count - 1] == nil { tops[tops.count - 1] = known.last.map(up) }
            var points: [SIMD3<Float>] = []
            let step = 25 * unit
            for i in 1..<on.count {
                let d = on[i] - on[i - 1], n = max(1, Int((flatLength(d) / step).rounded(.up))), a = tops[i - 1] ?? 0, b = tops[i] ?? 0
                for k in (i == 1 ? 0 : 1)...n {
                    let t = Float(k) / Float(n), p = on[i - 1] + d * t
                    // Where a cliff's top is higher than the map's road, the road lies on it.
                    points.append(SIMD3(p.x, max(a + (b - a) * t, (height(p) ?? -1) + 0.003), p.y))
                }
            }
            var along: [Float] = [0]
            for (a, b) in zip(points, points.dropFirst()) { along.append(along[along.count - 1] + flat(a, b)) }
            return Deck(bridge: bridge, points: points, along: along, half: deckHalf(bridge, unit))
        }
    }
}

extension TerrainModel.Deck {
    /// A run on a bridge is measured to a few steps beside it at most; one that
    /// only passes below it stays there.
    static let besideM: Float = 40, leastM: Float = 250

    /// Lifts the parts of a line that go along the road onto it, and says
    /// whether there were any. `also` are other places for the same points.
    func lift(_ line: inout [SIMD3<Float>], also lanes: inout [TerrainModel.Lane], unit: Float) -> Bool {
        let near = line.map { self.near(SIMD2($0.x, $0.z)) }, beside = Self.besideM * unit + half
        var found = false, i = 0
        while i < line.count {
            guard near[i].off < beside else {
                i += 1
                continue
            }
            // One wild point or two does not end it.
            var last = i, k = i + 1, low = near[i].along, high = low
            while k < line.count, k - last < 12 {
                if near[k].off < beside {
                    last = k
                    (low, high) = (min(low, near[k].along), max(high, near[k].along))
                }
                k += 1
            }
            if high - low > min(Self.leastM * unit, along[along.count - 1] * 0.5) {
                found = true
                for j in i...last {
                    line[j] = on(SIMD2(line[j].x, line[j].z), or: line[j].y)
                    if j < lanes.count { let p = on(lanes[j].at, or: 0); lanes[j].at = SIMD2(p.x, p.z) }
                }
            }
            i = last + 1
        }
        return found
    }

    /// The place on the road nearest to this one, no nearer its edge than a
    /// line needs. Between two legs it keeps to the middle, where neither leg hides it.
    func on(_ p: SIMD2<Float>, or y: Float) -> SIMD3<Float> {
        let n = near(p), side = p - SIMD2(n.at.x, n.at.z), kept = min(n.off, half * (bridge.hasLegs && !bridge.spans.isEmpty ? 0.25 : 0.55)), q = SIMD2(n.at.x, n.at.z) + (n.off > 0 ? side / n.off * kept : side)
        // Before its first and after its last step the ground goes on.
        guard n.along > 0, n.along < along[along.count - 1] else { return SIMD3(p.x, y, p.y) }
        return SIMD3(q.x, max(n.at.y + 0.004, y), q.y)
    }
}

extension Bridge {
    /// Any other bridge that a run goes over: a plain road.
    static let plain = Bridge(name: "", isNamed: false, road: [], spans: [], top: 0, half: 3, ink: .stone)

    /// What the map calls a bridge, for feet and wheels.
    static func known(_ box: TerrainBox, streets: PMTiles) throws -> [[SIMD2<Double>]] {
        try VectorTile.features("roads", in: box, of: streets, zooms: 12...14).filter { f in
            !f.isArea && f.tags["is_bridge"] != nil && !["rail", "ferry", "aeroway"].contains(f.tags["kind"]?.text)
        }.flatMap(\.lines).filter { $0.count > 1 }
    }
}

extension TerrainModel {
    /// The heights a map has below a bridge are the water's or the valley's.
    /// Where a run follows one for `heldM` and the ground between its two ends
    /// falls `deepM` below them, the run is held level between those ends. It
    /// is never higher than that, so a wrong guess changes next to nothing.
    static let heldM: Float = 40, deepM: Float = 4, bankM: Float = 30

    static func held(_ line: [SIMD3<Float>], _ bridges: [[SIMD2<Float>]], but known: [Deck], unit: Float, height: (SIMD2<Float>) -> Float?) -> [Deck] {
        let beside = 20 * unit
        let near = bridges.map { b in
            (line: b, low: SIMD2(b.map(\.x).min()! - beside, b.map(\.y).min()! - beside), top: SIMD2(b.map(\.x).max()! + beside, b.map(\.y).max()! + beside))
        }.filter { b in line.contains { $0.x > b.low.x && $0.x < b.top.x && $0.z > b.low.y && $0.z < b.top.y } }
        guard !near.isEmpty else { return [] }
        func isBeside(_ p: SIMD2<Float>) -> Bool {
            near.contains { b in
                p.x > b.low.x && p.x < b.top.x && p.y > b.low.y && p.y < b.top.y && zip(b.line, b.line.dropFirst()).contains { a, c in
                    let d = c - a
                    return flatLength(a + d * min(1, max(0, ((p - a) * d).sum() / max((d * d).sum(), 1e-12))) - p) < beside
                }
            }
        }
        var far: [Float] = [0], out: [Deck] = [], i = 0
        for (a, b) in zip(line, line.dropFirst()) { far.append(far[far.count - 1] + flat(a, b)) }
        let isOn = line.map { isBeside(SIMD2($0.x, $0.z)) }
        while i < line.count {
            guard isOn[i] else {
                i += 1
                continue
            }
            var last = i, k = i + 1
            while k < line.count, far[k] - far[last] < bankM * unit {
                if isOn[k] { last = k }
                k += 1
            }
            let first = i
            i = last + 1
            guard far[last] - far[first] > heldM * unit else { continue }
            // A map's ground begins to fall a little before the bridge does.
            var from = first, to = last
            for j in stride(from: first, through: 0, by: -1) where far[first] - far[j] < bankM * unit && line[j].y > line[from].y { from = j }
            for j in last..<line.count where far[j] - far[last] < bankM * unit && line[j].y > line[to].y { to = j }
            let long = far[to] - far[from], middle = (first + last) / 2, mid = SIMD2(line[middle].x, line[middle].z)
            func level(_ j: Int) -> Float { line[from].y + (line[to].y - line[from].y) * (far[j] - far[from]) / long }
            guard (from...to).contains(where: { level($0) - line[$0].y > deepM * unit * exaggeration }),
                  !(known + out).contains(where: { $0.near(mid).off < beside + $0.half }) else { continue }
            var points: [SIMD3<Float>] = []
            for j in from...to {
                let p = SIMD2(line[j].x, line[j].z)
                if let q = points.last, flatLength(SIMD2(q.x, q.z) - p) < 8 * unit, j < to { continue }
                points.append(SIMD3(p.x, max(level(j), height(p) ?? -1) + 0.003, p.y))
            }
            guard points.count > 2 else { continue }
            var along: [Float] = [0]
            for (a, b) in zip(points, points.dropFirst()) { along.append(along[along.count - 1] + flat(a, b)) }
            out.append(Deck(bridge: .plain, points: points, along: along, half: deckHalf(.plain, unit)))
        }
        return out
    }
}
