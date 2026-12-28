// The window: the sidebar, the panes kept beside it, and the pages opened on
// them. Where it is and how it goes back are `DeskPlaces`, tested on Linux.

import Observation
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import StrengthUI
import SwiftUI

/// Every read the Mac's panes use; the account's and the sample data both have them all.
typealias MacReads = AnalysisReads & EnduranceReads & NameReads & PlannedRunReads & RaceReads & RaceWrites & RecordReads & RouteMapReads & RunningPlanReads & RunningZonesReads & RunningZonesWrites
    & TrainingTrendsReads & TrainingWeekReads & BothSidesReads & StrengthPageReads & FitnessReads & InjuryTimelineReads

/// One window's state, reached by the menu bar through the focused scene.
@MainActor @Observable
final class Desk {
    private(set) var places: DeskPlaces
    /// The map that has a whole pane, on each.
    private(set) var maps: [DeskPane: OpenMap] = [:]
    /// Goes up to read everything again.
    var reload = 0
    /// Goes up when the record's search is asked for.
    private(set) var searches = 0
    /// Program's desk, once it was opened.
    var plan: PlanDesk?

    init(_ pane: DeskPane = .today) { places = DeskPlaces(pane) }

    func find() {
        if places.pane != .record { places.show(.record) }
        maps[.record] = nil
        searches += 1
    }

    func show(_ pane: DeskPane) {
        // Asked for again, a pane goes back to its first page.
        if pane == places.pane { maps[pane] = nil }
        places.show(pane)
    }

    func open(_ page: DeskPage, in pane: DeskPane? = nil) {
        maps[pane ?? places.pane] = nil
        places.open(page, in: pane)
    }

    func select(_ page: DeskPage) { places.select(page) }

    func open(_ map: OpenMap) { maps[places.pane] = map }
    func closeMap(_ pane: DeskPane) { maps[pane] = nil }
    /// Their legends and markers were made in the other unit.
    func closeMaps() { maps = [:] }

    var canGoBack: Bool { maps[places.pane] != nil || places.canGoBack }

    /// An open map closes first.
    func goBack() {
        if maps[places.pane] != nil { maps[places.pane] = nil } else { places.goBack() }
    }

    func goForward() {
        maps[places.pane] = nil
        places.goForward()
    }

    func restore(_ pane: DeskPane) { if pane != places.pane { places = DeskPlaces(pane) } }
}

struct DeskKey: FocusedValueKey { typealias Value = Desk }

extension FocusedValues {
    var desk: Desk? {
        get { self[DeskKey.self] }
        set { self[DeskKey.self] = newValue }
    }
}

/// Opens a page in this window from anywhere below it: `openPage(.lift(id: id, name: name))`.
struct OpenPage {
    var action: @MainActor (DeskPage) -> Void = { _ in }
    @MainActor func callAsFunction(_ page: DeskPage) { action(page) }
}

private struct OpenPageKey: EnvironmentKey {
    static var defaultValue: OpenPage { OpenPage() }
}

private struct PaneIsShownKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var openPage: OpenPage {
        get { self[OpenPageKey.self] }
        set { self[OpenPageKey.self] = newValue }
    }

    /// False in a pane that is kept while another shows: it has no business in the toolbar.
    var paneIsShown: Bool {
        get { self[PaneIsShownKey.self] }
        set { self[PaneIsShownKey.self] = newValue }
    }
}

struct MacRootView: View {
    let account: MacAccount
    let reads: any MacReads
    let isSample: Bool
    /// The account's zone (`app_tz`), never the Mac's: `AccountWindow`.
    let timeZone: TimeZone
    /// The sample's days are fixed, so it is always the same Tuesday there.
    let now: @Sendable () -> Date

    @State private var desk = Desk()
    @SceneStorage("pane") private var savedPane = ""
    /// Device-local display preference (AGENTS.md, Settings): never synced.
    @AppStorage("loadUnit") private var unitRaw = LoadUnit.kg.rawValue
    @AppStorage(MacDistance.key) private var distance = DistanceUnit.km

