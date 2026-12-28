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
            guard let at else { return }
            var done = g
            done.clip(to: Path(CGRect(x: 0, y: 0, width: x(at), height: foot)))
            done.fill(hill, with: .color(Theme.accent.opacity(0.75)))
            let line = min(size.width - 1, max(1, x(at)))
            g.fill(Path(CGRect(x: line - 1, y: 0, width: 2, height: foot)), with: .color(Theme.text))
            let near = timeline.heights.min { abs($0.t - at) < abs($1.t - at) }
            let middle = CGPoint(x: min(size.width - 8, max(8, line)), y: near.map { y($0.value) } ?? foot - 10)
            let knob = Path(ellipseIn: CGRect(x: middle.x - 8, y: middle.y - 8, width: 16, height: 16))
            g.fill(knob, with: .color(Theme.accent))
            g.stroke(knob, with: .color(Theme.raised), lineWidth: 3)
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
