// San Francisco's buildings with more to them than a tower, for the table in
// `Landmarks`. Their outlines are the map's own building outlines, simplified.

import Foundation

extension Landmark.Part {
    typealias P = Landmark.P
    typealias Ink = Landmark.Ink

    /// Corners on one level.
    static func ring(_ up: Float, _ corners: [SIMD2<Float>]) -> [P] { corners.map { P($0.x, up, $0.y) } }

    /// Straight walls on any outline that bends one way only.
    static func walls(_ corners: [SIMD2<Float>], _ from: Float, _ to: Float, _ ink: Ink, top: Ink) -> Self { .loft(ring(from, corners), ring(to, corners), ink, top: top) }

    /// A box by its middle and half its sides.
    static func box(_ x: Float, _ z: Float, _ wide: Float, _ deep: Float, _ from: Float, _ to: Float, _ ink: Ink, top: Ink? = nil) -> Self {
        walls([[x - wide, z - deep], [x + wide, z - deep], [x + wide, z + deep], [x - wide, z + deep]], from, to, ink, top: top ?? ink)
    }

    /// A roof with its ridge ahead, or across.
    static func gable(_ x: Float, _ z: Float, _ wide: Float, _ deep: Float, _ from: Float, _ to: Float, isAcross: Bool = false, _ ink: Ink) -> Self {
        let low = ring(from, [[x - wide, z - deep], [x + wide, z - deep], [x + wide, z + deep], [x - wide, z + deep]])
        return .loft(low, isAcross ? ring(to, [[x - wide, z], [x + wide, z], [x + wide, z], [x - wide, z]]) : ring(to, [[x, z - deep], [x, z - deep], [x, z + deep], [x, z + deep]]), ink, top: ink)
    }

    static func round(_ out: Float, _ from: Float, _ to: Float, narrow: Float? = nil, sides: Int = 12, _ ink: Ink) -> Self {
        .prism(at: [0, 0], from: from, to: to, low: [out, out], high: [narrow ?? out, narrow ?? out], sides: sides, ink)
    }

    /// Rings one over another, each this high and this far out.
    static func dome(_ steps: [(up: Float, out: Float)], sides: Int = 12, _ ink: Ink) -> [Self] {
        zip(steps, steps.dropFirst()).map { round($0.out, $0.up, $1.up, narrow: $1.out, sides: sides, ink) }
    }

    /// A door, window or arcade's bay with a round top, laid on a wall that faces `turn` quarters to the right of ahead.
    static func bay(_ x: Float, _ z: Float, turn: Float, _ wide: Float, _ from: Float, _ to: Float, _ ink: Ink) -> Self {
        let r = wide / 2, spring = to - r
        return plate(x, z, turn, [[-r, from], [r, from], [r, spring], [r * 0.7, spring + r * 0.7], [0, to], [-r * 0.7, spring + r * 0.7], [-r, spring]], ink)
    }

    /// A round window or a clock.
    static func disc(_ x: Float, _ z: Float, turn: Float, _ out: Float, at up: Float, proud: Float = 0.6, _ ink: Ink) -> Self {
        plate(x, z, turn, (0..<12).map { let a = Float($0) * .pi / 6; return [sine(a) * out, up + cosine(a) * out] }, proud: proud, ink)
    }

    private static func plate(_ x: Float, _ z: Float, _ turn: Float, _ shape: [SIMD2<Float>], proud: Float = 0.6, _ ink: Ink) -> Self {
        let a = turn * .pi / 2, out = P(sine(a), 0, cosine(a)), side = P(cosine(a), 0, -sine(a))
        let on = shape.map { P(x, $0.y, z) + side * $0.x }
        return .loft(on.map { $0 - out * 0.5 }, on.map { $0 + out * proud }, ink, top: ink)
    }
}

extension Landmark {
    typealias Corner = SIMD2<Float>

    // MARK: downtown

    /// 260 m, with its two wings and its floors as bands; turned as downtown's streets are.
    static let pyramid: Landmark = {
        func half(_ up: Float) -> Float { 27 - 20 * up / 195 }
        var parts: [Part] = [
            .round(24, 0, 9, sides: 4, .dark),
            .round(half(9), 9, 195, narrow: 7, sides: 4, .white),
            .round(7, 195, 260, narrow: 0.4, sides: 4, .stone),
        ]
        for up in stride(from: Float(20), to: 190, by: 8.5) { parts.append(.round(half(up) + 0.35, up, up + 3, narrow: half(up + 3) + 0.35, sides: 4, .glass)) }
        for x in [-12, 12] as [Float] { parts.append(.prism(at: [x, 0], from: 95, to: 207, low: [4.5, 4], high: [3.5, 3], sides: 4, .white)) }
        return Landmark(name: "Transamerica Pyramid", lat: 37.79517, lon: -122.40279, bearing: -9.4, larger: 1.4, clears: 32, tall: 260, parts: parts)
    }()

