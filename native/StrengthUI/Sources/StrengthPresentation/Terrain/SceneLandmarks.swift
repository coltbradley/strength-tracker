// The landmarks and bridges of `Landmarks` as solid shapes for the graphics
// chip, in the same corners as a lift: where, which way it faces, its colour.

import Foundation

enum SceneLandmarks {
    typealias Point = SIMD3<Float>

    /// Towers, cables and masts rise this much more above their road or roof
    /// than the ground does.
    static let taller: Float = 1.45
    /// Nothing is thinner than this to each side, or it is lost.
    static let thin: Float = 0.0019

    /// `all` is false where buildings are turned off: then only a bridge the run crosses is left.
    static func build(_ model: TerrainModel, _ look: SceneLook, all: Bool) -> (corners: [Float], triangles: [UInt32]) {
        guard !model.landmarks.isEmpty || !model.decks.isEmpty else { return ([], []) }
        var out = Maker(look: look)
        for l in model.landmarks where all { out.add(l, model.unitsPerMetre) }
        for d in model.decks where all || d.isCrossed { out.add(d, model) }
        return (out.corners, out.triangles)
    }

    private struct Maker {
        var corners: [Float] = [], triangles: [UInt32] = []
        let inks: [Landmark.Ink: Point], road: Point

        init(look: SceneLook) {
            inks = Dictionary(uniqueKeysWithValues: Landmark.Ink.allCases.map { ($0, look.ink($0)) })
            road = look.street.xyz
        }

        /// A flat face; it looks away from `middle`.
        mutating func face(_ p: [Point], _ middle: Point, _ ink: Point) {
            var n = TerrainModel.unit(TerrainModel.cross(p[1] - p[0], p[2] - p[0]))
            if (n * (p[0] - middle)).sum() < 0 { n = -n }
            let first = UInt32(corners.count / 9)
            for q in p { corners += [q.x, q.y, q.z, n.x, n.y, n.z, ink.x, ink.y, ink.z] }
            for i in 1..<UInt32(p.count - 1) { triangles += [first, first + i, first + i + 1] }
        }

        /// A square bar; `up` says which way its sides face.
        mutating func bar(_ a: Point, _ b: Point, _ wide: Float, _ high: Float, _ ink: Point) {
            let ahead = TerrainModel.unit(b - a), side0 = TerrainModel.cross(ahead, Point(0, 1, 0))
            let side = (side0 * side0).sum() > 1e-4 ? TerrainModel.unit(side0) : Point(1, 0, 0), up = TerrainModel.cross(side, ahead)
            let middle = (a + b) / 2, s = side * wide, u = up * high
            for (p, q) in [(s, u), (u, -s), (-s, -u), (-u, s)] { face([a + p + q, b + p + q, b + p - q, a + p - q], middle, ink) }
            face([b + s + u, b - s + u, b - s - u, b + s - u], middle, ink)
        }

        mutating func add(_ l: TerrainModel.Landed, _ unit: Float) {
            let m = l.landmark, a = m.bearing * .pi / 180, flat = unit * m.larger, up = flat * m.taller * TerrainModel.exaggeration
            let ahead = SIMD2(sine(a), -cosine(a)), right = SIMD2(cosine(a), sine(a))
            func at(_ p: Landmark.P) -> Point {
                let q = (right * p.x + ahead * p.z) * flat
                return l.at + Point(q.x, p.y * up, q.y)
            }
            for part in m.parts {
                switch part {
                case .bar(let a, let b, let thick, let ink):
                    // Into the ground, however it slopes.
                    let wide = max(thin, thick * flat), foot = a.y == 0 ? Point(0, 0.02, 0) : Point(0, 0, 0)
                    bar(at(a) - foot, at(b), wide, wide, inks[ink]!)
                case .prism(let middle, let low, let high, let wide, let narrow, let sides, let ink):
                    // Four sides stand square to the bearing.
                    func ring(_ h: Float, _ r: SIMD2<Float>) -> [Point] {
                        (0..<sides).map { k in
                            let turn = (Float(k) + 0.5) * 2 * .pi / Float(sides), out = 1 / cosine(.pi / Float(sides))
                            return at(Landmark.P(middle.x + sine(turn) * r.x * out, h, middle.y + cosine(turn) * r.y * out)) - Point(0, h == 0 ? 0.02 : 0, 0)
                        }
                    }
                    let foot = ring(low, wide), top = ring(high, narrow), core = at(Landmark.P(middle.x, (low + high) / 2, middle.y)), colour = inks[ink]!
                    for k in 0..<sides {
                        let j = (k + 1) % sides
                        face([foot[k], foot[j], top[j], top[k]], core, colour)
                    }
                    face(top, core, colour)
                case .loft(let low, let high, let ink, let above):
                    let foot = low.map { at($0) - Point(0, $0.y == 0 ? 0.02 : 0, 0) }, top = high.map(at), core = (foot + top).reduce(Point(), +) / Float(foot.count + top.count)
                    for k in foot.indices {
                        let j = (k + 1) % foot.count
                        // Along a ridge two corners are one.
                        face(top[j] == top[k] ? [foot[k], foot[j], top[k]] : [foot[k], foot[j], top[j], top[k]], core, inks[ink]!)
                    }
                    if Set(top).count > 2 { face(top, core, inks[above]!) }
                case .arch(let a, let b, let top, let thick, let ink):
                    let way = SIMD2(b.x - a.x, b.z - a.z), long = flatLength(way), side = Landmark.P(-way.y, 0, way.x) / long * thick, colour = inks[ink]!, steps = 6
                    func round(_ k: Int) -> Landmark.P {
                        let t = .pi * Float(k) / Float(steps)
                        return a + (b - a) * ((1 - cosine(t)) / 2) + Landmark.P(0, sine(t) * long / 2, 0)
                    }
                    let core = at((a + b) / 2 + Landmark.P(0, top - a.y, 0))
                    for k in 0..<steps {
                        let p = round(k), q = round(k + 1), r = Landmark.P(q.x, top, q.z), s = Landmark.P(p.x, top, p.z)
                        for d in [side, -side] { face([at(p + d), at(q + d), at(r + d), at(s + d)], core, colour) }
                        face([at(p + side), at(q + side), at(q - side), at(p - side)], core, colour)
                    }
                }
            }
        }

