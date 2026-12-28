// Body: last night, 7 days, 30 days, 3 months or a year, HRV with resting
// heart rate first (docs/research/2026-12-28-hrv-body-insights.md). Every mark
// is named where it is drawn. Read-only. The words, the numbers and where a
// name stands are decided in `BodyInsights`; one tint for everything measured,
// so no colour says a night was good or bad.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct WellnessScreen: View {
    let reads: any EnduranceReads & InjuryTimelineReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let now: Date
    let reload: Int
    let openInjuries: (() -> Void)?

    @AppStorage("body-span") private var span = BodySpan.today
    @State private var context: ContextRead = .waiting
    @State private var isExplaining = false
    /// "Open injury: Left calf, since Mon 5 Oct".
    @State private var openInjury: String?
    @Environment(\.screenColors) private var colors
    @Environment(\.dynamicTypeSize) private var typeSize

    enum ContextRead: Equatable {
        case waiting, missing
        case read(BodyContext)
        var value: BodyContext? {
            if case .read(let c) = self { return c }
            return nil
        }
    }

    public init(reads: any EnduranceReads & InjuryTimelineReads, timeZone: TimeZone, unit: LoadUnit, now: Date, reload: Int, openInjuries: (() -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.now = now
        self.reload = reload
        self.openInjuries = openInjuries
    }

    public var body: some View {
        let reads = reads
        let day = AccountDay(now, timeZone)
        let since = day.adding(1 - BodyInsights.daysRead), contextSince = day.adding(1 - BodyInsights.contextDays)
        // A day early on the instant, so no zone's first day is cut.
        let weighedSince = now.addingTimeInterval(-Double(BodyInsights.daysRead) * 86_400).ISO8601Format()
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.wellness(since: since, weighedSince: weighedSince) }) { snapshot in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // On the first look at the page, whatever range is chosen under it.
                    if let openInjury, let openInjuries {
                        CardLink(openInjury, action: openInjuries).screenCard().accessibilityIdentifier("open-injury")
                    }
                    BodyPages(snapshot: snapshot, context: context.value, isContextMissing: context == .missing, today: day.today,
                              span: span, unit: unit, timeZone: timeZone)
                    if let openInjuries { CardLink(InjuryTimeline.title, action: openInjuries).accessibilityIdentifier("open-injuries") }
                    CardLink(BodyMeaning.title) { isExplaining = true }
                        .accessibilityIdentifier("body-meaning")
                    NoteText(BodyInsights.footer)
                }
                .padding(16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .top, spacing: 0) { picker }
        }
        .task(id: reload) {
            let got = await reads.bodyContext(since: contextSince)
            guard !Task.isCancelled else { return }
            if let got {
                context = .read(got.value)
            } else {
                context = .missing
            }
        }
        .task(id: reload) {
            // The injuries page's own first read, so opening it is not another.
            let answer = await reads.injuryTimeline(LookBack.injuries.start.window(day.today))
            guard !Task.isCancelled else { return }
            // Not known is not "none": what was there stays.
            if let answer { openInjury = InjuryTimeline.open(answer.value) }
        }
        .sheet(isPresented: $isExplaining) { BodyMeaningPage() }
        .screenTitle("Body")
    }

    /// Always in reach, over the page.
    private var picker: some View {
        VStack(spacing: 0) {
            Group {
                // Five words side by side don't fit at the largest text sizes.
                if typeSize.isAccessibilitySize {
                    choices.pickerStyle(.menu)
                } else {
                    choices.pickerStyle(.segmented)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 560, minHeight: 44)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            Divider()
        }
        .frame(maxWidth: .infinity)
        .background(colors?.page ?? Theme.paper)
    }

    private var choices: some View {
        Picker("How far back", selection: $span) {
            ForEach(BodySpan.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("body-span")
    }
}

/// Holds what was worked out, so a change of range or a finger on a chart works nothing out again.
private struct BodyPages: View {
    let snapshot: WellnessSnapshot
    let context: BodyContext?
    let isContextMissing: Bool
    let today: String
    let span: BodySpan
    let unit: LoadUnit
    let timeZone: TimeZone
    @State private var model: BodyInsights?

    private struct Input: Equatable {
        var snapshot: WellnessSnapshot
        var context: BodyContext?
        var today: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let model { page(model) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: Input(snapshot: snapshot, context: context, today: today), initial: true) { _, input in
            model = BodyInsights.build(input.snapshot, context: input.context, today: input.today)
        }
    }

    @ViewBuilder private func page(_ model: BodyInsights) -> some View {
        if model.watches.isEmpty { NoteText(BodyInsights.noWatch) }
        ForEach(model.watches) { watch in
            if model.watches.count > 1 {
                Text(watch.name).font(Words.heading).accessibilityAddTraits(.isHeader)
            }
            BodySideView(side: watch[span])
        }
        if !model.watches.isEmpty, isContextMissing, span != .week, span != .year { NoteText(BodyInsights.contextMissing) }
        if let weight = BodyInsights.weight(snapshot, span: span, today: today, unit: unit, timeZone: timeZone) {
            CardFrame(title: weight.title) { PartView(part: weight, isTitled: false) }
        }
        if let source = model.source { NoteText(source) }
    }
}

private struct BodySideView: View {
    let side: BodySide

    var body: some View {
        CardFrame(title: "HRV and resting heart rate") {
            Text(side.reading).font(Words.body).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("body-reading")
            if let logged = side.logged { NoteText(logged) }
            ForEach(side.hearts) { part in
                Divider()
                PartView(part: part, isTitled: true)
            }
            if let use = side.use {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("What it can be used for").font(Words.noteStrong)
                    Text(use).font(Words.note).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if let sleep = side.sleep {
            CardFrame(title: sleep.title) { PartView(part: sleep, isTitled: false) }
        }
        if !side.standouts.isEmpty { standouts }
        if !side.beside.isEmpty { beside }
    }

    private var standouts: some View {
        CardFrame(title: BodyInsights.standoutsTitle) {
            NoteText(side.standoutNote)
            ForEach(side.standouts) { night in
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text(night.title).font(Words.noteStrong)
                    Text(night.text).font(Words.note).monospacedDigit()
                    if !night.logged.isEmpty { Text(night.logged).font(Words.note).foregroundStyle(Theme.textDim) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            if let more = side.moreStandouts { NoteText(more) }
        }
    }

    private var beside: some View {
        CardFrame(title: BodyInsights.besideTitle) {
            ForEach(side.beside) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(Words.noteStrong)
                    Text(row.text).font(Words.note).monospacedDigit()
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            NoteText(BodyInsights.besideNote)
        }
    }
}

/// One signal: its name and unit, the figure, the drawing, and it against the usual. One sentence to VoiceOver.
private struct PartView: View {
    let part: BodyPart
    /// Untitled when the card already has its name.
    let isTitled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isTitled { Text(part.title).font(Words.strong) }
            if !part.about.isEmpty { NoteText(part.about) }
            if let figure = part.figure {
                Text(figure).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            switch part.drawing {
            case .ruler(let ruler): RulerView(ruler: ruler)
            case .chart(let chart): NightsChart(chart: chart)
            case .none: EmptyView()
            }
            if !part.words.isEmpty { Text(part.words).font(Words.note).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(part.spoken)
        .accessibilityIdentifier("body-part")
    }
}

// MARK: One night

/// Puts one view so far across the width, and keeps it inside.
private struct Across: Layout {
    let at: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.width ?? 320, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            let x = min(max(0, bounds.width * at - size.width / 2), max(0, bounds.width - size.width))
            s.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(size))
        }
    }
}

/// Last night, pointed at on a line that has the usual range written on it.
private struct RulerView: View {
    let ruler: BodyRuler
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let at = ruler.at, !typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Across(at: at) { Text(ruler.value).font(Words.strong).monospacedDigit() }
                Across(at: at) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 11)).foregroundStyle(Theme.accent) }
                track(at)
                if let band = ruler.band { ends(band) }
            }
            .padding(.vertical, 4)
        } else {
            // Without a value there is nothing to point at; at the largest sizes the names don't fit.
            Text(ruler.value).font(Words.strong).monospacedDigit()
            if ruler.band != nil { Text("Usual for one night: \(ruler.low) to \(ruler.high)").font(Words.note) }
        }
    }

    private func track(_ at: Double) -> some View {
        GeometryReader { box in
            let width = box.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.rule).frame(height: ruler.isBar ? 14 : 2)
                if ruler.isBar { Capsule().fill(Theme.accent).frame(width: max(14, width * at), height: 14) }
                if let band = ruler.band {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.textDim.opacity(0.2))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.textDim, lineWidth: 1))
                        .overlay { if !ruler.isBar { Text("usual").font(Words.small).foregroundStyle(Theme.text) } }
                        .frame(width: width * (band.upperBound - band.lowerBound), height: 28)
                        // The line doesn't run through the word.
                        .background { if !ruler.isBar { RoundedRectangle(cornerRadius: 4).fill(Theme.card) } }
                        .offset(x: width * band.lowerBound)
                }
            }
            .frame(height: 28)
        }
        .frame(height: 28)
    }

    @ViewBuilder private func ends(_ band: ClosedRange<Double>) -> some View {
        if ruler.isBar {
            Across(at: (band.lowerBound + band.upperBound) / 2) { end("usual \(ruler.low) to \(ruler.high)") }
        } else {
            ZStack {
                Across(at: band.lowerBound) { end(ruler.low) }
                Across(at: band.upperBound) { end(ruler.high) }
            }
        }
    }

    private func end(_ text: String) -> some View { Text(text).font(Words.small).monospacedDigit() }
}

