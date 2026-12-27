// The Trends page (ST-134, TP-15; frames R1 to R3 and the cards of M1 to M3).
// Read-only. Every word, number and stacking position is decided in
// StrengthPresentation. Nothing rests on colour alone: a bar's parts keep one
// order named in its key, estimates are striped, lines differ in weight, and
// every chart has its newest week in words and a week-by-week list.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import SwiftUI

public struct TrainingTrendsScreen: View {
    let reads: any TrainingTrendsReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLifts: () -> Void
    let openBody: () -> Void
    let openSeason: (() -> Void)?
    let openZones: (() -> Void)?

    @State private var page: TrendsPage?
    @State private var leadBanner: String?
    @State private var weeks = 26

    /// `today` is the athlete's local date. `openLifts` and `openBody` go to the
    /// screens that hold every lift's trend and the wellness charts. An app with
    /// no sidebar passes `openSeason` and `openZones` too.
    public init(reads: any TrainingTrendsReads, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int,
                openLifts: @escaping () -> Void, openBody: @escaping () -> Void,
                openSeason: (() -> Void)? = nil, openZones: (() -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openLifts = openLifts
        self.openBody = openBody
        self.openSeason = openSeason
        self.openZones = openZones
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let page {
                    header(page)
                    LazyVGrid(columns: cardColumns(minimum: 420), spacing: 16) {
                        ForEach(page.cards) { card($0) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(16)
        }
        .navigationTitle("Trends")
        .task(id: reload) {
            let lead = await reads.trendsLead()
            guard !Task.isCancelled else { return }
            page = TrendsPage.build(lead?.value)
            leadBanner = lead.flatMap { Freshness.banner(stale: $0.stale, fetchedAt: $0.fetchedAt, timeZone: timeZone) }
        }
    }

    func header(_ page: TrendsPage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(page.label).font(.headline)
                Spacer()
                Picker("Window", selection: $weeks) {
                    Text("26 weeks").tag(26)
                    Text("52 weeks").tag(52)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            if let note = page.note { NoteText(note) }
            if let leadBanner { NoteText("Season: \(leadBanner)") }
            if let openSeason { CardLink("Season and plan", action: openSeason).accessibilityIdentifier("open-season") }
        }
    }

    @ViewBuilder func card(_ card: TrendsCard) -> some View {
        let reads = reads
        let window = TrendWindow.ending(today, weeks: weeks)
        // The window is part of the key, so changing it reads again.
        let key = reload * 100 + weeks
        CardFrame(title: card.title) {
            switch card {
            case .load:
                ReadView(reload: key, timeZone: timeZone, load: { await reads.loadTrend(window) }) { data in
                    if let model = LoadTrendModel.build(data) { LoadCard(model: model) } else { NoteText(LoadTrendModel.empty) }
                }
            case .strength:
                ReadView(reload: key, timeZone: timeZone, load: { await reads.strengthPanel(window) }) { data in
                    StrengthCard(model: StrengthPanelModel.build(data, unit: unit), unit: unit)
                }
                CardLink("Every lift's trend", action: openLifts).accessibilityIdentifier("open-lift-trends")
            case .legs:
                ReadView(reload: key, timeZone: timeZone, load: { await reads.legsTrend(window) }) { LegsCard(model: LegsTrendModel.build($0)) }
            case .intensity:
                ReadView(reload: reload, timeZone: timeZone, load: { await reads.runIntensity(window) }) { data in
                    IntensityCard(model: RunIntensityModel.build(data, timeZone: timeZone))
                }
                if let openZones { CardLink("Your thresholds and zones", action: openZones).accessibilityIdentifier("open-zones") }
            case .feel:
                ReadView(reload: reload, timeZone: timeZone, load: { await reads.feelSignals(window) }) { data in
                    let facts = FeelTrend.facts(data)
                    if facts.isEmpty { NoteText(FeelTrend.empty) } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(facts) { FactView(fact: $0, prominent: false) }
                            NoteText(WellnessModel.footer)
                        }
                    }
                }
                CardLink("Charts and weight, on Body", action: openBody).accessibilityIdentifier("open-body")
            }
        }
    }
}

// MARK: Shared pieces

/// The two modality colours of frames decision 9, with the PWA's token values
/// for each theme, and one ink for everything else.
struct TrendInk {
    let lift: Color
    let run: Color
    init(_ scheme: ColorScheme) {
        lift = scheme == .dark ? Color(red: 0.902, green: 0.690, blue: 0.290) : Color(red: 0.341, green: 0.255, blue: 0.498)
        run = scheme == .dark ? Color(red: 0.435, green: 0.718, blue: 0.769) : Color(red: 0.180, green: 0.431, blue: 0.494)
    }

