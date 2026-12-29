// The painted map itself: snow in soft steps of light, a wood of small trees,
// lakes with the sun on them, clouds, and air that fades what is far. Golden
// hour and Frost are the ones the owner chose (docs/decisions.md, 2026-12-28);
// the others are the 3D view's looks (SceneLook) on this map.

import Foundation

public enum PaintedLook: String, CaseIterable, Sendable, Identifiable {
    case golden, frost, tabletop, ink, painted, summer, paper

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .golden: "Golden hour"
        case .frost: "Frost"
        case .tabletop: "Tabletop"
        case .ink: "Ink and wash"
        case .painted: "Hand-painted"
        case .summer: "Summer's day"
        case .paper: "Paper relief"
        }
    }
}

struct PaintedStyle: Sendable {
    typealias Colour = SIMD3<Float>

    var floor, snow, lake: [Colour], tree: [Colour], cloud: [Colour], sky: [Colour]
    var air, glint, shadow, beam: Colour
    var steps: Float, softness: Float, lit: Float
    var sun: SIMD2<Float>
    var treeSize: Float, mist: Float, clearFor: Float, beams: Float
    var glows: Bool
    /// A house's boards in the light and out of it, and its windows.
    var boards: [Colour], window: Colour
    /// What the lines and words are written in.
    var ink: String, track: String, trackCore: String, cable: String, plate: String
    var hasClouds = true
    /// A pen's outline round ridges and trees, on paper.
    var pen: Colour?
    /// All of it in strokes of a brush.
    var hasStrokes = false
    /// The hills are cut from so many sheets of card. 0: they are not.
    var sheets: Float = 0
    /// Of the trees there are, how many stand.
    var grove: Float = 1

    static func of(_ look: PaintedLook) -> PaintedStyle {
        func c(_ hex: String) -> Colour {
            let v = SkiSign.colour(hex) ?? .one
            return Colour(Float(pow(v.x, 2.2)), Float(pow(v.y, 2.2)), Float(pow(v.z, 2.2)))
        }
        func all(_ hex: String...) -> [Colour] { hex.map(c) }
        switch look {
        case .golden:
            return PaintedStyle(floor: all("#232f54", "#4b4a5e"), snow: all("#aeb0e6", "#fff3e0"), lake: all("#f4b48f", "#3d5a99", "#7f9fc0"),
                                tree: all("#1d2b4f", "#8a6552", "#26365c", "#b98358"), cloud: all("#c98fa6", "#fff0cf"), sky: all("#6f86c4", "#e8a898", "#ffd9a0"),
                                air: c("#f3c3a4"), glint: c("#ffe2a8"), shadow: c("#6a69b4"), beam: c("#fff0c8"),
                                steps: 5, softness: 0.6, lit: -0.42, sun: SIMD2(0.92, 0.22), treeSize: 1, mist: 0.6, clearFor: 6_500, beams: 1.15, glows: true, boards: all("#b5654a", "#5a2f42"), window: c("#ffd27a"),
                                ink: "#2c2350", track: "#d61e48", trackCore: "#ff6e78", cable: "#2c2350", plate: "#781840")
        case .frost:
            return PaintedStyle(floor: all("#4a7196", "#6f95b3"), snow: all("#d6e3f4", "#ffffff"), lake: all("#cfe4f0", "#5d96c4", "#8cc7d9"),
                                tree: all("#3f658b", "#7ba0bb", "#4a7196", "#93b3c8"), cloud: all("#dfeaf4", "#ffffff"), sky: all("#b7d3ea", "#d9e8f3", "#fbf4ec"),
                                air: c("#e6eff7"), glint: c("#ffffff"), shadow: c("#a6bfdf"), beam: c("#ffffff"),
                                steps: 3, softness: 0.5, lit: -0.12, sun: SIMD2(0.74, 0.36), treeSize: 1.15, mist: 0.5, clearFor: 6_500, beams: 0.45, glows: false, boards: all("#b4544a", "#6f3a4a"), window: c("#ffe3a6"),
                                ink: "#23456f", track: "#e84824", trackCore: "#ff925c", cable: "#1d3557", plate: "#a11d33")
        case .tabletop:
            return PaintedStyle(floor: all("#3d6b62", "#5b9080"), snow: all("#bccbe0", "#ffffff"), lake: all("#7fc0d6", "#3f9fc0", "#6db6cf"),
                                tree: all("#24534c", "#4b8a78", "#2f6b62", "#5fa08c"), cloud: all("#e6edf3", "#ffffff"), sky: all("#d3dde6", "#dfe7ee", "#ece9e6"),
                                air: c("#e3eaf0"), glint: c("#e8f6fb"), shadow: c("#8fa6c8"), beam: c("#ffffff"),
                                steps: 6, softness: 0.9, lit: -0.05, sun: SIMD2(0.86, 0.30), treeSize: 1.1, mist: 0.35, clearFor: 9_000, beams: 0, glows: false, boards: all("#fbf3e6", "#d9a58a"), window: c("#8a6a58"),
                                ink: "#3a2f2a", track: "#e63a10", trackCore: "#ff8a5c", cable: "#3a2f2a", plate: "#a11d33", hasClouds: false)
        case .painted:
            return PaintedStyle(floor: all("#1c4152", "#3f7068"), snow: all("#74abd6", "#fff2dc"), lake: all("#f0b48c", "#2f7f8f", "#5cb4d0"),
                                tree: all("#173c4e", "#74885c", "#245a62", "#a9a268"), cloud: all("#c9869a", "#ffe4b4"), sky: all("#3a88a8", "#f0a884", "#ffd694"),
                                air: c("#f4bd9c"), glint: c("#ffe4b4"), shadow: c("#4a86bc"), beam: c("#ffe4b4"),
                                steps: 3, softness: 0.35, lit: -0.35, sun: SIMD2(0.92, 0.22), treeSize: 1.2, mist: 0.55, clearFor: 7_500, beams: 0.3, glows: true, boards: all("#d9785a", "#5a2f5a"), window: c("#ffdc98"),
                                ink: "#2c1f3d", track: "#d92a12", trackCore: "#ff8a5c", cable: "#2c1f3d", plate: "#781840", hasStrokes: true)
        case .summer:
            return PaintedStyle(floor: all("#3f7678", "#6aa384"), snow: all("#9cc3e4", "#fffdf5"), lake: all("#d3ecf2", "#3d9dbb", "#6cc9bd"),
                                tree: all("#3f7678", "#86bfa0", "#4c8a74", "#a9cbb8"), cloud: all("#93b1d2", "#fffcf2"), sky: all("#4f9fd0", "#a9d8ea", "#fdf3da"),
                                air: c("#c4e2ee"), glint: c("#fffdf5"), shadow: c("#86aed6"), beam: c("#fffcf2"),
                                steps: 4, softness: 0.35, lit: -0.25, sun: SIMD2(0.80, 0.40), treeSize: 1.2, mist: 0.35, clearFor: 9_000, beams: 0, glows: false, boards: all("#dda583", "#8c6f78"), window: c("#7fa3c8"),
                                ink: "#1c3d63", track: "#d92a1c", trackCore: "#ff7a68", cable: "#1c3d63", plate: "#a11d33")
        case .paper:
            return PaintedStyle(floor: all("#3f6472", "#6f94a0"), snow: all("#b9c9e2", "#ffffff"), lake: all("#8fb8c8", "#3f7f96", "#6fa6b6"),
                                tree: all("#28555f", "#5c8f92", "#2f6068", "#74a3a2"), cloud: all("#dfe7f0", "#ffffff"), sky: all("#c3d3e2", "#dbe5ee", "#f1f0ea"),
                                air: c("#e2eaf1"), glint: c("#d9ecf2"), shadow: c("#7f93c0"), beam: c("#ffffff"),
                                steps: 6, softness: 0.9, lit: -0.05, sun: SIMD2(0.86, 0.30), treeSize: 1.25, mist: 0.35, clearFor: 9_000, beams: 0, glows: false, boards: all("#fffaf0", "#d8c5a6"), window: c("#8a6a58"),
                                ink: "#3a3344", track: "#e0341c", trackCore: "#ff8a70", cable: "#3a3344", plate: "#a11d33", hasClouds: false, sheets: 34, grove: 0.4)
        case .ink:
            return PaintedStyle(floor: all("#a3b8bd", "#ccd8d6"), snow: all("#c3d0e4", "#fbfaf5"), lake: all("#dbe8ee", "#8dbcd0", "#b7d6e2"),
                                tree: all("#2c3648", "#c4d2d2", "#38445a", "#dbe3e0"), cloud: all("#dfe6ea", "#fbfaf5"), sky: all("#bdd2e2", "#dfe8ea", "#fbfaf5"),
                                air: c("#f3f3ef"), glint: c("#fbfaf5"), shadow: c("#8f9db8"), beam: c("#ffffff"),
                                steps: 3, softness: 0.25, lit: 0.1, sun: SIMD2(0.86, 0.30), treeSize: 1.15, mist: 0.45, clearFor: 7_000, beams: 0, glows: false, boards: all("#f3e6d2", "#c9b6a4"), window: c("#38445a"),
                                ink: "#1c1c24", track: "#d8231a", trackCore: "#f4705a", cable: "#222a3a", plate: "#a11d33", hasClouds: false, pen: c("#222a3a"))
        }
    }
}

