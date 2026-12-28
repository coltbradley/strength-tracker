// "Lifting and running": the two kinds of days beside each other, every day a
// dot. Read-only. Every word, figure and place is worked out off the main
// thread in StrengthPresentation (BothSides.swift); nothing is here.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct BothSidesScreen: View {
    let reads: any BothSidesReads
    let timeZone: TimeZone
    let today: String
    let reload: Int

    /// `today` is the athlete's local date.
    public init(reads: any BothSidesReads, timeZone: TimeZone, today: String, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        let reads = reads, today = today, zone = timeZone
        ReadView(reload: reload, timeZone: zone, load: { await BothSides.read(reads, today: today, timeZone: zone) }) { model in
            BothSidesPage(model: model)
        }
        // The words hold the unit, so another one is another page.
        .id(DistanceUnit.current)
        .screenTitle(BothSides.title)
    }
}

struct BothSidesPage: View {
    let model: BothSides
    @State private var showsRules = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                NoteText(BothSides.about)
                ForEach(model.cards) { SideCard(card: $0) }
                spacing
                rules
            }
            .padding(16)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var spacing: some View {
        CardFrame(title: SideSpacing.title) {
            Text(model.spacing.sentence).font(Words.plainStrong).fixedSize(horizontal: false, vertical: true)
            if !model.spacing.dots.isEmpty { SpacingPicture(spacing: model.spacing) }
            if let detail = model.spacing.detail { Text(detail).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
            NoteText(SideSpacing.rule)
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            MoreButton(closed: "How the days are sorted", open: "How the days are sorted", isOpen: $showsRules)
                .accessibilityIdentifier("both-sides-rules")
            if showsRules { ForEach(model.counted, id: \.self) { NoteText($0) } }
            ForEach(model.notes, id: \.self) { NoteText($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
    }
}

/// One question: what differs is drawn at once, what does not is a tap away.
private struct SideCard: View {
    let card: BothSides.Card
    @State private var isOpen = false

    var body: some View {
        CardFrame(title: card.title) {
            NoteText(card.about)
            ForEach(card.shown) { item in
                Divider()
                ComparisonView(item: item)
            }
            if let line = card.foldedLine {
                Divider()
                Text(line).font(Words.plain).fixedSize(horizontal: false, vertical: true)
                MoreButton(closed: "Show the days", open: "Hide the days", isOpen: $isOpen).accessibilityIdentifier("both-sides-\(card.id)-days")
                if isOpen {
                    ForEach(card.folded) { item in
                        Divider()
                        ComparisonView(item: item)
                    }
                }
            }
            if let waiting = card.waiting { NoteText(waiting) }
        }
    }
}

private struct ComparisonView: View {
    let item: SideComparison

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title).font(Words.plainStrong)
            Text(item.sentence).font(Words.plain)
                .foregroundStyle(item.verdict == .apart ? Theme.text : Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            if let caveat = item.caveat { NoteText(caveat) }
            SideRow(side: item.first, ink: Theme.info)
            SideRow(side: item.second, ink: Theme.textDim)
            HStack {
                Text(item.low)
                Spacer()
                Text(item.high)
            }
            .font(Words.note)
            .foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spoken)
        .accessibilityIdentifier("both-sides-\(item.id)")
    }
}

/// A name, its count and the middle day's figure, over one dot a day.
private struct SideRow: View {
    let side: SideComparison.Side
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            PairLine {
                Text("\(side.label) · \(side.count)").font(Words.note).foregroundStyle(Theme.textDim)
            } right: {
                Text(side.value).font(Words.plainStrong).monospacedDigit()
            }
            DayDots(dots: side.dots, ink: ink, half: side.half, middle: side.middle)
        }
    }
}

/// Days on one line, left to right: the middle half shaded, the middle marked.
private struct DayDots: View {
    let dots: [DrawnPoint]
    let ink: Color
    let half: ClosedRange<Double>
    let middle: Double?
    @ScaledMetric private var height: CGFloat = 34

    var body: some View {
        GeometryReader { geo in
            let room = geo.size.width - 10, tall = geo.size.height
            RoundedRectangle(cornerRadius: 3).fill(ink.opacity(0.16))
                .frame(width: max(4, (half.upperBound - half.lowerBound) * room), height: tall)
                .offset(x: 5 + half.lowerBound * room)
            ForEach(dots) { dot in
                Circle().fill(ink).opacity(0.75).frame(width: 6, height: 6).position(x: 5 + dot.x * room, y: dot.y * tall)
            }
            if let middle {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.text).frame(width: 3, height: tall).position(x: 5 + middle * room, y: tall / 2)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Every big run by its hours from a leg day, which stands in the middle.
private struct SpacingPicture: View {
    let spacing: SideSpacing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DayDots(dots: spacing.dots, ink: Theme.info, half: spacing.near, middle: 0.5)
            HStack(alignment: .firstTextBaseline) {
                Text("3 days before").frame(maxWidth: .infinity, alignment: .leading)
                Text("Leg day").multilineTextAlignment(.center)
                Text("3 days after").multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(Words.note)
            .foregroundStyle(Theme.textDim)
            NoteText("Each dot is a hard, long or hilly run. Shaded: within 24 hours.")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spacing.spoken)
    }
}
#endif
