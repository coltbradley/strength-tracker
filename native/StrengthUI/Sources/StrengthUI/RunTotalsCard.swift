// Running's first two numbers: time run and distance run over a range the
// person picks, each beside the range before it, and one chart of whichever
// was tapped. It reads for itself. Every word, number and bar is decided in
// StrengthPresentation (RunTotals.swift).

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// The card by itself, for a page that has no "Running" card of its own. Keep
/// the range in `@AppStorage(RunRange.key)`, so every page opens on the same one.
public struct RunTotalsCard: View {
    let reads: any RunTotalsReads
    @Binding var range: RunRange
    let timeZone: TimeZone
    let today: String
    let reload: Int

    /// `timeZone` is the account's, and `today` its local date (YYYY-MM-DD).
    public init(reads: any RunTotalsReads, range: Binding<RunRange>, timeZone: TimeZone, today: String, reload: Int) {
        self.reads = reads
        _range = range
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        CardFrame(title: TrendsBlock.running.title) {
            RunTotalsView(reads: reads, range: $range, timeZone: timeZone, today: today, reload: reload)
        }
    }
}

/// What is in the card.
struct RunTotalsView: View {
    let reads: any RunTotalsReads
    @Binding var range: RunRange
    let timeZone: TimeZone
    let today: String
    let reload: Int
    /// Closed, it says its totals in one line.
    var isOpen = true
    var holds: CGFloat = 360
    var settled: () -> Void = {}
    @Environment(\.trackWeekStart) private var weekStart

    var body: some View {
        let reads = reads, zone = timeZone, today = today, weekStart = weekStart
        if isOpen { RunRangePicker(range: $range) }
        // Every range is made here, away from the main thread and once for each answer.
        BlockRead(reload: reload, timeZone: timeZone, holds: holds, settled: settled, load: {
            await reads.runHistory(today: today).map {
                Cached(value: RunTotalsModel.build($0.value, timeZone: zone, startsOn: weekStart), fetchedAt: $0.fetchedAt, stale: $0.stale)
            }
        }) { model in
            if let page = model?.page(range) {
                if isOpen { RunTotalsPage(page: page).id(range) } else { FoldLine(page.line(range)) }
            } else {
                NoteText(RunTotalsModel.empty)
            }
        }
        // Another first day of the week makes every range again.
        .id(weekStart)
    }
}

private struct RunRangePicker: View {
    @Binding var range: RunRange
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        // Four names have no room side by side in the largest type.
        if size.isAccessibilitySize {
            picker.pickerStyle(.menu).tint(Theme.accent).fingerHeight()
        } else {
            picker.pickerStyle(.segmented).labelsHidden().fingerHeight()
        }
    }

    private var picker: some View {
        Picker("How far back", selection: $range) {
            ForEach(RunRange.allCases) { Text($0.label).tag($0) }
        }
        .accessibilityIdentifier("run-range")
    }
}

private struct RunTotalsPage: View {
    let page: RunTotalsModel.Page
    /// Kept while the range is changed, and on the device.
    @AppStorage("run-totals-distance") private var isDistance = false
    @State private var at: Double?
    @Environment(\.dynamicTypeSize) private var size

    private var shown: RunTotalsModel.Measure { isDistance ? page.distance : page.time }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoteText(page.span)
            let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            row {
                RunFigure(measure: page.time, isShown: !isDistance) { isDistance = false }.accessibilityIdentifier("run-time")
                RunFigure(measure: page.distance, isShown: isDistance) { isDistance = true }.accessibilityIdentifier("run-distance")
            }
            // The lines under both stand level, whichever has more to say.
            .fixedSize(horizontal: false, vertical: true)
            NoteText(page.against)
            Text(page.facts).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(page.factsSpoken)
                .accessibilityIdentifier("run-facts")
            if page.totals.runs > 0 {
                Readout(picked: at.flatMap { page.picked($0, shown) }, headline: shown.chartTitle, weeks: shown.texts)
                    // The chart says all of it.
                    .accessibilityHidden(true)
                chart
            }
            NoteText(RunTotalsModel.counted)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(shown.bars) { bar in
                RectangleMark(xStart: .value("From", bar.start), xEnd: .value("To", bar.end),
                              yStart: .value(shown.label, 0.0), yEnd: .value(shown.label, bar.value ?? 0))
                    .foregroundStyle(TrendInk.run.opacity(bar.soFar ? 0.5 : 1))
            }
            ForEach(shown.bars.filter { $0.isFloor || $0.value == nil }) { bar in
                PointMark(x: .value("Week", bar.middle), y: .value(shown.label, bar.value ?? 0))
                    .symbolSize(0)
                    .annotation(position: .top, spacing: 0) { Text(bar.value == nil ? "?" : "+").font(Words.noteStrong) }
            }
            if let at, let bar = shown.bars.first(where: { Double($0.from) <= at && at < Double($0.to) }) {
                RuleMark(x: .value("Week", bar.middle)).foregroundStyle(Theme.textDim)
            }
        }
        .chartXScale(domain: Double(page.domain.lowerBound)...Double(page.domain.upperBound))
        .chartXAxis {
            AxisMarks(values: page.ticks.map(\.at)) { value in
                if !page.isByDay { AxisGridLine() }
                AxisValueLabel(anchor: page.isByDay ? .top : .topLeading) {
                    if let at = value.as(Double.self), let tick = page.ticks.first(where: { $0.at == at }) { Text(tick.label).font(Words.note) }
                }
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .chartXSelection(value: $at)
        .frame(height: 120)
        .chartSpoken(shown.chartSpoken)
        .accessibilityIdentifier("run-chart")
    }
}

/// One of the two numbers. A tap draws it.
private struct RunFigure: View {
    let measure: RunTotalsModel.Measure
    let isShown: Bool
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            VStack(alignment: .leading, spacing: 2) {
                Text(measure.label).font(isShown ? Words.noteStrong : Words.note).foregroundStyle(isShown ? Theme.text : Theme.textDim)
                figure.monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                if let missing = measure.missing { Text(missing).font(Words.note) }
                Text(measure.change).font(Words.plainStrong).monospacedDigit()
                // The one that is drawn, by more than its colour.
                Spacer(minLength: 4)
                Rectangle().fill(isShown ? TrendInk.run : Color.clear).frame(height: 3)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(measure.spoken)
        .accessibilityHint(isShown ? "" : "Shows it in the chart")
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { show() }
    }

    private var figure: Text {
        measure.pieces.enumerated().reduce(Text("")) { text, piece in
            let (i, p) = piece
            return text + Text(i == 0 ? "" : " ").font(Words.plainStrong) + Text(p.number).font(Words.figure)
                + Text(p.unit.isEmpty ? "" : " \(p.unit)").font(Words.strong)
        }
    }
}
#endif
