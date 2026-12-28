// What the 3D view of a run looks like, as data: the light and the line for each
// of the map's looks, on a kind of land (Scenery). The shader
// (native/shaders/scene.wgsl) reads nothing else.

import Foundation

public struct SceneLook: Equatable, Sendable {
    public typealias Colour = SIMD3<Float>

    // The light. Degrees; the sun that is seen hangs lower than the one that
    // lights the hills, so both read well.
    var sunAzimuth: Float = 306
    var sunHeight: Float = 18
    var discAzimuth: Float = 327
    var discHeight: Float = 0.5
    var sun = colour("#ffbf74")
    var power: Float = 3.3
    var sky = colour("#9db7dc")
    var bounce = colour("#c08a5a")
    var ambient: Float = 1
    var exposure: Float = 1.22
    var rays: Float = 0.34
    /// The air in shadow.
    var cool = colour("#8f86a8")
    /// Of the land's own haze, how much this light shows.
    var haze: Float = 1
    /// From below the horizon to overhead: how high each colour is.
    static let heights: [Float] = [-1, -0.7, -0.35, -0.12, 0, 0.14, 0.34, 0.8]
    var back = ["#3d4763", "#675f80", "#b0737a", "#f0a56c", "#ffc078", "#ee9f7c", "#a88fae", "#5474ab"].map(colour)

    // The land.
    var land = Scenery.forest
    var ground = Scenery.forest.ground(.standard)

    // What is drawn on it.
    var trail = colour("#e2c793")
    var trailEdge = SIMD4(colour("#3d2a18"), 0.35)
    var nameInk = colour("#fff4dc")
    var nameEdge = SIMD4(colour("#140c06"), 0.96)
    var signInk = colour("#fffaf0")
    var signEdge = SIMD4(colour("#342216"), 0.92)
    /// A town: the ground between its houses, its streets, two colours of wall
    /// and one of roof, and the lawns of its parks.
    var paving = colour("#a98f78")
    var street = SIMD4(colour("#6b6070"), 1)
    var walls = [colour("#ecd6b8"), colour("#cf9f86")]
    var roof = colour("#e0c4a2")
    /// How brightly some of its windows are lit.
    var lamps: Float = 0
    /// How far a landmark's own colours go towards the walls around it.
    var landmarkCalm: Float = 0.12
    var lawn = colour("#6f8a3c")
    public var line = colour("#ff5a1f")
    /// Ridden up on a ski day: quiet beside `line` on every ground.
    public var lift = colour("#5b7ea6")
    /// Beside the line, and beside that. No one edge keeps 3 to 1 on every
    /// ground: these two are so far apart that one of them always does.
    var lineEdge = colour("#1c1410")
    var lineRim = colour("#fffaee")
    /// How strong the height lines are.
    var contours: Float = 1

    /// Falling snow over snow, and the land's own over anything else. Paper has none.
    public var flakes = Scenery.Flakes.none

    /// The colours of steepness that read on this ground: only paper is light.
    public static func gradesAreDark(_ look: MapLook) -> Bool { look != .ink }

    /// The look someone chose for their maps, as light on this land.
    public static func of(_ look: MapLook, dark: Bool, _ setting: Setting = Setting()) -> SceneLook {
        var out: SceneLook
        switch look {
        // Sunlight is a flat map's: over hills the light is the point.
        case .standard, .sunlight: out = dark ? dusk : golden
        case .poster: out = poster
        case .ink: out = ink
        }
        var land = setting.place.scenery
        // Paper is white as it is.
        if setting.isSnowy, look != .ink { land.snow = 1 }
        out.land = land
        out.ground = land.ground(look)
        // Paper is lit alike everywhere.
        guard look != .ink else { return out }
        out.flakes = land.snow > 0 ? .snow : land.air.flakes
        out.sun *= land.cast.sun
        out.sky *= land.cast.sky
        out.bounce *= land.cast.bounce
        out.cool *= land.cast.cool
        out.back = out.back.map { $0 * land.cast.back }
        if look == .standard, let (trail, edge) = setting.place.trail { (out.trail, out.trailEdge) = (trail, edge) }
        // A pale trail is lost on white ground.
        if setting.isPale { (out.trail, out.trailEdge) = (colour("#7a5638"), SIMD4(colour("#fff4dc"), 0.45)) }
        if setting.isSnowy {
            // Groomed snow, and names as dark as on a resort's own map.
            (out.trail, out.trailEdge) = (colour("#ffffff"), SIMD4(colour("#7fa3d0"), 0.55))
            out.contours = 0.5
        }
        return out
    }

    /// The low sun of the last hour of the day.
    static let golden = SceneLook()

