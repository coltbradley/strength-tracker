// The activity list, one activity, and the wellness signals (ST-179, ST-180;
// frames G1 to G4b, M4, M5 in docs/design-log/2026-12-08-native-frames).
// Read-only. Every word and number shown is decided in StrengthPresentation.
// One neutral tint throughout: no colour says a run or a night was good or bad.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

// MARK: List and detail

public struct EnduranceScreen: View {
    @Environment(\.screenColors) private var colors
    let reads: any EnduranceReads
    let timeZone: TimeZone
    let reload: Int
    /// An activity to open, set from outside and cleared once it is open.
    @Binding var opening: String?
    /// What the app puts over the list. It scrolls away with it.
    private let top: AnyView?

    /// How many activities the list asks for. It asks for more when its end is reached.
    @State private var asked = 200
    @State private var kind = ActivityKind.all
    @State private var made = MadeWeeks()
    /// An activity's id, or `skiSeason`.
    @State private var selected: String?
    /// The newest season with a ski day in it.
    @State private var ski: SkiSeason?

    private static let skiSeason = "ski-season"

    public init(reads: any EnduranceReads, timeZone: TimeZone, reload: Int, opening: Binding<String?> = .constant(nil), top: AnyView? = nil) {
        self.top = top
        self.reads = reads
        self.timeZone = timeZone
        self.reload = reload
        _opening = opening
    }

    public var body: some View {
        #if os(macOS)
        HSplitView {
            list.scrollContentBackground(.hidden).frame(minWidth: 300, idealWidth: 340, maxWidth: 460)
            detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .screenTitle("Endurance")
        #else
        list
            .screenTitle("Endurance")
            .navigationDestination(item: $selected) { id in
                Group {
                    if id == Self.skiSeason {
                        SkiSeasonScreen(reads: reads, timeZone: timeZone, reload: reload)
                    } else {
                        ActivityScreen(reads: reads, id: id, timeZone: timeZone, reload: reload)
                    }
                }
                .pageTitle(opened: true)
                .toolbar(.visible, for: .navigationBar)
            }
            .onChange(of: opening, initial: true) { _, id in
                guard let id else { return }
                selected = id
                opening = nil
            }
        #endif
    }

    var list: some View {
        let reads = reads
        let asked = asked
        return ReadView(reload: reload &+ asked, timeZone: timeZone, keepsLast: true, load: { await reads.activities(limit: asked) }) { page in
            let weeks = made.weeks(page, kind, timeZone)
            if page.activities.isEmpty {
                top.padding(.horizontal, 16)
                ContentUnavailableView("No activities yet", systemImage: "figure.run",
                                       description: Text("Runs, ski days, walks and hikes from your watch appear here after a sync."))
            } else {
                List(selection: $selected) {
                    if let top {
                        Section { top.listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                    }
                    Section {
                        Picker("Show", selection: $kind) {
                            ForEach(ActivityKind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("activity-kind")
                        .listRowBackground(Color.clear)
                    }
                    if let ski, kind == .all || kind == .ski {
                        Section { SkiSeasonEntry(season: ski).tag(Self.skiSeason).listRowBackground(colors?.card) }
                    }
                    ForEach(weeks) { week in
                        Section {
                            ForEach(week.rows) { ActivityRowView(row: $0).tag($0.id).listRowBackground(colors?.card) }
                        } header: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Week of \(Dates.shortDay(week.id))")
                                if let summary = week.summary {
                                    Text(summary).font(Words.small).foregroundStyle(Theme.textDim).textCase(nil)
                                }
                            }
                        }
                    }
                    if weeks.isEmpty, page.hasOlder != true {
                        Text("None yet.").foregroundStyle(Theme.textDim).listRowBackground(Color.clear)
                    }
                    if page.hasOlder == true {
                        Button(asked < ActivityListModel.reach ? "Loading older ones…" : "Show older") { showOlder() }
                            // Asked for as the end comes into view, once per answer.
                            .onAppear { if asked < ActivityListModel.reach { showOlder() } }
                            .id(page.activities.count)
                            .font(Words.plainStrong)
                            .foregroundStyle(Theme.accent)
                            .listRowBackground(colors?.card)
                    }
                }
            }
        }
        // Beside the list, which does not wait for it. Without an answer there is no way in.
        .task(id: reload) {
            let days = await reads.skiDays()
            guard !Task.isCancelled else { return }
            ski = days.flatMap { SkiSeason.build($0.value, timeZone: timeZone).first }
        }
    }

    private func showOlder() { asked = ActivityListModel.more(than: asked) }

    @ViewBuilder var detail: some View {
        if selected == Self.skiSeason {
            SkiSeasonScreen(reads: reads, timeZone: timeZone, reload: reload) { selected = $0 }
        } else if let selected {
            // A new identity per activity, so one never shows under another's name.
            ActivityScreen(reads: reads, id: selected, timeZone: timeZone, reload: reload).id(selected)
        } else {
            ContentUnavailableView("Pick an activity", systemImage: "figure.run")
        }
    }
}

/// The list's weeks, made again only for another answer or another kind.
@MainActor private final class MadeWeeks {
    private var last: (page: ActivityPage, kind: ActivityKind, zone: TimeZone, unit: DistanceUnit, weeks: [ActivityWeek])?

    func weeks(_ page: ActivityPage, _ kind: ActivityKind, _ zone: TimeZone) -> [ActivityWeek] {
        let unit = DistanceUnit.current
        if let last, last.kind == kind, last.zone == zone, last.unit == unit, last.page == page { return last.weeks }
        let weeks = ActivityListModel.weeks(page, only: kind, timeZone: zone)
        last = (page, kind, zone, unit, weeks)
        return weeks
    }
}

/// The way to the season's page.
struct SkiSeasonEntry: View {
    let season: SkiSeason

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "figure.skiing.downhill").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ski season").font(Words.strong)
                Text("\(season.winter.title) · \(season.count)").font(Words.plain).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .rowInk()
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ski-season")
    }
}

