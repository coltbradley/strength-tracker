// Everything the shader is told for one picture, in the order it reads it.

import Foundation

/// Where the picture is taken from.
public struct SceneView: Equatable, Sendable {
    public var eye: SIMD3<Float>
    public var target: SIMD3<Float>
    /// Radians from top to bottom.
    var angle: Float
    /// How far the scene is moved up in the picture, in its half height.
    var lift: Float = 0

    init(eye: SIMD3<Float>, target: SIMD3<Float>, angle: Float, lift: Float = 0) {
        self.eye = eye
        self.target = target
        self.angle = angle
        self.lift = lift
    }

    public init(_ camera: TerrainCamera) {
        self.init(eye: camera.position, target: camera.target, angle: TerrainCamera.view)
    }

    private var ahead: SIMD3<Float> { TerrainModel.unit(target - eye) }
    private var right: SIMD3<Float> { TerrainModel.unit(TerrainModel.cross(ahead, SIMD3(0, 1, 0))) }

    static let near: Float = 0.03, far: Float = 300

    /// The corners of the view one unit ahead: its middle, half its width and
    /// half its height.
    func window(_ shape: Float) -> (middle: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
        let half = tangent(angle / 2), up = TerrainModel.cross(right, ahead)
        return (ahead - up * (half * lift), right * (half * shape), up * half)
    }

    /// From the model to the screen, four columns. `shape` is width by height.
    func clip(_ shape: Float) -> [SIMD4<Float>] {
        let f = ahead, r = right, u = TerrainModel.cross(r, f), half = tangent(angle / 2)
        let sx = 1 / (half * shape), sy = 1 / half, a = Self.far / (Self.near - Self.far), b = Self.near * a
        func row(_ v: SIMD3<Float>, _ scale: Float) -> SIMD4<Float> { SIMD4(v * scale, -(v * eye).sum() * scale) }
        let w = SIMD4(f, -(f * eye).sum()), x = row(r, sx), y = row(u, sy) + w * lift, z = w * -a + SIMD4(0, 0, 0, b)
        return (0..<4).map { SIMD4(x[$0], y[$0], z[$0], w[$0]) }
    }

    /// Where a point is in the picture, 0 to 1 from the top left; nil behind the camera.
    func place(_ p: SIMD3<Float>, _ shape: Float) -> SIMD2<Float>? {
        let m = clip(shape), c = m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3]
        guard c.w > 0.01 else { return nil }
        return SIMD2(c.x / c.w / 2 + 0.5, 0.5 - c.y / c.w / 2)
    }
}

extension SceneView {
    /// Many points at once; those behind the camera are left out.
    func places(_ all: [SIMD3<Float>], _ shape: Float) -> [SIMD2<Float>] {
        let m = clip(shape)
        return all.compactMap { p in
            let c = m[0] * p.x + m[1] * p.y + m[2] * p.z + m[3]
            return c.w > 0.01 ? SIMD2(c.x / c.w / 2 + 0.5, 0.5 - c.y / c.w / 2) : nil
        }
    }
}

public struct SceneFrame: Sendable {
    public var view: SceneView
    public var seconds: Float = 0
    /// Pixels.
    public var width: Float
    public var height: Float
    public var pixelsPerPoint: Float
    /// How much of the line is drawn, 0 to 1.
    public var drawn: Float = 1
    public var head = SIMD3<Float>(0, 0, 0)
    /// Points across on the screen, at the place the camera looks at.
    var linePoints: Float = Self.usualPoints
    /// How much larger than usual the light at the end of the line is.
    public var spark: Float = 0
    /// How strongly each name on the ground shows (NameSight).
    public var names: [Float] = []
    public var airSteps = 16
    public var raySteps = 20
    public var contours = true
    public var hills = true
    /// How many of a painting's strokes are made anew, 0 to 1: fewer while
    /// things move or the phone is warm (`StrokeCount`), all in a film.
    public var strokes: Float = 1
    /// Snow, dust or pollen in the air.
    public var flakes = true

    public init(view: SceneView, width: Float, height: Float, pixelsPerPoint: Float) {
        self.view = view
        self.width = width
        self.height = height
        self.pixelsPerPoint = pixelsPerPoint
    }

    /// Of the strokes in the ground's own picture, in its pixels; nil in any other.
    private var stroke: Float?

    /// The same, for a level of that picture that is painted in strokes.
    public static func painting(width: Int, height: Int) -> SceneFrame {
        var out = baking(width: width, height: height)
        out.stroke = ScenePaint.stroke
        return out
    }

    /// For the pass that paints the ground's own picture, which no camera sees.
    public static func baking(width: Int, height: Int) -> SceneFrame {
        SceneFrame(view: SceneView(eye: SIMD3(0, 12, 12), target: SIMD3(0, 0, 0), angle: TerrainCamera.view), width: Float(width), height: Float(height), pixelsPerPoint: 1)
    }

    /// The pictures of a summer's day that every map shares, in pixels.
    public static let cloudsSize = SIMD2(4_096, 1_176), crownsSize = SIMD2(2_048, 256)

    /// For a pass that knows nothing but how large its picture is.
    public static func plain(width: Int, height: Int) -> [SIMD4<Float>] {
        var out = [SIMD4<Float>](repeating: .zero, count: sizeAt + 1)
        out[sizeAt] = SIMD4(Float(width), Float(height), 0, 0)
        return out
    }
    /// Where `size` lies in `fields`.
    static let sizeAt = 11

