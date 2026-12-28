// The Trends page (ST-134, TP-15; decision 2026-12-28) and the two pages
// behind it, training load and running. Read-only. Every word, number and
// stacking position is decided in StrengthPresentation. Nothing rests on
// colour alone: a bar's parts keep one order named in its key, estimates are
// striped, lines differ in weight, and every detail chart has its newest week
// in words and a week-by-week list.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct TrainingTrendsScreen: View {
    let reads: any TrainingTrendsReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLift: ((String, String) -> Void)?
    let openStrength: () -> Void
    let openLoad: () -> Void
    let openRunning: () -> Void
    let openBody: () -> Void
    let openSeason: (() -> Void)?
    let openReview: (() -> Void)?
    let openYear: (() -> Void)?
    let openBothSides: (() -> Void)?

    enum Noticed {
        case loading
        case failed
        case loaded(NoticingModel?, String?)
    }

    @State private var page: TrendsPage?
    @State private var leadBanner: String?
    @State private var noticed = Noticed.loading
    @State private var notices = NoticePlace()
    @State private var settled: Set<TrendsBlock> = []
    @State private var hasWaited = false
    @AppStorage(RunRange.key) private var runRange = RunRange.week

    /// `today` is the athlete's local date. `openLift` gets an exercise's id
    /// and name; without it a lift is not a button. An app with no sidebar
    /// passes `openSeason` too, and one with the page of a week `openReview`.
    public init(reads: any TrainingTrendsReads, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int,
                openLift: ((String, String) -> Void)? = nil, openStrength: @escaping () -> Void, openLoad: @escaping () -> Void,
                openRunning: @escaping () -> Void, openBody: @escaping () -> Void, openSeason: (() -> Void)? = nil,
                openReview: (() -> Void)? = nil, openYear: (() -> Void)? = nil, openBothSides: (() -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openLift = openLift
        self.openStrength = openStrength
        self.openLoad = openLoad
        self.openRunning = openRunning
        self.openBody = openBody
        self.openSeason = openSeason
        self.openReview = openReview
        self.openYear = openYear
        self.openBothSides = openBothSides
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let page {
                    if let openYear { YearLink(open: openYear) }
                    LazyVGrid(columns: cardColumns(minimum: 420), spacing: 16) {
                        ForEach(page.shown(notices)) { block($0) }
                    }
                    footer(page)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            // Read out of sight first, so that nothing moves once it is seen.
            .opacity(isShown ? 1 : 0)
            .accessibilityHidden(!isShown)
        }
        .overlay { if !isShown { ProgressView() } }
        .screenTitle("Trends")
        .task {
            try? await Task.sleep(for: .seconds(TrendsPage.patience))
            hasWaited = true
        }
        .task(id: reload) {
            let reads = reads
            // The blocks are only asked for once their order is known.
            if page == nil, let saved = await SavedCopy.ofToday(timeZone, { await reads.trendsLead() }), !Task.isCancelled {
                page = TrendsPage.build(saved.value)
            }
            let lead = await reads.trendsLead()
            guard !Task.isCancelled else { return }
            page = TrendsPage.build(lead?.value)
            leadBanner = lead.flatMap { TrendsText.age($0.stale, $0.fetchedAt, timeZone) }
        }
        // Read here, not in its block: with nothing to say there is no block.
        .task(id: reload) {
            notices.opened()
            let reads = reads, window = TrendWindow.ending(today, weeks: 8)
            if case .loading = noticed, let saved = await SavedCopy.ofToday(timeZone, { await reads.noticing(window) }), !Task.isCancelled {
                hear(saved)
            }
            let answer = await reads.noticing(window)
            guard !Task.isCancelled else { return }
            hear(answer)
        }
    }

    private func hear(_ answer: Cached<NoticingData>?) {
        let wasShown = isShown
        let heard = answer.map {
            Noticed.loaded(NoticingModel.build($0.value, timeZone: timeZone), TrendsText.age($0.stale, $0.fetchedAt, timeZone))
        } ?? .failed
        notices.heard(Self.has(heard), isPageShown: wasShown)
        noticed = heard
    }

    var isShown: Bool {
        page?.isReady(hasNoticed: hasNoticed, settled: settled, hasWaited: hasWaited) ?? false
    }

    var hasNoticed: Bool {
        if case .loading = noticed { return false }
        return true
    }

    static func has(_ noticed: Noticed) -> Bool {
        switch noticed {
        case .loading, .loaded(nil, _): false
        case .failed, .loaded: true
        }
    }

    @ViewBuilder func block(_ block: TrendsBlock) -> some View {
        switch block {
        case .noticing: noticing
        case .lifts: lifts
        case .muscles: muscles
        case .week: week
        case .running: running
        case .body: bodySignals
        }
    }

    @ViewBuilder var noticing: some View {
        switch noticed {
        case .loading, .loaded(nil, _): EmptyView()
        case .failed: CardFrame(title: TrendsBlock.noticing.title) { NoteText(TrendsText.failed) }
        case .loaded(let model?, let age): NoticingCard(model: model, age: age, openLift: openLift)
        }
    }

    /// The room a block's read keeps: a closed one needs only its line's.
    func holds(_ whole: CGFloat, _ isOpen: Bool) -> CGFloat { !isOpen ? 22 : isShown ? whole : 80 }

    var lifts: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: 26)
        return FoldCard(title: TrendsBlock.lifts.title, fold: .trends(.lifts)) { isOpen in
            BlockRead(reload: reload, timeZone: timeZone, holds: holds(320, isOpen), settled: { settled.insert(.lifts) },
                      load: { await reads.strengthPanel(window) }) { data in
                let model = StrengthPanelModel.build(data, unit: unit)
                if isOpen { LiftsBlock(model: model, weeks: data.window.weeks, openLift: openLift) } else { FoldLine(model.line) }
            }
            if isOpen {
                Divider()
                CardLink("More about strength", action: openStrength).accessibilityIdentifier("open-strength")
            }
        }
    }

    var muscles: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: MuscleSetsModel.weeks)
        return FoldCard(title: TrendsBlock.muscles.title, fold: .trends(.muscles)) { isOpen in
            BlockRead(reload: reload, timeZone: timeZone, holds: holds(330, isOpen), settled: { settled.insert(.muscles) },
                      load: { await reads.muscleSets(window) }) { data in
                if let model = MuscleSetsModel.build(data) {
                    if isOpen { MusclesBlock(model: model) } else { FoldLine(model.sentence) }
                } else {
                    NoteText(MuscleSetsModel.empty)
                }
            }
        }
    }

    var week: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: WeekSizeModel.span)
        return FoldCard(title: TrendsBlock.week.title, fold: .trends(.week)) { isOpen in
            BlockRead(reload: reload, timeZone: timeZone, holds: holds(230, isOpen), settled: { settled.insert(.week) },
                      load: { await reads.loadTrend(window) }) { data in
                if let model = WeekSizeModel.build(data) {
                    if isOpen { WeekSizeBlock(model: model) } else { FoldLine(model.sentence) }
                } else {
                    NoteText(WeekSizeModel.empty)
                }
            }
            if isOpen {
                BlockRead(reload: reload, timeZone: timeZone, holds: 22, load: { await reads.lifting(window) }) { data in
                    Text(LiftedText.lastWeek(data, unit: unit)).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                if let openReview {
                    Divider()
                    CardLink("Your week in review", action: openReview).accessibilityIdentifier("open-week-review")
                }
                Divider()
                CardLink("More about training load", action: openLoad).accessibilityIdentifier("open-load")
                if let openBothSides {
                    Divider()
                    CardLink(BothSides.title, action: openBothSides).accessibilityIdentifier("open-both-sides")
                }
            }
        }
    }

    var running: some View {
        FoldCard(title: TrendsBlock.running.title, fold: .trends(.running)) { isOpen in
            RunTotalsView(reads: reads, range: $runRange, timeZone: timeZone, today: today, reload: reload, isOpen: isOpen,
                          holds: holds(360, isOpen), settled: { settled.insert(.running) })
            if isOpen {
                Divider()
                CardLink("More about running", action: openRunning).accessibilityIdentifier("open-running")
            }
        }
    }

    var bodySignals: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: 4)
        return FoldCard(title: TrendsBlock.body.title, fold: .trends(.body)) { isOpen in
            BlockRead(reload: reload, timeZone: timeZone, holds: holds(320, isOpen), settled: { settled.insert(.body) },
                      load: { await reads.body(window) }) { data in
                if let model = BodyModel.build(data, unit: unit, timeZone: timeZone) {
                    if isOpen { BodyBlock(model: model) } else { FoldLine(model.line) }
                } else {
                    NoteText(BodyModel.empty)
                }
            }
            if isOpen {
                Divider()
                CardLink("Body in detail", action: openBody).accessibilityIdentifier("open-body")
            }
        }
    }

    @ViewBuilder func footer(_ page: TrendsPage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let openSeason { CardLink("Season and plan", action: openSeason).accessibilityIdentifier("open-season") }
            NoteText([page.label + ".", page.note, leadBanner].compactMap { $0 }.joined(separator: " "))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
    }
}

