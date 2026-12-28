// The places themselves. Colours are chosen for this light, not measured; the
// measured colour of bare ground is mixed into them (Ground.tint).

import Foundation

extension Scenery {
    /// Paper is paper everywhere.
    private static let paper = Ground(open: ["#ebe3cf", "#ded5be"], wood: ["#bdb9a2", "#aaa78f"], rock: ["#cfc6b3", "#a59c8a"], scrub: ["#d5d0ba", "#c8c3ab"],
                                      sand: ["#f0e9d8", "#e6dec9"], water: "#a9c3c8",
                                      plants: ["#8b8e7c", "#9a9c89", "#7d8170", "#a5a591", "#a3a48f", "#8f917d", "#b5ac9a", "#9a9180"], tint: SIMD2(0.1, 0))

    /// Dry grass and dark firs: the hills most runs here are on.
    static let forest = Scenery(
        place: .forest,
        grounds: [
            .standard: Ground(open: ["#cba95e", "#ac9250"], wood: ["#5c6a3c", "#465734"], rock: ["#b49a80", "#8d7766"], scrub: ["#8f8650", "#757544"],
                              sand: ["#d9c08c", "#c7ab78"], water: "#5e87a0",
                              plants: ["#4a6b3c", "#6b8746", "#39583a", "#7d8a45", "#6f7a45", "#59683c", "#a08e7c", "#7f7266"], tint: SIMD2(0.45, 0)),
            .poster: Ground(open: ["#ecc983", "#d9b46c"], wood: ["#6f9a66", "#5b8757"], rock: ["#cf8f5c", "#a96a45"], scrub: ["#b9b36a", "#9aa05e"],
                            sand: ["#f2dca6", "#e6c98c"], water: "#2f7f8c",
                            plants: ["#4f8157", "#6d9a5f", "#3f7153", "#86a865", "#7f9a58", "#668450", "#c98a5c", "#a06a48"], tint: SIMD2(0.3, 0)),
            .ink: paper,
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
            .poster: Ground(open: ["#f3cf7c", "#e3b862"], wood: ["#86985a", "#6e8650"], rock: ["#d39a62", "#ab744a"], scrub: ["#c2b368", "#a3a35c"],
                            sand: ["#f4deaa", "#e8cc90"], water: "#2c7280",
                            plants: ["#5f7f4c", "#7a9556", "#4e7048", "#8f9f5c", "#8a9a56", "#73874e", "#cc9564", "#a8744e"], tint: SIMD2(0.3, 0)),
            .ink: paper,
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
            .poster: Ground(open: ["#eebb7c", "#dda062"], wood: ["#b3a062", "#979052"], rock: ["#d9703f", "#b34c2a"], scrub: ["#deb274", "#c99a5c"],
                            sand: ["#f6dca8", "#eac888"], water: "#3d8f96",
                            plants: ["#5f8654", "#749a5a", "#4b7650", "#8ca062", "#98a060", "#7f8c52", "#cf7a4c", "#a85638"], tint: SIMD2(0.55, 0.4)),
            .ink: paper,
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
            .poster: Ground(open: ["#c6c27a", "#a9ad6a"], wood: ["#5f9470", "#4c7f62"], rock: ["#d3c7b4", "#a59a90"], scrub: ["#a9b070", "#8f9c64"],
                            sand: ["#e8dcc0", "#d2c4a4"], water: "#2fa6a8",
                            plants: ["#437a5e", "#5f9468", "#386a56", "#7aa06a", "#86a066", "#6e8a5a", "#d0c4b2", "#a49a90"], tint: SIMD2(0.2, 0)),
            .ink: paper,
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
