// Kinds of land, as data: what its ground is made of, what grows there and how
// its light and air lie. The shader is told numbers and never which land it
// draws; the map's look is SceneLook's. Each place is in Places.swift.

import Foundation

/// The places a run can be drawn as. The ground chooses, patch by patch, what
/// is drawn; the place gives its colours, its light and its air.
public enum Place: String, CaseIterable, Codable, Sendable, Identifiable {
    case forest, dryHills, desert, highMountain

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .forest: "Forest"
        case .dryHills: "Dry hills"
        case .desert: "Desert"
        case .highMountain: "High mountain"
        }
    }

    var scenery: Scenery {
        switch self {
        case .forest: .forest
        case .dryHills: .dryHills
        case .desert: .desert
        case .highMountain: .highMountain
        }
    }
}

/// One light and one air for a whole run.
public struct Setting: Equatable, Sendable {
    public var place: Place
    /// The bare ground is nearly white, as gypsum is.
    public var isPale: Bool
    /// Snow lies on it, and falls: someone skied here that day.
    public var isSnowy: Bool

    public init(_ place: Place = .forest, isPale: Bool = false, isSnowy: Bool = false) {
        self.place = place
        self.isPale = isPale
        self.isSnowy = isSnowy
    }
}

/// How a plant or a stone is made; the shader knows them by these numbers.
enum PlantShape: Int {
    /// Two cones, one standing in the other.
    case cone = 0
    /// Three with six sides: half the width at the foot and higher up, how high
    /// that is, and the top.
    case round, column, tuft, boulder

    static let sides: [(PlantShape, SIMD4<Float>)] = [
        (.round, SIMD4(0.40, 0.42, 0.52, 0.94)), (.column, SIMD4(0.075, 0.08, 0.93, 1)),
        (.tuft, SIMD4(0.50, 0.36, 0.32, 0.48)), (.boulder, SIMD4(0.50, 0.38, 0.34, 0.46)),
    ]
}

/// One kind of plant or stone.
struct Plant: Equatable, Sendable {
    var shape: PlantShape
    /// Of the land's ordinary size.
    var size: Float
    /// Which of the ground's eight colours, from here on, and how many.
    var colour = 0
    var colours = 4

    static let conifer = Plant(shape: .cone, size: 1), roundTree = Plant(shape: .round, size: 0.95), juniper = Plant(shape: .round, size: 0.62)
    static let saguaro = Plant(shape: .column, size: 1.9, colour: 3, colours: 1), arm = Plant(shape: .column, size: 0.95, colour: 3, colours: 1)
    static let scrub = Plant(shape: .tuft, size: 0.62, colour: 4, colours: 2), stone = Plant(shape: .boulder, size: 0.42, colour: 6, colours: 2)
}

public struct Scenery: Equatable, Sendable {
    public typealias Colour = SIMD3<Float>

    /// Two colours of each kind of ground, mixed in patches, and those of what
    /// stands on it.
    struct Ground: Equatable, Sendable {
        var open: [Colour]
        var wood: [Colour]
        var rock: [Colour]
        var scrub: [Colour]
        var sand: [Colour]
        var water: Colour
        /// Four of trees, two of scrub, two of stones.
        var plants: [Colour]
        /// How much of the measured colour of bare ground shows in rock, sand
        /// and stones, and in open ground.
        var tint: SIMD2<Float>

        init(open: [String], wood: [String], rock: [String], scrub: [String], sand: [String], water: String, plants: [String], tint: SIMD2<Float>) {
            self.open = open.map(SceneLook.colour)
            self.wood = wood.map(SceneLook.colour)
            self.rock = rock.map(SceneLook.colour)
            self.scrub = scrub.map(SceneLook.colour)
            self.sand = sand.map(SceneLook.colour)
            self.water = SceneLook.colour(water)
            self.plants = plants.map(SceneLook.colour)
            self.tint = tint
        }

        /// One colour of each, for a model and a drawing.
        static func flat(open: String, or other: String? = nil, wood: String, rock: String, scrub: String, sand: String, water: String, plants: [String]) -> Ground {
            func two(_ c: String) -> [String] { [c, c] }
            return Ground(open: [open, other ?? open], wood: two(wood), rock: two(rock), scrub: two(scrub), sand: two(sand), water: water, plants: plants, tint: SIMD2(0, 0))
        }
    }

    /// What stands on a patch. How much of a patch has something is said here;
    /// which kind may stand there is also up to its ecoregion.
    struct Plants: Equatable, Sendable {
        /// On the model, for one of ordinary size.
        var size: Float = 0.062
        /// Of open ground, how much has one standing alone, and what it is
        /// where the ecoregion does not say.
        var few: Float
        var single = Plant.conifer
        /// Of a wood whose ecoregion is not known, how many are conifers.
        var conifers: Float = 1
        /// Of scrub, of bare ground and of sand.
        var scrub: Float = 0.3
        var stones: Float = 0.02
        var sand: Float = 0.012

