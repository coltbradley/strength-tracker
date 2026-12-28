// One race: before it what it asks, the plan and the key runs; after it the
// result, how it went against the plan and the run itself. The words and
// figures are decided in StrengthPresentation (RacePage.swift); the parts
// other work fills are in RaceSlots.swift.

#if canImport(SwiftUI)
import Observation
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// Every read and write a race's pages use.
public typealias RaceDesk = AnalysisReads & EnduranceReads & RaceReads & RaceWrites

/// Goes up when a race was added, changed or taken away, so every page that
/// shows one reads again.
@MainActor @Observable
final class RaceChanges {
    static let shared = RaceChanges()
    var count = 0
}

private struct OpenRaceKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (String?) -> Void)? = nil
}

public extension EnvironmentValues {
    /// Opens a race's page; nil is the next main race. Unset, a race that is
    /// named somewhere is only text.
    var openRace: (@MainActor @Sendable (String?) -> Void)? {
        get { self[OpenRaceKey.self] }
        set { self[OpenRaceKey.self] = newValue }
    }
}

private struct RaceDoor: Hashable, Identifiable {
    var race: String?
    var id: String { race ?? "next" }
}

/// On iPhone a race opens on top of the page that names it. The Mac's window
/// opens it itself, for the whole pane.
private struct RacePages: ViewModifier {
    let desk: any RaceDesk
    let timeZone: TimeZone
    let today: String
    @State private var pushed: RaceDoor?

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .environment(\.openRace) { pushed = RaceDoor(race: $0) }
            .navigationDestination(item: $pushed) { RaceScreen(reads: desk, id: $0.race, timeZone: timeZone, today: today, reload: 0) }
        #else
        content
        #endif
    }
}

public extension View {
    /// `reads` that cannot read races leave everything as it was. `today` nil is the device's own clock.
    @ViewBuilder func racePages(_ reads: Any, _ timeZone: TimeZone, today: String? = nil) -> some View {
        if let desk = reads as? any RaceDesk {
            modifier(RacePages(desk: desk, timeZone: timeZone, today: today ?? AccountDay(Date(), timeZone).today))
        } else {
            self
        }
    }
}

public struct RaceScreen: View {
    let reads: any RaceDesk
    /// nil is the next main race.
    let id: String?
    let timeZone: TimeZone
    let today: String
    let reload: Int
    /// Opens the run beside this page (the Mac); nil pushes it.
    let openRun: ((String) -> Void)?

    @State private var pushedRun: String?
    @State private var draft: RaceForm?
    @State private var isRemoving = false
    @State private var problem: String?
    @Environment(\.screenColors) private var colors

    public init(reads: any RaceDesk, id: String?, timeZone: TimeZone, today: String, reload: Int, openRun: ((String) -> Void)? = nil) {
        self.reads = reads
        self.id = id
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.openRun = openRun
    }

    public var body: some View {
        let reads = reads, id = id, zone = timeZone, today = today
        // Made here, away from the main thread and once for each answer.
        ReadView(reload: reload + RaceChanges.shared.count, timeZone: timeZone, load: {
            await RaceFacts.read(reads, id: id, today: today).map { Cached(value: RacePage.build($0.value, timeZone: zone), fetchedAt: $0.fetchedAt, stale: $0.stale) }
        }) { page in
            if let page {
                content(page)
            } else {
                ContentUnavailableView("No such race", systemImage: "flag.checkered",
                                       description: Text("It was taken away, or there is no main race to come. Races are on the Season page."))
            }
        }
        .screenTitle("Race")
        .racePages(reads, timeZone, today: today)
        #if os(iOS)
        // Without its own ground the back button lies on top of what scrolls under it.
        .toolbarBackground(colors.map { AnyShapeStyle($0.page) } ?? AnyShapeStyle(.background), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationDestination(item: $pushedRun) { ActivityScreen(reads: reads, id: $0, timeZone: timeZone, reload: reload) }
        #endif
        .sheet(item: $draft) { RaceFormSheet(writes: reads, form: $0) }
    }

    private func content(_ page: RacePage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(page)
                if page.isAhead { before(page) } else { after(page) }
                if !page.others.isEmpty {
                    CardFrame(title: RacePage.othersTitle) { RaceRows(rows: page.others) }
                }
                if let unread = page.unread { NoteText(unread) }
                actions(page)
            }
            .padding(16)
            .frame(maxWidth: 900, alignment: .leading)
            // A wide window keeps the page at its left, as the activity pages do.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { colors?.page.ignoresSafeArea() }
    }