// MARK: The pages behind

/// How far back a detail page looks.
struct WindowPicker: View {
    @Binding var weeks: Int
    var body: some View {
        Picker("How far back", selection: $weeks) {
            Text("26 weeks").tag(26)
            Text("52 weeks").tag(52)
        }
        .pickerStyle(.segmented)
    }
}

/// "More about training load": the week's load against the usual, the two
/// smoothed lines, and what the number is.
public struct TrainingLoadScreen: View {
    let reads: any TrainingTrendsReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    @State private var weeks = 26

    public init(reads: any TrainingTrendsReads, timeZone: TimeZone, today: String, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: weeks)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowPicker(weeks: $weeks)
                CardFrame(title: "How much you trained") {
                    // The window is part of the key, so changing it reads again.
                    BlockRead(reload: reload * 100 + weeks, timeZone: timeZone, load: { await reads.loadTrend(window) }) { data in
                        if let model = LoadTrendModel.build(data) { LoadCard(model: model) } else { NoteText(LoadTrendModel.empty) }
                    }
                }
            }
            .padding(16)
        }
        .screenTitle("Training load")
    }
}

/// "More about running": distance, climbing, how hard each run was, and the
/// thresholds.
public struct RunningTrendsScreen: View {
    let reads: any TrainingTrendsReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    let openZones: (() -> Void)?
    @State private var weeks = 26

