// Which place a run is drawn as when nobody chose one: from what covers most
// of the ground within about a kilometre of it. Where nothing clearly leads,
// it is Forest. A town, a field or a lake says nothing.

import Foundation

struct PlaceNearby: Equatable, Sendable {
    /// Of the wild ground near the run, 0 to 1.
    var trees: Float = 0
    var scrub: Float = 0
    var grass: Float = 0
    var bare: Float = 0
    var moss: Float = 0
    var snow: Float = 0
    var region: Ecoregion?
    /// Of bare ground: how much more red than blue it sends back, and how much
    /// red. 0 where there is none to tell by.
    var redness: Float = 0
    var brightness: Float = 0

    static let reachM: Float = 1_000
    /// Iron-red rock is over this; granite and dry grass are well under it.
    static let red: Float = 1.9
    /// Gypsum is over this, dune sand under it.
    static let pale: Float = 0.5

    var setting: Setting { Setting(place, isPale: place == .desert && brightness > Self.pale) }

    var place: Place {
        let open = scrub + bare + (region?.isDry == true || redness > Self.red ? grass : 0)
        // Red rock is desert to look at, whatever its woods are counted with.
        if region?.isDry == true || redness > Self.red && region?.biome != 11, open > 0.5 { return .desert }
        if region?.isHigh == true, bare + moss + snow > 0.4, bare + moss + snow > trees { return .highMountain }
        // Oak woods are trees from space, so a little open ground says enough,
        // but not beside the redwoods of the coast.
        if region?.hasDrySummers == true, grass + scrub > (region?.biome == 12 ? 0.25 : max(0.4, trees)) { return .dryHills }
        return .forest
    }

    init() {}

    init(_ ground: GroundData, _ model: TerrainModel) {
        var near = Mask(ground.columns, ground.rows)
        let reach = SIMD2(model.reach.x, model.reach.z), wide = Float(ground.columns) / (2 * reach.x)
        for piece in model.line {
            // A hundred metres apart is close enough for a band this wide.
            var line: [SIMD2<Float>] = []
            for p in piece {
                let q = SIMD2(p.x, p.z)
                if line.isEmpty || flatLength(line[line.count - 1] - q) > 100 * model.unitsPerMetre { line.append(q) }
            }
            if line.count == 1 { line.append(line[0]) }
            near.stroke(line.map { LandCover.pixel($0, reach, near) }, 2 * Self.reachM * model.unitsPerMetre * wide, 1)
        }
        var counts: [UInt8: Int] = [:], regions: [UInt8: Int] = [:], red: Float = 0, blue: Float = 0, bare = 0
        for i in near.values.indices where near.values[i] > 0 {
            counts[ground.classes[i], default: 0] += 1
            regions[ground.regions[i], default: 0] += 1
            guard ground.classes[i] == CoverClass.bare, ground.tint[i * 3] > 0 else { continue }
            red += Self.light[Int(ground.tint[i * 3])]
            blue += Self.light[Int(ground.tint[i * 3 + 2])]
            bare += 1
        }
        let wild = [CoverClass.trees, CoverClass.mangrove, CoverClass.scrub, CoverClass.grass, CoverClass.bare, CoverClass.moss, CoverClass.snow]
        let all = Float(max(1, wild.reduce(0) { $0 + (counts[$1] ?? 0) }))
        func share(_ of: UInt8...) -> Float { Float(of.reduce(0) { $0 + (counts[$1] ?? 0) }) / all }
        trees = share(CoverClass.trees, CoverClass.mangrove)
        scrub = share(CoverClass.scrub)
        grass = share(CoverClass.grass)
        self.bare = share(CoverClass.bare)
        moss = share(CoverClass.moss)
        snow = share(CoverClass.snow)
        region = regions.filter { ground.names[$0.key] != nil }.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { ground.names[$0.key] }
        // A few bare spots in a wood are roads and roofs.
        if self.bare > 0.02, blue > 0 { (redness, brightness) = (red / blue, red / Float(bare)) }
    }

    private static let light: [Float] = (0...255).map { v in
        let c = Double(v) / 255
        return Float(c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
    }
}