private extension View {
    /// The app's ink. The Mac's list turns a picked row's words light itself.
    @ViewBuilder func rowInk() -> some View {
        #if os(macOS)
        self
        #else
        foregroundStyle(Theme.text)
        #endif
    }
}

struct ActivityRowView: View {
    let row: ActivityRow
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: row.symbol).foregroundStyle(Theme.textDim).accessibilityHidden(true)
                Text(row.title).font(Words.strong).lineLimit(1)
                if let copies = row.copies {
                    Text(copies).font(Words.small)
                        .padding(.horizontal, 5)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.textDim))
                }
                Spacer()
                Text(Dates.shortDay(row.localDate)).font(Words.note).foregroundStyle(Theme.textDim)
            }
            if !row.facts.isEmpty { Text(row.facts).monospacedDigit() }
            Text("\(row.rating) · \(row.source)").foregroundStyle(Theme.textDim)
        }
        .font(Words.plain)
        .rowInk()
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

public struct ActivityScreen: View {
    let reads: any EnduranceReads
    let id: String
    let timeZone: TimeZone
    let reload: Int
    @Environment(\.screenColors) private var colors

    public init(reads: any EnduranceReads, id: String, timeZone: TimeZone, reload: Int) {
        self.reads = reads
        self.id = id
        self.timeZone = timeZone
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        let id = id
        let zone = timeZone
        // Made here, away from the main thread and once for each answer.
        ReadView(reload: reload, timeZone: timeZone, load: {
            await reads.activity(id: id).map { Cached(value: ActivityDetailModel.build($0.value, timeZone: zone), fetchedAt: $0.fetchedAt, stale: $0.stale) }
        }) { model in
            if let model {
                if let ski = model.ski {
                    SkiDayView(model: model, day: ski)
                } else {
                    ActivityDetailView(model: model, id: id, reads: reads, timeZone: timeZone)
                }
            } else {
                ContentUnavailableView("No longer counted", systemImage: "figure.run",
                                       description: Text("This activity was removed, or another copy of it now counts."))
            }
        }
        #if os(iOS)
        // Without its own ground the back button lies on top of what scrolls under it.
        .toolbarBackground(colors.map { AnyShapeStyle($0.page) } ?? AnyShapeStyle(.background), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        #endif
    }
}

struct ActivityDetailView: View {
    let model: ActivityDetailModel
    let id: String
    let reads: any EnduranceReads
    let timeZone: TimeZone
    @State private var ground: SameGround?
    /// The older run beside this one on the map.
    @State private var racing: String?
    /// The moment under the finger on the charts, shared with the route.
    @State private var at: Double?
    @State private var part: Part?
    @State private var repState = RepSessionState()
    @State private var choice = SplitsChoice()
    @Environment(\.routeMap) private var routeMap
    @Environment(\.screenColors) private var colors