    /// A dark phone: the same place a little later, the sky's last colour behind it.
    static let dusk: SceneLook = {
        var l = golden
        l.sun = colour("#ff9a63")
        l.power = 1.9
        l.sky = colour("#6f86c4")
        l.bounce = colour("#5a4a6a")
        l.ambient = 1.45
        l.exposure = 1.2
        l.rays = 0.22
        l.haze = 0.86
        l.cool = colour("#40426a")
        l.back = ["#14182c", "#1d2140", "#3a3157", "#8a4d5c", "#d9785a", "#84527a", "#34376b", "#131a3a"].map(colour)
        l.trail = colour("#d8bf98")
        l.paving = colour("#76695f")
        l.street = SIMD4(colour("#4a4148"), 1)
        l.walls = [colour("#c4b19a"), colour("#9a7a68")]
        l.roof = colour("#b09c86")
        l.lawn = colour("#4c6a3c")
        l.lamps = 0.85
        l.landmarkCalm = 0.55
        l.line = colour("#ffa42e")
        l.lineEdge = colour("#1c1008")
        return l
    }()

    /// Few flat colours and a teal sky, after the old park posters.
    static let poster: SceneLook = {
        var l = golden
        l.ground = Scenery.forest.ground(.poster)
        l.sun = colour("#ffe0a6")
        l.power = 2.9
        l.sky = colour("#7fb4b8")
        l.bounce = colour("#d8a36a")
        l.ambient = 1.15
        l.rays = 0.16
        l.haze = 0.71
        l.cool = colour("#5f9aa3")
        l.back = ["#2f7f8c", "#2f7f8c", "#5fa29f", "#f2d9a6", "#f7e6bb", "#eec48c", "#7fb7ae", "#2f7f8c"].map(colour)
        l.trail = colour("#fbeecb")
        l.paving = colour("#d99a63")
        l.street = SIMD4(colour("#8a5a4a"), 1)
        l.walls = [colour("#f0d4a4"), colour("#c96f47")]
        l.roof = colour("#f2dcb0")
        l.landmarkCalm = 0.3
        l.lawn = colour("#6f9a6a")
        l.trailEdge = SIMD4(colour("#7a3a1c"), 0.5)
        l.line = colour("#ffffff")
        l.lineEdge = colour("#5c1109")
        return l
    }()

    /// Paper and ink: the height lines carry it, and only the run has a colour.
    static let ink: SceneLook = {
        var l = golden
        l.ground = Scenery.forest.ground(.ink)
        l.sun = colour("#fff3da")
        l.power = 2.6
        l.sky = colour("#d8dcd8")
        l.bounce = colour("#cfc3a8")
        l.ambient = 1.35
        l.exposure = 1.1
        l.rays = 0.06
        l.haze = 0.71
        l.cool = colour("#b9b4a6")
        l.back = ["#b9b4a4", "#c6c0ae", "#d9d2bf", "#efe8d6", "#f8f3e6", "#f3ecdb", "#e2dccb", "#c9c6ba"].map(colour)
        l.trail = colour("#2a2823")
        l.paving = colour("#e6dfcf")
        l.street = SIMD4(colour("#a59f92"), 1)
        l.walls = [colour("#efe9da"), colour("#cfc8b8")]
        l.roof = colour("#faf6ea")
        l.landmarkCalm = 0.9
        l.lawn = colour("#cfd3b8")
        l.trailEdge = SIMD4(colour("#f8f3e6"), 0.55)
        l.nameInk = colour("#060505")
        l.nameEdge = SIMD4(colour("#fffaf0"), 0.96)
        l.signInk = colour("#1c1b18")
        l.signEdge = SIMD4(colour("#f8f3e6"), 0.95)
        l.line = colour("#d8132f")
        l.lineEdge = colour("#fbf7ea")
        l.lineRim = colour("#0a0908")
        l.contours = 2.2
        return l
    }()

    /// "#ffbf74" as light: twice the number is twice as bright.
    public static func colour(_ hex: String) -> Colour {
        guard hex.count == 7, hex.hasPrefix("#"), let n = Int(hex.dropFirst(), radix: 16) else { return Colour(1, 0, 1) }
        func light(_ v: Int) -> Float {
            let c = Double(v) / 255
            return Float(c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
        }
        return Colour(light(n >> 16), light(n >> 8 & 255), light(n & 255))
    }

    /// Whether the ground's shadows are the same in both.
    public func sharesShade(with other: SceneLook) -> Bool { sunward == other.sunward && land.plants.size == other.land.plants.size }

    static func toward(_ azimuth: Float, _ height: Float) -> SIMD3<Float> {
        let a = azimuth * .pi / 180, h = height * .pi / 180
        return SIMD3(sine(a) * cosine(h), sine(h), -cosine(a) * cosine(h))
    }

    var sunward: SIMD3<Float> { Self.toward(sunAzimuth, sunHeight) }
    var discward: SIMD3<Float> { Self.toward(discAzimuth, discHeight) }
}
