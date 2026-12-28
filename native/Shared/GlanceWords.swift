// The next workout in words, drawn the same in the widget and in Siri's answer.
// What it says is decided in StrengthPresentation (GlanceFace).

import StrengthPresentation
import StrengthStyle
import SwiftUI
import WidgetKit

extension GlanceFace.Sport {
    var color: Color { self == .lift ? Theme.accent : Theme.info }
}

struct GlanceWords: View {
    let face: GlanceFace
    /// How many lifts there may be room for.
    var most: Int
    /// The plan beside the name, or under it.
    var isWide = true

    var body: some View {
        // As many lifts as fit: large text takes the room of the last ones.
        ViewThatFits(in: .vertical) {
            ForEach(Array(stride(from: most, through: 0, by: -1)), id: \.self) { words($0) }
        }
    }

    private func words(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(face.eyebrow).eyebrow(face.sport?.color ?? Theme.textDim, size: 11, weight: .bold)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(verbatim: face.title).font(Words.strong).foregroundStyle(Theme.text)
                .lineLimit(isWide ? 1 : 2).minimumScaleFactor(0.85)
                .widgetAccentable()
            if n > 0 { lines(n) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func lines(_ n: Int) -> some View {
        let shown = face.shown(n)
        ForEach(Array(shown.lifts.enumerated()), id: \.offset) { _, lift in row(lift) }
        if let more = shown.more { dim(more) }
        if let detail = face.detail { dim(detail) }
        if let also = face.also { dim(also) }
    }

    private func dim(_ text: String) -> some View {
        Text(verbatim: text).font(Words.small).foregroundStyle(Theme.textDim).lineLimit(2)
    }

    @ViewBuilder private func row(_ lift: GlanceLift) -> some View {
        let name = Text(verbatim: lift.name).font(Words.smallStrong).foregroundStyle(Theme.text).lineLimit(1)
        let plan = Text(verbatim: lift.plan).font(Typeface.mono(12)).foregroundStyle(Theme.textDim).lineLimit(1)
        if isWide {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                name
                Spacer(minLength: 0)
                plan.layoutPriority(1)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                name
                plan
            }
        }
    }
}