    /// Stripes: an estimate, or time that could not be placed.
    static let striped = LinearGradient(
        stops: (0..<8).flatMap { i -> [Gradient.Stop] in
            let color = i.isMultiple(of: 2) ? Color.primary.opacity(0.75) : Color.primary.opacity(0.12)
            return [.init(color: color, location: Double(i) / 8), .init(color: color, location: Double(i + 1) / 8)]
        },
        startPoint: .top, endPoint: .bottom
    )
}

/// Cards side by side on a Mac, one under the other on a phone.
func cardColumns(minimum: CGFloat) -> [GridItem] {
    #if os(macOS)
    [GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .top)]
    #else
    [GridItem(.flexible(), alignment: .top)]
    #endif
}

/// The way from a card to the screen behind it. On a phone, a full 44 points.
struct CardLink: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
    var body: some View {
        #if os(macOS)
        Button(title, action: action)
        #else
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        #endif
    }
}

extension View {
    /// A finger's height for a small control, on a phone.
    @ViewBuilder func fingerHeight() -> some View {
        #if os(macOS)
        self
        #else
        multilineTextAlignment(.leading).frame(minHeight: 44)
        #endif
    }
}

struct CardFrame<Content: View>: View {
    @Environment(\.screenColors) private var colors
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(colors.map { AnyShapeStyle($0.card) } ?? AnyShapeStyle(.background.secondary), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct NoteText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The picked week in words, else the newest.
struct Readout: View {
    let picked: WeekText?
    let headline: String
    var body: some View {
        Text(picked.map { "\($0.title): \($0.text)" } ?? headline)
            .font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }
}

/// The chart as text, for anyone the drawing does not serve.
struct TextList: View {
    let label: String
    let rows: [WeekText]
    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.subheadline.weight(.semibold))
                        Text(row.text).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 4)
        } label: {
            Text(label).fingerHeight()
        }
        .font(.subheadline)
    }
}

struct KeyItem<Swatch: View>: View {
    let label: String
    @ViewBuilder let swatch: Swatch
    var body: some View {
        HStack(spacing: 5) {
            swatch.frame(width: 16, height: 10)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// Months along the bottom, on the athlete's calendar.
    func weekAxis(_ axis: WeekAxis) -> some View {
        chartXScale(domain: Double(axis.domain.lowerBound)...Double(axis.domain.upperBound))
            .chartXAxis {
                AxisMarks(values: axis.ticks.map { Double($0.day) }) { value in
                    AxisGridLine()
                    AxisValueLabel(anchor: .topLeading) {
                        if let day = value.as(Double.self), let tick = axis.ticks.first(where: { Double($0.day) == day }) {
                            Text(tick.label).font(.subheadline)
                        }
                    }
                }
            }
    }

    /// One element that says what the chart shows; its marks stay out of the way.
    func chartSpoken(_ text: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

/// A bar's edges inside its week, in days.
func barStart(_ monday: Int) -> Double { Double(monday) + 0.8 }
func barEnd(_ monday: Int) -> Double { Double(monday) + 6.2 }

// MARK: Load

struct LoadCard: View {
    let model: LoadTrendModel
    @Environment(\.colorScheme) private var scheme
    @State private var day: Double?

    var picked: WeekText? {
        day.flatMap { model.axis.monday(of: Int($0.rounded(.down))) }.flatMap { m in model.weeks.first { $0.monday == m } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Readout(picked: picked, headline: model.headline)
            Chart {
                gapMarks
                bandMarks
                barMarks
                lineMarks
                if let picked {
                    RuleMark(x: .value("Week", Double(picked.monday) + 3.5)).foregroundStyle(.secondary)
                }
            }
            .weekAxis(model.axis)
            .chartYAxisLabel("AU per week")
            .chartXSelection(value: $day)
            .frame(height: 240)
            .chartSpoken(model.spoken)
            key
            ForEach(model.notes, id: \.self) { NoteText($0) }
            NoteText(LoadTrendModel.explainer)
            TextList(label: "Week by week", rows: model.weeks)
        }
    }

    @ChartContentBuilder var gapMarks: some ChartContent {
        ForEach(model.gaps) { gap in
            RectangleMark(xStart: .value("From", Double(gap.from)), xEnd: .value("To", Double(gap.to + 1)))
                .foregroundStyle(Color.secondary.opacity(0.15))
                .annotation(position: .overlay, alignment: .top) { Text(gap.label).font(.subheadline) }
        }
    }

    @ChartContentBuilder var bandMarks: some ChartContent {
        ForEach(model.bands) { band in
            RectangleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)),
                          yStart: .value("Usual low", band.low), yEnd: .value("Usual high", band.high))
                .foregroundStyle(Color.secondary.opacity(0.25))
            if let median = band.median {
                RuleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)), y: .value("Usual middle", median))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
    }

