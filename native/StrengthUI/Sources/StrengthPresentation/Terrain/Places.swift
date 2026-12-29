// The places themselves. Colours are chosen for this light, not measured; the
// measured colour of bare ground is mixed into them (Ground.tint).

import Foundation

extension Scenery {
    /// A drawing has one wash for land and one for woods; stones keep the paper's colour.
    private static func washed(_ land: String, rock: String) -> Ground {
        .flat(open: land, wood: "#9dbd92", rock: rock, scrub: land, sand: land, water: "#8dbcd0",
              plants: ["#9dbd92", "#9dbd92", "#9dbd92", "#9dbd92", "#b9c79a", "#b9c79a", "#d9d2c2", "#d9d2c2"])
    }
    private static let paper = washed("#f3dfb4", rock: "#f3dfb4")

    /// The model under snow, in any land.
    static let modelSnow = Ground.flat(open: "#f2f6fb", wood: "#4a7f78", rock: "#a7a4ae", scrub: "#e3ebf2", sand: "#f2f6fb", water: "#3f9fc0",
                                       plants: ["#2f6b62", "#3d7d70", "#285c57", "#4b8a78", "#3d7d70", "#3d7d70", "#9aa0aa", "#8a909c"])

    /// The painting under snow, in any land.
    static let paintedSnow = Ground.flat(open: "#f6ead9", wood: "#24485a", rock: "#9c8088", scrub: "#c9b6b4", sand: "#f6ead9", water: "#2f7f8f",
                                         plants: ["#2a5a5c", "#346a66", "#234c52", "#3f7668", "#346a66", "#346a66", "#8d8698", "#7c7688"])

    /// A clear winter's day, in any land.
    static let summerSnow = Ground.flat(open: "#eef3f6", wood: "#6aa384", rock: "#ead9b6", scrub: "#dfe8ea", sand: "#eef3f6", water: "#3d9dbb",
                                        plants: ["#4c8a74", "#58987c", "#4c8a74", "#58987c", "#58987c", "#58987c", "#9fb0c4", "#9fb0c4"])
    /// Sheets of card, coloured by height: the lowest, two between, the highest.
    private static func sheets(_ low: String, _ middle: String, _ high: String, _ top: String, wood: String, water: String, plants: [String]? = nil) -> Ground {
        .flat(open: low, wood: wood, rock: high, scrub: middle, sand: top, water: water,
              plants: plants ?? ["#3f7257", "#4f8465", "#356650", "#5d9070", "#7d9a6c", "#6d8a5f", "#cfc3b0", "#b9ad9b"])
    }

    /// Paper under snow, in any land.
    static let paperSnow = sheets("#cfe2f0", "#deebf5", "#eef5fa", "#ffffff", wood: "#3f6f78", water: "#3f7f96",
                                  plants: ["#2f6068", "#3a6f76", "#28555f", "#447a80", "#3a6f76", "#3a6f76", "#90a0b0", "#8090a0"])

    /// Dry grass and dark firs: the hills most runs here are on.
    static let forest = Scenery(
        place: .forest,
        grounds: [
            .standard: Ground(open: ["#cba95e", "#ac9250"], wood: ["#5c6a3c", "#465734"], rock: ["#b49a80", "#8d7766"], scrub: ["#8f8650", "#757544"],
                              sand: ["#d9c08c", "#c7ab78"], water: "#5e87a0",
                              plants: ["#4a6b3c", "#6b8746", "#39583a", "#7d8a45", "#6f7a45", "#59683c", "#a08e7c", "#7f7266"], tint: SIMD2(0.45, 0)),
            .tabletop: .flat(open: "#b9c46a", wood: "#5f8f4c", rock: "#b9a792", scrub: "#a3ad5c", sand: "#ecd9a8", water: "#3f9fc0",
                             plants: ["#3f7f45", "#559350", "#33703f", "#6aa354", "#93a355", "#7e934d", "#c2b7ab", "#a59a90"]),
            .ink: paper,
            .painted: .flat(open: "#c99a55", wood: "#3f6a50", rock: "#a07a70", scrub: "#9a8f4e", sand: "#e8c489", water: "#2f7f8f",
                            plants: ["#3f7355", "#4f8259", "#33634f", "#66904f", "#8a8f4a", "#74823f", "#a98676", "#8a6c66"]),
            .summer: .flat(open: "#a3bd58", or: "#bcc566", wood: "#5f9350", rock: "#ead9b6", scrub: "#93ab58", sand: "#efe0b8", water: "#3d9dbb",
                           plants: ["#4c8850", "#6a9d4c", "#4c8850", "#6a9d4c", "#8cb058", "#8cb058", "#c9c2b0", "#c9c2b0"]),
            .paper: sheets("#5f8f86", "#a9bd95", "#ecd9ae", "#fdf8ee", wood: "#4f7f63", water: "#3f7f96"),
        ],
        plants: Plants(few: 0.02),
        air: Air(clouds: 0.66, cloudUp: 1.2, fogTop: 0.16, haze: 0.42, shafts: 0.8))

