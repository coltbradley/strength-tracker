// Per-set RPE and session RPE scales. Port of pwa/src/lib/rpe.ts.
//
// The bounds are the columns' bounds and the scales are derived from them,
// so the app cannot offer a value Postgres refuses. Null is the ordinary
// state of a set's RPE, never a gap.

import Foundation

public enum Rpe {
    /// `sets.rpe` floor.
    public static let min: Double = 5
    public static let max: Double = 10
    /// Half points only.
    public static let step: Double = 0.5

    /// Every value the column accepts, ascending.
    public static let scale: [Double] = {
        let count = Int(JSNumber.round((max - min) / step)) + 1
        return (0..<count).map { min + Double($0) * step }
    }()

    /// The lowest value the chips offer, deliberately above `min`.
    public static let floorOffered: Double = 6.5

    /// What the chip row shows.
    public static let choices: [Double] = scale.filter { $0 >= floorOffered }

    /// `sessions.session_rpe`: whole points, 0 to 10.
    public static let sessionMin = 0
    public static let sessionMax = 10
    public static let sessionChoices: [Int] = Array(sessionMin...sessionMax)
}