    public init(reads: any TrainingTrendsReads, timeZone: TimeZone, today: String, reload: Int, openZones: (() -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.openZones = openZones
    }

    public var body: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: weeks)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowPicker(weeks: $weeks)
                CardFrame(title: "How far and how hilly") {
                    BlockRead(reload: reload * 100 + weeks, timeZone: timeZone, load: { await reads.legsTrend(window) }) { LegsCard(model: LegsTrendModel.build($0)) }
                }
                CardFrame(title: "How hard the runs were") {
                    BlockRead(reload: reload, timeZone: timeZone, load: { await reads.runIntensity(window) }) { data in
                        IntensityCard(model: RunIntensityModel.build(data, timeZone: timeZone))
                    }
                    if let openZones {
                        Divider()
                        CardLink("Your thresholds and zones", action: openZones).accessibilityIdentifier("open-zones")
                    }
                }
            }
            .padding(16)
        }
        .screenTitle("Running")
    }
}

// MARK: Shared pieces

/// The two modality colours of frames decision 9, and one ink for everything else.
enum TrendInk {
    static let lift = Theme.accent
    static let run = Theme.info
    static let other = Theme.controlOutline

    /// Stripes: an estimate, or time that could not be placed.
    static let striped = LinearGradient(
        stops: (0..<8).flatMap { i -> [Gradient.Stop] in
            let color = i.isMultiple(of: 2) ? Theme.text.opacity(0.75) : Theme.text.opacity(0.12)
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
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "chevron.right").font(Words.small).accessibilityHidden(true)
            }
        }
        .buttonStyle(LinkButtonStyle())
        #else
        Button(action: action) {
            HStack {
                Text(title).font(Words.plainStrong).foregroundStyle(Theme.accent).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        #endif
    }
}