    private static let top = "activity-top"

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ActivityHeader(model: model).id(Self.top)
                    switch showing {
                    case .overview:
                        line
                        if let ground { SameGroundView(ground: ground, racing: $racing) }
                        FactGrid(facts: model.facts)
                        ActivityNotes(notes: model.notes)
                    case .workout:
                        if let reps = model.reps { RepSessionView(session: reps, isTrack: model.isTrack, id: id, reads: reads, timeZone: timeZone, state: repState) }
                    case .charts:
                        // The place under the finger, where there is one to show.
                        if model.route != nil { line }
                        if !model.charts.isEmpty { ActivityChartsView(model: model, at: $at) }
                        ZoneTimeView(model: model.zoneTime)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Time by intensity").font(Words.strong)
                            if !model.intensity.isEmpty { FactGrid(facts: model.intensity) }
                            Text(model.intensityBasis).font(Words.plain).foregroundStyle(Theme.textDim)
                        }
                    case .splits:
                        SplitsOrLaps(splits: model.splits, laps: model.laps, choice: $choice, go: goer(page))
                        if !model.climbs.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Biggest climbs").font(Words.strong)
                                ForEach(model.climbs) { FactView(fact: $0, prominent: false) }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 1000, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .background { colors?.page.ignoresSafeArea() }
        .safeAreaInset(edge: .top, spacing: 0) { partPicker }
        // Beside the page, which does not wait for it. Without an answer there is no such part.
        .task(id: id) {
            guard ground == nil, let timeline = model.timeline, let routes = reads as? (any EnduranceReads & RouteMapReads) else { return }
            let found = await SameGroundLoad.load(id, timeline, routes, timeZone)
            if !Task.isCancelled { ground = found }
        }
    }

    /// From a split to the map, its playhead at the split's start.
    private func goer(_ page: ScrollViewProxy) -> ((Double) -> Void)? {
        guard model.timeline != nil else { return nil }
        return { t in
            at = t
            part = .overview
            page.scrollTo(Self.top, anchor: .top)
        }
    }