/// The picture as plain colours, before anything is written on it.
struct PaintedPicture {
    typealias Colour = SIMD3<Float>

    let view: PaintedView
    /// How far away each pixel is.
    let far: [Float]
    /// Four bytes a pixel.
    let pixels: [UInt8]
    let houses: [PaintedHouse]
    /// Where a tree or a house stands in front of the day's line, a byte a pixel: how much of the pixel it covers.
    let front: [UInt8]

    /// `trail` is what the day went over, on the ground.
    init(_ ground: PaintedGround, _ view: PaintedView, _ look: PaintedLook, trail: [[SIMD2<Float>]] = []) {
        self.view = view
        let far = view.distances(ground), style = PaintedStyle.of(look)
        self.far = far
        let houses = far.withUnsafeBufferPointer { PaintedHouse.all(ground, view, $0.baseAddress!) }
        self.houses = houses
        var brush = Brush(ground: ground, view: view, style: style, houses: houses, w: view.width, h: view.height)
        (pixels, front) = far.withUnsafeBufferPointer { brush.paint($0.baseAddress!, trail) }
    }
}

private struct Brush {
    typealias Colour = SIMD3<Float>

    let ground: PaintedGround, view: PaintedView, style: PaintedStyle, houses: [PaintedHouse]
    let w: Int, h: Int
    let large = Grain(21), fine = Grain(22), beams = Grain(23)
    /// The design was drawn 3,400 pixels wide.
    var unit: Float { Float(w) / 3_400 }

    mutating func paint(_ far: UnsafePointer<Float>, _ trail: [[SIMD2<Float>]]) -> ([UInt8], [UInt8]) {
        let picture = UnsafeMutablePointer<Colour>.allocate(capacity: w * h)
        defer { picture.deallocate() }
        picture.initialize(repeating: .zero, count: w * h)
        land(picture, far)
        water(picture, far)
        if style.hasClouds { clouds(picture, far) }
        let line = stamp(trail, far, 15 * unit), trees = opened(trees(far), stamp(trail, far, 2.5 * unit))
        var front = [UInt8](repeating: 0, count: w * h)
        front.withUnsafeMutableBufferPointer { front in
            line.withUnsafeBufferPointer { wood(picture, far, trees, line: $0.baseAddress!, front: front.baseAddress!) }
        }
        if let pen = style.pen { outlines(picture, far, pen) }
        if style.hasStrokes { strokes(picture, far) }
        return (finish(picture), front)
    }