    @ChartContentBuilder var barMarks: some ChartContent {
        ForEach(model.segments) { s in
            RectangleMark(xStart: .value("From", barStart(s.monday)), xEnd: .value("To", barEnd(s.monday)),
                          yStart: .value("AU", s.low), yEnd: .value("AU", s.high))
                .foregroundStyle(style(s.part))
        }
        ForEach(model.floors, id: \.self) { MarkText(monday: $0, y: top($0), text: "+") }
        ForEach(model.unknown, id: \.self) { MarkText(monday: $0, y: 0, text: "?") }
    }

    @ChartContentBuilder var lineMarks: some ChartContent {
        ForEach(model.lines) { p in
            LineMark(x: .value("Day", Double(p.day) + 0.5), y: .value("AU per week", p.value),
                     series: .value("Line", "\(p.line.rawValue)-\(p.stretch)"))
                .foregroundStyle(.primary)
                .lineStyle(StrokeStyle(lineWidth: p.line == .sixWeek ? 2.5 : 1, dash: p.solid ? [] : [4, 3]))
        }
    }

    func top(_ monday: Int) -> Double { model.segments.filter { $0.monday == monday }.map(\.high).max() ?? 0 }

    func style(_ part: LoadTrendModel.Part) -> AnyShapeStyle {
        let ink = TrendInk(scheme)
        return switch part {
        case .lift: AnyShapeStyle(ink.lift)
        case .run: AnyShapeStyle(ink.run)
        case .other: AnyShapeStyle(Color.gray)
        case .estimate: AnyShapeStyle(TrendInk.striped)
        }
    }

    var key: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(model.parts) { part in KeyItem(label: part.label) { Rectangle().fill(style(part)) } }
            KeyItem(label: "Your usual range") { Rectangle().fill(Color.secondary.opacity(0.25)) }
            KeyItem(label: "6-week load") { Rectangle().fill(.primary).frame(height: 2.5) }
            KeyItem(label: "7-day load") { Rectangle().fill(.primary).frame(height: 1) }
            if !model.floors.isEmpty { KeyItem(label: "Leaves a session out") { Text("+") } }
            if !model.unknown.isEmpty { KeyItem(label: "Load unknown") { Text("?") } }
            if model.parts.count > 1 { Text("Stacked in this order, from the bottom").font(.subheadline).foregroundStyle(.secondary) }
        }
    }
}

/// A character over a week: "?" for unknown, "+" for a floor.
struct MarkText: ChartContent {
    let monday: Int
    let y: Double
    let text: String
    var body: some ChartContent {
        PointMark(x: .value("Week", Double(monday) + 3.5), y: .value("Value", y))
            .symbolSize(0)
            .annotation(position: .top, spacing: 0) { Text(text).font(.subheadline.weight(.semibold)) }
    }
}

// MARK: Legs

struct LegsCard: View {
    let model: LegsTrendModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let none = model.noRuns { NoteText(none) }
            ForEach(model.running) { WeeklyChartView(chart: $0, ink: TrendInk(scheme).run, height: 110) }
            Text("Lower-body hard sets").font(.headline)
            if let none = model.noSets { NoteText(none) } else { NoteText(LegsTrendModel.setsNote) }
            ForEach(model.sets) { WeeklyChartView(chart: $0, ink: TrendInk(scheme).lift, height: 64) }
        }
    }
}

struct WeeklyChartView: View {
    let chart: WeeklyChart
    let ink: Color
    let height: CGFloat
    @State private var day: Double?