    /// The line it took, on the app's map where there is one.
    private var line: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let route = model.route {
                if let routeMap {
                    routeMap(RouteMapRequest(route: route, at: $at, timeline: timeline))
                } else {
                    RouteView(route: route, here: at.flatMap(model.routePoint)).frame(maxWidth: .infinity).frame(height: 260)
                }
            }
            Text(model.routeCaption).font(Words.plain).foregroundStyle(Theme.textDim)
        }
    }

    /// What the page is about, always in reach.
    @ViewBuilder private var partPicker: some View {
        if parts.count > 1 {
            Picker("Part", selection: Binding(get: { showing }, set: { part = $0 })) {
                ForEach(parts, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 560, minHeight: 44)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background(colors?.page ?? Theme.paper)
            .accessibilityIdentifier("activity-part")
        }
    }

    enum Part: String { case workout = "Workout", overview = "Overview", charts = "Charts", splits = "Splits" }

    /// Only those with something in them, always in this order. A track run opens on its workout.
    private var parts: [Part] {
        [model.reps == nil ? nil : .workout, .overview, .charts, model.climbs.isEmpty && model.laps.isEmpty && model.splits == nil ? nil : .splits].compactMap { $0 }
    }
    private var showing: Part { part.flatMap { parts.contains($0) ? $0 : nil } ?? (model.isTrack ? parts[0] : .overview) }

    private var timeline: RouteTimeline? {
        model.timeline?.racing(ground?.rivals.first { $0.id == racing })
    }
}

struct ActivityHeader: View {
    let model: ActivityDetailModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.title).font(Words.title)
            Text(model.subtitle).foregroundStyle(Theme.textDim)
            Text(model.origin).foregroundStyle(Theme.textDim)
            Text(model.rating).font(Words.strong).padding(.top, 4)
        }
        .foregroundStyle(Theme.text)
    }
}

struct ActivityNotes: View {
    let notes: [Fact]
    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your notes").font(Words.strong)
                ForEach(notes) { FactView(fact: $0, prominent: false) }
            }
        }
    }
}

/// Time in heart-rate zone: durations first, bars in one neutral fill.
struct ZoneTimeView: View {
    let model: ZoneTimeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Time in zone").font(Words.strong)
            ForEach(model.rows) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.label)
                        Text(row.range).foregroundStyle(Theme.textDim)
                        Spacer()
                        Text(row.time).fontWeight(.semibold)
                    }
                    .font(Words.plain.monospacedDigit())
                    GeometryReader { geo in
                        Capsule().fill(Theme.textDim).frame(width: geo.size.width * row.fill)
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(model.lines, id: \.self) { Text($0).font(Words.plain).foregroundStyle(Theme.textDim) }
        }
    }
}

struct FactGrid: View {
    let facts: [Fact]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 16, alignment: .topLeading)], alignment: .leading, spacing: 14) {
            ForEach(facts) { FactView(fact: $0, prominent: true) }
        }
    }
}

struct FactView: View {
    let fact: Fact
    let prominent: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(fact.label).font(Words.small).foregroundStyle(Theme.textDim)
            Text(fact.value).font(prominent ? Words.heading : Words.body).monospacedDigit()
            if let detail = fact.detail { Text(detail).font(Words.small).foregroundStyle(Theme.textDim) }
        }
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
    }
}

/// What a page wants its map to show.
public struct RouteMapRequest {
    public var route: RouteDrawing
    /// The moment under the finger, on the page's charts or on the map's own playhead.
    public var at: Binding<Double?>
    /// nil where the samples cannot be placed: no playhead.
    public var timeline: RouteTimeline?
    /// The ski run picked in the list (`RouteLeg.id`).
    public var picked: Int?
}

/// Draws a run's route with a playhead under it, sized by itself. An app with
/// its own map sets it; without one the plain line is drawn.
public typealias RouteMapMaker = @MainActor @Sendable (RouteMapRequest) -> AnyView

private struct RouteMapKey: EnvironmentKey {
    static let defaultValue: RouteMapMaker? = nil
}

/// The app's own page and card colours, for an app that has them.
public struct ScreenColors: Sendable {
    let page: Color
    let card: Color
    public init(page: Color, card: Color) {
        self.page = page
        self.card = card
    }
}

private struct ScreenColorsKey: EnvironmentKey {
    static let defaultValue: ScreenColors? = nil
}

extension EnvironmentValues {
    /// Set outside the navigation stack, like `routeMap`. Without it, the system's colours.
    public var screenColors: ScreenColors? {
        get { self[ScreenColorsKey.self] }
        set { self[ScreenColorsKey.self] = newValue }
    }
}