    /// 326 m, round-cornered, drawn in towards its top, which is an open crown.
    static let salesforce: Landmark = {
        let shape: [(up: Float, out: Float)] = [(0, 26), (120, 25.6), (190, 24.6), (235, 22.4), (270, 19.6), (296, 16.8)]
        func out(_ up: Float) -> Float {
            for (a, b) in zip(shape, shape.dropFirst()) where up <= b.up { return a.out + (b.out - a.out) * (up - a.up) / (b.up - a.up) }
            return 16.8
        }
        var parts = Part.dome(shape, .glass)
        for up in stride(from: Float(24), to: 290, by: 22) { parts.append(.round(out(up) + 0.5, up, up + 2.6, .white)) }
        parts += [.round(15.6, 296, 324, narrow: 10.4, .slate)]
        for k in 0..<12 {
            let a = Float(k) * .pi / 6
            parts.append(.bar(P(sine(a) * 17, 294, cosine(a) * 17), P(sine(a) * 11, 326, cosine(a) * 11), 1.5, .white))
        }
        return Landmark(name: "Salesforce Tower", lat: 37.78977, lon: -122.39693, bearing: 45, larger: 1.25, clears: 30, tall: 326, parts: parts)
    }()

    /// 64 m, on its own hill: a fluted shaft that opens in arches under its top.
    static let coit: Landmark = {
        var parts: [Part] = [
            .round(11, 0, 5, sides: 4, .white), .round(8.6, 5, 9, sides: 8, .white),
            .round(5.9, 9, 47, narrow: 5.5, .stone), .round(4.6, 47, 57, .dark),
            .round(6.9, 56.5, 59, .white), .round(5.2, 59, 62.5, narrow: 5, .stone), .round(5.6, 62.5, 64, .white),
        ]
        for k in 0..<12 {
            let a = (Float(k) + 0.5) * .pi / 6
            parts.append(.bar(P(sine(a) * 5.9, 9, cosine(a) * 5.9), P(sine(a) * 5.6, 57, cosine(a) * 5.6), 0.8, .white))
        }
        return Landmark(name: "Coit Tower", lat: 37.80237, lon: -122.40585, larger: 1.9, clears: 16, tall: 64, parts: parts)
    }()

    /// 75 m over the hall along the water, with a clock on each side.
    static let ferryTower: Landmark = {
        var parts: [Part] = [
            .round(5.2, 0, 43, narrow: 5, sides: 4, .white), .round(6, 43, 45, sides: 4, .stone), .round(6, 30.5, 31.5, sides: 4, .stone),
            .round(3.2, 45, 54, sides: 4, .dark), .round(4.8, 53, 55, sides: 4, .white),
            .round(2.4, 55, 62, sides: 8, .dark), .round(3.4, 61, 63, sides: 8, .white),
            .round(2.8, 63, 68, narrow: 1, sides: 8, .stone), .round(0.5, 68, 75, narrow: 0.3, sides: 4, .dark),
        ]
        for k in 0..<4 {
            let a = Float(k) * .pi / 2, x = sine(a) * 5, z = cosine(a) * 5, corner = Float(k) * .pi / 2 + .pi / 4
            parts += [.disc(x, z, turn: Float(k), 4.1, at: 37, .dark), .disc(x, z, turn: Float(k), 3.3, at: 37, proud: 1, .white)]
            let hand = P(sine(a), 0, cosine(a)) * 6.1, side = P(cosine(a), 0, -sine(a))
            parts += [.bar(hand + P(0, 37, 0), hand + P(0, 39.6, 0), 0.3, .dark), .bar(hand + P(0, 37, 0), hand + P(0, 38, 0) + side * 1.7, 0.3, .dark)]
            parts.append(.bar(P(sine(corner) * 5.4, 45, cosine(corner) * 5.4), P(sine(corner) * 5.4, 54, cosine(corner) * 5.4), 0.9, .white))
            parts.append(.bar(P(sine(corner) * 3.1, 55, cosine(corner) * 3.1), P(sine(corner) * 3.1, 62, cosine(corner) * 3.1), 0.7, .white))
        }
        return Landmark(name: "Ferry Building", lat: 37.79548, lon: -122.39352, bearing: -36.4, larger: 1.8, clears: 0, tall: 75, parts: parts)
    }()

