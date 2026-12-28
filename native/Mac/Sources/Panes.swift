// What each pane holds, and the pages that open on top of one.

import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import StrengthUI
import SwiftUI

/// What every pane is made with.
struct DeskContext {
    let account: MacAccount
    let reads: any MacReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let now: @Sendable () -> Date
    let reload: Int

    var day: AccountDay { AccountDay(now(), timeZone) }
}

struct PaneView: View {
    let pane: DeskPane
    let desk: Desk
    let desktop: DeskContext
    @Environment(\.paneIsShown) private var isShown

    var body: some View {
        let map = desk.maps[pane]
        ZStack {
            // Kept behind an open map, which moves its playhead when it closes.
            content.environment(\.paneIsShown, isShown && map == nil).kept(map == nil)
            if let map { RouteStage(map: map) { desk.closeMap(pane) }.id(map.id) }
        }
        .environment(\.openPage, OpenPage { desk.open($0) })
        .environment(\.openRace) { desk.open(.race($0)) }
        .environment(\.openFitness) { desk.open($0 == .climbs ? .climbs : .fitness) }
        .environment(\.openMap, OpenMapAction { desk.open($0) })
        .routeMaps()
    }

    private var content: some View {
        Group {
            if pane == .record {
                RecordScreen(reads: desktop.reads, timeZone: desktop.timeZone, today: desktop.day.today, reload: desktop.reload,
                             page: desk.places.page(.record), search: desk.searches, select: { desk.select($0) }) { page in
                    PageView(page: page, desktop: desktop)
                }
            } else {
                let page = desk.places.page(pane)
                ZStack {
                    PaneRoot(pane: pane, desk: desk, desktop: desktop).kept(page == nil)
                    if let page {
                        PageView(page: page, desktop: desktop).id(page.key).background(Theme.paper)
                    }
                }
            }
        }
    }
}

/// A pane before anything is opened on it.
struct PaneRoot: View {
    let pane: DeskPane
    let desk: Desk
    let desktop: DeskContext

    var body: some View {
        let d = desktop, day = d.day
        switch pane {
        case .today:
            TodayScreen(reads: d.reads, unit: d.unit, timeZone: d.timeZone, reload: d.reload, now: d.now) { desk.open($0) }
        case .program:
            ProgramPane(reads: d.reads, account: d.account, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload,
                        opened: { desk.plan = $0 })
        case .record:
            EmptyView()
        case .trends:
            TrainingTrendsScreen(
                reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload,
                openLift: { id, name in desk.open(.lift(id: id, name: name)) }, openStrength: { desk.open(.strength) },
                openLoad: { desk.open(.load) }, openRunning: { desk.open(.running) }, openFitness: { desk.open(.fitness) }, openBody: { desk.open(.body) },
                openYear: { desk.open(.year) }, openBothSides: { desk.open(.bothSides) })
        case .runs:
            EnduranceScreen(reads: d.reads, timeZone: d.timeZone, reload: d.reload)
        case .season:
            SeasonScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload)
        }
    }
}

/// One page, the same from whichever pane it was opened.
struct PageView: View {
    let page: DeskPage
    let desktop: DeskContext
    @Environment(\.openPage) private var openPage
    @AppStorage(PlanBoard.weekStartKey) private var weekStartsOn = PlanBoard.monday

    var body: some View {
        let d = desktop, day = d.day, open = openPage
        switch page {
        case .session(let id):
            SessionScreen(reads: d.reads, id: id, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload) { open(.lift(id: $0, name: $1)) }
        case .activity(let id):
            ActivityScreen(reads: d.reads, id: id, timeZone: d.timeZone, reload: d.reload)
        case .lift(let id, let name):
            LiftScreen(reads: d.reads, id: id, name: name, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload) { open(.session($0)) }
        case .allLifts:
            TrendsScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, weeks: 26, reload: d.reload) { open(.lift(id: $0, name: $1)) }
        case .strength:
            StrengthScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload,
                           openLift: { open(.lift(id: $0, name: $1)) }, openLifts: { open(.allLifts) }, openBlock: { open(.block(name: $0.name, choice: $0.choice)) })
        case .block(let name, let choice):
            BlockReportScreen(reads: d.reads, name: name, choice: choice, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload) { open(.lift(id: $0, name: $1)) }
        case .load:
            TrainingLoadScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload)
        case .running:
            RunningTrendsScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload) { open(.zones) }
        case .fitness:
            FitnessScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload, openRun: { open(.activity($0)) }, openClimbs: { open(.climbs) }, openZones: { open(.zones) })
        case .climbs:
            ClimbsScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload) { open(.activity($0)) }
        case .injuries:
            InjuryTimelineScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload)
        case .bothSides:
            BothSidesScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload)
        case .zones:
            RunningZonesScreen(reads: d.reads, timeZone: d.timeZone, reload: d.reload)
        case .body:
            WellnessScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, now: d.now(), reload: d.reload) { open(.injuries) }
        case .year:
            TrainingYearScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, startsOn: weekStartsOn, reload: d.reload) { open($0) }
        case .race(let id):
            RaceScreen(reads: d.reads, id: id, timeZone: d.timeZone, today: day.today, reload: d.reload) { open(.activity($0)) }
        }
    }
}
