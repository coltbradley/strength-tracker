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
    /// Where the line went up in a lift: up is never drawn like down.
    public var lift = colour("#3d9bff")
    /// Beside the line, and beside that. No one edge keeps 3 to 1 on every
    /// ground: these two are so far apart that one of them always does.
    var lineEdge = colour("#1c1410")
    var lineRim = colour("#fffaee")
    /// How strong the height lines are.
    var contours: Float = 1

    /// Falling snow over snow, and the land's own over anything else.
    public var flakes = Scenery.Flakes.none

    /// What the picture is made of; the shader knows them by these numbers.
    enum Style: Float { case light = 0, ink = 1, model = 2, paint = 3, paper = 4, summer = 5 }
    var style = Style.light
    /// How much clouds shade a model's ground. None are seen over it.
    var cloudShade: Float = 0
    /// Ink: the paper, the ink, the washes of woods, of shade and of the sky.
    /// Model: the table, the wall behind it, two layers of soil, snow.
    /// Paint: its shade, the sky's light in that, the haze, the sun's glow, snow.
    /// Summer: meadow, wood, rock and snow in the shade, snow in the sun (its sky
    /// and water are in `back` and `bounce`; scene.wgsl says which is which).
    /// Paper: the table, the wall behind it, the sheets' edges, shade, snow.
    var inks = [Colour](repeating: .zero, count: 5)
    /// Paint: how much its strokes differ in colour. Summer: 1 where the tops are bare rock.
    /// Paper: how many sheets there are to the highest ground.
    var variety: Float = 0
    /// Of the line's usual width.
    var lineWide: Float = 1

    /// For a developer's readout.
    public var name: String { "\(style)" }
    /// The kind of land it is worn on.
    public var place: Place { land.place }

    /// A picture of light and air. The others have no sky, haze, rays or
    /// flakes, and none of the passes that draw them.
    public var isLight: Bool { style == .light }
    /// Clouds, or their shade on the ground.
    public var hasAir: Bool { isLight || cloudShade > 0 }
    /// A model is cut from its land, as paper is, and a summer's day lies over open air; the
    /// shader makes its four sides, 256 pieces each.
    public var hasSides: Bool { style == .model || isPaper || isSummer }
    /// Its ground, its trees and the run are strokes of a brush (`SceneFrame.tiles`).
    public var isPainted: Bool { style == .paint }
    public var isPaper: Bool { style == .paper }
    public var isSummer: Bool { style == .summer }
    /// Has something close up that goes first when a phone has too much to do (`StrokeCount`).
    public var hasStrokes: Bool { isPainted || isSummer }
    public static let sideCorners = 4 * 256 * 6
    static func isLight(_ look: MapLook) -> Bool { look == .standard || look == .sunlight }

    /// The colours of steepness that read on this ground: paper and summer's meadows are light.
    public static func gradesAreDark(_ look: MapLook) -> Bool { look != .ink && look != .summer }

    /// The look someone chose for their maps, as light on this land.
    public static func of(_ look: MapLook, dark: Bool, _ setting: Setting = Setting()) -> SceneLook {
        var out: SceneLook
        switch look {
        // Sunlight is a flat map's: over hills the light is the point.
        case .standard, .sunlight: out = dark ? dusk : golden
        case .tabletop: out = model
        case .ink: out = ink
        case .painted: out = paint
        case .summer: out = summer
        case .paper: out = paper
        }
        var land = setting.place.scenery
        if setting.isSnowy { land.snow = 1 }
        out.land = land
        out.ground = land.ground(look)
        guard out.isLight else { return styled(out, setting) }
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
        l.lift = colour("#a9d4ff")
        l.lineEdge = colour("#1c1008")
        return l
    }()

    /// The same for a drawing and a model: lit alike everywhere, with no air.
    private static func styled(_ look: SceneLook, _ setting: Setting) -> SceneLook {
        var l = look
        l.land.air = Scenery.Air(clouds: 0, cloudUp: l.land.air.cloudUp, fogTop: -9, haze: 0, shafts: 0, flakes: .none)
        if l.style == .paint { return painted(l, setting) }
        if l.isSummer { return summery(l, setting) }
        if l.style == .paper { return cut(l, setting) }
        let isInk = l.style == .ink
        if setting.isPale {
            l.ground.open = [colour("#f6f0e2"), colour("#f6f0e2")]
            if !isInk { (l.trail, l.trailEdge) = (colour("#7a5638"), SIMD4(colour("#fffaf0"), 0.6)) }
        }
        guard setting.isSnowy else { return l }
        if isInk {
            l.inks = ["#fbfaf5", "#222a3a", "#a5bcc6", "#b4c3dc", "#bdd2e2"].map(colour)
            // Snow lies on the trees: hardly any wash on them.
            l.ground.plants = l.ground.plants.map { _ in colour("#a5bcc6") * 0.2 + 0.8 }
            (l.trail, l.trailEdge) = (colour("#ffffff"), SIMD4(colour("#53698a"), 0.7))
        } else {
            l.inks = ["#b9c7d6", "#e6edf3", "#7d6558", "#a98f7e", "#ffffff"].map(colour)
            l.ground = Scenery.modelSnow
            (l.trail, l.trailEdge) = (colour("#ffffff"), SIMD4(colour("#6f97c8"), 0.7))
        }
        return l
    }

    /// The sun low behind the left shoulder of someone who opens the map, so the
    /// hills throw their shadows across the view and not at it.
    func lit(for model: TerrainModel) -> SceneLook {
        guard !isLight else { return self }
        // One shape for the phone, the Mac and a film, so that they share the ground.
        let view = TerrainCamera.opening(model, width: 393, height: 760), d = view.target - view.position
        let flat = TerrainModel.unit(SIMD3(d.x, 0, d.z)), sun = SIMD3(flat.z, 0, -flat.x) * 0.94 - flat * 0.34
        var l = self
        l.sunAzimuth = Float(atan2(Double(sun.x), Double(-sun.z))) * 180 / .pi
        return l
    }

    /// A model of card, wood and paint on a table, as an architect makes one.
    static let model: SceneLook = {
        var l = golden
        l.style = .model
        l.sunHeight = 24
        l.rays = 0
        l.cloudShade = 0.45
        l.lineWide = 1.15
        l.inks = ["#d9c7b4", "#f3e8dc", "#7a543c", "#b98a62", "#fbfcff"].map(colour)
        l.trail = colour("#f6e6c4")
        l.trailEdge = SIMD4(colour("#6d5a3c"), 0.5)
        l.paving = colour("#e6d8c4")
        l.street = SIMD4(colour("#a99c92"), 1)
        l.walls = [colour("#fbf3e6"), colour("#eeb796")]
        l.roof = colour("#fdf8f0")
        l.lawn = colour("#86b85a")
        l.line = colour("#ff4a1c")
        l.lift = colour("#243a73")
        l.lineEdge = colour("#fffaf0")
        l.lineRim = colour("#5a2414")
        l.nameInk = colour("#3a2f2a")
        l.nameEdge = SIMD4(colour("#fffaf0"), 0.94)
        l.signInk = l.nameInk
        l.signEdge = l.nameEdge
        return l
    }()

    /// A pen drawing with a few thin washes: only the run has a full colour.
    static let ink: SceneLook = {
        var l = golden
        l.style = .ink
        l.sunHeight = 24
        l.rays = 0
        l.lineWide = 1.05
        l.inks = ["#f8f3e6", "#23242c", "#9dbd92", "#b9bccb", "#c3d3da"].map(colour)
        l.trail = colour("#4a4640")
        l.trailEdge = SIMD4(colour("#f8f3e6"), 0.6)
        l.paving = colour("#efe4d2")
        l.street = SIMD4(colour("#d2c4ab"), 1)
        l.walls = [colour("#ffffff"), colour("#e8ddc8")]
        l.roof = colour("#ffffff")
        l.lawn = colour("#c9d6b0")
        l.line = colour("#e02a1e")
        l.lift = colour("#243a73")
        l.lineEdge = colour("#fbf7ea")
        l.lineRim = colour("#23242c")
        l.nameInk = colour("#1c1c24")
        l.nameEdge = SIMD4(colour("#fbf7ea"), 0.94)
        l.signInk = l.nameInk
        l.signEdge = l.nameEdge
        return l
    }()

    /// Hills cut from sheets of coloured card, and white paper houses.
    static let paper: SceneLook = {
        var l = golden
        l.style = .paper
        l.sunHeight = 24
        l.rays = 0
        l.lineWide = 1.15
        l.inks = ["#cdbfae", "#f6ecdc", "#fffdf6", "#6b6488", "#fdf8ee"].map(colour)
        l.trail = colour("#fffdf4")
        l.trailEdge = SIMD4(colour("#8a7a62"), 0.5)
        l.paving = colour("#ecd0a4")
        l.street = SIMD4(colour("#d8c5a6"), 1)
        l.walls = [colour("#fffaf0"), colour("#efe2cd")]
        l.roof = colour("#fffdf7")
        l.lawn = colour("#8fb27c")
        l.line = colour("#f0442a")
        l.lift = colour("#243a73")
        l.lineEdge = colour("#fffdf6")
        l.lineRim = colour("#6b3a30")
        l.nameInk = colour("#3a3344")
        l.nameEdge = SIMD4(colour("#fffaf0"), 0.94)
        l.signInk = l.nameInk
        l.signEdge = l.nameEdge
        return l
    }()

    /// Thick paint in the last light: a warm side and a cool one on everything.
    static let paint: SceneLook = {
        var l = golden
        l.style = .paint
        l.sunHeight = 24
        l.rays = 0
        l.lineWide = 1.25
        l.variety = 0.34
        l.inks = ["#4b3f96", "#2f8fa6", "#f7b98a", "#ffdc98", "#fbeedb"].map(colour)
        l.trail = colour("#ffe6bd")
        l.trailEdge = SIMD4(colour("#e8603c"), 0.45)
        l.paving = colour("#a8707a")
        l.street = SIMD4(colour("#5c3f63"), 1)
        l.walls = [colour("#f6d7ab"), colour("#cf8064")]
        l.roof = colour("#f3d3b0")
        l.lawn = colour("#8f9a4a")
        l.line = colour("#ff4a1e")
        l.lift = colour("#12a6f0")
        l.lineEdge = colour("#2b1f45")
        l.lineRim = colour("#1d1430")
        l.nameInk = colour("#fff3dc")
        l.nameEdge = SIMD4(colour("#2c1f3d"), 0.94)
        l.signInk = l.nameInk
        l.signEdge = l.nameEdge
        return l
    }()

    private static func painted(_ look: SceneLook, _ setting: Setting) -> SceneLook {
        var l = look
        if setting.place == .highMountain { l.inks = ["#4f449a", "#3092ac", "#f8c09a", "#ffe0a4", "#fff2e2"].map(colour) }
        if setting.isPale {
            l.ground.open = [colour("#f6ead2"), colour("#f6ead2")]
            (l.trail, l.trailEdge) = (colour("#8a4a3a"), SIMD4(colour("#fff4dc"), 0.45))
        }
        guard setting.isSnowy else { return l }
        l.variety = 0.30
        l.inks = ["#7472c4", "#5cb4d0", "#f9c8a6", "#ffe4b4", "#fbf0e0"].map(colour)
        l.ground = Scenery.paintedSnow
        l.paving = colour("#dcb09c")
        l.trail = colour("#fff6e6")
        return l
    }

    /// Clear light over meadows, with the shade of clouds that stand far behind the land.
    static let summer: SceneLook = {
        var l = golden
        l.style = .summer
        l.sunHeight = 24
        l.rays = 0
        l.lineWide = 1.4
        l.back = ["#c4b08e", "#a4cbdc", "#d2d47f", "#93b1d2", "#d3ecf2", "#2f86c0", "#fffcf2", "#6cc9bd"].map(colour)
        l.inks = ["#589a64", "#3c7a62", "#8c9bac", "#a3c6e2", "#fffdf5"].map(colour)
        l.bounce = colour("#2b7ba4")
        l.trail = colour("#fff6dc")
        l.trailEdge = SIMD4(colour("#2b7ba4"), 0)
        l.paving = colour("#eadfc4")
        l.street = SIMD4(colour("#cfc8b8"), 0.9)
        l.walls = [colour("#fff1d2"), colour("#9fb2cc")]
        l.roof = colour("#dda583")
        l.lawn = colour("#a9bf62")
        l.line = colour("#ea3323")
        l.lift = colour("#2a6df0")
        l.lineEdge = colour("#fffdf4")
        l.lineRim = colour("#1c3d63")
        l.nameInk = colour("#ffffff")
        l.nameEdge = SIMD4(colour("#1c3d63"), 1)
        l.signInk = l.nameInk
        l.signEdge = l.nameEdge
        return l
    }()

    private static func summery(_ look: SceneLook, _ setting: Setting) -> SceneLook {
        var l = look
        if setting.place == .highMountain, !setting.isSnowy { l.variety = 1 }
        if setting.isPale {
            l.ground.open = [colour("#f4ecd8"), colour("#f7f1e2")]
            l.inks[0] = colour("#a9b9cc")
            l.back[2] = colour("#fffaf0")
            (l.trail, l.trailEdge) = (colour("#8a5a3a"), SIMD4(colour("#fffaf0"), 0.5))
        }
        guard setting.isSnowy else { return l }
        l.back = ["#c4b08e", "#9cc6e0", "#a9cbb8", "#93b1d2", "#d3ecf2", "#2f86c0", "#fffcf2", "#6cc9bd"].map(colour)
        l.inks[1] = colour("#3f7678")
        l.ground = Scenery.summerSnow
        (l.trail, l.trailEdge) = (colour("#ffffff"), SIMD4(colour("#6f97c8"), 0.6))
        return l
    }

    /// Finer sheets the higher the land goes.
    private static func cut(_ look: SceneLook, _ setting: Setting) -> SceneLook {
        var l = look
        l.variety = switch setting.place {
        case .forest: 22
        case .dryHills, .desert: 24
        case .highMountain: 28
        }
        if setting.isPale {
            l.ground.open = [colour("#f6f0e2"), colour("#f6f0e2")]
            (l.trail, l.trailEdge) = (colour("#7a5638"), SIMD4(colour("#fffaf0"), 0.6))
        }
        guard setting.isSnowy else { return l }
        l.variety = 28
        l.inks = ["#b7c7d8", "#f1f4f7", "#ffffff", "#6377a8", "#ffffff"].map(colour)
        l.ground = Scenery.paperSnow
        (l.trail, l.trailEdge) = (colour("#ffffff"), SIMD4(colour("#5f86b4"), 0.7))
        return l
    }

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