    /// The long hall: an arcade towards the city and a skylight over its nave.
    static let ferryHall: Landmark = {
        var parts: [Part] = [
            .box(0, 0, 23, 100, 0, 14, .stone), .box(0, 0, 9, 96, 14, 17, .white), .gable(0, 0, 9.6, 96, 17, 21, .glass),
            .box(-22, 0, 2, 15, 0, 17, .stone),
        ]
        for z in stride(from: Float(-93), through: 93, by: 9.3) where abs(z) > 14 { parts.append(.bay(-23, z, turn: -1, 5.8, 1, 11, .dark)) }
        return Landmark(name: "Ferry Building", lat: 37.79553, lon: -122.39343, bearing: -36.4, larger: 1, clears: 70, tall: 21, isNamed: false, parts: parts)
    }()

    /// Its dome is 94 m high, over two long wings. The front looks east over its square.
    static let cityHall: Landmark = {
        var parts: [Part] = [
            .box(0, 0, 61, 41, 0, 3, .stone), .box(0, 0, 59, 39, 3, 22, .white, top: .slate), .box(0, 0, 60, 40, 21, 23, .white, top: .slate),
            .box(0, 0, 21, 21, 22, 34, .white, top: .stone),
            .round(17, 34, 38, .white), .round(12.6, 38, 50, .slate), .round(17, 50, 52.5, .white), .round(15, 52.5, 57, .white),
        ]
        for side in [-1, 1] as [Float] {
            parts += [.box(0, side * 40, 15, 5, 0, 23, .white), .gable(0, side * 41, 16.5, 5, 23, 29, .white)]
            for k in 0..<5 { parts.append(.bay(Float(k) * 6 - 12, side * 45, turn: side < 0 ? 2 : 0, 3.4, 4, 19, .slate)) }
            for k in 0..<7 { for end in [-1, 1] as [Float] { parts.append(.bay(end * (20.5 + Float(k) * 6), side * 39, turn: side < 0 ? 2 : 0, 3, 5, 19, .slate)) } }
        }
        for k in 0..<12 {
            let a = Float(k) * .pi / 6
            parts.append(.bar(P(sine(a) * 15.6, 38, cosine(a) * 15.6), P(sine(a) * 15.6, 50.5, cosine(a) * 15.6), 0.9, .white))
        }
        parts += Part.dome([(57, 15.6), (62, 14.8), (67.5, 12.2), (72.5, 8.4), (76, 4)], sides: 16, .slate)
        for k in 0..<8 {
            // Ribs.
            let a = (Float(k) + 0.5) * .pi / 4, shape: [(up: Float, out: Float)] = [(57, 15.7), (62, 14.9), (67.5, 12.3), (72.5, 8.5), (76, 4.1)]
            for (p, q) in zip(shape, shape.dropFirst()) { parts.append(.bar(P(sine(a) * p.out, p.up, cosine(a) * p.out), P(sine(a) * q.out, q.up, cosine(a) * q.out), 0.35, .stone)) }
        }
        parts += [.round(4.2, 76, 77.5, sides: 8, .gold), .round(2.6, 77.5, 85, sides: 8, .white), .round(3, 85, 94, narrow: 0.2, sides: 8, .gold)]
        return Landmark(name: "City Hall", lat: 37.77927, lon: -122.41925, bearing: 81, larger: 1.15, taller: 1.05, clears: 40, tall: 94, parts: parts)
    }()