        mutating func add(_ d: TerrainModel.Deck, _ model: TerrainModel) {
            let unit = model.unitsPerMetre, up = unit * TerrainModel.exaggeration, b = d.bridge, ink = inks[b.ink]!, half = d.half
            func across(_ far: Float) -> Point {
                let a = d.at(far - 20 * unit), c = d.at(far + 20 * unit)
                let v = TerrainModel.unit(Point(c.x - a.x, 0, c.z - a.z))
                return Point(-v.z, 0, v.x)
            }
            let whole = d.along[d.along.count - 1], deep = max((b.spans.isEmpty ? 4.5 : 9) * up, 0.007)
            /// The way below the road down to the ground or a little into the sea.
            func ground(_ p: Point) -> Float { (model.height(x: p.x, z: p.z) ?? 0) - 0.012 }

            // The road between its two girders, whose tops are a low rail.
            let count = max(2, Int((whole / (45 * unit)).rounded(.up)))
            for i in 0..<count {
                let s = whole * Float(i) / Float(count), t = whole * Float(i + 1) / Float(count), p = d.at(s), q = d.at(t), a = across(s) * half, c = across(t) * half
                let down = Point(0, deep, 0), core = (p + q) / 2 - down / 2, rail = Point(0, 0.0015, 0)
                face([p - a, q - c, q + c, p + a], core, road)
                face([p - a - down, q - c - down, q + c - down, p + a - down], core, ink * 0.5)
                face([p + a + rail, q + c + rail, q + c - down, p + a - down], core, ink)
                face([p - a + rail, q - c + rail, q - c - down, p - a - down], core, ink)
            }
            func place(_ lat: Double, _ lon: Double) -> Float { d.near(model.spot(Mercator.x(lon), Mercator.y(lat))).along }
            for p in b.piers {
                let far = place(p.lat, p.lon), top = d.at(far), side = across(far)
                guard top.y - deep > ground(top) + 0.012 else { continue }
                for k in [-1, 1] as [Float] {
                    let q = top + side * (half * 0.6 * k)
                    bar(Point(q.x, ground(q), q.z), q - Point(0, deep, 0), max(thin, 5 * unit), max(thin, 5 * unit), inks[.stone]!)
                }
            }
            let line = max(thin, 1.3 * unit)
            for span in b.spans {
                let towers = span.towers.map { place($0.lat, $0.lon) }, ends = span.ends.map { place($0.lat, $0.lon) }
                func top(_ far: Float) -> Float {
                    let y = d.at(far).y
                    return y + (((b.top - model.lowest) * up) - y) * taller
                }
                for t in towers {
                    let p = d.at(t), side = across(t), high = top(t), wide = max(0.006, 11 * unit), ahead = Point(side.z, 0, -side.x)
                    if b.hasLegs {
                        // Above a run it is as slim as it can be, or it hides the line behind it.
                        let slim: Float = d.isCrossed ? 0.66 : 1
                        let out = half + wide * 0.4
                        for k in [-1, 1] as [Float] {
                            // Slimmer with each step up.
                            let q = p + side * (out * k)
                            for (from, to, share) in [(ground(p), p.y, 1.25), (p.y, p.y + (high - p.y) * 0.5, slim), (p.y + (high - p.y) * 0.5, high, slim * 0.78)] as [(Float, Float, Float)] {
                                bar(Point(q.x, from, q.z), Point(q.x, to, q.z), wide * share, wide * share, ink)
                            }
                        }
                        for (share, tall) in [(0.24, 1.1), (0.50, 1), (0.75, 0.9), (0.965, 0.9)] as [(Float, Float)] {
                            let m = Point(p.x, p.y + (high - p.y) * share, p.z)
                            bar(m - side * out, m + side * out, wide * 0.55 * slim, wide * 0.7 * tall * slim, ink)
                        }
                        // Crossed below the road.
                        let foot = max(0, ground(p) + 0.012), h = p.y - deep - foot
                        if h > 0.02 {
                            for k in [-1, 1] as [Float] { bar(Point(p.x, foot, p.z) - side * (out * k), Point(p.x, foot + h, p.z) + side * (out * k), wide * 0.35, wide * 0.35, ink) }
                        }
                        bar(Point(p.x, ground(p), p.z) - ahead * 0, Point(p.x, max(0, ground(p) + 0.012) + 0.008, p.z), out + wide * 1.8, wide * 2.2, inks[.stone]!)
                    } else {
                        bar(Point(p.x, ground(p), p.z), Point(p.x, high, p.z), wide * 0.85, wide * 0.85, ink)
                    }
                }
                // The cables: from end to tower a long slack, between towers a curve down to the road.
                let marks = [ends[0]] + towers + [ends[1]], sides: [Float] = b.hasLegs ? [-1, 1] : [-0.85, 0.85]
                for i in 1..<marks.count {
                    let from = marks[i - 1], to = marks[i], long = to - from, isMiddle = i > 1 && i < marks.count - 1
                    let y0 = i == 1 ? d.at(from).y + 0.002 : top(from), y1 = i == marks.count - 1 ? d.at(to).y + 0.002 : top(to)
                    let steps = max(6, Int((long / (isMiddle ? 45 * unit : 40 * unit)).rounded()))
                    for side in sides {
                        func cable(_ t: Float) -> Point {
                            let far = from + long * t, p = d.at(far)
                            // The middle comes down to just over the road; the ends hang a little.
                            let sag: Float = isMiddle ? max(0, (y0 + y1) / 2 - d.at(from + long / 2).y - 0.004) : abs(y1 - y0) * 0.10
                            // A single mast's cables part from its top.
                            let open: Float = b.hasLegs ? 1 : i == 1 ? 1 - t : t
                            return Point(p.x, y0 + (y1 - y0) * t - 4 * sag * t * (1 - t), p.z) + across(far) * (half * side * open)
                        }
                        for k in 0..<steps {
                            let t = Float(k) / Float(steps), a = cable(t), c = cable(Float(k + 1) / Float(steps))
                            bar(a, c, line, line, ink)
                            // A hanger from each joint down to the road.
                            let foot = d.at(from + long * t) + across(from + long * t) * (half * side)
                            if k > 0, a.y - foot.y > 0.004 { bar(foot, a, line * 0.42, line * 0.42, ink) }
                        }
                    }
                }
            }
        }
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

extension SceneLook {
    /// A landmark's own colour, as far as this look has colours.
    func ink(_ ink: Landmark.Ink) -> Colour {
        let own: Colour = switch ink {
        case .orange: Self.colour("#bd4327")
        case .white: Self.colour("#f6efe2")
        case .stone: Self.colour("#c9b7a0")
        case .glass: Self.colour("#7d9aac")
        case .terracotta: Self.colour("#c98a62")
        case .dark: Self.colour("#4a3f3c")
        case .sand: Self.colour("#d9b48c")
        case .rose: Self.colour("#c48f80")
        case .butter: Self.colour("#dcb763")
        case .sky: Self.colour("#6f9ab0")
        case .sage: Self.colour("#8da678")
        case .brick: Self.colour("#80685e")
        case .slate: Self.colour("#7b858c")
        case .bronze: Self.colour("#6f5f54")
        case .turf: Self.colour("#6f8c48")
        case .gold: Self.colour("#c2a062")
        }
        return own + (walls[ink == .white ? 0 : 1] - own) * (ink == .orange ? landmarkCalm * 0.6 : landmarkCalm)
    }
}
