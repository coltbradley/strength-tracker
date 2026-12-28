// The day's heights under a playhead. Shared with the Mac app.

import StrengthPresentation
import StrengthStyle
import SwiftUI

/// The heights of the day, what is behind the playhead in colour, and the ski runs underlined.
struct HeightTrack: View {
    let timeline: RouteTimeline
    let at: Double?
    let picked: Int?

    var body: some View {
        Canvas { g, size in
            let end = timeline.end, foot = size.height - 7
            func x(_ t: Double) -> Double { t / end * size.width }
            let values = timeline.heights.map(\.value), low = values.min() ?? 0, span = max(20, (values.max() ?? 0) - low)
            func y(_ v: Double) -> Double { foot - 6 - (v - low) / span * (foot - 16) }
            if let leg = timeline.legs.first(where: { $0.id == picked }) {
                g.fill(Path(CGRect(x: x(leg.span.lowerBound), y: 0, width: max(2, x(leg.span.upperBound) - x(leg.span.lowerBound)), height: foot)), with: .color(Theme.ruleHair))
            }
            var hill = Path()
            if values.isEmpty {
                hill.addRect(CGRect(x: 0, y: foot - 10, width: size.width, height: 10))
            } else {
                for part in Self.parts(timeline.heights) {
                    guard let first = part.first, let last = part.last else { continue }
                    hill.move(to: CGPoint(x: x(first.t), y: foot))
                    for p in part { hill.addLine(to: CGPoint(x: x(p.t), y: y(p.value))) }
                    hill.addLine(to: CGPoint(x: x(last.t), y: foot))
                    hill.closeSubpath()
                }
            }
            g.fill(hill, with: .color(Theme.controlOutline.opacity(0.45)))
            for leg in timeline.legs where leg.kind != .lift {
                let bar = CGRect(x: x(leg.span.lowerBound), y: foot + 2, width: max(2, x(leg.span.upperBound) - x(leg.span.lowerBound) - 1), height: 4)
                g.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(Theme.accent))
            }
            // The handle is there before the first touch, hollow at the start.
            let isPlaced = at != nil, at = at ?? 0
            var done = g
            done.clip(to: Path(CGRect(x: 0, y: 0, width: x(at), height: foot)))
            done.fill(hill, with: .color(Theme.accent.opacity(0.75)))
            let line = min(size.width - 1, max(1, x(at)))
            g.fill(Path(CGRect(x: line - 1, y: 0, width: 2, height: foot)), with: .color(Theme.text))
            let near = timeline.heights.min { abs($0.t - at) < abs($1.t - at) }
            let middle = CGPoint(x: min(size.width - 13, max(13, line)), y: min(foot - 12, max(13, near.map { y($0.value) } ?? foot - 12)))
            let knob = Path(ellipseIn: CGRect(x: middle.x - 11, y: middle.y - 11, width: 22, height: 22))
            g.fill(knob, with: .color(isPlaced ? Theme.accent : Theme.raised))
            g.stroke(knob, with: .color(isPlaced ? Theme.raised : Theme.accent), lineWidth: 3)
            // Two short lines say it can be taken hold of.
            for side in [-2.5, 2.5] {
                let grip = Path(roundedRect: CGRect(x: middle.x + side - 0.75, y: middle.y - 4, width: 1.5, height: 8), cornerRadius: 0.75)
                g.fill(grip, with: .color(isPlaced ? Theme.onAccent : Theme.accent))
            }
        }
    }

    /// One run of points per unbroken piece.
    private static func parts(_ points: [ChartPoint]) -> [[ChartPoint]] {
        var out: [[ChartPoint]] = []
        for p in points {
            if let last = out.last?.last, last.run == p.run { out[out.count - 1].append(p) } else { out.append([p]) }
        }
        return out
    }
}