    /// Two square towers over its steps and a thin spire 75 m high on Nob Hill.
    static let grace: Landmark = {
        var parts: [Part] = [
            .box(0, 0, 15, 34, 0, 13, .stone, top: .slate), .box(0, 0, 8.5, 38, 13, 26, .stone), .gable(0, 0, 9.4, 39, 26, 36, .slate),
            .box(0, -16, 22, 7, 0, 26, .stone), .gable(0, -16, 22.5, 7.8, 26, 36, isAcross: true, .slate),
            .loft(Part.ring(0, [[-9, -34], [9, -34], [6, -46], [-6, -46]]), Part.ring(26, [[-9, -34], [9, -34], [6, -46], [-6, -46]]), .stone, top: .slate),
            .loft(Part.ring(26, [[-9, -34], [9, -34], [6, -46], [-6, -46]]), Part.ring(35, [[-1, -38], [1, -38], [1, -39], [-1, -39]]), .slate, top: .slate),
            .prism(at: [0, -16], from: 34, to: 43, low: [2.4, 2.4], high: [1.8, 1.8], sides: 8, .stone),
            .prism(at: [0, -16], from: 43, to: 75, low: [2, 2], high: [0.2, 0.2], sides: 8, .slate),
            .gable(0, 38, 9.4, 4, 26, 36, .stone), .box(0, 38, 8, 4, 0, 26, .stone),
            .disc(0, 42, turn: 0, 5, at: 24, .slate), .bay(0, 42, turn: 0, 5, 1, 13, .dark),
        ]
        for x in [-13, 13] as [Float] {
            parts += [.box(x, 39, 5.4, 5.4, 0, 47, .stone), .box(x, 39, 6, 6, 45.5, 47.5, .stone), .bay(x, 44.4, turn: 0, 4, 27, 43, .dark), .bay(x + (x < 0 ? -5.4 : 5.4), 39, turn: x < 0 ? -1 : 1, 4, 27, 43, .dark)]
            for (a, b) in [(-5, -5), (5, -5), (-5, 5), (5, 5)] as [(Float, Float)] { parts.append(.prism(at: [x + a, 39 + b], from: 47, to: 53, low: [1, 1], high: [0.1, 0.1], sides: 4, .stone)) }
            for z in stride(from: Float(-4), through: 30, by: 8.5) { parts.append(.box(x + (x < 0 ? -2.4 : 2.4), z, 1.6, 1, 0, 18, .stone)) }
        }
        // The hill above it keeps its own name.
        return Landmark(name: "Grace Cathedral", lat: 37.79185, lon: -122.41350, bearing: 81.8, larger: 1.3, clears: 24, tall: 75, isNamed: false, parts: parts)
    }()

    /// Two white spires over Washington Square, 58 m high.
    static let peterAndPaul: Landmark = {
        var parts: [Part] = [
            .box(0, -2, 15, 21, 0, 11, .white, top: .slate), .box(0, -2, 8, 21, 11, 20, .white), .gable(0, -2, 8.8, 21.6, 20, 27, .slate),
            .box(0, 20, 7, 3, 0, 24, .white), .gable(0, 20, 7.4, 3, 24, 31, .white),
            .disc(0, 23, turn: 0, 3.6, at: 20, .slate), .bay(0, 23, turn: 0, 4, 1, 11, .dark),
        ]
        for x in [-11, 11] as [Float] {
            parts += [.box(x, 19, 4.4, 4.4, 0, 36, .white), .bay(x, 23.4, turn: 0, 3.4, 24, 34, .dark), .bay(x + (x < 0 ? -4.4 : 4.4), 19, turn: x < 0 ? -1 : 1, 3.4, 24, 34, .dark),
                      .prism(at: [x, 19], from: 36, to: 58, low: [4, 4], high: [0.2, 0.2], sides: 8, .white)]
            for (a, b) in [(-3.8, -3.8), (3.8, -3.8), (-3.8, 3.8), (3.8, 3.8)] as [(Float, Float)] { parts.append(.prism(at: [x + a, 19 + b], from: 36, to: 43, low: [0.9, 0.9], high: [0.1, 0.1], sides: 4, .white)) }
        }
        return Landmark(name: "Saints Peter and Paul", lat: 37.80159, lon: -122.41027, bearing: 171, larger: 1.35, clears: 16, tall: 58, isNamed: false, parts: parts)
    }()

    // MARK: by the water