// MARK: Nights over time

/// The names stand in the drawing: the line's over it, the range's beside it.
private struct NightsChart: View {
    let chart: BodyChart
    @State private var at: Double?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var picked: BodyChart.Mark? { at.flatMap(chart.picked) }
    private var isLarge: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isLarge { NoteText(chart.key) }
            // Its place is kept, so the page stands still under the finger.
            ZStack(alignment: .topLeading) {
                Text(chart.longest).hidden()
                if let picked { Text(picked.said) } else { Text(chart.hint).foregroundStyle(Theme.textDim) }
            }
            .font(Words.note).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Chart {
                bandMark
                marks
                names
                if let picked {
                    RuleMark(x: .value("Day", picked.middle)).foregroundStyle(Theme.text).lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: Double(chart.days.lowerBound)...Double(chart.days.upperBound + 1))
            .chartYScale(domain: chart.values)
            .chartXAxis { along }
            .chartYAxis { up }
            .chartLegend(.hidden)
            .chartXSelection(value: $at)
            .frame(height: 170)
        }
    }

    @ChartContentBuilder private var bandMark: some ChartContent {
        if let band = chart.band {
            RectangleMark(
                xStart: .value("From", Double(chart.days.lowerBound)), xEnd: .value("To", Double(chart.days.upperBound + 1)),
                yStart: .value("Usual", band.lowerBound), yEnd: .value("Usual", band.upperBound)
            )
            .foregroundStyle(Theme.textDim.opacity(0.22))
        }
    }

    @ChartContentBuilder private var marks: some ChartContent {
        ForEach(chart.marks) { m in
            switch chart.look {
            case .numbers: number(m)
            case .bars: bar(m)
            case .line: point(m)
            }
        }
    }

    private func number(_ m: BodyChart.Mark) -> some ChartContent {
        PointMark(x: .value("Day", m.middle), y: .value("Value", m.value))
            .symbol { Text(m.text).font(Words.plainStrong).monospacedDigit().foregroundStyle(Theme.text) }
    }

    private func bar(_ m: BodyChart.Mark) -> some ChartContent {
        RectangleMark(
            xStart: .value("From", Double(m.from) + inset(m)), xEnd: .value("To", Double(m.to + 1) - inset(m)),
            yStart: .value("Hours", 0.0), yEnd: .value("Hours", m.value)
        )
        .foregroundStyle(Theme.accent)
        .annotation(position: .top, spacing: 2) {
            if chart.days.count == 7 { Text(m.text).font(Words.small).monospacedDigit().foregroundStyle(Theme.text) }
        }
    }

    private func point(_ m: BodyChart.Mark) -> some ChartContent {
        LineMark(x: .value("Day", m.middle), y: .value("Value", m.value), series: .value("Part", m.part))
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .foregroundStyle(Theme.accent)
    }

    /// Wide enough gaps that the range shows between the bars.
    private func inset(_ m: BodyChart.Mark) -> Double { Double(m.to - m.from + 1) * 0.22 }

    @ChartContentBuilder private var names: some ChartContent {
        if let name = chart.lineName, let m = chart.nameAt, !isLarge {
            RuleMark(x: .value("Day", m.middle), yStart: .value("Value", m.value), yEnd: .value("Value", chart.nameHeight))
                .foregroundStyle(Theme.textDim)
                .lineStyle(StrokeStyle(lineWidth: 1))
            PointMark(x: .value("Day", m.middle), y: .value("Value", chart.nameHeight))
                .symbolSize(0)
                .annotation(position: .top, spacing: 1, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { Text(name).font(Words.smallStrong).foregroundStyle(Theme.text) }
        }
        ForEach(chart.missing, id: \.self) { day in
            PointMark(x: .value("Day", Double(day) + 0.5), y: .value("Value", chart.values.lowerBound))
                .symbolSize(0)
                .annotation(position: .top, spacing: 2) { Text("none").font(Words.small).foregroundStyle(Theme.textDim) }
        }
    }

    @AxisContentBuilder private var along: some AxisContent {
        AxisMarks(values: chart.along.map(\.at)) { value in
            if chart.days.count > 7 { AxisTick() }
            AxisValueLabel {
                if let x = value.as(Double.self), let tick = chart.along.first(where: { $0.at == x }) {
                    Text(tick.text).font(Words.small).foregroundStyle(Theme.textDim)
                }
            }
        }
    }

    @AxisContentBuilder private var up: some AxisContent {
        AxisMarks(position: .leading, values: chart.up.map(\.at)) { value in
            AxisGridLine().foregroundStyle(Theme.ruleHair)
            AxisValueLabel {
                if let y = value.as(Double.self), let tick = chart.up.first(where: { $0.at == y }) {
                    Text(tick.text).font(Words.small).monospacedDigit().foregroundStyle(Theme.textDim)
                }
            }
        }
        // The range's name and its two ends, beside it.
        AxisMarks(position: .trailing, values: bandMiddle) { _ in
            AxisValueLabel {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(chart.bandName, id: \.self) { Text($0) }
                }
                .font(Words.small).monospacedDigit().foregroundStyle(Theme.text)
            }
        }
    }

    private var bandMiddle: [Double] { isLarge ? [] : chart.band.map { [($0.lowerBound + $0.upperBound) / 2] } ?? [] }
}

/// How to read it, and where that comes from.
private struct BodyMeaningPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(BodyMeaning.sections) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.title).font(Words.strong).accessibilityAddTraits(.isHeader)
                            Text(s.text).font(Words.body)
                        }
                    }
                    Divider()
                    NoteText(BodyMeaning.credit)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(BodyMeaning.sources) { s in
                            Link(s.title, destination: s.url).font(Words.plain).frame(minHeight: 44)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(Theme.paper)
            .navigationTitle(BodyMeaning.title)
            .pageTitle(opened: true)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 520, height: 620)
        #endif
    }
}
#endif
