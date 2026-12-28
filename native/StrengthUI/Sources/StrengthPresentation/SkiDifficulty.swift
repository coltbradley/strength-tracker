// How hard a piste is, and the trail sign that says so where it is. The map
// file carries OpenStreetMap's own level (`ski.pmtiles`, layer `pistes`, tag
// `difficulty`), which is not a colour: easy is a green circle in Tahoe and a
// blue one in Zermatt. The region of the map decides, never the phone.

import Foundation

public enum SkiDifficulty: String, CaseIterable, Sendable, Identifiable {
    case novice, easy, intermediate, advanced, expert, freeride, extreme

    public var id: String { rawValue }

    /// The word for it, for a voice and wherever there is no sign.
    public var label: String { rawValue }

    /// Outside what a resort grades: a dashed line and no sign.
    public var isUngraded: Bool { self == .freeride || self == .extreme }
}

/// One trail sign.
public struct SkiSign: Equatable, Sendable {
    /// `ring` is a circle with a white dot in it: red beside green looks the
    /// same to many people.
    public enum Mark: Equatable, Sendable { case circle, ring, square, diamond, doubleDiamond }

    public var mark: Mark
    /// The same on every map and in light and dark: it always has `edge` around it.
    public var hex: String

    public static let edge = "#ffffff"
    static let green = "#1c7c3a", blue = "#1d5fbf", red = "#c8102e", black = "#161616"

    /// The mark's corners, x and y from 0 to 1 over a box `aspect` times as wide
    /// as it is high. A circle has none: it fills the box.
    public var corners: [[SIMD2<Double>]] {
        func diamond(_ middle: Double, _ half: Double) -> [SIMD2<Double>] {
            [SIMD2(middle, 0), SIMD2(middle + half, 0.5), SIMD2(middle, 1), SIMD2(middle - half, 0.5)]
        }
        switch mark {
        case .circle, .ring: return []
        case .square: return [[SIMD2(0.08, 0.08), SIMD2(0.92, 0.08), SIMD2(0.92, 0.92), SIMD2(0.08, 0.92)]]
        case .diamond: return [diamond(0.5, 0.5)]
        case .doubleDiamond: return [diamond(0.26, 0.26), diamond(0.74, 0.26)]
        }
    }

    public var aspect: Double { mark == .doubleDiamond ? 1.7 : 1 }

    /// How wide the dot of a `ring` is, as a part of the whole.
    public static let dot = 0.38
}

/// The signs a region uses: `skiSigns` in the app's regions.json.
public enum SkiSigns: String, CaseIterable, Sendable {
    case northAmerica = "north-america", europe, japan
    /// Not said, or a word this version does not know: every piste is grey and
    /// its level is given in words. A wrong colour is worse than none.
    case words

    public init(region: String?) {
        self = region.flatMap(SkiSigns.init(rawValue:)) ?? .words
    }

    /// Whether the level is also said in words: where there is no sign, and where
    /// signs differ by colour more than by shape.
    func says(_ difficulty: SkiDifficulty) -> Bool { self != .northAmerica || sign(difficulty) == nil }

    public func sign(_ difficulty: SkiDifficulty) -> SkiSign? {
        guard self != .words else { return nil }
        switch difficulty {
        case .freeride, .extreme: return nil
        case .novice: return SkiSign(mark: .circle, hex: SkiSign.green)
        case .easy:
            return SkiSign(mark: .circle, hex: self == .europe ? SkiSign.blue : SkiSign.green)
        case .intermediate:
            return self == .northAmerica ? SkiSign(mark: .square, hex: SkiSign.blue) : SkiSign(mark: .ring, hex: SkiSign.red)
        case .advanced:
            return SkiSign(mark: self == .northAmerica ? .diamond : .circle, hex: SkiSign.black)
        case .expert:
            return SkiSign(mark: self == .northAmerica ? .doubleDiamond : .circle, hex: SkiSign.black)
        }
    }
}

/// A map's ski file on this device, and the signs of the place it shows.
public struct SkiPack: Equatable, Sendable {
    public var file: URL
    public var signs: SkiSigns

    public init(file: URL, signs: SkiSigns) {
        self.file = file
        self.signs = signs
    }
}

/// Where the lifts and pistes come from. Their licence asks for this wherever they show.
/// Whose the map is. OpenStreetMap's name is read without a tap, as its
/// attribution guidelines ask; the rest may stand behind one.
public enum MapCredit {
    public static let short = "© OpenStreetMap"
    public static let words = "Map © OpenStreetMap contributors, under the Open Database License (ODbL), drawn from Protomaps’ files. "
        + "Buildings also from Overture Maps Foundation. Heights from Mapterhorn. "
        + "Ground © ESA WorldCover project 2021, RESOLVE Ecoregions 2017 (CC BY 4.0). Contains modified Copernicus Sentinel data (2021) processed by ESA WorldCover consortium."
    /// Opened only by a tap; nothing about the athlete is in them.
    public static let links: [(title: String, url: URL)] = [
        ("OpenStreetMap copyright and licence", URL(string: "https://www.openstreetmap.org/copyright")!),
        ("Protomaps", URL(string: "https://protomaps.com")!),
        ("Mapterhorn’s sources", URL(string: "https://mapterhorn.com/attribution/")!),
        ("ESA WorldCover", URL(string: "https://esa-worldcover.org")!),
    ]
}

public enum SkiCredit {
    public static let words = "Lifts and ski runs © OpenStreetMap contributors, Overture Maps Foundation. Open Database License (ODbL)."
    /// Opened only by a tap; nothing about the athlete is in them.
    public static let links: [(title: String, url: URL)] = [
        ("OpenStreetMap copyright", URL(string: "https://www.openstreetmap.org/copyright")!),
        ("Overture Maps Foundation", URL(string: "https://docs.overturemaps.org/attribution/")!),
        ("Open Database License", URL(string: "https://opendatacommons.org/licenses/odbl/1-0/")!),
    ]
}

extension SkiSign {
    /// "#rrggbb" as three sRGB parts from 0 to 1.
    public static func colour(_ hex: String) -> SIMD3<Double>? {
        guard hex.count == 7, hex.hasPrefix("#"), let n = Int(hex.dropFirst(), radix: 16) else { return nil }
        return SIMD3(Double(n >> 16), Double(n >> 8 & 255), Double(n & 255)) / 255
    }
}
