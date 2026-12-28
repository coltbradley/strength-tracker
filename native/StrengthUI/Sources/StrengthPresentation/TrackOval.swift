// A 400 m track to lay reps on: one lane for each rep, or for each lap of a
// longer one, every one of them ending at the finish line. It is a drawing of
// the distance run, not of where on the ground anyone was.

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public struct TrackOval: Equatable, Sendable {
    /// One coloured piece of a lane.
    public struct Piece: Equatable, Sendable {
        public var lane: Int
        /// The rep it belongs to.
        public var rep: Int
        /// Metres round the lap from the finish line.
        public var from: Double
        public var to: Double
        /// 0 is this set's slowest, 4 its fastest; nil when it is not known.
        public var band: Int?
    }

    public var lanes: Int
    public var pieces: [Piece]
    /// The paces at the two ends of the colours.
    public var slowest: String
    public var fastest: String

    static let lap = 400.0
    /// More would be hairlines.
    static let most = 10

    /// nil for reps that no track length fits, or that would need too many lanes.
    public static func build(_ reps: [RepSession.Rep]) -> TrackOval? {
        guard let length = reps.first?.nominal, length <= 2_000, reps.allSatisfy({ $0.nominal == length }) else { return nil }
        let laps = Int((Double(length) / lap).rounded(.up))
        guard laps * reps.count <= most else { return nil }
        // The first and last 25 m are getting up to speed and slowing down.
        let steady = reps.flatMap { $0.speeds.dropFirst().dropLast().compactMap { $0 } }
        guard let low = steady.min(), let high = steady.max(), low > 0 else { return nil }
        // A set run evenly is one colour, not a rainbow of nothing.
        let middle = (low + high) / 2, half = max((high - low) / 2, middle * 0.05)
        var out: [Piece] = []
        for (i, r) in reps.enumerated() {
            let step = Double(length) / Double(max(1, r.speeds.count)), first = Double(laps) * lap - Double(length)
            for (k, v) in r.speeds.enumerated() {
                var from = first + Double(k) * step
                let end = from + step
                let band = v.map { min(4, max(0, Int((($0 - middle + half) / (2 * half) * 5).rounded(.down)))) }
                while from < end - 1e-6 {
                    let n = Int(from / lap + 1e-9), to = min(end, Double(n + 1) * lap)
                    out.append(Piece(lane: i * laps + n, rep: r.id, from: from - Double(n) * lap, to: to - Double(n) * lap, band: band))
                    from = to
                }
            }
        }
        return TrackOval(lanes: laps * reps.count, pieces: out,
                         slowest: EnduranceText.pace(middle - half) ?? "", fastest: EnduranceText.pace(middle + half) ?? "")
    }

    /// Where `metres` past the finish line is, run anticlockwise. The finish is at the
    /// right end of the straight at the bottom. `out` is how far outside the inner edge.
    public static func point(_ metres: Double, out: Double, in size: CGSize, width: Double) -> CGPoint {
        // The real lap: two straights of 84.39 m and two half circles.
        let straight = 84.39, bend = (lap - 2 * straight) / 2, radius = bend / .pi
        let scale = min((Double(size.width) - 2 * width) / (straight + 2 * radius), (Double(size.height) - 2 * width) / (2 * radius))
        let r = radius * scale + out, half = straight * scale / 2, cx = Double(size.width) / 2, cy = Double(size.height) / 2
        let m = metres.truncatingRemainder(dividingBy: lap)
        func arc(_ x: Double, _ from: Double, _ along: Double) -> CGPoint {
            let a = from - along / bend * .pi
            return CGPoint(x: x + r * cos(a), y: cy + r * sin(a))
        }
        if m < bend { return arc(cx + half, .pi / 2, m) }
        if m < bend + straight { return CGPoint(x: cx + half - (m - bend) * scale, y: cy - r) }
        if m < 2 * bend + straight { return arc(cx - half, -.pi / 2, m - bend - straight) }
        return CGPoint(x: cx - half + (m - 2 * bend - straight) * scale, y: cy + r)
    }
}
