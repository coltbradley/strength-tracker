// How hard a piste is, as American trail signs say it: a shape as well as a
// colour, so it reads without telling green from blue. The words are the ones
// the region file uses (`ski.pmtiles`, layer `pistes`, tag `difficulty`).

import Foundation

public enum SkiDifficulty: String, CaseIterable, Sendable, Identifiable {
    case easy, intermediate, advanced, expert

    public var id: String { rawValue }

    public enum Mark: Equatable, Sendable { case circle, square, diamond, doubleDiamond }

    public var mark: Mark {
        switch self {
        case .easy: .circle
        case .intermediate: .square
        case .advanced: .diamond
        case .expert: .doubleDiamond
        }
    }

    /// For a voice reading the page, and under the mark's shape.
    public var label: String {
        switch self {
        case .easy: "easy"
        case .intermediate: "intermediate"
        case .advanced: "advanced"
        case .expert: "expert"
        }
    }

    /// The sign's own colour on every map and in light and dark: it always has
    /// `edge` around it.
    public var hex: String {
        switch self {
        case .easy: "#1c7c3a"
        case .intermediate: "#1d5fbf"
        case .advanced, .expert: "#161616"
        }
    }

    public static let edge = "#ffffff"

    /// The mark's corners, x and y from 0 to 1 over a box `aspect` times as wide
    /// as it is high. A circle has none: it fills the box.
    public var corners: [[SIMD2<Double>]] {
        func diamond(_ middle: Double, _ half: Double) -> [SIMD2<Double>] {
            [SIMD2(middle, 0), SIMD2(middle + half, 0.5), SIMD2(middle, 1), SIMD2(middle - half, 0.5)]
        }
        switch mark {
        case .circle: return []
        case .square: return [[SIMD2(0.08, 0.08), SIMD2(0.92, 0.08), SIMD2(0.92, 0.92), SIMD2(0.08, 0.92)]]
        case .diamond: return [diamond(0.5, 0.5)]
        case .doubleDiamond: return [diamond(0.26, 0.26), diamond(0.74, 0.26)]
        }
    }

    public var aspect: Double { mark == .doubleDiamond ? 1.7 : 1 }
}
