// A ski day's runs, lifts and climbs as parts of the drawn route. Pure geometry, for
// any view that draws the route (ST-177: read only on this device).

import Foundation
import StrengthReads

/// A climb is on skins or on foot, slower than any lift.
public enum SkiKind: String, Sendable { case run, lift, climb }

/// The part of the route one of them covers. More than one line where the
/// GPS had a gap.
public struct RouteLeg: Identifiable, Equatable, Sendable {
    /// The leg's index in the day.
    public var id: Int
    public var kind: SkiKind
    public var lines: [[RouteDrawing.Point]]
}

extension RouteDrawing {
    /// The legs that can be placed. One without its fractions, or with ones
    /// that make no sense, is left out, never guessed.
    func placed(_ legs: [SkiLeg]) -> [RouteLeg] {
        legs.compactMap { leg in
            guard let kind = SkiKind(rawValue: leg.kind), let from = leg.startFraction, let to = leg.endFraction else { return nil }
            let lines = part(from: from, to: to)
            return lines.isEmpty ? nil : RouteLeg(id: leg.legIndex, kind: kind, lines: lines)
        }
    }

    /// What lies between two shares of the whole line's length. A gap in the
    /// GPS has no length.
    func part(from: Double, to: Double) -> [[Point]] {
        guard from >= 0, to <= 1, from < to else { return [] }
        let lengths = lines.map(metres), whole = lengths.reduce(0, +)
        var before = 0.0, out: [[Point]] = []
        for (i, length) in lengths.enumerated() {
            let low = max(0, from * whole - before), high = min(length, to * whole - before)
            before += length
            if high > low { out.append(piece(i, low, high)) }
        }
        return out.filter { $0.count > 1 }
    }
}