extension View {
    /// The one card of the app.
    func screenCard() -> some View { cardStyle() }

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
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Words.heading).accessibilityAddTraits(.isHeader)
            content
        }
        // The app's own ink. The system's black beside it makes a card look like another app's.
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .screenCard()
    }
}

struct NoteText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Words.note).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
    }
}

/// The picked week in words, else the newest.
struct Readout: View {
    let picked: WeekText?
    let headline: String
    /// All there are to pick, so their place is kept.
    let weeks: [WeekText]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(WeekText.longest(weeks, or: headline), id: \.self) { Text($0).hidden() }
            Text(picked?.line ?? headline)
        }
        .font(Words.plain).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The chart as text, for anyone the drawing does not serve.
struct TextList: View {
    let label: String
    /// "week" or "run": what a row is.
    let one: String
    /// The chart it is under, whose choice of open or closed it keeps.
    let chart: String
    let rows: [WeekText]
    var body: some View {
        FoldSection(label, line: Folds.span(rows, one), fold: .list(chart)) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(Words.noteStrong)
                        Text(row.text).font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct KeyItem<Swatch: View>: View {
    let label: String
    @ViewBuilder let swatch: Swatch
    var body: some View {
        HStack(spacing: 5) {
            swatch.frame(width: 16, height: 10)
            Text(label).font(Words.note).foregroundStyle(Theme.textDim)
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
                            Text(tick.label).font(Words.note)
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
    @State private var day: Double?

    var picked: WeekText? { day.flatMap { model.axis.picked($0, from: model.weeks) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Readout(picked: picked, headline: model.headline, weeks: model.weeks)
            Chart {
                gapMarks
                bandMarks
                barMarks
                lineMarks
                if let picked {
                    RuleMark(x: .value("Week", Double(picked.monday) + 3.5)).foregroundStyle(Theme.textDim)
                }
            }
            .weekAxis(model.axis)
            .chartYAxisLabel("Training load per week")
            .chartXSelection(value: $day)
            .frame(height: 240)
            .chartSpoken(model.spoken)
            key
            ForEach(model.notes, id: \.self) { NoteText($0) }
            NoteText(LoadTrendModel.explainer)
            FoldSection("What the number is", line: LoadTrendModel.formulaInShort, fold: .loadFormula) { NoteText(LoadTrendModel.formula) }
            TextList(label: "Week by week", one: "week", chart: "load", rows: model.weeks)
        }
    }

    @ChartContentBuilder var gapMarks: some ChartContent {
        ForEach(model.gaps) { gap in
            RectangleMark(xStart: .value("From", Double(gap.from)), xEnd: .value("To", Double(gap.to + 1)))
                .foregroundStyle(Theme.textDim.opacity(0.15))
                .annotation(position: .overlay, alignment: .top) { Text(gap.label).font(Words.note) }
        }
    }

    @ChartContentBuilder var bandMarks: some ChartContent {
        ForEach(model.bands) { band in
            RectangleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)),
                          yStart: .value("Usual low", band.low), yEnd: .value("Usual high", band.high))
                .foregroundStyle(Theme.textDim.opacity(0.25))
            if let median = band.median {
                RuleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)), y: .value("Usual middle", median))
                    .foregroundStyle(Theme.textDim)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
    }