        // The two cones. Half the width and the height of each, of the size.
        var lower = SIMD2<Float>(0.46, 0.62)
        var upper = SIMD2<Float>(0.32, 0.60)
        /// Where the upper one starts.
        var overlap: Float = 0.4
        /// Narrower and taller than those say.
        var stretch = SIMD2<Float>(0.72, 1.3)

        /// What stands at this pixel of the ground, if anything. `chance` and
        /// `pick` are dice, 0 to 1: whether, and which.
        func plant(_ cover: LandCover, _ at: Int, chance: Float, pick: Float, isAboveWoods: Bool) -> Plant? {
            let wood = cover.wood.values[at], region = cover.ground?.region(at)
            if wood > 150 {
                if region?.isDry == true || region != nil && conifers == 0 { return .juniper }
                guard pick >= region?.conifers ?? conifers else { return .conifer }
                return region == nil && conifers == 0 ? .juniper : .roundTree
            }
            guard wood < 60 else { return nil }
            if cover.sand.values[at] > 128 { return chance < sand ? .scrub : nil }
            if cover.bare.values[at] > 128 { return chance < stones ? .stone : chance < stones * 1.4 ? .scrub : nil }
            if cover.scrub.values[at] > 128 {
                if region?.hasSaguaro == true, chance < 0.02 { return .saguaro }
                return chance < scrub ? .scrub : nil
            }
            guard chance < max(few, cover.city.lawn.values[at] > 128 ? 0.10 : 0) else { return nil }
            var own = single
            if let region { own = region.isDry ? .scrub : region.hasDrySummers ? Plant(shape: .round, size: 1.25) : single }
            // Above the last woods nothing grows tall.
            return isAboveWoods && [.cone, .round].contains(own.shape) ? nil : own
        }
    }

    /// What floats in the air. Model units, and seconds.
    public struct Flakes: Equatable, Sendable {
        /// How many are drawn in each picture.
        public var count = 900
        /// 0 none, 1 plain to see.
        public var much: Float = 0
        var falls: Float = 0
        var drifts: Float = 0
        var size: Float = 0
        var colour = Colour(1, 1, 1)
        /// How much brighter it is towards the sun.
        var glow: Float = 0

        static let none = Flakes()
        static let snow = Flakes(count: 2_400, much: 0.95, falls: 0.20, drifts: 0.08, size: 0.0125, colour: Colour(1, 0.99, 0.97), glow: 0.5)
        static let flurry = Flakes(count: 1_300, much: 0.7, falls: 0.12, drifts: 0.13, size: 0.0085, colour: Colour(1, 0.99, 0.97), glow: 0.6)
        static let pollen = Flakes(much: 0.42, falls: 0.012, drifts: 0.035, size: 0.0055, colour: SceneLook.colour("#ffe3a0"), glow: 1.6)
        static let dust = Flakes(much: 0.34, falls: 0.006, drifts: 0.11, size: 0.0048, colour: SceneLook.colour("#ffd2a0"), glow: 1.3)
    }

    struct Air: Equatable, Sendable {
        var clouds: Float
        /// How far over the highest ground they float.
        var cloudUp: Float
        /// How high fog fills the low places.
        var fogTop: Float
        /// How much its top heaves; near 0 it is dust over a plain.
        var billows: Float = 1
        var haze: Float
        /// How clearly the hills' shadows are seen in it.
        var shafts: Float
        var flakes = Flakes.pollen
    }

    /// What this land does to the light of any look: 1 leaves a colour alone.
    struct Cast: Equatable, Sendable {
        var sun = Colour(1, 1, 1)
        var sky = Colour(1, 1, 1)
        var bounce = Colour(1, 1, 1)
        /// The air in shadow.
        var cool = Colour(1, 1, 1)
        var back = Colour(1, 1, 1)
    }

    var place: Place
    /// For each of the map's looks; the standard one stands in for a look that
    /// this land has no colours for.
    var grounds: [MapLook: Ground]
    var plants: Plants
    var air: Air
    var cast = Cast()
    /// How strongly rock shows its layers, by height, and scree its speckle.
    var layers: Float = 0
    var speckle: Float = 0
    /// 1 covers everything that is not steep. No place has it: snow needs a
    /// dated source, as a ski day is (`Setting.isSnowy`).
    var snow: Float = 0

    func ground(_ look: MapLook) -> Ground { grounds[look] ?? grounds[.standard]! }

    /// Every land there is.
    static var all: [Scenery] { Place.allCases.map(\.scenery) }
}
