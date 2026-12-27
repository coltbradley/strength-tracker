// Kinds of land, as data: what its ground is made of, what grows there and how
// its air lies. A desert, an alpine valley or a coast is another value here.
// The shader is told numbers and never which land it draws; the light and the
// map's look are SceneLook's.

import Foundation

public struct Scenery: Equatable, Sendable {
    public typealias Colour = SIMD3<Float>

    /// Two colours of each kind of ground, mixed in patches, and four of what
    /// grows on it.
    struct Ground: Equatable, Sendable {
        var open: [Colour]
        var wood: [Colour]
        var rock: [Colour]
        var water: Colour
        var plants: [Colour]

        init(open: [String], wood: [String], rock: [String], water: String, plants: [String]) {
            self.open = open.map(SceneLook.colour)
            self.wood = wood.map(SceneLook.colour)
            self.rock = rock.map(SceneLook.colour)
            self.water = SceneLook.colour(water)
            self.plants = plants.map(SceneLook.colour)
        }
    }

    /// A plant is two cones, one standing in the other.
    struct Plants: Equatable, Sendable {
        /// On the model, for one of ordinary size.
        var size: Float
        /// Of the open ground, how much has one standing alone.
        var few: Float
        /// Half the width and the height of each cone, of the plant's size.
        var lower: SIMD2<Float>
        var upper: SIMD2<Float>
        /// Where the upper one starts.
        var overlap: Float
        /// Narrower and taller than those say.
        var stretch: SIMD2<Float>
    }

    struct Air: Equatable, Sendable {
        var clouds: Float
        /// How far over the highest ground they float.
        var cloudUp: Float
        /// How high fog fills the low places.
        var fogTop: Float
        var haze: Float
        /// How clearly the hills' shadows are seen in it.
        var shafts: Float
    }

    var name: String
    /// For each of the map's looks; the standard one stands in for a look that
    /// this land has no colours for.
    var grounds: [MapLook: Ground]
    var plants: Plants
    var air: Air
    /// 1 covers everything that is not steep.
    var snow: Float

    func ground(_ look: MapLook) -> Ground { grounds[look] ?? grounds[.standard]! }

    /// Dry grass and dark firs: the hills most runs here are on.
    public static let forest = Scenery(
        name: "forest",
        grounds: [
            .standard: Ground(open: ["#cba95e", "#ac9250"], wood: ["#5c6a3c", "#465734"], rock: ["#b49a80", "#8d7766"], water: "#5e87a0",
                              plants: ["#4a6b3c", "#6b8746", "#39583a", "#7d8a45"]),
            .poster: Ground(open: ["#ecc983", "#d9b46c"], wood: ["#6f9a66", "#5b8757"], rock: ["#cf8f5c", "#a96a45"], water: "#2f7f8c",
                            plants: ["#4f8157", "#6d9a5f", "#3f7153", "#86a865"]),
            .ink: Ground(open: ["#ebe3cf", "#ded5be"], wood: ["#bdb9a2", "#aaa78f"], rock: ["#cfc6b3", "#a59c8a"], water: "#a9c3c8",
                         plants: ["#8b8e7c", "#9a9c89", "#7d8170", "#a5a591"]),
        ],
        plants: Plants(size: 0.062, few: 0.02, lower: SIMD2(0.46, 0.62), upper: SIMD2(0.32, 0.60), overlap: 0.4, stretch: SIMD2(0.72, 1.3)),
        air: Air(clouds: 0.66, cloudUp: 1.2, fogTop: 0.16, haze: 0.42, shafts: 0.8), snow: 0)

    /// Every land there is, for a choice of one some day.
    static let all = [forest]
}