    @ChartContentBuilder var barMarks: some ChartContent {
        ForEach(model.segments) { s in
            RectangleMark(xStart: .value("From", barStart(s.monday)), xEnd: .value("To", barEnd(s.monday)),
                          yStart: .value("Load", s.low), yEnd: .value("Load", s.high))
                .foregroundStyle(style(s.part))
        }
        ForEach(model.floors, id: \.self) { MarkText(monday: $0, y: top($0), text: "+") }
        ForEach(model.unknown, id: \.self) { MarkText(monday: $0, y: 0, text: "?") }
    }

    @ChartContentBuilder var lineMarks: some ChartContent {
        ForEach(model.lines) { p in
            LineMark(x: .value("Day", Double(p.day) + 0.5), y: .value("Training load per week", p.value),
                     series: .value("Line", "\(p.line.rawValue)-\(p.stretch)"))
                .foregroundStyle(Theme.text)
                .lineStyle(StrokeStyle(lineWidth: p.line == .sixWeek ? 2.5 : 1, dash: p.solid ? [] : [4, 3]))
        }
    }

    func top(_ monday: Int) -> Double { model.segments.filter { $0.monday == monday }.map(\.high).max() ?? 0 }

    func style(_ part: LoadTrendModel.Part) -> AnyShapeStyle {
        let ink = TrendInk.self
        return switch part {
        case .lift: AnyShapeStyle(ink.lift)
        case .run: AnyShapeStyle(ink.run)
        case .other: AnyShapeStyle(ink.other)
        case .estimate: AnyShapeStyle(TrendInk.striped)
        }
    }

    var key: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(model.parts) { part in KeyItem(label: part.label) { Rectangle().fill(style(part)) } }
            KeyItem(label: "Your usual range") { Rectangle().fill(Theme.textDim.opacity(0.25)) }
            KeyItem(label: "6-week load") { Rectangle().fill(Theme.text).frame(height: 2.5) }
            KeyItem(label: "7-day load") { Rectangle().fill(Theme.text).frame(height: 1) }
            if !model.floors.isEmpty { KeyItem(label: "Leaves a session out") { Text("+") } }
            if !model.unknown.isEmpty { KeyItem(label: "Load unknown") { Text("?") } }
            if model.parts.count > 1 { Text("Stacked in this order, from the bottom").font(Words.note).foregroundStyle(Theme.textDim) }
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
            .annotation(position: .top, spacing: 0) { Text(text).font(Words.noteStrong) }
    }
}

// MARK: Running

struct LegsCard: View {
    let model: LegsTrendModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let none = model.noRuns { NoteText(none) }
            ForEach(model.running) { WeeklyChartView(chart: $0, ink: TrendInk.run, height: 110) }
        }
    }
}

struct WeeklyChartView: View {
    let chart: WeeklyChart
    let ink: Color
    let height: CGFloat
    @State private var day: Double?

    var picked: WeekText? { day.flatMap { chart.axis.picked($0, from: chart.weeks) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chart.title).font(Words.noteStrong)
            Readout(picked: picked, headline: chart.headline, weeks: chart.weeks)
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
            TextList(label: "Week by week", one: "week", chart: chart.id, rows: chart.weeks)
        }
    }

    @ChartContentBuilder var marks: some ChartContent {
        ForEach(chart.bands) { band in
            RectangleMark(xStart: .value("From", Double(band.monday)), xEnd: .value("To", Double(band.monday + 7)),
                          yStart: .value("Usual low", band.low), yEnd: .value("Usual high", band.high))
                .foregroundStyle(Theme.textDim.opacity(0.25))
        }
        ForEach(chart.bars) { bar in
            RectangleMark(xStart: .value("From", barStart(bar.monday)), xEnd: .value("To", barEnd(bar.monday)),
                          yStart: .value(chart.title, 0), yEnd: .value(chart.title, bar.value))
                .foregroundStyle(ink)
        }
        ForEach(chart.bars.filter(\.floor)) { MarkText(monday: $0.monday, y: $0.value, text: "+") }
        ForEach(chart.marks) { m in
            RuleMark(xStart: .value("From", Double(m.monday)), xEnd: .value("To", Double(m.monday + 7)), y: .value("Cap", m.value))
                .foregroundStyle(Theme.text)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        }
        ForEach(chart.unknown, id: \.self) { MarkText(monday: $0, y: 0, text: "?") }
    }
}