    /// How far away the day's line is at each pixel within `reach` of it; 0 where it is not.
    private func stamp(_ trail: [[SIMD2<Float>]], _ far: UnsafePointer<Float>, _ reach: Float) -> [Float] {
        var out = [Float](repeating: 0, count: w * h)
        let n = Int(reach.rounded(.up))
        for line in trail {
            for p in PaintedView.along(line, 4 * view.scale) {
                let to = view.seen(p), at = view.pixel(to.u, to.d, ground.height(p.x, p.y)), c = Int(at.x), r = Int(at.y)
                guard at.x >= 0, c < w, r >= 0, r < h, far[r * w + c] >= to.d - 45 * view.scale else { continue }
                let rows = max(0, r - n)...min(h - 1, r + n), columns = max(0, c - n)...min(w - 1, c + n), most = n * n
                for y in rows {
                    let dy = (y - r) * (y - r)
                    for x in columns {
                        let dx = (x - c) * (x - c), i = y * w + x
                        guard dx + dy <= most else { continue }
                        if out[i] == 0 || to.d < out[i] { out[i] = to.d }
                    }
                }
            }
        }
        return out
    }

    /// A tree before the day's line reaches no higher than its middle: a small one stands there, or none.
    private func opened(_ trees: [Tree], _ middle: [Float]) -> [Tree] {
        var out: [Tree] = []
        out.reserveCapacity(trees.count)
        for var t in trees {
            let side = Int(t.tall * 0.09), foot = Int(t.r), middleOfTree = Int(t.c)
            var free = max(1, Int(t.tall))
            for k in 0..<free where foot - k >= 0 && foot - k < h {
                let row = (foot - k) * w
                var isAt = false
                for c in [middleOfTree - side, middleOfTree, middleOfTree + side] where c >= 0 && c < w {
                    if middle[row + c] > t.d { isAt = true }
                }
                if isAt {
                    free = k
                    break
                }
            }
            if free < Int(t.tall) {
                guard Float(free) > t.tall * 0.5 else { continue }
                t.tall = Float(free)
            }
            out.append(t)
        }
        return out
    }

    /// Rows or strips side by side on every core.
    private func each(_ n: Int, _ work: (Int) -> Void) { withoutActuallyEscaping(work) { work in
        nonisolated(unsafe) let work = work
        DispatchQueue.concurrentPerform(iterations: n) { work($0) }
    } }

    @inline(__always) private func mix(_ a: Colour, _ b: Colour, _ t: Float) -> Colour { a + (b - a) * t }

    /// How much air is in front: more the further, in the valleys, and away
    /// from what is skied, so the resort stands clear.
    @inline(__always) private func airy(_ p: SIMD2<Float>, _ d: Float, _ z: Float) -> Float {
        let k = view.scale, rise = max(300, ground.highest - ground.lowest) / 700
        let distance = d > 3_200 * k ? 1 - exp(-pow((d - 3_200 * k) / (style.clearFor * k), 1.25)) : 0
        let valley = d > 3_600 * k ? style.mist * exp(-max(z - ground.lowest, 0) / (170 * rise)) * min(1, (d - 3_600 * k) / (4_500 * k)) : 0
        let away = d < 9_000 * k ? style.mist * ground.away.read(p.x, p.y) * min(1, max(0.35, 1.25 - (z - ground.lowest) / (750 * rise))) : 0
        return 1 - (1 - distance) * (1 - min(0.9, valley)) * (1 - min(0.93, away))
    }

    /// How much light is left in the folds of the ground, and a little more on its crests.
    /// Shade is cooler than light, so white snow stays clean in it.
    @inline(__always) private func depth(_ p: SIMD2<Float>) -> Colour {
        let edge = min(1, max(0, ground.near.inside(p.x, p.y) / 400)), deep = ground.hollow.read(p.x, p.y) * edge
        return 1 - (deep > 0 ? Colour(0.64, 0.55, 0.36) : Colour(repeating: 0.18)) * deep
    }

    @inline(__always) private func light(_ k: Float) -> Float {
        let v = min(0.999, max(0, k)) * style.steps, i = v.rounded(.down)
        return min(1, (i + min(1, max(0, (v - i - 1 + style.softness) / style.softness))) / (style.steps - 1))
    }

    /// How likely a tree is.
    @inline(__always) private func wooded(_ p: SIMD2<Float>, _ z: Float) -> Float {
        let top = min(1, max(0, (ground.timberline - z) / 110))
        guard let woods = ground.woods else { return top }
        let edge = min(1, max(0, ground.near.inside(p.x, p.y) / 500))
        return top * (1 - edge) + woods.read(p.x, p.y) * edge
    }

