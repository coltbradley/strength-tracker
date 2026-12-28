// The form of one run: a card on the run's page, and the page behind it. Every
// number, word and place in a chart is decided in StrengthPresentation
// (RunFormPage.swift). One neutral ink and one accent for this run; no colour
// says that a number is good or bad.

#if canImport(SwiftUI)
import Charts
import Observation
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

@MainActor @Observable final class RunFormState {
    enum Phase {
        case loading, none, failed
        case ready(RunFormPage)
    }
    private(set) var phase = Phase.loading
    /// Said over the page when it is an older copy.
    private(set) var age: String?
    /// The other runs could not be read at all.
    private(set) var isAlone = false
    @ObservationIgnored private var isDone = false
    @ObservationIgnored private var work: Task<Void, Never>?

    var page: RunFormPage? { if case .ready(let page) = phase { page } else { nil } }

    /// Not the view's own task: opening the page leaves the card, which would end it half way.
    func start(_ id: String, _ reads: any RunFormReads, _ timeZone: TimeZone) {
        guard work == nil, !isDone else { return }
        work = Task {
            await load(id, reads, timeZone)
            work = nil
        }
    }

    /// First this run by itself, then beside the others, which may take a while the first time.
    private func load(_ id: String, _ reads: any RunFormReads, _ timeZone: TimeZone) async {
        guard let (own, page, words) = await Self.own(id, reads, timeZone) else {
            if self.page == nil { phase = .failed }
            return
        }
        guard let own, let page else {
            phase = .none
            isDone = true
            return
        }
        age = words
        if self.page == nil { phase = .ready(page) }
        let whole = await Self.beside(own, reads)
        isAlone = whole == nil
        phase = .ready(whole ?? page)
        // Read again on the next visit when something was missing.
        isDone = whole != nil && words == nil
    }

    /// Away from the main thread: a long run is tens of thousands of samples.
    private nonisolated static func own(_ id: String, _ reads: any RunFormReads, _ timeZone: TimeZone) async -> (RunForm?, RunFormPage?, String?)? {
        guard let data = await reads.runForm(id: id) else { return nil }
        guard let form = RunForm.build(data.value) else { return (nil, nil, nil) }
        return (form, RunFormPage.build(form, nil), Freshness.banner(stale: data.stale, fetchedAt: data.fetchedAt, timeZone: timeZone))
    }

    private nonisolated static func beside(_ form: RunForm, _ reads: any RunFormReads) async -> RunFormPage? {
        guard let history = await reads.earlierRunForms(sports: RunFormUsual.sports(form.run.sport), before: form.run.startedAt,
                                                        limit: RunFormUsual.reads, digest: { RunForm.digest($0, $1) }) else { return nil }
        return RunFormPage.build(form, history)
    }
}

// MARK: Card

struct RunFormCard: View {
    let id: String
    let reads: any EnduranceReads
    let timeZone: TimeZone
    /// The moment the run's own page stands at: the last one looked at in here is left there.
    @Binding var at: Double?
    @State private var state = RunFormState()
    @State private var isOpen = false

    var body: some View {
        if let reads = reads as? any RunFormReads {
            card
                .onAppear { state.start(id, reads, timeZone) }
                #if os(macOS)
                .sheet(isPresented: $isOpen) {
                    NavigationStack {
                        RunFormScreen(state: state, reads: reads, timeZone: timeZone, at: $at)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isOpen = false } } }
                    }
                    .frame(minWidth: 560, minHeight: 640)
                }
                #else
                .navigationDestination(isPresented: $isOpen) {
                    RunFormScreen(state: state, reads: reads, timeZone: timeZone, at: $at)
                        .pageTitle(opened: true)
                        .toolbar(.visible, for: .navigationBar)
                }
                #endif
        }
    }

    @ViewBuilder private var card: some View {
        switch state.phase {
        case .loading:
            CardFrame(title: "Running form") { ProgressView().frame(maxWidth: .infinity, minHeight: 220) }
        case .none:
            CardFrame(title: "Running form") { NoteText("Not recorded by the watch for this run.") }
        case .failed:
            CardFrame(title: "Running form") { NoteText(TrendsText.failed) }
        case .ready(let page):
            CardFrame(title: "Running form") {
                if let line = page.late.line {
                    Text(line).font(Words.plainStrong).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("form-late-line")
                }
                NoteText(state.isAlone ? Self.alone : page.isUsualRead ? page.basis : "Reading your earlier runs…")
                ForEach(page.cardRows) { FormRow(row: $0, plain: true) }
                Divider()
                CardLink("All of your form in this run") { isOpen = true }.accessibilityIdentifier("open-run-form")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("run-form")
        }
    }

    static let alone = "Your earlier runs could not be read, so there is nothing to set this beside."
}