// MARK: Running intensity

struct IntensityCard: View {
    let model: RunIntensityModel
    @State private var at: Double?
    @State private var duration = 600

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoteText(RunIntensityModel.span)
            Text("Minutes in each run").font(Words.strong)
            if model.runs.isEmpty { NoteText(RunIntensityModel.noRuns) } else { domains }
            Text("Best efforts").font(Words.strong).padding(.top, 6)
            if model.durations.isEmpty { NoteText(RunIntensityModel.noEfforts) } else { efforts }
            Text("Your thresholds").font(Words.strong).padding(.top, 6)
            ForEach(model.anchors) { FactView(fact: $0, prominent: false) }
            if let note = model.anchorNote { NoteText(note) }
        }
    }

    @ViewBuilder var domains: some View {
        let picked = at.flatMap { x in model.runs.first { $0.index == Int(x.rounded(.down)) } }
        Text((picked ?? model.runs.last).map { "\($0.title): \($0.text)" } ?? model.headline)
            .font(Words.plain).monospacedDigit().fixedSize(horizontal: false, vertical: true)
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
            Text("One bar per run, oldest first; stacked in this order, from the bottom").font(Words.note).foregroundStyle(Theme.textDim)
        }
        ForEach(model.notes, id: \.self) { NoteText($0) }
        TextList(label: "Run by run", one: "run", chart: "intensity", rows: model.runs.reversed().map { WeekText(monday: $0.index, title: $0.title, text: $0.text) })
    }

    @ViewBuilder var efforts: some View {
        let shown = model.durations.first { $0.id == duration } ?? model.durations[model.durations.count - 1]
        Picker("Over", selection: Binding(get: { shown.id }, set: { duration = $0 })) {
            ForEach(model.durations) { Text($0.label).tag($0.id) }
        }
        .pickerStyle(.segmented)
        Text(shown.headline).font(Words.plain).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        Chart(shown.efforts) { e in
            PointMark(x: .value("Day", Double(e.day) + 0.5), y: .value("Pace", e.pace))
                .symbolSize(28)
                .foregroundStyle(TrendInk.run)
        }
        .weekAxis(model.axis)
        // Faster is higher.
        .chartYScale(domain: .automatic(includesZero: false, reversed: true))
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let s = value.as(Double.self), s > 0 { Text(DistanceUnit.current.pace(seconds: s)).font(Words.note) }
                }
            }
        }
        .frame(height: 120)
        .chartSpoken("Best \(shown.label) pace in each run. \(shown.headline)")
        NoteText(RunIntensityModel.effortsNote)
        TextList(label: "Run by run", one: "run", chart: "efforts", rows: shown.efforts.enumerated().reversed().map { WeekText(monday: $0.offset, title: $0.element.title, text: $0.element.text) })
    }

    /// One hue, darker with intensity; stripes for what could not be placed.
    func style(_ d: RunIntensityModel.Domain) -> AnyShapeStyle {
        let run = TrendInk.run
        return switch d {
        case .moderate: AnyShapeStyle(run.opacity(0.4))
        case .heavy: AnyShapeStyle(run.opacity(0.7))
        case .severe: AnyShapeStyle(run)
        case .unplaced: AnyShapeStyle(TrendInk.striped)
        }
    }
}
#endif