    /// Golden grass, oaks standing alone, scrub, and the sea's fog lying low.
    static let dryHills = Scenery(
        place: .dryHills,
        grounds: [
            .standard: Ground(open: ["#dcb964", "#c09d50"], wood: ["#6d7040", "#555c38"], rock: ["#b8a07f", "#8f7d68"], scrub: ["#968c54", "#7b7a48"],
                              sand: ["#dfc898", "#ccb180"], water: "#6d8a9c",
                              plants: ["#55633a", "#6a7340", "#465238", "#7b7c46", "#6b7043", "#80794c", "#ab9880", "#887a68"], tint: SIMD2(0.45, 0)),
            .tabletop: .flat(open: "#dfc070", wood: "#7a9450", rock: "#c2a888", scrub: "#b0ab60", sand: "#ecd9a8", water: "#3f9fc0",
                             plants: ["#4f7f42", "#668f4c", "#43713c", "#7d9c50", "#939c50", "#a39a5a", "#c2b09a", "#a59684"]),
            .ink: paper,
            .painted: .flat(open: "#d9a457", wood: "#66793f", rock: "#b08470", scrub: "#a88f4a", sand: "#ecca8c", water: "#2f7f8f",
                            plants: ["#4f6f3c", "#66823f", "#43613a", "#7d8c42", "#969048", "#a08a4c", "#ad8a74", "#8f7064"]),
            .summer: .flat(open: "#bfc266", or: "#d6c877", wood: "#6f9a4e", rock: "#ead2a8", scrub: "#a3a95a", sand: "#f1dfb2", water: "#3d9dbb",
                           plants: ["#4f8a4c", "#6f9c4a", "#4a8450", "#7fa550", "#9aad58", "#a8ab5c", "#d0c3a8", "#c4b69c"]),
            .paper: sheets("#e9cfa6", "#eebf8c", "#e69a72", "#d57a62", wood: "#568767", water: "#3f7f96"),
        ],
        plants: Plants(few: 0.03, single: Plant(shape: .round, size: 1.25), conifers: 0.3, scrub: 0.4),
        air: Air(clouds: 0.42, cloudUp: 1.5, fogTop: 0.17, haze: 0.32, shafts: 0.8),
        cast: Cast(sun: Colour(1.05, 0.98, 0.88), cool: Colour(1.3, 1.24, 1.12), back: Colour(1.05, 1.08, 1)))

