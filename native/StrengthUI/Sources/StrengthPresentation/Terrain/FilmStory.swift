// Where a film comes closer to the runner and where it stands back: closer on
// a big climb, at the summit and beside a landmark, further off and higher
// where the way turns round or runs long and level. Known from the line alone,
// and smooth, so the camera breathes with the run and never with its noise.

import Foundation

extension SceneLine {
    /// From -1, stand back, to 1, come close, evenly along the line.
    func told(_ model: TerrainModel) -> [Float] {
        let count = 240, points = (0...count).map { point(Float($0) / Float(count)) }
        guard legs.isEmpty else {
            // Laps are seen from where the slope is; the longest run is worth a closer look.
            guard let best = legs.filter({ $0.kind == .run }).max(by: { $0.seconds < $1.seconds }) else { return [] }
            return points.indices.map { let s = Float($0) / Float(count); return best.from <= s && s <= best.to ? 1 : 0 }
        }
        let heights = points.map(\.y), low = heights.min()!, high = heights.max()!, metre = model.unitsPerMetre * TerrainModel.exaggeration
        // A few metres up and down are no story.
        let hills = min(1, max(0, ((high - low) / metre - 30) / 120)), summit = heights.firstIndex(of: high)!, reach = 8
        let marks = model.labels.filter { $0.kind == .landmark }.compactMap { mark -> Int? in
            let near = points.indices.min { TerrainModel.flat(points[$0], mark.at) < TerrainModel.flat(points[$1], mark.at) }!
            return TerrainModel.flat(points[near], mark.at) < 0.4 ? near : nil
        }
        func bump(_ i: Int, _ at: Int, _ wide: Float) -> Float { let x = Float(i - at) / wide; return Float(exp(-Double(x * x))) }
        return points.indices.map { i in
            let from = max(0, i - reach), to = min(count, i + reach), gain = (heights[to] - heights[from]) / max(high - low, 1e-5)
            var way: Float = 0
            for k in from..<to { way += TerrainModel.flat(points[k], points[k + 1]) }
            let straight = TerrainModel.flat(points[from], points[to]) / max(way, 1e-6)
            let close = max(min(1, max(0, gain / 0.3)) * hills, max(bump(i, summit, 9) * hills, marks.map { bump(i, $0, 7) * 0.9 }.max() ?? 0))
            let away = max(min(1, max(0, (0.45 - straight) / 0.45)), 0.5 * (1 - min(1, abs(gain) / 0.1)))
            return close - away * (1 - close)
        }
    }
}