    var picked: WeekText? {
        day.flatMap { chart.axis.monday(of: Int($0.rounded(.down))) }.flatMap { m in chart.weeks.first { $0.monday == m } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chart.title).font(.subheadline.weight(.semibold))
            Readout(picked: picked, headline: chart.headline)
            Chart { marks }
                .weekAxis(chart.axis)
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                .chartXSelection(value: $day)
                .frame(height: height)
                .chartSpoken(chart.spoken)
            if let caption = chart.caption { NoteText(caption) }
            if !chart.bands.isEmpty { NoteText("The shaded range is your usual week.") }
            if chart.bars.contains(where: \.floor) { NoteText("+ marks a week whose total leaves a run out.") }
            if !chart.unknown.isEmpty { NoteText("? marks a week with runs but no value. It is not zero.") }
            TextList(label: "Week by week", rows: chart.weeks)
        }
    }

    @ChartContentBuilder var marks: some ChartContent {
        ForEach(chart.bands) { band in
            RectangleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)),
                          yStart: .value("Usual low", band.low), yEnd: .value("Usual high", band.high))
                .foregroundStyle(Color.secondary.opacity(0.25))
        }
        ForEach(chart.bars) { bar in
            RectangleMark(xStart: .value("From", barStart(bar.monday)), xEnd: .value("To", barEnd(bar.monday)),
                          yStart: .value(chart.title, 0), yEnd: .value(chart.title, bar.value))
                .foregroundStyle(ink)
        }
        ForEach(chart.bars.filter(\.floor)) { MarkText(monday: $0.monday, y: $0.value, text: "+") }
        ForEach(chart.marks) { m in
            RuleMark(xStart: .value("From", Double(m.monday)), xEnd: .value("To", Double(m.monday + 7)), y: .value("Cap", m.value))
                .foregroundStyle(.primary)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        }
        ForEach(chart.unknown, id: \.self) { MarkText(monday: $0, y: 0, text: "?") }
        if let rule = chart.rule {
            RuleMark(y: .value("Minimum dose", rule)).foregroundStyle(.primary).lineStyle(StrokeStyle(lineWidth: 1))
        }
    }
}

// MARK: Strength

struct StrengthCard: View {
    let model: StrengthPanelModel
    let unit: LoadUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.lifts.isEmpty { NoteText(StrengthPanelModel.empty) }
            ForEach(model.lifts) { PanelLiftView(lift: $0, axis: model.axis, unit: unit) }
            if model.lifts.contains(where: { !$0.weeks.isEmpty }) { NoteText(StrengthPanelModel.bandNote) }
            if !model.benchmarks.isEmpty {
                Text("Benchmarks, last 12 weeks").font(.headline)
                ForEach(model.benchmarks) { b in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        NoteText(b.title)
                        SeriesView(series: b, axis: model.benchmarkAxis)
                    }
                }
            }
        }
    }
}

struct PanelLiftView: View {
    let lift: PanelLift
    let axis: WeekAxis
    let unit: LoadUnit
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(lift.name).font(.headline).lineLimit(1)
                if lift.pinned { Text("Pinned").font(.subheadline).foregroundStyle(.secondary) }
            }
            if let series = lift.series {
                NoteText(series.title)
                SeriesView(series: series, axis: axis)
            } else {
                Text(lift.headline).font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                if let detail = lift.detail { NoteText(detail) }
                if !lift.weeks.isEmpty {
                    Chart { marks }
                        .weekAxis(axis)
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                        .chartYAxisLabel("e1RM, \(unit.rawValue)")
                        .frame(height: 120)
                        .chartSpoken(lift.spoken)
                    NoteText(lift.weeks.contains(where: \.repPr) ? "Dots are each week's best; a star had a rep PR. The line is the middle of three weeks." : "Dots are each week's best. The line is the middle of three weeks.")
                    TextList(label: "Week by week", rows: lift.texts)
                }
            }
        }
    }

    @ChartContentBuilder var marks: some ChartContent {
        ForEach(lift.weeks) { w in
            if let low = w.low, let high = w.high {
                RectangleMark(xStart: .value("From", Double(w.monday)), xEnd: .value("To", Double(w.monday + 7)),
                              yStart: .value("Band low", low), yEnd: .value("Band high", high))
                    .foregroundStyle(Color.secondary.opacity(0.25))
            }
        }
        ForEach(lift.weeks) { w in
            if let median = w.median {
                LineMark(x: .value("Week", Double(w.monday) + 3.5), y: .value("Middle of three weeks", median),
                         series: .value("Stretch", w.stretch))
                    .foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
        }
        ForEach(lift.weeks) { w in
            PointMark(x: .value("Week", Double(w.monday) + 3.5), y: .value("Best e1RM", w.best))
                .symbol(w.repPr ? BasicChartSymbolShape.asterisk : BasicChartSymbolShape.circle)
                .symbolSize(w.repPr ? 60 : 24)
                .foregroundStyle(TrendInk(scheme).lift)
        }
    }
}