extension EnvironmentValues {
    public var routeMap: RouteMapMaker? {
        get { self[RouteMapKey.self] }
        set { self[RouteMapKey.self] = newValue }
    }
}

public struct RouteView: View {
    let route: RouteDrawing
    /// Where the athlete was at the moment picked on the charts.
    var here: RouteDrawing.Point?
    /// The ski run brought out of the list.
    var picked: Int?

    public init(route: RouteDrawing, here: RouteDrawing.Point? = nil, picked: Int? = nil) {
        self.route = route
        self.here = here
        self.picked = picked
    }

    public var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height) - 32
            let left = (geo.size.width - side) / 2
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5))
                // On a ski day the whole line is thin; over it what was skied is solid and what was climbed dashed.
                draw(route.pieces, left, side, route.legs.isEmpty ? 2.5 : 1).opacity(picked == nil ? 1 : 0.4)
                draw(route.legs.filter { $0.kind == .climb }.flatMap(\.lines), left, side, 3, dash: [6, 4]).opacity(picked == nil ? 1 : 0.4)
                draw(route.legs.filter { $0.kind == .run }.flatMap { $0.pieces(route) }, left, side, 3).opacity(picked == nil ? 1 : 0.4)
                draw(route.legs.filter { $0.id == picked }.flatMap(\.lines), left, side, 5)
                ForEach(route.markers) { m in
                    Text("\(m.number)")
                        .font(Words.small.monospacedDigit())
                        .padding(2)
                        .background(.background, in: RoundedRectangle(cornerRadius: 3))
                        .position(x: left + m.at.x * side, y: 16 + m.at.y * side)
                }
                if let here {
                    Circle().fill(.tint)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(.background, lineWidth: 2))
                        .position(x: left + here.x * side, y: 16 + here.y * side)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Route line, north at the top")
    }

    /// One line, a little wider where the same ground was gone over again; too small to show each time.
    private func draw(_ pieces: [RouteStrands.Piece], _ left: CGFloat, _ side: CGFloat, _ width: CGFloat) -> some View {
        Path { path in
            for piece in pieces {
                var line = Path()
                line.addLines(points(piece.line, left, side))
                path.addPath(line.strokedPath(StrokeStyle(lineWidth: width * RouteStrands.shutWidth(piece.wide), lineCap: .round, lineJoin: .round)))
            }
        }
        .fill(.primary)
    }

    /// On the screen, without those too near the last to be seen: a long run has thousands.
    private func points(_ line: [RouteDrawing.Point], _ left: CGFloat, _ side: CGFloat) -> [CGPoint] {
        var out: [CGPoint] = []
        for (i, p) in line.enumerated() {
            let at = CGPoint(x: left + p.x * side, y: 16 + p.y * side)
            if let last = out.last, i < line.count - 1, hypot(at.x - last.x, at.y - last.y) < 0.5 { continue }
            out.append(at)
        }
        return out
    }

    private func draw(_ lines: [[RouteDrawing.Point]], _ left: CGFloat, _ side: CGFloat, _ width: CGFloat, dash: [CGFloat] = []) -> some View {
        Path { path in
            for line in lines { path.addLines(points(line, left, side)) }
        }
        .stroke(.primary, style: StrokeStyle(lineWidth: width, lineCap: dash.isEmpty ? .round : .butt, lineJoin: .round, dash: dash))
    }
}

