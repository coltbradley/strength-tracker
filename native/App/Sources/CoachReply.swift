import StrengthSync
import SwiftUI

/// A coach's answer drawn from `CoachMarkdown`'s structure (ST-158): native
/// text and grids, never a web view or HTML. A link shows the host it opens
/// next to its label and does nothing until it is tapped.
struct CoachReply: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            ForEach(Array(CoachMarkdown.parse(source).enumerated()), id: \.offset) { _, block in
                draw(block)
            }
        }
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func draw(_ block: CoachMarkdown.Block) -> some View {
        switch block {
        case .paragraph(let spans):
            Text(Self.styled(spans))
        case .heading(let level, let spans):
            Text(Self.styled(spans, size: level <= 2 ? 19 : 17, weight: .bold))
                .accessibilityAddTraits(.isHeader)
        case .bullets(let items):
            list(items) { _ in "•" }
        case .numbered(let start, let items):
            list(items) { "\(start + $0)." }
        case .table(let header, let rows):
            // Wider than the phone is normal for a plan: it scrolls, never squeezes.
            ScrollView(.horizontal) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Tokens.s8, verticalSpacing: Tokens.s4) {
                    row(header, weight: .bold)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in row(cells) }
                }
                .padding(.bottom, Tokens.s4)
            }
        case .code(let text):
            ScrollView(.horizontal) {
                Text(verbatim: text).font(Typeface.mono(14, relativeTo: .body)).padding(Tokens.s6)
            }
            .background(Theme.key, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        }
    }

    private func list(_ items: [[CoachMarkdown.Inline]], marker: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                    Text(verbatim: marker(i)).font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                    Text(Self.styled(item))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ cells: [[CoachMarkdown.Inline]], weight: Font.Weight = .regular) -> some View {
        GridRow {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(Self.styled(cell, size: 15, weight: weight))
            }
        }
    }

    /// Each run is built from a plain string, so nothing in it is read as markup.
    static func styled(_ spans: [CoachMarkdown.Inline], size: CGFloat = 16, weight: Font.Weight = .regular) -> AttributedString {
        var out = AttributedString()
        for span in spans {
            var run: AttributedString
            switch span {
            case .text(let s):
                run = AttributedString(s)
                run.font = Typeface.sans(size, weight)
            case .bold(let s):
                run = AttributedString(s)
                run.font = Typeface.sans(size, .bold)
            case .italic(let s):
                run = AttributedString(s)
                run.font = Typeface.sans(size, weight).italic()
            case .code(let s):
                run = AttributedString(s)
                run.font = Typeface.mono(size - 1, weight, relativeTo: .body)
            case .link(let label, let url, let host):
                run = AttributedString("\(label) (\(host))")
                run.font = Typeface.sans(size, weight)
                run.link = url
                run.underlineStyle = .single
            }
            out.append(run)
        }
        return out
    }
}