    private func land(_ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>) {
        let sun = SIMD3(style.sun.x, style.sun.y, max(0.05, 1 - style.sun.x * style.sun.x - style.sun.y * style.sun.y).squareRoot()), k = view.scale, unit = unit
        // Steep country is all light and dark; its slopes are read a little flatter.
        let steep = 2.1 * min(1, 1.15 / max(0.4, view.tall < 1.9 ? 2 - view.tall + 0.35 : 1))
        each(h) { r in
            for c in 0..<w {
                let i = r * w + c, d = far[i]
                if d > 1e8 {
                    let t = min(1, Float(r) / (430 * unit))
                    picture[i] = t < 0.5 ? mix(style.sky[0], style.sky[1], t * 2) : mix(style.sky[1], style.sky[2], t * 2 - 1)
                    continue
                }
                let size = view.depth(d).size, u = (Float(c) - Float(w) / 2) / size + view.across, p = view.place(u, d), z = ground.height(p.x, p.y)
                let broad = large.at(Float(c) / (220 * unit), Float(r) / (220 * unit)) + large.at(Float(c) / (90 * unit), Float(r) / (90 * unit)) / 2
                let inShore = ground.shore.read(p.x, p.y)
                if inShore > 0 {
                    let t = min(1, max(0, (d - 8_500) / 19_000))
                    var q = mix(style.lake[1], style.lake[0], pow(t, 1.4))
                    q = mix(q, style.lake[2], exp(-inShore / 330) * (1 - t).squareRoot())
                    if inShore < 42 { q = mix(q, style.snow[1], 0.75) }
                    q *= 1 + 0.1 * tanh(6 * large.at(Float(c) / (660 * unit), Float(r) / (60 * unit)))
                    picture[i] = mix(q, style.air, d > 17_000 ? 1 - exp(-(d - 17_000) / 17_000) : 0)
                    continue
                }
                let e: Float = d < 9_000 * k ? 14 * k.squareRoot() : 90
                let west = view.place(u - e, d), east = view.place(u + e, d), front = view.place(u, d - e), back = view.place(u, d + e)
                let nx = -(ground.height(east.x, east.y) - ground.height(west.x, west.y)) / (2 * e) * steep
                let ny = (ground.height(back.x, back.y) - ground.height(front.x, front.y)) / (2 * e) * steep
                let grain = fine.at(Float(c) / (34 * unit), Float(r) / (34 * unit)) + fine.at(Float(c) / (14 * unit), Float(r) / (14 * unit)) / 2
                let lit = light(((-nx * sun.x + ny * sun.y + sun.z) / (nx * nx + ny * ny + 1).squareRoot() - 0.12) / 0.78 + broad * 0.22 + grain * 0.1)
                let open = ground.near.inside(p.x, p.y) > 0 ? ground.clear.read(p.x, p.y) : 0, trees = (1 - open) * wooded(p, z), deep = depth(p)
                // Pistes are never the darkest snow.
                var q = mix(style.snow[0], style.snow[1], open < 0.5 ? lit : 0.35 + 0.65 * lit)
                // Cut into the wood, a piste lies a little in its shade at both sides.
                if open > 0 { q = mix(q, style.shadow, 0.5 * open * min(1, max(0, 1 - ground.bank.read(p.x, p.y)) * 1.7)) }
                q *= 1 + (deep - 1) * (1 - 0.5 * open)
                q = mix(q, mix(style.floor[0], style.floor[1], min(1, max(0, lit * 0.8 + broad * 0.5))) * deep, trees)
                if style.sheets > 0 { q = cut(q, z, nx / steep, ny / steep, pixels: size, open: open) }
                picture[i] = mix(q, style.air, airy(p, d, z))
            }
        }
    }

    /// Ground cut from sheets: each has a lighter rim and lies in the shade of the
    /// one above it. A groomed run is one smooth band. `nx` and `ny` are the
    /// slope, `pixels` how many a metre is.
    @inline(__always) private func cut(_ own: Colour, _ z: Float, _ nx: Float, _ ny: Float, pixels: Float, open: Float) -> Colour {
        let thick = max(20, ground.highest - ground.lowest) / style.sheets, at = (z - ground.lowest) / thick, share = at - at.rounded(.down)
        // How much of a sheet one pixel climbs; the far side of the land is seen flatter.
        let climb = (nx * nx + ny * ny * 5).squareRoot() / (pixels * thick), room = min(1, max(0, (0.30 - climb) / 0.18)) * (1 - min(1, open * 2))
        guard room > 0, climb > 0 else { return own }
        let rim = min(0.4, 3.2 * unit * climb), under = min(0.6, 9 * unit * climb)
        var q = own * (Int(at.rounded(.down)) % 2 == 0 ? 1.03 : 0.97)
        q = mix(q, q * Colour(0.62, 0.68, 0.80), room * max(0, 1 - (1 - share) / under) * 0.8)
        // Soft and only a little lighter: the pistes are what is white here.
        return mix(mix(own, q, room), mix(own, style.snow[1], 0.34), room * min(1, max(0, (rim - share) / max(climb * 2.5, 1e-4) + 0.5)))
    }

    /// Light and shade on the water in strokes: thin and close far off, longer
    /// near, thickest under the sun.
    private func water(_ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>) {
        var isLake = [Bool](repeating: false, count: w * h), top = h, bottom = 0, sum: Float = 0, count: Float = 0
        for r in stride(from: 0, to: h, by: 1) {
            for c in 0..<w {
                let d = far[r * w + c]
                guard d < 1e8 else { continue }
                let p = view.place((Float(c) - Float(w) / 2) / view.depth(d).size + view.across, d)
                if ground.shore.read(p.x, p.y) > 110 {
                    isLake[r * w + c] = true
                    top = min(top, r)
                    bottom = max(bottom, r)
                    (sum, count) = (sum + Float(c), count + 1)
                }
            }
        }
        guard count > 4_000 * unit * unit, bottom - top > 8 else { return }
        var dice = Dice(11)
        func normal() -> Float { (0..<6).reduce(Float(0)) { a, _ in a + dice.next() } * 1.414 - 4.243 }
        let middle = sum / count, sun = abs(middle - Float(w) * 0.17) < Float(w) * 0.25 ? Float(w) * 0.17 : middle, dark = style.lake[1] * 0.72
        let strokes = Int(2_600 * min(1, count / (Float(w * h) * 0.08)))
        for n in 0..<strokes {
            let t = pow(dice.next(), 1.35), y = Float(top) + 3 + t * Float(bottom - top - 6), bright = dice.next() < 0.72, spread = Float(w) * (0.03 + 0.085 * t)
            let x = bright && dice.next() < 0.8 ? sun + normal() * spread : dice.next() * Float(w)
            let long = (7 + 70 * t) * (0.45 + 1.05 * dice.next()) * unit, high = max(0.9, long * 0.055 * (0.7 + 0.6 * dice.next()))
            let near = exp(-pow((x - sun) / (spread * 1.5), 2)), strength = bright ? (0.25 + 0.7 * near) * (0.55 + 0.45 * t) : 0.3 * (0.4 + 0.6 * t)
            let c0 = Int(max(0, x - long)), c1 = Int(min(Float(w), x + long + 1)), r0 = Int(max(0, y - high - 2)), r1 = Int(min(Float(h), y + high + 3))
            guard c0 < c1, r0 < r1 else { continue }
            for r in r0..<r1 {
                for c in c0..<c1 where isLake[r * w + c] {
                    let q = (Float(c) - x) / long, bend = sin(q * 2.4 + Float(n)) * high * 0.6, half = high * pow(max(0, 1 - q * q), 0.8)
                    let a = min(1, max(0, half - abs(Float(r) - y - bend) + 0.5)) * strength
                    if a > 0 { picture[r * w + c] = mix(picture[r * w + c], bright ? style.glint : dark, a) }
                }
            }
        }
    }