    private func header(_ page: RacePage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title).font(Words.title).accessibilityAddTraits(.isHeader)
                Text(page.day).font(Words.plain)
                Text(page.kind).font(Words.plain).foregroundStyle(Theme.textDim)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) {
                Text(page.figure).font(Words.figure).monospacedDigit()
                if !page.figureNote.isEmpty { Text(page.figureNote).font(Words.plain).foregroundStyle(Theme.textDim) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("race-figure")
            FactGrid(facts: page.facts)
            if let notes = page.notes { Text(notes).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
        }
        .foregroundStyle(Theme.text)
    }

    // MARK: Before

    @ViewBuilder private func before(_ page: RacePage) -> some View {
        RaceOnTrackSlot(reads: reads, race: page.event, earlier: page.others, timeZone: timeZone, today: today, reload: reload)
        if !page.asks.isEmpty {
            CardFrame(title: RacePage.asksTitle) {
                ForEach(page.asks) { ask in
                    if ask.id != page.asks.first?.id { Divider() }
                    RaceAskView(ask: ask)
                }
                NoteText(RacePage.asksNote)
            }
        }
        plan(page)
        if !page.sessions.isEmpty {
            CardFrame(title: RacePage.sessionsTitle) {
                ForEach(page.sessions) { s in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.day).font(Words.small).foregroundStyle(Theme.textDim)
                        Text(s.title).font(Words.strong)
                        if let detail = s.detail { NoteText(detail) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if !page.season.isEmpty { factCard(RacePage.seasonTitle, page.season) }
    }

    @ViewBuilder private func plan(_ page: RacePage) -> some View {
        if !page.sections.isEmpty || page.planNotes != nil {
            CardFrame(title: RacePage.planTitle) {
                ForEach(page.sections) { s in
                    if s.id != page.sections.first?.id { Divider() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(Words.strong)
                        if !s.effort.isEmpty { Text(s.effort).font(Words.plain) }
                        if let went = s.went { Text("You: \(went)").font(Words.plain) }
                        if let note = s.note { NoteText(note) }
                    }
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
                if let notes = page.planNotes { Text(notes).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
                if let note = page.planNote { NoteText(note) }
            }
        }
    }

    private func factCard(_ title: String, _ facts: [Fact]) -> some View {
        CardFrame(title: title) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label).font(Words.small).foregroundStyle(Theme.textDim)
                    Text(fact.value).font(Words.plain)
                    if let detail = fact.detail { NoteText(detail) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: After

    @ViewBuilder private func after(_ page: RacePage) -> some View {
        if let run = page.runId {
            RaceHowItWentSlot(reads: reads, runId: run, timeZone: timeZone, reload: reload)
            RaceFuelSlot(reads: reads, runId: run, timeZone: timeZone, reload: reload)
            RaceRunMap(reads: reads, id: run, timeZone: timeZone, reload: reload) {
                if let openRun { openRun(run) } else { pushedRun = run }
            }
        }
        plan(page)
        if !page.splits.isEmpty {
            CardFrame(title: "Split times") {
                ForEach(page.splits) { s in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(Words.plain)
                            if let note = s.note { NoteText(note) }
                        }
                        Spacer(minLength: 12)
                        Text(s.time).font(Words.strong).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if !page.laps.isEmpty { RaceLapCard(laps: page.laps) }
        if !page.debrief.isEmpty { factCard("What you wrote", page.debrief) }
        ForEach(page.nothing, id: \.self) { NoteText($0) }
    }

    // MARK: Change it

    private func actions(_ page: RacePage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem { Text(problem).font(Words.plain).foregroundStyle(Theme.danger).accessibilityIdentifier("race-problem") }
            Button("Edit race") { draft = RaceForm(draft: .change(page.event)) }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("race-edit")
            Button("Remove race") { isRemoving = true }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("race-remove")
        }
        .padding(.top, 8)
        .confirmationDialog("Remove \(page.title)?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Remove race", role: .destructive) { remove(page.id) }
        } message: {
            Text("The run itself stays in your record.")
        }
    }

    private func remove(_ id: String) {
        problem = nil
        Task {
            do {
                try await reads.removeRace(id: id)
                RaceChanges.shared.count += 1
            } catch let error as RaceWriteError {
                problem = error.message
            } catch {
                problem = "The race was not removed. Try again."
            }
        }
    }
}

/// Side by side where there is room, one under the other at large type.
private struct RaceAskView: View {
    let ask: RacePage.Ask
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ask.title).font(Words.strong)
            if size.isAccessibilitySize {
                side("The race", ask.asks)
                side("You", ask.have)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    side("The race", ask.asks)
                    side("You", ask.have)
                }
            }
            if let detail = ask.detail { NoteText(detail) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ask.spoken)
    }

    private func side(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Words.small).foregroundStyle(Theme.textDim)
            Text(value).font(Words.plain).monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The race's own line, and the way to everything else its run shows.
private struct RaceRunMap: View {
    let reads: any RaceDesk
    let id: String
    let timeZone: TimeZone
    let reload: Int
    let open: () -> Void
    @State private var at: Double?
    @Environment(\.routeMap) private var routeMap

    var body: some View {
        let reads = reads, id = id, zone = timeZone
        VStack(alignment: .leading, spacing: 8) {
            BlockRead(reload: reload, timeZone: timeZone, holds: 240, load: {
                await reads.activity(id: id).map { Cached(value: ActivityDetailModel.build($0.value, timeZone: zone), fetchedAt: $0.fetchedAt, stale: $0.stale) }
            }) { model in
                if let model, let route = model.route {
                    if let routeMap {
                        routeMap(RouteMapRequest(route: route, at: $at, timeline: model.timeline))
                    } else {
                        RouteView(route: route).frame(height: 260)
                    }
                }
            }
            CardLink("Open the run", action: open).accessibilityIdentifier("race-open-run")
        }
    }
}

private struct RaceLapCard: View {
    let laps: [RacePage.Lap]
    @State private var showsAll = false
    private static let few = 12

    var body: some View {
        CardFrame(title: "Laps") {
            // A phone scrolls the columns at large type, never squeezes them.
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text("To, \(DistanceUnit.current.symbol)")
                        Text("Lap")
                        Text("Pace")
                        Text("Heart")
                        Text("Clock")
                    }
                    .font(Words.small).foregroundStyle(Theme.textDim)
                    .accessibilityHidden(true)
                    ForEach(showsAll ? laps : Array(laps.prefix(Self.few))) { lap in
                        GridRow {
                            Text(lap.end).accessibilityLabel(lap.spoken)
                            Text(lap.time).accessibilityHidden(true)
                            Text(lap.pace).accessibilityHidden(true)
                            Text(lap.heart).accessibilityHidden(true)
                            Text(lap.clock).accessibilityHidden(true)
                        }
                        .font(Words.plain).monospacedDigit()
                    }
                }
            }
            if laps.count > Self.few, !showsAll {
                Button("Show all \(laps.count) laps") { showsAll = true }.buttonStyle(LinkButtonStyle())
            }
        }
    }
}

/// Races in a list, each opening its page.
struct RaceRows: View {
    let rows: [RaceRow]
    @Environment(\.openRace) private var openRace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { Divider() }
                Button { openRace?(row.id) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).font(Words.strong)
                            Text(row.day).font(Words.plain)
                            if let detail = row.detail { NoteText(detail) }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text(row.value).font(Words.strong).monospacedDigit()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel(row.spoken)
                .accessibilityIdentifier("race-\(row.id)")
            }
        }
    }
}
#endif