/// Sessions at one load: points only, because nothing is known between them.
struct SeriesView: View {
    let series: BenchmarkSeries
    let axis: WeekAxis
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(series.headline).font(.callout).monospacedDigit()
            Chart(series.points) { p in
                PointMark(x: .value("Day", Double(p.day) + 0.5), y: .value(series.title, p.value))
                    .symbolSize(24)
                    .foregroundStyle(TrendInk(scheme).lift)
            }
            .weekAxis(axis)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
            .frame(height: 80)
            .chartSpoken("\(series.name). \(series.title). \(series.headline)")
            TextList(label: "Session by session", rows: series.texts)
        }
    }
}

// MARK: Running intensity

struct IntensityCard: View {
    let model: RunIntensityModel
    @Environment(\.colorScheme) private var scheme
    @State private var at: Double?
    @State private var duration = 600

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoteText(RunIntensityModel.span)
            Text("Minutes in each run").font(.headline)
            if model.runs.isEmpty { NoteText(RunIntensityModel.noRuns) } else { domains }
            Text("Best efforts").font(.headline).padding(.top, 6)
            if model.durations.isEmpty { NoteText(RunIntensityModel.noEfforts) } else { efforts }
            Text("Your thresholds").font(.headline).padding(.top, 6)
            ForEach(model.anchors) { FactView(fact: $0, prominent: false) }
            if let note = model.anchorNote { NoteText(note) }
        }
    }

    @ViewBuilder var domains: some View {
        let picked = at.flatMap { x in model.runs.first { $0.index == Int(x.rounded(.down)) } }
        Text((picked ?? model.runs.last).map { "\($0.title): \($0.text)" } ?? model.headline)
            .font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        Chart(model.segments) { s in
            RectangleMark(xStart: .value("Run", Double(s.index) + 0.1), xEnd: .value("Run", Double(s.index) + 0.9),
                          yStart: .value("Minutes", s.low), yEnd: .value("Minutes", s.high))
                .foregroundStyle(style(s.domain))
        }
        .chartXScale(domain: 0...Double(model.runs.count))
        .chartXAxis(.hidden)
        .chartXSelection(value: $at)
        .chartYAxisLabel("Minutes")
        .frame(height: 140)
        .chartSpoken("Minutes by intensity in each run, oldest first. Newest: \(model.headline)")
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(model.domains) { d in KeyItem(label: d.label) { Rectangle().fill(style(d)) } }
            Text("One bar per run, oldest first; stacked in this order, from the bottom").font(.subheadline).foregroundStyle(.secondary)
        }
        ForEach(model.notes, id: \.self) { NoteText($0) }
        TextList(label: "Run by run", rows: model.runs.reversed().map { WeekText(monday: $0.index, title: $0.title, text: $0.text) })
    }

    @ViewBuilder var efforts: some View {
        let shown = model.durations.first { $0.id == duration } ?? model.durations[model.durations.count - 1]
        Picker("Over", selection: Binding(get: { shown.id }, set: { duration = $0 })) {
            ForEach(model.durations) { Text($0.label).tag($0.id) }
        }
        .pickerStyle(.segmented)
        Text(shown.headline).font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        Chart(shown.efforts) { e in
            PointMark(x: .value("Day", Double(e.day) + 0.5), y: .value("Pace", e.pace))
                .symbolSize(28)
                .foregroundStyle(TrendInk(scheme).run)
        }
        .weekAxis(model.axis)
        // Faster is higher.
        .chartYScale(domain: .automatic(includesZero: false, reversed: true))
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let s = value.as(Double.self), s > 0 { Text(EnduranceText.pace(1000 / s) ?? "").font(.subheadline) }
                }
            }
        }
        .frame(height: 120)
        .chartSpoken("Best \(shown.label) pace in each run. \(shown.headline)")
        NoteText(RunIntensityModel.effortsNote)
        TextList(label: "Run by run", rows: shown.efforts.enumerated().reversed().map { WeekText(monday: $0.offset, title: $0.element.title, text: $0.element.text) })
    }

    /// One hue, darker with intensity; stripes for what could not be placed.
    func style(_ d: RunIntensityModel.Domain) -> AnyShapeStyle {
        let run = TrendInk(scheme).run
        return switch d {
        case .moderate: AnyShapeStyle(run.opacity(0.4))
        case .heavy: AnyShapeStyle(run.opacity(0.7))
        case .severe: AnyShapeStyle(run)
        case .unplaced: AnyShapeStyle(TrendInk.striped)
        }
    }
}
#endif