    /// Heaps with flat feet, behind everything.
    private func clouds(_ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>) {
        var dice = Dice(3)
        let side: Float = style.sun.x >= 0 ? 1 : -1
        for (cx, cy, size) in [(520, 190, 1), (1_240, 130, 0.6), (2_500, 140, 0.75), (3_200, 180, 0.9), (2_840, 215, 0.36)] as [(Float, Float, Float)] {
            let s = size * unit, x = cx * unit, foot = cy * unit + 38 * s
            let puffs = (0..<9).map { i -> SIMD3<Float> in
                let t = Float(i) / 4 - 1 + (dice.next() - 0.5) * 0.12
                return SIMD3(x + t * 235 * s, foot - s * (18 + (1 - pow(abs(t), 1.5)) * (60 + 50 * dice.next())), s * (38 + 62 * (1 - min(1, abs(t)))))
            }
            for r in max(0, Int(foot - 270 * s))..<min(h, Int(foot) + 1) {
                for c in max(0, Int(x - 420 * s))..<min(w, Int(x + 420 * s)) where far[r * w + c] > 1e8 {
                    var body: Float = 0, lit: Float = 0
                    let px = Float(c), py = Float(r)
                    for p in puffs {
                        let dx = px - p.x, dy = py - p.y
                        body = max(body, min(1, (p.z - (dx * dx + dy * dy).squareRoot()) / 1.5))
                        if py > p.y { body = max(body, min(1, (p.z * 0.9 - abs(dx)) / 1.5)) }
                        let lx = dx + p.z * 0.16 * side, ly = dy + p.z * 0.2
                        lit = max(lit, min(1, (p.z * 0.86 - (lx * lx + ly * ly).squareRoot()) / (3 + p.z * 0.1)))
                    }
                    let a = 0.95 * body * min(1, (foot - py) / 1.5) * min(1, max(0.55, (foot - py) / (60 * s)))
                    if a > 0 { picture[r * w + c] = mix(picture[r * w + c], mix(style.cloud[0], style.cloud[1], lit), a) }
                }
            }
        }
    }

    // MARK: trees

    private struct Tree {
        var c: Int32, r: Int32
        var tall, air, clump, size: Float
        /// How much light there is where it stands.
        var deep: Colour
        var d: Float
    }

    /// From the back to the front.
    private func trees(_ far: UnsafePointer<Float>) -> [Tree] {
        var dice = Dice(7), out: [Tree] = []
        let k = view.scale, half = Float(w) / 2 / view.size * 1.05, big = style.treeSize * k
        out.reserveCapacity(200_000)
        func rows(_ from: Float, _ to: Float, _ step: Float, _ isFar: Bool) {
            var d = to
            while d > from {
                let wide = half * (1 + max(d, 0) / (13_000 * k))
                var u = -wide
                while u < wide {
                    let uu = u + view.across + (dice.next() - 0.5) * step, dd = d + (dice.next() - 0.5) * step, chance = dice.next(), size = dice.next(), tone = dice.next(), fade = dice.next()
                    u += step
                    let p = view.place(uu, dd)
                    if ground.near.inside(p.x, p.y) > 0, ground.clear.read(p.x, p.y) > 0.35 { continue }
                    let z = ground.height(p.x, p.y), grown = wooded(p, z)
                    let clump = large.at(p.x / (520 * k), p.y / (520 * k)) * 0.5 + large.at(p.x / (240 * k), p.y / (240 * k)) * 0.25
                    guard chance < style.grove * (isFar ? 0.85 : 0.96 - max(0, clump) * 0.5) * grown, ground.shore.read(p.x, p.y) < 0 else { continue }
                    let at = view.pixel(uu, dd, z), c = Int(at.x), r = Int(at.y)
                    guard !houses.contains(where: { $0.bars(at.x, at.y) }) else { continue }
                    guard c >= 0, c < w, r >= 2, r <= h + 60, far[min(max(r - 1, 0), h - 1) * w + c] >= dd - (isFar ? 500 : 60 * k) else { continue }
                    let air = airy(p, dd, z)
                    guard air <= 0.93, fade >= (air - 0.45) * 1.1 else { continue }
                    let tall = max(4 * unit, (isFar ? 78 : 50) * big * view.depth(dd).size * (0.72 + 0.56 * size))
                    out.append(Tree(c: Int32(c), r: Int32(r), tall: tall, air: air, clump: 0.5 + 0.5 * tanh(clump * 5 + (tone - 0.5) * 0.9), size: size, deep: depth(p), d: dd))
                }
                d -= step
            }
        }
        rows(9_000 * k, 20_000 * k, 58 * big, true)
        rows(-1_500 * k, 9_000 * k, 20 * big, false)
        return out
    }