    /// An open bowl: its seats rise around home plate, its brick wall stands by the water.
    /// Metres to the east and north.
    static let oracle: Landmark = {
        // Around the seats from first base's side to third's: at the field, and at the rim.
        let field: [Corner] = [[2, -74], [-10, -71], [-30, -58], [-56, -40], [-66, -26], [-62, -14], [-42, 5], [-22, 23], [2, 42]]
        let rim: [Corner] = [[-24, -119], [-41, -118], [-73, -95], [-103, -71], [-120, -30], [-110, 7], [-80, 38], [-52, 66], [-8, 102]]
        var parts: [Part] = [
            .walls([[-65, -26], [-11, -70], [12, -79], [60, -56], [55, 5], [11, 47]], 0, 1.5, .turf, top: .turf),
            .walls([[-59, -27], [-31, -51], [-14, -40], [-10, -24], [-20, -3], [-34, 3]], 1.5, 2, .sand, top: .sand),
            .walls([[-52, -26], [-34, -41], [-20, -25], [-37, -9]], 2, 2.4, .turf, top: .turf),
        ]
        for k in 0..<8 {
            func across(_ i: Int, _ t: Float) -> Corner { field[i] + (rim[i] - field[i]) * t }
            // Three decks, each steeper; the outer walls are brick.
            for (a, b, low, high, foot) in [(0, 0.42, 2.5, 9, 0), (0.42, 0.68, 12, 20, 0), (0.68, 0.96, 24, 36, 0)] as [(Float, Float, Float, Float, Float)] {
                let ring = [across(k, a), across(k + 1, a), across(k + 1, b), across(k, b)]
                parts.append(.loft(Part.ring(foot, ring), [P(ring[0].x, low, ring[0].y), P(ring[1].x, low, ring[1].y), P(ring[2].x, high, ring[2].y), P(ring[3].x, high, ring[3].y)], .stone, top: .slate))
            }
            let out = [across(k, 0.96), across(k + 1, 0.96), across(k + 1, 1), across(k, 1)]
            parts.append(.walls(out, 0, 27, .brick, top: .stone))
            parts.append(.walls(out, 27, 38, .stone, top: .white))
            let way = rim[k + 1] - rim[k], long = flatLength(way), turn = Float(atan2(Double(-way.y), Double(way.x))) / (.pi / 2)
            for n in 0..<3 {
                let p = rim[k] + way * (Float(n) + 0.5) / 3
                parts.append(.bay(p.x, p.y, turn: turn, long * 0.2, 3, 20, .slate))
            }
        }
        // The seats beyond the outfield, the wall of arches by the water and the score.
        parts += [
            .loft(Part.ring(0, [[13, 50], [58, 8], [71, 17], [27, 62]]), [P(13, 4, 50), P(58, 4, 8), P(71, 13, 17), P(27, 13, 62)], .brick, top: .slate),
            .loft(Part.ring(0, [[63, 4], [67, -52], [84, -50], [82, 8]]), [P(63, 4, 4), P(67, 4, -52), P(84, 12, -50), P(82, 12, 8)], .brick, top: .slate),
            .walls([[14, -82], [63, -59], [66, -65], [16, -90]], 0, 8, .brick, top: .stone),
            .walls([[89, 14], [93, 15], [97, -42], [93, -43]], 0, 36, .stone, top: .white),
            .walls([[88, 9], [90, 9], [93.5, -37], [91.5, -37]], 14, 33, .dark, top: .dark),
        ]
        let far: Corner = [66, -65], near: Corner = [16, -90]
        for k in 0..<6 {
            let p = near + (far - near) * (Float(k) + 0.5) / 6
            parts.append(.bay(p.x, p.y, turn: 1.706, 5, 1, 6.5, .dark))
        }
        for i in [1, 3, 5, 7] {
            // Lights over the rim.
            let p = rim[i], q = rim[i] + (rim[i + 1] - rim[i - 1]) / flatLength(rim[i + 1] - rim[i - 1]) * 9
            let s = rim[i] * 2 - q
            parts += [.bar(P(p.x, 36, p.y), P(p.x, 52, p.y), 1, .white), .bar(P(q.x, 52, q.y), P(s.x, 52, s.y), 2, .white)]
        }
        return Landmark(name: "Oracle Park", lat: 37.77860, lon: -122.38927, larger: 1, taller: 1.25, clears: 72, tall: 54, parts: parts)
    }()

