// The labels along the bottom of a chart: as many as have room for their own
// width, at the text size and the width the chart is drawn at. One rule for
// every chart; what a month or a day is called is each chart's own.

import Foundation

public struct AxisName: Equatable, Sendable, Identifiable {
    public var at: Double
    public var label: String
    public var id: Double { at }
    public init(at: Double, label: String) {
        self.at = at
        self.label = label
    }
}

public enum AxisLabels {
    /// Every n-th label. All but the odd ones divide a year, so months keep their places from year to year.
    static let strides = [1, 2, 3, 4, 6, 12, 24, 36, 60, 120]

    /// `width`: of the drawing, in points. `letter`: of one letter at this text size.
    /// `isCentred`: the label stands under the middle of its tick, not to the right of it.
    public static func fit(_ ticks: [AxisName], in domain: ClosedRange<Double>, width: Double, letter: Double, isCentred: Bool = false) -> [AxisName] {
        // Under a finger's glide some ticks are outside a domain that just changed.
        let all = ticks.filter { domain.contains($0.at) }
        // A year's name says the most: the count starts from the first one.
        let anchor = all.firstIndex { $0.label.count == 4 && Int($0.label) != nil } ?? 0
        for n in strides {
            var kept = all.enumerated().filter { ($0.offset - anchor) % n == 0 }.map(\.element)
            // Cut off at the edge, a name is none.
            if !isCentred, let last = kept.last, place(last, domain, width) + Double(last.label.count) * letter > width { kept.removeLast() }
            if stand(kept, domain, width, letter, isCentred) { return kept }
        }
        return Array(all.dropFirst(anchor).prefix(1))
    }

    /// The smallest of `steps` whose labels have room, from nought.
    public static func even(_ steps: [Double], in domain: ClosedRange<Double>, width: Double, letter: Double, label: (Double) -> String) -> [AxisName] {
        let most = max(1, width / (letter * 2))
        for step in steps where step > 0 && (domain.upperBound - domain.lowerBound) / step <= most {
            let first = (domain.lowerBound / step).rounded(.up) * step
            let all = stride(from: first, through: domain.upperBound, by: step).map { AxisName(at: $0, label: label($0)) }
            if stand(all, domain, width, letter, true) { return all }
        }
        return [AxisName(at: domain.lowerBound, label: label(domain.lowerBound))]
    }

    /// Whether each ends a letter and a half before the next begins.
    private static func stand(_ ticks: [AxisName], _ domain: ClosedRange<Double>, _ width: Double, _ letter: Double, _ isCentred: Bool) -> Bool {
        zip(ticks, ticks.dropFirst()).allSatisfy { a, b in
            let wide = isCentred ? Double(a.label.count + b.label.count) / 2 : Double(a.label.count)
            return place(b, domain, width) - place(a, domain, width) >= (wide + 1.5) * letter
        }
    }

    private static func place(_ t: AxisName, _ domain: ClosedRange<Double>, _ width: Double) -> Double {
        (t.at - domain.lowerBound) / max(domain.upperBound - domain.lowerBound, 1e-9) * width
    }
}