    private func wood(_ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>, _ trees: [Tree], line: UnsafePointer<Float>, front: UnsafeMutablePointer<UInt8>) {
        // Upright strips: a tree is drawn by each strip it stands in.
        let strips = 24, sun = max(0.5, style.sun.x * 1.2)
        each(strips) { strip in
            let from = strip * w / strips, to = (strip + 1) * w / strips
            for t in trees {
                foot(t, picture, far, from, to)
                let long = Int(t.tall * 1.15 * sun), c = Int(t.c)
                guard c < to, c + long >= from, long > 0 else { continue }
                // Its shadow, which never lies on a piste.
                let wide = t.tall * 0.27, strength = 0.42 * (1 - t.air), colour = mix(style.shadow, style.air, t.air)
                for k in max(0, from - c)..<max(max(0, from - c), min(long, to - c)) {
                    let half = Int((wide * (1 - Float(k) / Float(long)) * 0.8 + 0.5) * 0.5), y = Int(t.r) + Int(Float(k) * 0.16) - 1
                    for r in (y - half)...(y + half) where r >= 0 && r < h {
                        let i = r * w + c + k, p = view.place((Float(c + k) - Float(w) / 2) / view.depth(t.d).size + view.across, far[i])
                        if far[i] > 1e8 || (ground.near.inside(p.x, p.y) > 0 && ground.clear.read(p.x, p.y) > 0.5) { continue }
                        picture[i] = mix(picture[i], colour, strength)
                    }
                }
            }
            // Back to front: a house comes before the first tree that is nearer.
            for h in houses { yard(h, picture, far, from, to) }
            var standing = houses[...]
            for t in trees {
                while let h = standing.first, h.d >= t.d {
                    house(h, picture, from, to, line, front)
                    standing.removeFirst()
                }
                let wide = t.tall * 0.27, c = Int(t.c), reach = Int(wide + 1)
                guard c - reach < to, c + reach >= from else { continue }
                let dark = mix(mix(style.tree[0], style.tree[2], t.clump) * t.deep, style.air, t.air), lit = mix(mix(style.tree[1], style.tree[3], t.clump) * t.deep, style.air, t.air), high = Int(t.tall)
                for k in 0..<high {
                    let q = Float(k) / t.tall, tier = (q * 3).truncatingRemainder(dividingBy: 1), half = wide * ((0.12 + 0.88 * q) * (0.6 + 0.4 * tier)), r = Int(t.r) - high + k
                    guard r >= 0, r < h else { continue }
                    // Light at its top, dark at its foot and under each tier.
                    let left = 1.24 - (0.74 * q * q + (q > 1.0 / 3 ? 0.14 * (1 - tier) : 0)) * (1 - t.air)
                    let n = Int(half + 1), edge = style.lit + 0.3 * (tier - 0.5)
                    for v in max(-n, from - c)..<max(max(-n, from - c), min(n + 1, to - c)) {
                        let cover = min(1, half + 0.5 - Float(abs(v)))
                        guard cover > 0 else { continue }
                        let i = r * w + c + v
                        picture[i] = mix(picture[i], Float(v) / (half + 0.01) < edge ? lit * left : dark * left, cover)
                        if line[i] > t.d { front[i] = max(front[i], UInt8(cover * 255)) }
                    }
                }
            }
            for h in standing { house(h, picture, from, to, line, front) }
        }
    }

    /// The dark under a tree, where it stands on the snow.
    private func foot(_ t: Tree, _ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>, _ from: Int, _ to: Int) {
        let wide = t.tall * 0.34, high = max(1, wide * 0.42), c = Int(t.c), n = Int(wide), rows = Int(high), strength = 0.75 * (1 - t.air)
        // A tree may stand below the picture or beside this part of it.
        let first = max(0, Int(t.r) - rows), last = min(h - 1, Int(t.r) + rows), left = max(from, c - n), right = min(to, c + n + 1)
        guard first <= last, left < right else { return }
        for r in first...last {
            for x in left..<right {
                let u = Float(x - c) / wide, v = Float(r - Int(t.r)) / high, a = 1 - u * u - v * v, i = r * w + x
                guard a > 0, abs(far[i] - t.d) < 160 * view.scale else { continue }
                picture[i] = mix(picture[i], mix(style.tree[0], style.shadow, 0.4), a * strength)
            }
        }
    }

    // MARK: houses

    /// Each pixel around a house between two columns, with its place in the house's own units.
    private func around(_ h: PaintedHouse, _ from: Int, _ to: Int, _ each: (Int, SIMD2<Float>) -> Void) {
        typealias H = PaintedHouse
        let c0 = max(from, Int(h.at.x + H.left * h.n)), c1 = min(to, Int(h.at.x + H.right * h.n) + 1)
        let r0 = max(0, Int(h.at.y + H.top * h.n)), r1 = min(self.h, Int(h.at.y + H.bottom * h.n) + 1)
        guard c0 < c1, r0 < r1 else { return }
        for r in r0..<r1 { for c in c0..<c1 { each(r * w + c, (SIMD2(Float(c), Float(r)) - h.at) / h.n) } }
    }

    private func grain(_ x: Float, _ y: Float) -> Float { fine.at(x, y) + fine.at(x * 2.3 + 9, y * 2.3) / 2 }

