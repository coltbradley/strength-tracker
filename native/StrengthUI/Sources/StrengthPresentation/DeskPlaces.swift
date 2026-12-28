// Where the Mac's window is: the pane beside the sidebar, the page open on it,
// and the way back and forward. Each pane keeps its page while another shows.

import Foundation
import StrengthReads

public enum DeskPane: String, CaseIterable, Identifiable, Sendable {
    case today, program, record, trends, runs, season
    public var id: String { rawValue }

    /// The phone's tabs, in its order; then what deserves a big screen.
    public static let tabs: [DeskPane] = [.today, .program, .record, .trends]
    public static let wide: [DeskPane] = [.runs, .season]

    public var title: String {
        switch self {
        case .today: "Today"
        case .program: "Program"
        case .record: "Record"
        case .trends: "Trends"
        case .runs: "Runs and ski days"
        case .season: "Races and season"
        }
    }

    public var symbol: String {
        switch self {
        case .today: "sun.max"
        case .program: "calendar"
        case .record: "list.bullet.rectangle"
        case .trends: "chart.xyaxis.line"
        case .runs: "map"
        case .season: "flag"
        }
    }

    /// 1 for Command-1, and so on.
    public var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}

public enum DeskPage: Hashable, Sendable {
    case session(String)
    case activity(String)
    /// The name where the row that led here had it.
    case lift(id: String, name: String?)
    case allLifts, load, running, zones, body, year, bothSides, strength, fitness, climbs, injuries
    /// A block of training, by its name.
    case block(name: String, choice: BlockChoice)
    /// nil is the next main race.
    case race(String?)

    /// The window's title; nil for a page that says its own name.
    public var title: String? {
        switch self {
        case .session, .activity, .race: nil
        case .lift(_, let name): name
        case .allLifts: "All lifts"
        case .load: "Training load"
        case .running: "Running"
        case .zones: "Zones"
        case .body: "Body"
        case .year: "Year"
        case .bothSides: BothSides.title
        case .strength: "Strength"
        case .block(let name, _): name
        case .fitness: Fitness.title
        case .climbs: Climbs.title
        case .injuries: InjuryTimeline.title
        }
    }

    /// What the page is of, whatever its name was known to be.
    public var key: String {
        switch self {
        case .session(let id): "session:\(id)"
        case .activity(let id): "activity:\(id)"
        case .lift(let id, _): "lift:\(id)"
        case .allLifts: "all-lifts"
        case .load: "load"
        case .running: "running"
        case .zones: "zones"
        case .body: "body"
        case .year: "year"
        case .bothSides: "both-sides"
        case .strength: "strength"
        case .block(_, let choice): "block:\(choice.key)"
        case .fitness: "fitness"
        case .climbs: "climbs"
        case .injuries: "injuries"
        case .race(let id): "race:\(id ?? "next")"
        }
    }
}

public struct DeskPlaces: Equatable, Sendable {
    struct Place: Equatable, Sendable {
        var pane: DeskPane
        var page: DeskPage?
    }

    public private(set) var pane: DeskPane
    /// Panes shown so far: they are kept, so each stands where it was left.
    public private(set) var visited: Set<DeskPane>
    private var pages: [DeskPane: DeskPage] = [:]
    private var back: [Place] = []
    private var forward: [Place] = []
    /// The last step was down a list.
    private var isSelecting = false

    public init(_ pane: DeskPane = .today) {
        self.pane = pane
        visited = [pane]
    }

    public func page(_ pane: DeskPane) -> DeskPage? { pages[pane] }
    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }
    public var title: String { pages[pane]?.title ?? pane.title }

    /// From the sidebar: the pane as it was left. Asked for again while it
    /// shows, its first page.
    public mutating func show(_ pane: DeskPane) {
        go(Place(pane: pane, page: pane == self.pane ? nil : pages[pane]))
    }

    public mutating func open(_ page: DeskPage, in pane: DeskPane? = nil) {
        go(Place(pane: pane ?? self.pane, page: page))
    }

    /// A row picked in a pane's own list. The next one takes its place, so
    /// going down a list is one step back.
    public mutating func select(_ page: DeskPage) {
        guard isSelecting else {
            open(page)
            isSelecting = true
            return
        }
        pages[pane] = page
        forward = []
    }

    public mutating func goBack() {
        guard let last = back.popLast() else { return }
        forward.append(here)
        set(last)
    }

    public mutating func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(here)
        set(next)
    }

    private var here: Place { Place(pane: pane, page: pages[pane]) }

    private mutating func go(_ place: Place) {
        guard place.pane != pane || place.page?.key != pages[pane]?.key else { return }
        back.append(here)
        // Enough for a morning's reading; a window can stay open for weeks.
        if back.count > 60 { back.removeFirst() }
        forward = []
        set(place)
    }

    private mutating func set(_ place: Place) {
        isSelecting = false
        pane = place.pane
        visited.insert(place.pane)
        pages[place.pane] = place.page
    }
}