    var body: some View {
        NavigationSplitView {
            DeskSidebar(desk: desk)
        } detail: {
            VStack(spacing: 0) {
                if isSample { SampleBanner() }
                panes
            }
            .background(Theme.paper.ignoresSafeArea())
        }
        .navigationTitle(desk.places.title)
        .toolbar { DeskToolbar(desk: desk) }
        .focusedSceneValue(\.desk, desk)
        .onReceive(NotificationCenter.default.publisher(for: .strengthRefresh)) { _ in desk.reload += 1 }
        .modifier(AsksBeforeClosing(plan: desk.plan))
        .onAppear {
            #if DEBUG
            // `-pane program`, for a picture of each (screenshots.sh).
            if isSample, let asked = UserDefaults.standard.string(forKey: "pane").flatMap(DeskPane.init(rawValue:)) { return desk.restore(asked) }
            #endif
            if let pane = DeskPane(rawValue: savedPane) { desk.restore(pane) }
        }
        .onChange(of: desk.places.pane) { _, pane in savedPane = pane.rawValue }
        .onChange(of: distance) { desk.closeMaps() }
    }

    /// Those visited stay as they were left, scrolled and filtered, behind the one that shows.
    var panes: some View {
        ZStack {
            ForEach(DeskPane.allCases.filter(desk.places.visited.contains)) { pane in
                let isShown = pane == desk.places.pane
                PaneView(pane: pane, desk: desk, desktop: desktop)
                    .environment(\.paneIsShown, isShown)
                    .kept(isShown)
                    // Its words are in kilometres or miles, so another choice makes a pane again.
                    // Program does that itself, around what is typed there and not yet saved.
                    .id(pane == .program ? pane.rawValue : "\(pane.rawValue) \(distance.rawValue)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var desktop: DeskContext {
        DeskContext(account: account, reads: reads, timeZone: timeZone, unit: LoadUnit(rawValue: unitRaw) ?? .kg, now: now, reload: desk.reload)
    }
}

extension View {
    /// Out of sight, out of reach of the pointer, the keyboard and VoiceOver, but not gone.
    func kept(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0).disabled(!isShown).allowsHitTesting(isShown).accessibilityHidden(!isShown).zIndex(isShown ? 1 : 0)
    }
}

struct SampleBanner: View {
    var body: some View {
        Text("Sample data. None of this is a real person’s training.")
            .font(Words.note)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .padding(Tokens.s3)
            .background(Theme.surfaceCurrent)
    }
}

struct DeskSidebar: View {
    let desk: Desk

    var body: some View {
        List(selection: selection) {
            Section { ForEach(DeskPane.tabs) { row($0) } }
            Section { ForEach(DeskPane.wide) { row($0) } } header: { Text("More").font(Words.small) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.raised.ignoresSafeArea())
        .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
    }

    func row(_ pane: DeskPane) -> some View {
        Label(pane.title, systemImage: pane.symbol).font(Words.plainStrong).tag(pane).help("\(pane.title) (⌘\(pane.number))")
    }

    var selection: Binding<DeskPane?> {
        Binding(get: { desk.places.pane }, set: { pane in
            if let pane, pane != desk.places.pane { desk.show(pane) }
        })
    }
}

struct DeskToolbar: ToolbarContent {
    let desk: Desk

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { desk.goBack() }
                .help("Back (⌘[)")
                .disabled(!desk.canGoBack)
            Button("Forward", systemImage: "chevron.right") { desk.goForward() }
                .help("Forward (⌘])")
                .disabled(!desk.places.canGoForward)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Refresh", systemImage: "arrow.clockwise") { NotificationCenter.default.post(name: .strengthRefresh, object: nil) }
                .help("Read everything again (⌘R)")
        }
    }
}