    /// Trodden snow around it, the light from its gate, and its shadow.
    private func yard(_ h: PaintedHouse, _ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>, _ from: Int, _ to: Int) {
        let air = airy(h.ground, h.d, ground.height(h.ground.x, h.ground.y)), seed = h.ground / 40
        around(h, from, to) { i, p in
            // On its own hill only, not on what lies behind.
            guard far[i] < 1e8, abs(far[i] - h.d) < 160 * view.scale else { return }
            let g = grain(p.x / 11 + seed.x, p.y / 6 + seed.y), q = (p - SIMD2(3, 8)) / SIMD2(36, 13)
            let reach = 1 - (q * q).sum().squareRoot() + g * 0.35
            let snow = mix(style.snow[0], style.snow[1], light(0.62 + g * 0.35))
            picture[i] = mix(picture[i], mix(snow, style.air, air), min(1, max(0, reach * 3.2)) * 0.95)
            let away = (p - SIMD2(-9, 11)) / SIMD2(13, 7)
            picture[i] = mix(picture[i], style.window, exp(-(away * away).sum()) * (style.glows ? 0.5 : 0.22) * (1 - air))
            let along = (p.x - 6) / 44
            if along > 0, along < 1 {
                let middle = 7 + 6 * along, half = 7.5 * (1 - along) + 1.5 + g * 2
                picture[i] = mix(picture[i], mix(style.shadow, style.air, air), min(1, max(0, (half - abs(p.y - middle)) / 1.5)) * 0.55 * (1 - air))
            }
        }
    }

    private func house(_ h: PaintedHouse, _ picture: UnsafeMutablePointer<Colour>, _ from: Int, _ to: Int, _ line: UnsafePointer<Float>, _ front: UnsafeMutablePointer<UInt8>) {
        let air = airy(h.ground, h.d, ground.height(h.ground.x, h.ground.y)), seed = h.ground / 40
        around(h, from, to) { i, p in
            var sum = Colour.zero, count: Float = 0
            for k in 0..<9 {
                if let q = board(p + SIMD2(Float(k % 3) / 3, Float(k / 3) / 3) / h.n, seed) { (sum, count) = (sum + q, count + 1) }
            }
            guard count > 0 else { return }
            picture[i] = mix(picture[i], mix(sum / count, style.air, air), count / 9)
            if line[i] > 0 { front[i] = max(front[i], UInt8(count / 9 * 255)) }
        }
    }

    /// The colour of a house at a point of it.
    private func board(_ p: SIMD2<Float>, _ seed: SIMD2<Float>) -> Colour? {
        typealias H = PaintedHouse
        // The snow on the roof has no straight edge.
        let soft = SIMD2(fine.at(p.y / 7 + seed.x, p.x / 9), fine.at(p.x / 6 + seed.x, p.y / 9 + seed.y)) * SIMD2(1.6, 3.4)
        if let face = H.face(p + soft), face == .snow || face == .roof {
            let g = grain(p.x / 9 + seed.x, p.y / 5 + seed.y)
            return mix(style.snow[0], style.snow[1], light(face == .snow ? 1 : 0.42 + g * 0.55 - (p.x - 8) * 0.012))
        }
        guard let face = H.face(p), face == .front || face == .side else { return nil }
        let at = H.wall(p, face), g = grain(p.x / 5 + seed.x, at.foot / 2 + seed.y)
        // Snow blown against the wall.
        if at.foot < 2.2 + fine.at(p.x / 5 + seed.y, 3) * 5 { return mix(style.snow[0], style.snow[1], face == .front ? 0.8 : 0.25) }
        if H.isLight(p, face) { return style.window * (0.78 + 0.03 * at.foot + g * 0.3) }
        // Boards of uneven colour, a dark joint between them, and shade under the eaves.
        let row = (at.foot / 2.6).rounded(.down), joint: Float = at.foot / 2.6 - row < 0.2 ? 0.62 : 1
        let tone = 1 + fine.at(p.x / 16 + row * 5.7 + seed.x, row * 3.1) * 0.9 + g * 0.35
        return (face == .front ? style.boards[0] : style.boards[1]) * joint * max(0.4, tone) * (at.eaves < 4 ? 0.55 : 1)
    }

    // MARK: strokes

    private struct Stroke {
        var at, way: SIMD2<Float>
        var long, thin, seed: Float
        var colour: Colour
        var d: Float
        /// How far a pixel's own colour may be from the stroke's.
        var strays: Float
    }