    /// The rotunda, 50 m high: eight arches, two columns before each pier, a drum and a low dome.
    static let palace: Landmark = {
        var parts: [Part] = []
        func on(_ k: Float, _ out: Float) -> Corner { [sine(k * .pi / 4) * out, cosine(k * .pi / 4) * out] }
        for k in 0..<8 {
            let i = Float(k) + 0.5, p = on(i, 20), q = on(i + 1, 20), way = (q - p) / flatLength(q - p)
            parts.append(.prism(at: p, from: 0, to: 25, low: [3.4, 3.4], high: [3.4, 3.4], sides: 8, .sand))
            let a = p + way * 2.6, b = q - way * 2.6
            parts.append(.arch(P(a.x, 14, a.y), P(b.x, 14, b.y), top: 25, 1.6, .sand))
            for side in [-0.14, 0.14] as [Float] {
                let c = on(i + side, 25.4)
                parts.append(.prism(at: c, from: 0, to: 24, low: [1.25, 1.25], high: [1.05, 1.05], sides: 6, .rose))
            }
            let c = on(i, 24)
            parts.append(.prism(at: c, from: 24, to: 28, low: [3.3, 3.3], high: [3.6, 3.6], sides: 8, .sand))
        }
        parts += [.round(21.4, 24, 27, sides: 8, .white), .round(20.2, 27, 34, sides: 8, .sand), .round(21.6, 34, 35.5, sides: 8, .white), .round(17.4, 35.5, 39.5, sides: 16, .rose)]
        parts += Part.dome([(39.5, 17), (43, 15.4), (46.5, 11.6), (49, 6.4), (50, 1.4)], sides: 16, .sand)
        return Landmark(name: "Palace of Fine Arts", lat: 37.80292, lon: -122.44840, larger: 1.5, clears: 12, tall: 50, parts: parts)
    }()

    /// The two curved walks of columns beside it, open to the lagoon, and the long hall
    /// behind them. Metres to the east and north.
    static let colonnade: Landmark = {
        var parts: [Part] = []
        let outer: [Corner] = [[-37, 133], [-68, 100], [-86, 66], [-97, 11], [-88, -43], [-61, -90], [-34, -117], [7, -138]]
        let inner: [Corner] = [[-10, 100], [-31, 79], [-49, 44], [-53, 3], [-45, -35], [-26, -65], [-5, -85], [20, -103]]
        for k in 0..<7 { parts.append(.walls([outer[k], outer[k + 1], inner[k + 1], inner[k]], 0, 12, .stone, top: .stone)) }
        for walk in [[[14, 109], [17, 83], [0, 78], [-16, 66], [-26, 47], [-34, 24]], [[49, -100], [44, -74], [24, -74], [4, -67], [-12, -53], [-25, -33]]] as [[Corner]] {
            for (i, (a, b)) in zip(walk, walk.dropFirst()).enumerated() {
                let long = flatLength(b - a), way = (b - a) / long, side = Corner(-way.y, way.x)
                parts.append(.walls([a + side * 4.4, b + side * 4.4, b - side * 4.4, a - side * 4.4], 14, 17.5, .sand, top: .stone))
                let count = max(2, Int(long / 6.5))
                for n in 1..<count {
                    let p = a + (b - a) * Float(n) / Float(count)
                    for s in [-3.4, 3.4] as [Float] { let q = p + side * s; parts.append(.bar(P(q.x, 0, q.y), P(q.x, 14, q.y), 0.95, .rose)) }
                }
                // A taller block at each end and bend.
                if i == 0 { parts.append(.prism(at: a, from: 0, to: 21, low: [4.6, 4.6], high: [4.6, 4.6], sides: 4, .sand)) }
                parts.append(.prism(at: b, from: 0, to: i == 0 || i == 4 ? 21 : 18.5, low: [4.2, 4.2], high: [4.2, 4.2], sides: 4, .sand))
            }
        }
        return Landmark(name: "Palace of Fine Arts", lat: 37.80292, lon: -122.44840, larger: 1, taller: 1.2, clears: 75, tall: 21, isNamed: false, parts: parts)
    }()

    /// A brick fort around its yard, under the bridge. Metres to the east and north.
    static let fortPoint: Landmark = {
        let outer: [Corner] = [[-28, -50], [34, -10], [38, 26], [-38, 8]], inner: [Corner] = [[-19, -31], [24, -3], [14, 19], [-13, 3]]
        var parts: [Part] = [.walls(inner, 0, 1, .stone, top: .stone)]
        for k in 0..<4 {
            let j = (k + 1) % 4, a = outer[k], b = outer[j], long = flatLength(b - a), out = Corner(b.y - a.y, a.x - b.x) / long
            parts.append(.walls([a, b, inner[j], inner[k]], 0, 14, .brick, top: .stone))
            let turn = Float(atan2(Double(out.x), Double(out.y))) / (.pi / 2), count = Int(long / 11)
            for n in 0..<count {
                let p = a + (b - a) * (Float(n) + 0.5) / Float(count)
                parts.append(.bay(p.x, p.y, turn: turn, 4, 4, 10, .dark))
            }
        }
        parts += [.prism(at: [20, 14], from: 14, to: 22, low: [1.6, 1.6], high: [1.2, 1.2], sides: 8, .white), .prism(at: [20, 14], from: 22, to: 25, low: [1.7, 1.7], high: [0.3, 0.3], sides: 8, .dark)]
        return Landmark(name: "Fort Point", lat: 37.81060, lon: -122.47710, larger: 1.1, taller: 1.3, clears: 42, tall: 25, isNamed: false, parts: parts)
    }()

