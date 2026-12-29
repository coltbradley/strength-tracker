// Things in even columns inside a page that scrolls. Not a LazyVGrid: that one
// guesses the height of what is out of sight, and when a card there grows as it
// is read, its guess and the place on the page chase each other. On 2026-12-29
// Trends stood still for good on that, with Body coming into view. Everything
// here is measured, once.

#if canImport(SwiftUI)
import StrengthPresentation
import SwiftUI

struct EvenGrid: Layout {
    var minimum: CGFloat = 0
    var most = Int.max
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8
    var isCentred = false

    /// Cards side by side on a Mac, one under the other on a phone.
    @MainActor static func cards<Content: View>(minimum: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        #if os(macOS)
        let grid = EvenGrid(minimum: minimum, spacing: 16, rowSpacing: 16)
        #else
        let grid = EvenGrid(minimum: minimum, most: 1, spacing: 16, rowSpacing: 16)
        #endif
        return grid.callAsFunction(content)
    }

    /// What a chart's marks mean, below it.
    @MainActor static func key<Content: View>(minimum: CGFloat = 150, @ViewBuilder _ content: () -> Content) -> some View {
        EvenGrid(minimum: minimum, rowSpacing: 4).callAsFunction(content)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let room: CGFloat
        if let width = proposal.width, width.isFinite {
            room = width
        } else {
            room = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        }
        let columns = split(room)
        return CGSize(width: room, height: CGFloat(columns.rows(heights(subviews, columns), spacing: Double(rowSpacing)).end))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = split(bounds.width), width = CGFloat(columns.width)
        let tops = columns.rows(heights(subviews, columns), spacing: Double(rowSpacing)).tops
        for (i, view) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(i % columns.count) * (width + spacing) + (isCentred ? width / 2 : 0)
            let y = bounds.minY + CGFloat(tops[i / columns.count])
            view.place(at: CGPoint(x: x, y: y), anchor: isCentred ? .top : .topLeading, proposal: ProposedViewSize(width: width, height: nil))
        }
    }

    private func split(_ room: CGFloat) -> EvenColumns { EvenColumns(Double(room), minimum: Double(minimum), spacing: Double(spacing), most: most) }

    private func heights(_ subviews: Subviews, _ columns: EvenColumns) -> [Double] {
        let one = ProposedViewSize(width: CGFloat(columns.width), height: nil)
        return subviews.map { Double($0.sizeThatFits(one).height) }
    }
}
#endif