    /// Everything once more with a loaded brush: long strokes first, then short
    /// ones where those lost something. A stroke has one colour, lies down the
    /// slope, and stops where something else begins, so pistes keep clean edges.
    private func strokes(_ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>) {
        let source = UnsafeMutablePointer<Colour>.allocate(capacity: w * h)
        defer { source.deallocate() }
        source.initialize(from: picture, count: w * h)
        var dice = Dice(31)
        for (long, thin, strays) in [(64, 13, 0.30), (34, 7.5, 0.18), (17, 4, 0.10)] as [(Float, Float, Float)] {
            var all: [Stroke] = []
            let stepX = max(3, long * 0.8 * unit), stepY = max(2, thin * 1.1 * unit)
            all.reserveCapacity(Int(Float(w) / stepX + 1) * Int(Float(h) / stepY + 1))
            var y: Float = 0
            while y < Float(h) {
                var x: Float = 0
                while x < Float(w) {
                    let at = SIMD2(x + dice.next() * stepX, y + dice.next() * stepY), a = dice.next(), b = dice.next(), k = dice.next()
                    x += stepX
                    guard at.x < Float(w), at.y < Float(h) else { continue }
                    let i = Int(at.y) * w + Int(at.x), d = far[i]
                    var way = SIMD2<Float>(1, 0.05), calm: Float = 0
                    if d < 1e8 {
                        let u = (at.x - Float(w) / 2) / view.depth(d).size + view.across, p = view.place(u, d), e: Float = 25
                        if ground.shore.read(p.x, p.y) <= 0 {
                            // One step down the slope, as it is seen.
                            let here = ground.height(p.x, p.y), right = view.place(u + e, d), back = view.place(u, d + e)
                            let gu = ground.height(right.x, right.y) - here, gd = ground.height(back.x, back.y) - here, steep = max(1e-3, (gu * gu + gd * gd).squareRoot())
                            let to = view.place(u - gu / steep * e, d - gd / steep * e), from = view.pixel(u, d, here), down = view.pixel(u - gu / steep * e, d - gd / steep * e, ground.height(to.x, to.y))
                            let fall = SIMD2(Float(down.x - from.x), Float(down.y - from.y)), size = (fall * fall).sum().squareRoot()
                            if size > 1e-3 { way = fall / size }
                            calm = ground.near.inside(p.x, p.y) > 0 ? min(1, ground.clear.read(p.x, p.y) * 1.5) : 0
                        }
                    }
                    let turn = (a - 0.5) * (0.9 - 0.7 * calm), c = Float(cos(Double(turn))), s = Float(sin(Double(turn)))
                    let vary = (b - 0.5) * (0.22 - 0.15 * calm), warm = (k - 0.5) * (0.26 - 0.18 * calm)
                    all.append(Stroke(at: at, way: SIMD2(way.x * c - way.y * s, way.x * s + way.y * c), long: long * unit * (0.7 + 0.6 * b) * (1 + 0.6 * calm) / 2, thin: max(1, thin * unit * (0.8 + 0.4 * a) / 2),
                                      seed: a * 61 + b * 17, colour: source[i] * (1 + vary) * Colour(1 + warm, 1, 1 - warm), d: d, strays: strays))
                }
                y += stepY
            }
            // In no order, or their rows would show.
            for i in stride(from: all.count - 1, to: 0, by: -1) { all.swapAt(i, min(i, Int(dice.next() * Float(i + 1)))) }
            let bands = 24
            each(bands) { band in
                let from = band * h / bands, to = (band + 1) * h / bands
                for s in all {
                    let reach = SIMD2(abs(s.way.x) * s.long + abs(s.way.y) * s.thin + 1, abs(s.way.y) * s.long + abs(s.way.x) * s.thin + 1)
                    let r0 = max(from, Int(s.at.y - reach.y)), r1 = min(to, Int(s.at.y + reach.y) + 1), c0 = max(0, Int(s.at.x - reach.x)), c1 = min(w, Int(s.at.x + reach.x) + 1)
                    guard r0 < r1, c0 < c1 else { continue }
                    for r in r0..<r1 {
                        for c in c0..<c1 {
                            let o = SIMD2(Float(c), Float(r)) - s.at, u = (o.x * s.way.x + o.y * s.way.y) / s.long, v = (o.y * s.way.x - o.x * s.way.y) / s.thin
                            let hair = fine.at(v * 2.2 + s.seed, u * 0.8 + s.seed * 1.7), a = min(1, (1 - abs(v) + hair * 0.4) * s.thin) * min(1, (1 - abs(u) + hair * (u > 0 ? 0.9 : 0.3)) * 4)
                            guard a > 0 else { continue }
                            let i = r * w + c, off = source[i] - s.colour, apart = max(abs(off.x), max(abs(off.y), abs(off.z)))
                            guard apart < s.strays * (0.25 + max(s.colour.y, source[i].y)) + 0.02, abs(far[i] - s.d) < s.d * 0.08 + 1 else { continue }
                            picture[i] = mix(picture[i], s.colour * (1 + hair * 0.24 - v * 0.05), min(1, a) * 0.95)
                        }
                    }
                }
            }
        }
    }

    /// The low sun, its beams through the air, and out to bytes.
    /// A line wherever the ground behind is suddenly much further away, thicker
    /// and thinner as a hand presses, and the tooth of the paper over all of it.
    private func outlines(_ picture: UnsafeMutablePointer<Colour>, _ far: UnsafePointer<Float>, _ pen: Colour) {
        each(h) { r in
            for c in 0..<w {
                let i = r * w + c, x = Float(c) / unit, y = Float(r) / unit
                picture[i] *= 1 + 0.05 * fine.at(x / 5, y / 5)
                let d = far[i], wide = max(1, Int((2.4 + 1.8 * large.at(x / 70, y / 70)) * unit + 0.5))
                guard d < 1e8, r >= wide, c >= wide, c + wide < w else { continue }
                // What is just over it, and at both sides.
                let past = max(far[i - wide * w], max(far[i - wide], far[i + wide])), step = (min(past, 60_000) - d) / d
                guard step > 0.06 else { continue }
                picture[i] = mix(picture[i], pen, min(1, (step - 0.06) / 0.10) * 0.85 * (1 - 0.6 * min(1, d / 30_000)))
            }
        }
    }

    private func finish(_ picture: UnsafeMutablePointer<Colour>) -> [UInt8] {
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let curve = (0...4_096).map { UInt8((pow(Float($0) / 4_096, 1 / 2.2) * 255).rounded()) }, unit = unit
        out.withUnsafeMutableBufferPointer { out in
            let o = out.baseAddress!
            each(h) { r in
                for c in 0..<w {
                    var q = picture[r * w + c]
                    let x = Float(c) / unit, y = Float(r) / unit
                    if style.glows {
                        let dx = x - 250, dy = (y - 300) * 1.15
                        q = mix(q, style.beam, exp(-(dx * dx + dy * dy).squareRoot() / 520) * 0.75)
                    }
                    let bx = x + 260, by = y + 420, beam = min(1, max(0, beams.at(atan2(by, bx) / 1.6 * 33, 0.5) * 2.4))
                    if beam > 0 {
                        let g = beam * exp(-(bx * bx + by * by).squareRoot() / 1_500) * style.beams
                        let light = (style.beam * g).clamped(lowerBound: .zero, upperBound: Colour(repeating: 0.8))
                        q = Colour.one - (Colour.one - q.clamped(lowerBound: .zero, upperBound: .one)) * (Colour.one - light)
                    }
                    let v = q.clamped(lowerBound: .zero, upperBound: .one) * 4_096, i = (r * w + c) * 4
                    o[i] = curve[Int(v.x)]
                    o[i + 1] = curve[Int(v.y)]
                    o[i + 2] = curve[Int(v.z)]
                }
            }
        }
        return out
    }
}