    // MARK: Alamo Square and the Mission

    /// Seven houses side by side, looking west over the park. Each stands on its own step of the hill.
    static let ladies: [Landmark] = {
        let inks: [Ink] = [.butter, .sage, .rose, .sky, .butter, .sage, .sky], larger: Float = 1.15, row: Float = 171
        return (0..<7).map { k in
            // From Grove Street down towards Hayes, 7.3 m each.
            let far = Double((Float(k) - 3) * 7.3 * larger), turn = Double(row) * .pi / 180, ink = inks[k]
            let parts: [Part] = [
                .box(0, -8, 3.4, 8, 0, 9.4, ink), .box(0, -8, 3.65, 8.5, 9.2, 9.9, .white),
                .gable(0, -8, 3.6, 8.4, 9.9, 14.6, .slate), .gable(0, 0.3, 3.1, 0.35, 9.9, 13.9, ink),
                // The bay window over the garage, with its panes, and the door beside it.
                .box(-1.35, 0.9, 1.7, 1, 0.8, 8.8, .white), .box(-1.35, 1.6, 1.2, 0.5, 2, 4.4, .dark), .box(-1.35, 1.6, 1.2, 0.5, 5.6, 8, .dark),
                .bay(1.8, 0, turn: 0, 1.7, 1.4, 4.4, .dark), .bay(1.8, 0, turn: 0, 1.5, 5.6, 8, .dark), .box(1.8, 1.6, 0.9, 1.6, 0, 1.3, .stone),
                .bay(0, 0.7, turn: 0, 1.6, 10.2, 12.4, .white),
            ]
            return Landmark(name: "Painted Ladies", lat: 37.776262 + cos(turn) * far / 111_195, lon: -122.432844 + sin(turn) * far / 87_990, bearing: row + 90, larger: larger, taller: 1.8,
                            clears: 14, tall: 14.6, isNamed: k == 3, parts: parts)
        }
    }()

    /// Two unlike towers, and the small white mission beside them.
    static let dolores: Landmark = {
        var parts: [Part] = [
            .box(0, -4, 10, 24, 0, 14, .stone), .gable(0, -4, 10.6, 24.4, 14, 19, .rose), .box(0, 22, 8, 4, 0, 19, .stone), .gable(0, 22, 8, 4, 19, 23, .stone),
            .bay(0, 26, turn: 0, 4.6, 1, 11, .dark), .disc(0, 26, turn: 0, 2.4, at: 16, .dark),
            // The old mission.
            .box(24, 11, 6, 18, 0, 8, .white), .gable(24, 11, 7, 19, 8, 12.5, .rose), .gable(24, 29.4, 6.4, 0.7, 8, 12, .white), .bay(24, 29, turn: 0, 2.6, 0.6, 5, .dark),
        ]
        for x in [18.6, 21.4, 26.6, 29.4] as [Float] { parts.append(.bar(P(x, 0, 30.2), P(x, 7.4, 30.2), 0.55, .white)) }
        for (x, high) in [(-10.5, 24), (10.5, 29)] as [(Float, Float)] {
            parts += [.box(x, 21, 4, 4, 0, high, .stone), .bay(x, 25, turn: 0, 3, high - 9, high - 2, .dark), .prism(at: [x, 21], from: high, to: high + 4, low: [2.9, 2.9], high: [2.7, 2.7], sides: 8, .stone)]
            for (a, b, p, q) in [(4, 7, 3.2, 2.2), (7, 9, 2.2, 0.3)] as [(Float, Float, Float, Float)] { parts.append(.prism(at: [x, 21], from: high + a, to: high + b, low: [p, p], high: [q, q], sides: 8, .rose)) }
        }
        return Landmark(name: "Mission Dolores", lat: 37.76435, lon: -122.42695, bearing: 84.7, larger: 1.2, taller: 1.3, clears: 27, tall: 38, isNamed: false, parts: parts)
    }()

    // MARK: the western parks

