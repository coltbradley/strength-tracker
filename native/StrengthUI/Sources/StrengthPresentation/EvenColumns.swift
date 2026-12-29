// Where things stand that share a width evenly, as many side by side as fit.
// A plain sum over sizes that are all known: `EvenGrid` draws by it.

public struct EvenColumns: Equatable, Sendable {
    public let count: Int
    public let width: Double

    /// As many columns as have room at `minimum`, one at least and `most` at most.
    public init(_ room: Double, minimum: Double, spacing: Double, most: Int = .max) {
        let fit = (room + spacing) / max(1, minimum + spacing)
        count = max(1, min(most, fit.isFinite ? Int(fit) : 1))
        width = max(0, (room - spacing * Double(count - 1)) / Double(count))
    }

    /// The top of each row, and where the last one ends.
    public func rows(_ heights: [Double], spacing: Double) -> (tops: [Double], end: Double) {
        var tops: [Double] = [], y = 0.0
        for first in stride(from: 0, to: heights.count, by: count) {
            if first > 0 { y += spacing }
            tops.append(y)
            y += heights[first..<min(heights.count, first + count)].max() ?? 0
        }
        return (tops, y)
    }
}