    /// Named and in order as `Frame` in native/shaders/scene.wgsl.
    func fields(_ model: TerrainModel, _ look: SceneLook) -> [(String, SIMD4<Float>)] {
        let shape = width / height, clip = view.clip(shape), window = view.window(shape)
        let d = view.target - view.eye, distance = (d * d).sum().squareRoot(), pixel = 2 * tangent(view.angle / 2) / height
        let top = model.highest
        let disc = look.discward, sunAt = view.place(view.eye + disc * 200, shape)
        let facing = (TerrainModel.unit(d) * disc).sum()
        func of(_ v: SIMD3<Float>, _ w: Float = 0) -> SIMD4<Float> { SIMD4(v, w) }
        var out: [(String, SIMD4<Float>)] = clip.map { ("clip", $0) }
        out += [
            ("eye", of(view.eye, seconds)),
            ("look", of(view.target, distance)),
            ("right", of(window.right)),
            ("up", of(window.up)),
            ("ahead", of(window.middle, Self.opened(lineRadius, model.unitsPerMetre))),
            ("ground", SIMD4(model.reach.x, model.reach.z, top, model.unitsPerMetre * TerrainModel.exaggeration)),
            ("sunAt", SIMD4(sunAt?.x ?? 0, sunAt?.y ?? 0, sunAt == nil ? 0 : max(0, facing - 0.6), shape)),
            ("size", SIMD4(width, height, stroke ?? lineRadius * look.lineWide, pixel)),
            ("head", of(head, drawn)),
            ("steps", SIMD4(Float(airSteps), Float(raySteps), Float(model.box.columns), Float(model.box.rows))),
            ("paint", SIMD4(contours ? look.contours : 0, hills ? 1 : 0, model.lowest, pixelsPerPoint)),
            ("sun", of(look.sunward, look.power)),
            ("disc", of(disc, look.rays)),
            ("sunC", of(look.sun, look.ambient)),
            ("skyC", of(look.sky, look.land.air.haze * look.haze)),
            ("bounce", of(look.bounce, look.land.air.shafts)),
            ("cool", of(look.cool, look.land.air.fogTop)),
            ("clouds", SIMD4(top + look.land.air.cloudUp, look.land.air.clouds, look.exposure, look.land.snow)),
            ("flakes", SIMD4(flakes ? look.flakes.much : 0, look.flakes.falls, look.flakes.drifts, look.flakes.size)),
            ("flakeC", of(look.flakes.colour, look.flakes.glow)),
            ("lineEdge", of(look.lineEdge, spark)),
            ("lineRim", of(look.lineRim)),
            ("trail", of(look.trail, 1)),
            ("trailEdge", look.trailEdge),
            ("nameInk", of(look.nameInk)),
            ("nameEdge", look.nameEdge),
            ("grassA", of(look.ground.open[0])), ("grassB", of(look.ground.open[1])),
            ("forestA", of(look.ground.wood[0])), ("forestB", of(look.ground.wood[1])),
            ("rockA", of(look.ground.rock[0])), ("rockB", of(look.ground.rock[1])),
            ("scrubA", of(look.ground.scrub[0])), ("scrubB", of(look.ground.scrub[1])),
            ("sandA", of(look.ground.sand[0])), ("sandB", of(look.ground.sand[1])),
            ("water", of(look.ground.water)),
            ("earth", SIMD4(look.ground.tint.x, look.ground.tint.y, look.land.layers, look.land.speckle)),
        ]
        out += [("paving", of(look.paving)), ("street", look.street), ("wallA", of(look.walls[0])), ("wallB", of(look.walls[1])), ("roof", of(look.roof, look.lamps)), ("lawn", of(look.lawn))]
        out += [("route", SIMD4(model.around.x, model.around.y, model.around.z, model.lineLength))]
        out += look.ground.plants.enumerated().map { ("plants\($0)", of($1)) }
        let plant = look.land.plants
        out += [("plantA", SIMD4(plant.lower.x, plant.upper.x, plant.lower.y, plant.upper.y)), ("plantB", SIMD4(plant.overlap, plant.stretch.x, plant.stretch.y, look.land.air.billows))]
        out += PlantShape.sides.enumerated().map { ("shapes\($0)", $1.1) }
        out += zip(look.back, SceneLook.heights).enumerated().map { ("back\($0)", of($1.0, $1.1)) }
        out += (0..<32).map { ("names\($0)", four($0 * 4)) }
        out += [("style", SIMD4(look.style.rawValue, look.cloudShade, look.variety, strokes))]
        out += look.inks.enumerated().map { ("inks\($0)", of($1)) }
        return out
    }

    private func four(_ i: Int) -> SIMD4<Float> {
        func one(_ k: Int) -> Float { k < names.count ? names[k] : 0 }
        return SIMD4(one(i), one(i + 1), one(i + 2), one(i + 3))
    }

    /// Of the run's line, on the model.
    var lineRadius: Float {
        let d = view.target - view.eye, distance = (d * d).sum().squareRoot(), pixel = 2 * tangent(view.angle / 2) / height
        return max(0.010, distance * pixel * pixelsPerPoint * linePoints / 2)
    }

    private static let usualPoints: Float = 5.6
    /// How far times over the same ground lie apart where the line is so wide (RouteStrands), 0 to 1.
    static func opened(_ radius: Float, _ unitsPerMetre: Float) -> Float {
        Float(RouteStrands.opened(metresPerPoint: Double(2 * radius / unitsPerMetre) / Double(usualPoints)))
    }

    public func numbers(_ model: TerrainModel, _ look: SceneLook) -> [SIMD4<Float>] { fields(model, look).map(\.1) }
}