    /// Its foot stands along the hall, its top along the park's streets: 44 m, turning as it rises.
    /// Metres to the east and north.
    static let deYoungTower: Landmark = {
        let turns: [(up: Float, ring: [Corner])] = [
            (0, [[-15, 4.5], [-8, 10.5], [11, -9.5], [4, -15.5]]), (18, [[-15, 4.5], [-8, 10.5], [11, -9.5], [4, -15.5]]), (22, [[-13, 6.5], [-6, 12.5], [10, -10.5], [3, -16.5]]),
            (26.5, [[-11, 8.5], [-4, 14.5], [9, -10.5], [3, -16.5]]), (31, [[-9, 9.5], [-3, 15.5], [9, -11.5], [2, -17.5]]), (35.5, [[-8, 11.5], [-1, 17.5], [8, -12.5], [1, -18.5]]),
            (39, [[-6, 12.5], [1, 18.5], [8, -12.5], [0, -18.5]]), (42.5, [[-6, 13], [1, 19], [8, -13], [0, -19]]), (44, [[-6, 13.5], [1, 19.5], [8, -13.5], [0, -19.5]]),
        ]
        let parts = zip(turns, turns.dropFirst()).enumerated().map { i, s in
            // The room at the top looks out all around.
            Part.loft(Part.ring(s.0.up, s.0.ring), Part.ring(s.1.up, s.1.ring), i == 6 ? .glass : .bronze, top: .bronze)
        }
        return Landmark(name: "de Young", lat: 37.77206, lon: -122.46831, larger: 1.35, clears: 12, tall: 44, parts: parts)
    }()

    /// The long low hall, with its garden courts cut in.
    static let deYoung = Landmark(name: "de Young", lat: 37.77147, lon: -122.46867, larger: 1, taller: 1.5, clears: 52, tall: 13, isNamed: false, parts: [
        .walls([[-32, -77], [44, -8], [75, 21], [48, 51], [8, 63], [-84, -20]], 0, 11, .bronze, top: .bronze),
        // The roof reaches over the square before it.
        .walls([[-34, -81], [46, -10], [79, 21], [71, 30], [-42, -72]], 11, 12.5, .bronze, top: .slate),
        .walls([[-63, -33], [-53, -31], [-16, 3], [-31, -3]], 11, 11.4, .turf, top: .turf),
        .walls([[-10, 9], [19, 26], [40, 45], [28, 43]], 11, 11.4, .turf, top: .turf),
        .walls([[-46, -54], [-42, -58], [-15, -26], [-18, -28]], 11, 11.4, .turf, top: .turf),
    ])

    /// Columns around a court, with an arch to go in by; it looks north-east.
    static let legion: Landmark = {
        var parts: [Part] = [
            .box(0, -23, 30, 21, 0, 13, .white, top: .stone), .box(0, -23, 31, 22, 12, 14, .white, top: .stone), .box(0, -20, 14, 14, 14, 17, .stone, top: .glass),
            .box(0, 20, 17, 21, 0, 4.5, .stone), .prism(at: [0, 16], from: 4, to: 9.5, low: [5, 5], high: [0.2, 0.2], sides: 4, .glass),
            // The gate.
            .box(-6.4, 41, 2.4, 3, 0, 17, .white), .box(6.4, 41, 2.4, 3, 0, 17, .white), .arch(P(-4, 8, 41), P(4, 8, 41), top: 17, 3, .white), .box(0, 41, 9.6, 3.6, 17, 19.5, .white),
        ]
        for x in [-1, 1] as [Float] {
            parts += [.box(x * 25, 20, 5.5, 23, 0, 13, .white, top: .stone), .box(x * 23, 20, 8, 23.6, 12, 14, .white, top: .stone), .box(x * 14, 41, 5.4, 2.6, 12, 14, .white, top: .stone)]
            for z in stride(from: Float(-38), through: 38, by: 7.6) { parts.append(.bay(x * 30.5, z, turn: x, 3, 3, 10.5, .stone)) }
            for z in stride(from: Float(1), through: 37, by: 5) { parts.append(.bar(P(x * 16.6, 4, z), P(x * 16.6, 12, z), 0.9, .white)) }
            for a in [11.2, 15.2] as [Float] { for z in [39.4, 42.8] as [Float] { parts.append(.bar(P(x * a, 0, z), P(x * a, 12, z), 0.9, .white)) } }
        }
        return Landmark(name: "Legion of Honor", lat: 37.78455, lon: -122.50074, bearing: 49, larger: 1.2, taller: 1.35, clears: 26, tall: 19.5, parts: parts)
    }()
}