    /// Clear air over bare ground, which takes the colour that was measured.
    static let desert = Scenery(
        place: .desert,
        grounds: [
            .standard: Ground(open: ["#d6a878", "#bd8c60"], wood: ["#94835a", "#7f7348"], rock: ["#c8744a", "#a4502f"], scrub: ["#c29d6e", "#ab855a"],
                              sand: ["#e6cb98", "#d2b27c"], water: "#6c93a0",
                              plants: ["#4f6440", "#5f7048", "#435a3c", "#7f965a", "#8b8a58", "#76794c", "#b9744e", "#96563a"], tint: SIMD2(0.85, 0.65)),
            .tabletop: .flat(open: "#e2b07c", wood: "#969a5c", rock: "#cf7b50", scrub: "#cfa270", sand: "#efd49c", water: "#4aa3b4",
                             plants: ["#5f8a52", "#74994e", "#4f7b4b", "#8ba65a", "#98a05a", "#86914f", "#c97a54", "#a9603f"]),
            .ink: washed("#f0cfa0", rock: "#e8ad8a"),
            .painted: .flat(open: "#dc9a62", wood: "#8a8a4c", rock: "#c4613f", scrub: "#c48f58", sand: "#f0cc8e", water: "#2f8f9a",
                            plants: ["#4f7a50", "#66884a", "#437048", "#7f9c54", "#928f50", "#7f8848", "#bf6c4a", "#9c5040"]),
            .summer: .flat(open: "#e6b98a", or: "#edcb9c", wood: "#8fa35c", rock: "#e08d62", scrub: "#d3b27a", sand: "#f5dda8", water: "#3d9dbb",
                           plants: ["#5c9058", "#7a9f54", "#54895a", "#7fa860", "#a3a862", "#94a55c", "#dc9468", "#c98058"]),
            .paper: sheets("#f2d3a0", "#eab583", "#d98d62", "#c26a4c", wood: "#8f9a68", water: "#4f97a0"),
        ],
        plants: Plants(few: 0.05, single: .scrub, conifers: 0, scrub: 0.22, stones: 0.03),
        air: Air(clouds: 0.26, cloudUp: 1.8, fogTop: -0.12, billows: 0.12, haze: 0.2, shafts: 0.6, flakes: .dust),
        cast: Cast(bounce: Colour(1.25, 0.95, 0.78), cool: Colour(1.12, 0.96, 0.84), back: Colour(0.94, 1.26, 1.12)),
        layers: 0.8, speckle: 0.15)

    /// Rock, scree and short grass, in clear cold air with cloud below the tops.
    static let highMountain = Scenery(
        place: .highMountain,
        grounds: [
            .standard: Ground(open: ["#a9a56c", "#8f8f60"], wood: ["#55653f", "#425536"], rock: ["#b2aba1", "#86827d"], scrub: ["#8f9060", "#7a7f56"],
                              sand: ["#cfc6b2", "#b9ae9a"], water: "#3fa3a8",
                              plants: ["#3f5f42", "#557450", "#345040", "#6a7a4a", "#6f7c4e", "#5c6c48", "#b8b2a8", "#8f8a84"], tint: SIMD2(0.3, 0)),
            .tabletop: .flat(open: "#c6bd74", wood: "#55875a", rock: "#d2bba8", scrub: "#adb26c", sand: "#e4dac4", water: "#2fb0b4",
                             plants: ["#3f7f45", "#559350", "#33703f", "#6aa354", "#93a355", "#7e934d", "#c2b7ab", "#a59a90"]),
            .ink: paper,
            .painted: .flat(open: "#bd9a5a", wood: "#446f58", rock: "#b58e80", scrub: "#98925a", sand: "#dcc4a4", water: "#2a9a9a",
                            plants: ["#3f7355", "#4f8259", "#33634f", "#66904f", "#8a8f4a", "#74823f", "#a98676", "#8a6c66"]),
            .summer: .flat(open: "#a3bd58", or: "#b9c465", wood: "#5f9350", rock: "#ead9b6", scrub: "#93ab58", sand: "#e9dcc0", water: "#3d9dbb",
                           plants: ["#4c8850", "#6a9d4c", "#4c8850", "#6a9d4c", "#8cb058", "#8cb058", "#c9c2b0", "#c9c2b0"]),
            .paper: sheets("#6d9a80", "#c3bd8d", "#d9a883", "#fdf6ec", wood: "#4f7f63", water: "#3f7f96"),
        ],
        plants: Plants(few: 0.02, single: .stone, scrub: 0.2, stones: 0.09),
        air: Air(clouds: 0.5, cloudUp: 0.8, fogTop: 0.34, haze: 0.2, shafts: 0.9, flakes: .flurry),
        cast: Cast(sun: Colour(0.98, 1, 1.06), sky: Colour(0.86, 1, 1.2), bounce: Colour(0.9, 1, 1.15), cool: Colour(0.76, 0.92, 1.16), back: Colour(0.68, 0.98, 1.2)),
        layers: 0.25, speckle: 0.6)
}

extension Place {
    /// Of trails in the standard look, light and dark phone alike.
    var trail: (Scenery.Colour, SIMD4<Float>)? {
        let dark = SIMD4(SceneLook.colour("#3d2414"), 0.55)
        return switch self {
        case .forest: nil
        case .dryHills: (SceneLook.colour("#f3e2ba"), dark)
        case .desert: (SceneLook.colour("#f6dcae"), dark)
        case .highMountain: (SceneLook.colour("#efe6d3"), dark)
        }
    }
}