/// A name, a value, what it means and where it lies.
struct FormRow: View {
    let row: RunFormPage.Row
    /// Says what the measure is.
    var plain = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Side by side, or under each other where the type is large.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name
                    Spacer(minLength: 8)
                    value
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    value
                }
            }
            if plain { Text(row.measure.plain).font(Words.small).foregroundStyle(Theme.textDim) }
            if let dot = row.dot { FormDotView(dot: dot, isOff: row.isOff).padding(.vertical, 2) }
            if !row.words.isEmpty { Text(row.words).font(row.isOff ? Words.plainStrong : Words.plain) }
            if let detail = row.detail { Text(detail).font(Words.small).foregroundStyle(Theme.textDim) }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken + (plain ? ". \(row.measure.plain)" : ""))
        .accessibilityIdentifier("form-\(row.measure.rawValue)")
    }

    private var name: some View { Text(row.measure.title).font(Words.strong) }
    @ViewBuilder private var value: some View {
        if let v = row.value { Text(v).font(Words.strong).lineLimit(1) }
    }
}

/// A grey range in the middle of a line, and this run on it.
private struct FormDotView: View {
    let dot: FormDot
    let isOff: Bool

    var body: some View {
        GeometryReader { box in
            let wide = box.size.width, middle = box.size.height / 2
            Capsule().fill(Theme.ruleHair).frame(width: wide, height: 2).position(x: wide / 2, y: middle)
            Capsule().fill(Theme.controlOutline.opacity(0.45)).frame(width: max(4, wide * dot.half), height: 8).position(x: wide / 2, y: middle)
            Circle().fill(isOff ? Theme.accent : Theme.text)
                .overlay(Circle().stroke(Theme.card, lineWidth: 2))
                .frame(width: 14, height: 14)
                .position(x: 7 + (wide - 14) * (dot.at + 1) / 2, y: middle)
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

// MARK: Page

struct RunFormScreen: View {
    let state: RunFormState
    let reads: any RunFormReads
    let timeZone: TimeZone
    @Binding var at: Double?
    @State private var showsMonths = false
    @Environment(\.screenColors) private var colors

    var body: some View {
        ScrollView {
            if let page = state.page {
                VStack(alignment: .leading, spacing: 16) {
                    if let age = state.age { NoteText(age) }
                    if let left = page.leftOut { NoteText(left) }
                    late(page)
                    usual(page)
                    RunFormThrough(page: page, left: $at)
                    if !page.measures.isEmpty { RunFormSpeed(page: page) }
                    sides(page)
                    CardFrame(title: "Over the months") {
                        NoteText("Each run at the same easy speed on the flat, so that they can be compared.")
                        CardLink("Your form over the months") { showsMonths = true }.accessibilityIdentifier("open-form-months")
                    }
                }
                .padding(16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background { colors?.page.ignoresSafeArea() }
        .screenTitle("Running form")
        #if os(iOS)
        .toolbarBackground(colors.map { AnyShapeStyle($0.page) } ?? AnyShapeStyle(.background), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        #endif
        .navigationDestination(isPresented: $showsMonths) {
            if let page = state.page { FormMonthsScreen(sport: page.run.sport, reads: reads, timeZone: timeZone).pageTitle(opened: true) }
        }
    }

    private func late(_ page: RunFormPage) -> some View {
        CardFrame(title: "Fresh and tired") {
            Text(page.late.headline).font(Words.plainStrong).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("form-late")
            if !page.lateRows.isEmpty {
                NoteText(RunFormLate.how)
                ForEach(page.lateRows) { FormRow(row: $0, plain: true) }
                NoteText("The middle of each line is how you started. Inside the grey, the change is no more than an even run gives by itself.")
            }
        }
    }

    private func usual(_ page: RunFormPage) -> some View {
        CardFrame(title: "Beside your usual") {
            NoteText(state.isAlone ? RunFormCard.alone : page.isUsualRead ? page.basis : "Reading your earlier runs…")
            ForEach(page.usualRows) { FormRow(row: $0, plain: page.lateRows.isEmpty) }
            if page.usualRows.contains(where: { $0.dot != nil }) {
                NoteText("The grey is where nine of ten of your own runs fall. It is what is usual for you, not what is right.")
            }
            if let note = page.sensorNote { NoteText(note) }
        }
    }

    @ViewBuilder private func sides(_ page: RunFormPage) -> some View {
        let slopes = page.slopes(.balance)
        if !slopes.isEmpty {
            CardFrame(title: "Left and right, up and down") {
                NoteText("The share of the time on the ground that is your left foot's. 50% is even.")
                SlopeRows(slopes: slopes)
            }
        }
    }
}

private struct SlopeRows: View {
    let slopes: [RunFormUsual.Slope]
    var body: some View {
        ForEach(slopes) { s in
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.slope.rawValue)
                    Spacer(minLength: 8)
                    Text(s.value).font(Words.plainStrong)
                }
                Text(s.words).font(Words.small).foregroundStyle(Theme.textDim)
            }
            .font(Words.plain)
            .monospacedDigit()
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: Through the run

private struct RunFormThrough: View {
    let page: RunFormPage
    /// Told the last moment looked at when the page is left.
    @Binding var left: Double?
    @State private var at: Double?
    @State private var last: Double?
    @State private var byTime = false

    private var isByTime: Bool { byTime || page.length == nil }
    private var end: Double { isByTime ? page.end : DistanceUnit.current.far(page.length ?? 1) }

    var body: some View {
        let moment = at.map(page.moment)
        CardFrame(title: "Through the run") {
            if page.length != nil {
                Picker("Along", selection: $byTime) {
                    Text("Distance").tag(false)
                    Text("Time").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fingerHeight()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(moment?.place ?? "Drag along any line").font(Words.plainStrong)
                Text(moment?.facts ?? (page.ground.isEmpty ? "to read them all at that point. The numbers are the lowest, the highest and the average." : "to read them all at that point. The numbers are the lowest, the highest and the average; the grey is the ground.")).foregroundStyle(Theme.textDim)
            }
            .font(Words.plain)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Moment of the run")
            .accessibilityValue(spoken(moment))
            .accessibilityAdjustableAction { way in
                let t = at ?? 0, step = page.end / 20
                at = min(page.end, max(0, way == .increment ? t + step : t - step))
            }
            .accessibilityIdentifier("form-moment")
            ForEach(page.lines) { line in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.measure.title).font(Words.plainStrong)
                        Text(line.span).font(Words.small).foregroundStyle(Theme.textDim)
                        Spacer(minLength: 8)
                        Text(moment == nil ? line.average : moment?[line.measure] ?? "–").font(Words.plain)
                    }
                    .monospacedDigit()
                    FormLinePlot(line: line, ground: page.ground, end: end, isByTime: isByTime, x: selection).equatable()
                        .overlay { finger }
                        .frame(height: 72)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(line.measure.title) through the run, \(line.average) on average, \(line.span)")
                }
            }
            HStack {
                Text("Start")
                Spacer()
                Text(isByTime ? EnduranceText.duration(page.end) : EnduranceText.distance(page.length ?? 0))
            }
            .font(Words.small)
            .foregroundStyle(Theme.textDim)
            if page.leftOut != nil { NoteText("A gap in a line is a pause or a walk.") }
        }
        .onChange(of: at) { _, t in if let t { last = t } }
        .onDisappear { if let last { left = last } }
    }

    private func spoken(_ m: RunFormPage.Moment?) -> String {
        guard let m else { return "Swipe up or down to go through the run" }
        return ([m.place, m.facts] + page.measures.compactMap { x in m[x].map { "\(x.title) \($0)" } }).joined(separator: ", ")
    }

    /// The charts count in what is under them, the page in seconds.
    private var selection: Binding<Double?> {
        Binding(get: { nil }, set: { x in
            at = x.flatMap { isByTime ? $0 : page.time(atMetres: $0 * DistanceUnit.current.metres) }
        })
    }

    private var place: Double? {
        at.flatMap { t in isByTime ? t : page.metres(at: t).map(DistanceUnit.current.far) }
    }

    /// Over the charts, so a drag moves one line and draws no chart again.
    private var finger: some View {
        GeometryReader { box in
            if let place, end > 0 {
                Rectangle().fill(Theme.text).frame(width: 1.5, height: box.size.height)
                    .offset(x: box.size.width * min(1, max(0, place / end)) - 0.75)
            }
        }
        .allowsHitTesting(false)
    }
}

/// One line with the ground behind it. It reads no finger, so it is drawn once.
private struct FormLinePlot: View, Equatable {
    let line: RunFormPage.Line
    let ground: [RunFormPage.Ground]
    let end: Double
    let isByTime: Bool
    @Binding var x: Double?

    nonisolated static func == (a: FormLinePlot, b: FormLinePlot) -> Bool { a.line == b.line && a.end == b.end && a.isByTime == b.isByTime && a.ground == b.ground }

    private func along(_ t: Double, _ metres: Double?) -> Double? { isByTime ? t : metres.map(DistanceUnit.current.far) }

    var body: some View {
        let low = line.low, high = line.high, tall = max(high - low, 0.001)
        let bottom = low - tall * 0.12, top = high + tall * 0.12
        Chart {
            ForEach(ground) { g in
                if let far = along(g.t, g.metres) {
                    AreaMark(x: .value("Along", far), yStart: .value("Ground", bottom), yEnd: .value("Ground", bottom + (top - bottom) * 0.75 * g.height))
                        .foregroundStyle(Theme.controlOutline.opacity(0.28))
                }
            }
            ForEach(line.points) { p in
                if let far = along(p.t, p.metres) {
                    LineMark(x: .value("Along", far), y: .value(line.measure.title, p.value), series: .value("Part", p.run))
                        .foregroundStyle(Theme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    if p.isAlone {
                        PointMark(x: .value("Along", far), y: .value(line.measure.title, p.value)).symbolSize(8).foregroundStyle(Theme.accent)
                    }
                }
            }
        }
        .chartXScale(domain: 0...max(end, 0.001))
        .chartYScale(domain: bottom...top)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXSelection(value: $x)
    }
}

// MARK: Against speed

private struct RunFormSpeed: View {
    let page: RunFormPage
    @State private var picked = FormMeasure.contact
    @State private var pickedSlope = FormSlope.flat

    var body: some View {
        let measure = page.measures.contains(picked) ? picked : page.measures[0]
        let drawn = page.slopesDrawn(measure)
        let slope = drawn.contains(pickedSlope) ? pickedSlope : drawn.first ?? .flat
        CardFrame(title: "At each speed") {
            NoteText("Form changes with speed and with the hill, so each is shown apart.")
            Picker("Measure", selection: Binding(get: { measure }, set: { picked = $0 })) {
                ForEach(page.measures) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .fingerHeight()
            .accessibilityIdentifier("form-speed-measure")
            if drawn.count > 1 {
                Picker("Slope", selection: Binding(get: { slope }, set: { pickedSlope = $0 })) {
                    ForEach(drawn) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fingerHeight()
                .accessibilityIdentifier("form-speed-slope")
            }
            NoteText(measure.plain)
            if let chart = page.chart(measure, slope) {
                FormSpeedChart(measure: measure, chart: chart)
            } else {
                NoteText("This run was at too few speeds to draw it.")
            }
            if measure != .balance, page.slopes(measure).count > 1 { SlopeRows(slopes: page.slopes(measure)) }
            if let note = page.note(measure) { NoteText(note) }
        }
    }
}

private struct FormSpeedChart: View {
    let measure: FormMeasure
    let chart: RunFormPage.SpeedChart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Chart {
                ForEach(chart.points) { p in
                    if let low = p.low, let high = p.high {
                        AreaMark(x: .value("Speed", p.speed), yStart: .value("Usual", low), yEnd: .value("Usual", high))
                            .foregroundStyle(Theme.controlOutline.opacity(0.35))
                    }
                }
                ForEach(chart.points) { p in
                    LineMark(x: .value("Speed", p.speed), y: .value(measure.title, p.value)).foregroundStyle(Theme.accent.opacity(0.5))
                    PointMark(x: .value("Speed", p.speed), y: .value(measure.title, p.value)).symbolSize(50).foregroundStyle(Theme.accent)
                }
            }
            .chartXScale(domain: chart.speeds)
            .chartYScale(domain: chart.values)
            .chartXAxis {
                AxisMarks(values: chart.ticks.map(\.speed)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self), let tick = chart.ticks.first(where: { $0.speed == v }) { Text(tick.label).font(Words.small) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(measure.word(shown: v)).font(Words.small) }
                    }
                }
            }
            .frame(height: 190)
            .chartSpoken(chart.spoken)
            HStack {
                Text("Slower")
                Spacer()
                Text("Pace, \(DistanceUnit.current.paceSymbol)")
                Spacer()
                Text("Faster")
            }
            .font(Words.small)
            .foregroundStyle(Theme.textDim)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { keys }
                VStack(alignment: .leading, spacing: 4) { keys }
            }
        }
    }

    @ViewBuilder private var keys: some View {
        KeyItem(label: "This run") { Circle().fill(Theme.accent).frame(width: 8, height: 8) }
        if chart.hasUsual { KeyItem(label: "Your usual") { Rectangle().fill(Theme.controlOutline.opacity(0.35)) } }
    }
}

// MARK: Over the months

struct FormMonthsScreen: View {
    let sport: String
    let reads: any RunFormReads
    let timeZone: TimeZone
    @State private var found: Found?
    @Environment(\.screenColors) private var colors

    struct Found: Sendable {
        var speed: String?
        var trends: [FormTrend]
        var isPartial: Bool
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let found {
                    if let speed = found.speed, !found.trends.isEmpty {
                        NoteText("Each dot is one of your \(RunFormUsual.kind(sport)), at about \(speed) on the flat: the speed you run most. The grey is where nine of ten fall.")
                        ForEach(found.trends) { trend in
                            CardFrame(title: trend.measure.title) { FormTrendView(trend: trend) }
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("form-trend-\(trend.measure.rawValue)")
                        }
                    } else {
                        ContentUnavailableView("Not enough runs yet", systemImage: "figure.run",
                                               description: Text("It takes four \(RunFormUsual.kind(sport)) with a watch file and a few minutes on the flat."))
                    }
                    if found.isPartial { NoteText("Some runs could not be read just now.") }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        NoteText("Reading your runs. The first time takes a little while.")
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(16)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background { colors?.page.ignoresSafeArea() }
        .screenTitle("Form over the months")
        .task {
            let answer = await Self.load(sport, reads, timeZone)
            if !Task.isCancelled { found = answer }
        }
    }

    private nonisolated static func load(_ sport: String, _ reads: any RunFormReads, _ timeZone: TimeZone) async -> Found {
        guard let all = await reads.earlierRunForms(sports: RunFormUsual.sports(sport), before: nil, limit: FormTrend.reads, digest: { RunForm.digest($0, $1) }) else {
            return Found(trends: [], isPartial: true)
        }
        guard let speed = FormTrend.easySpeed(all.digests) else { return Found(trends: [], isPartial: all.isPartial) }
        return Found(speed: EnduranceText.pace(speed), trends: FormMeasure.form.compactMap { FormTrend.build($0, all.digests, at: speed, timeZone: timeZone) },
                     isPartial: all.isPartial)
    }
}

private struct FormTrendView: View {
    let trend: FormTrend

    var body: some View {
        let first = trend.points[0].day, last = max(trend.points[trend.points.count - 1].day, first + 1), m = trend.measure
        let values = trend.points.map { m.shown($0.value) } + [m.shown(trend.low), m.shown(trend.high)]
        let low = values.min() ?? 0, high = values.max() ?? 1, pad = (high - low) * 0.3
        VStack(alignment: .leading, spacing: 6) {
            NoteText(m.plain)
            Text(trend.headline).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Chart {
                RectangleMark(xStart: .value("Day", Double(first)), xEnd: .value("Day", Double(last)),
                              yStart: .value("Usual", m.shown(trend.low)), yEnd: .value("Usual", m.shown(trend.high)))
                    .foregroundStyle(Theme.controlOutline.opacity(0.28))
                ForEach(trend.points) { p in
                    PointMark(x: .value("Day", Double(p.day)), y: .value(m.title, m.shown(p.value))).symbolSize(36).foregroundStyle(Theme.accent)
                }
            }
            .chartXScale(domain: Double(first)...Double(last), range: .plotDimension(padding: 6))
            .chartYScale(domain: (low - pad)...(high + pad))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(m.word(shown: v)).font(Words.small) }
                    }
                }
            }
            .frame(height: 120)
            .chartSpoken(trend.spoken)
            HStack {
                Text(trend.from)
                Spacer()
                Text(trend.to)
            }
            .font(Words.small)
            .foregroundStyle(Theme.textDim)
        }
    }
}
#endif