/// Heart rate, pace, elevation and power on one time axis with one scrubber.
struct ActivityChartsView: View {
    let model: ActivityDetailModel
    @Binding var at: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("On one time axis").font(Words.strong)
                Spacer()
                Text(at.map(model.readout) ?? "Drag to read").font(Words.plain.monospacedDigit()).foregroundStyle(Theme.textDim)
            }
            ForEach(model.charts) { chart in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(chart.title): \(chart.caption)").font(Words.small).foregroundStyle(Theme.textDim)
                    if !chart.points.isEmpty {
                        ChannelPlot(chart: chart, end: model.chartEnd, at: $at).equatable()
                            .overlay { line }
                            .frame(height: 90)
                            .accessibilityLabel("\(chart.title): \(chart.caption)")
                    }
                }
            }
        }
    }

    /// Drawn over the charts, so a drag moves one line and not every point.
    private var line: some View {
        GeometryReader { box in
            if let at, model.chartEnd > 0 {
                Rectangle().fill(Theme.textDim).frame(width: 1, height: max(0, box.size.height - 18))
                    .offset(x: box.size.width * min(1, max(0, at / model.chartEnd)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// One channel's line. It reads no finger, so it is drawn once.
private struct ChannelPlot: View, Equatable {
    let chart: ChannelChart
    let end: Double
    @Binding var at: Double?

    nonisolated static func == (a: ChannelPlot, b: ChannelPlot) -> Bool { a.chart == b.chart && a.end == b.end }

    var body: some View {
        Chart {
            ForEach(chart.points) { p in
                // No axis is drawn, but VoiceOver reads a point's value.
                LineMark(x: .value("Time", p.t), y: .value(chart.title, chart.kind == .elevation ? DistanceUnit.current.high(p.value) : p.value), series: .value("Run", p.run))
                    .foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
        }
        .chartXScale(domain: 0...end)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let t = value.as(Double.self) { Text(EnduranceText.duration(t)) }
                }
            }
        }
        .chartXSelection(value: $at)
    }
}

struct LapTable: View {
    let laps: [LapRow]
    /// Without a name where the switch above it says it.
    var isNamed = true
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isNamed { Text("Laps").font(Words.strong) }
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 5) {
                GridRow {
                    ForEach(LapRow.heads, id: \.self) { Text($0).foregroundStyle(Theme.textDim) }
                }
                ForEach(laps) { lap in
                    GridRow {
                        Text("\(lap.id + 1)")
                        Text(lap.time)
                        Text(lap.km)
                        Text(lap.pace)
                        Text(lap.hr)
                        Text(lap.ascent)
                        Text(lap.descent)
                    }
                }
            }
            .font(Words.plain.monospacedDigit())
        }
    }
}

// MARK: Weight (the Body page itself is BodyScreen.swift)

struct WellnessTileView: View {
    let tile: WellnessTile

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(tile.title).font(Words.strong)
                Spacer()
                Text(tile.attribution).font(Words.small).foregroundStyle(Theme.textDim)
            }
            Text(tile.value).font(Words.title).monospacedDigit()
            Text(tile.valueNote).font(Words.small).foregroundStyle(Theme.textDim)
            if !tile.points.isEmpty {
                Chart {
                    if let band = tile.band {
                        RectangleMark(
                            xStart: .value("Day", tile.days.lowerBound), xEnd: .value("Day", tile.days.upperBound),
                            yStart: .value("Band", band.lowerBound), yEnd: .value("Band", band.upperBound)
                        )
                        .foregroundStyle(Theme.textDim.opacity(0.2))
                    }
                    ForEach(tile.points) { p in
                        // Nights are points, not a line: nothing is drawn for a missing one.
                        PointMark(x: .value("Day", p.day), y: .value(tile.title, p.value))
                            .symbol { Circle().fill(p.typed ? Theme.card : Theme.text).overlay(Circle().strokeBorder(Theme.text, lineWidth: 1.5)).frame(width: 7, height: 7) }
                    }
                }
                .chartXScale(domain: tile.days.lowerBound...tile.days.upperBound)
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis(.hidden)
                .frame(height: 90)
                HStack {
                    Text("\(tile.days.count) days")
                    Spacer()
                    Text("today")
                }
                .font(Words.small).foregroundStyle(Theme.textDim)
            }
            Text(tile.bandText).font(Words.small).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
    }
}
#endif
