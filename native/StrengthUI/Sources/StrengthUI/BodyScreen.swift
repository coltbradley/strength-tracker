// Body: last night, the last 7 days and the last 30, each signal on the
// athlete's own usual range (docs/research/2026-12-28-hrv-body-insights.md).
// Read-only. The words and the numbers are decided in `BodyInsights`; one
// neutral tint, so no colour says a night was good or bad.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct WellnessScreen: View {
    let reads: any EnduranceReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let now: Date
    let reload: Int

    @State private var span = BodySpan.today
    @State private var context: ContextRead = .waiting
    @State private var isExplaining = false

    enum ContextRead: Equatable {
        case waiting, missing
        case read(BodyContext)
    }

    public init(reads: any EnduranceReads, timeZone: TimeZone, unit: LoadUnit, now: Date, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.now = now
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        let day = AccountDay(now, timeZone)
        let since = day.adding(1 - BodyInsights.daysRead)
        // A day early on the instant, so no zone's first day is cut.
        let weighedSince = now.addingTimeInterval(-31 * 86_400).ISO8601Format()
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.wellness(since: since, weighedSince: weighedSince) }) { snapshot in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    picker
                    page(snapshot, today: day.today)
                    CardLink(BodyMeaning.title) { isExplaining = true }
                        .accessibilityIdentifier("body-meaning")
                    NoteText(BodyInsights.footer)
                }
                .padding(16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .task(id: reload) {
            let got = await reads.bodyContext(since: since)
            guard !Task.isCancelled else { return }
            if let got {
                context = .read(got.value)
            } else {
                context = .missing
            }
        }
        .sheet(isPresented: $isExplaining) { BodyMeaningPage() }
        .screenTitle("Body")
    }

    private var picker: some View {
        Picker("How far back", selection: $span) {
            ForEach(BodySpan.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fingerHeight()
        .accessibilityIdentifier("body-span")
    }

    @ViewBuilder private func page(_ snapshot: WellnessSnapshot, today: String) -> some View {
        let model = BodyInsights.build(snapshot, context: read, today: today)
        if model.watches.isEmpty { NoteText(BodyInsights.noWatch) }
        ForEach(model.watches) { watch in
            if model.watches.count > 1 {
                Text(watch.name).font(Words.heading).accessibilityAddTraits(.isHeader)
            }
            switch span {
            case .today:
                GaugeCard(title: "Last night", reading: watch.nightReading, logged: watch.nightLogged, gauges: watch.night)
            case .week:
                GaugeCard(title: "7-day averages", reading: watch.weekReading, logged: nil, gauges: watch.week)
            case .month:
                month(watch)
            }
        }
        if !model.watches.isEmpty, context == .missing, span != .week { NoteText(BodyInsights.contextMissing) }
        if let tile = WellnessModel.weight(snapshot, span: span == .week ? 7 : 30, today: today, unit: unit, timeZone: timeZone) {
            if span != .today {
                WellnessTileView(tile: tile)
            } else if !tile.points.isEmpty {
                LatestWeight(tile: tile)
            }
        }
        if let source = model.source { NoteText(source) }
    }

    private var read: BodyContext? {
        if case .read(let c) = context { return c }
        return nil
    }

    @ViewBuilder private func month(_ watch: BodyWatch) -> some View {
        ForEach(watch.month) { TrendCard(trend: $0) }
        if !watch.standouts.isEmpty {
            CardFrame(title: "Nights that stood out") {
                ForEach(watch.standouts) { night in
                    if night.id != watch.standouts.first?.id { Divider() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(night.title).font(Words.noteStrong)
                        Text(night.text).font(Words.note).monospacedDigit()
                        if !night.logged.isEmpty { Text(night.logged).font(Words.note).foregroundStyle(Theme.textDim) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
                if let more = watch.moreStandouts { NoteText(more) }
            }
        }
        if !watch.beside.isEmpty {
            CardFrame(title: "Beside what you logged") {
                ForEach(watch.beside) { row in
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
}

private struct LatestWeight: View {
    let tile: WellnessTile

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(tile.title).font(Words.plain)
                Spacer()
                Text(tile.value).font(Words.strong).monospacedDigit()
            }
            NoteText(tile.valueNote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
        .accessibilityElement(children: .combine)
    }
}

/// The short reading, then each signal on its range. A tap says why.
private struct GaugeCard: View {
    let title: String
    let reading: String
    let logged: String?
    let gauges: [BodyGauge]

    var body: some View {
        CardFrame(title: title) {
            Text(reading).font(Words.body).fixedSize(horizontal: false, vertical: true)
            if let logged { NoteText(logged) }
            ForEach(gauges) { gauge in
                Divider()
                GaugeRow(gauge: gauge)
            }
        }
    }
}

private struct GaugeRow: View {
    let gauge: BodyGauge
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { isOpen.toggle() } label: { face }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(gauge.spoken)
                .accessibilityValue(isOpen ? "Open" : "Closed")
                .accessibilityHint("Says what your usual range rests on")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { isOpen.toggle() }
            if isOpen {
                ForEach(gauge.why, id: \.self) { NoteText($0) }
            }
        }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(gauge.title).font(Words.plain)
                Spacer()
                Text(gauge.value).font(Words.strong).monospacedDigit()
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(Words.small).foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            if let band = gauge.band { RangeBar(band: band, dot: gauge.dot) }
            Text(gauge.words).font(Words.note).foregroundStyle(Theme.textDim)
            if let swing = gauge.swing { Text(swing).font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit() }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The usual range as a band and the value as a dot on it.
private struct RangeBar: View {
    let band: ClosedRange<Double>
    let dot: Double?

    var body: some View {
        GeometryReader { box in
            let width = box.size.width - 12
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ruleHair).frame(height: 4)
                Capsule().fill(Theme.textDim.opacity(0.35))
                    .frame(width: width * (band.upperBound - band.lowerBound), height: 10)
                    .offset(x: 6 + width * band.lowerBound)
                if let dot {
                    Circle().fill(Theme.text)
                        .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
                        .frame(width: 14, height: 14)
                        .offset(x: width * dot - 1)
                }
            }
            .frame(height: 16)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

private struct TrendCard: View {
    let trend: BodyTrend

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(trend.title).font(Words.strong)
                Spacer()
                Text(trend.value).font(Words.strong).monospacedDigit()
            }
            Text(trend.note).font(Words.small).foregroundStyle(Theme.textDim)
            if !trend.points.isEmpty {
                chart
                HStack {
                    Text("30 days ago")
                    Spacer()
                    Text("today")
                }
                .font(Words.small).foregroundStyle(Theme.textDim)
            }
            Text(trend.words).font(Words.note).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trend.spoken)
    }

    private var chart: some View {
        Chart {
            if let band = trend.band {
                RectangleMark(
                    xStart: .value("Day", trend.days.lowerBound), xEnd: .value("Day", trend.days.upperBound),
                    yStart: .value("Usual", band.lowerBound), yEnd: .value("Usual", band.upperBound)
                )
                .foregroundStyle(Theme.textDim.opacity(0.2))
            }
            ForEach(trend.points) { p in
                PointMark(x: .value("Day", p.day), y: .value(trend.title, p.value))
                    .symbolSize(16)
                    .foregroundStyle(Theme.textDim.opacity(0.7))
            }
            ForEach(trend.line) { p in
                LineMark(x: .value("Day", p.day), y: .value(trend.title, p.value), series: .value("Part", p.part))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(Theme.text)
            }
        }
        .chartXScale(domain: trend.days.lowerBound...trend.days.upperBound)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis(.hidden)
        .chartLegend(.hidden)
        .frame(height: 120)
    }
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
