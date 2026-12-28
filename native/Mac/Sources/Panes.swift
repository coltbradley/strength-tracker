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

    var body: some View {
        Group {
            if pane == .record {
                RecordScreen(reads: desktop.reads, timeZone: desktop.timeZone, today: desktop.day.today, reload: desktop.reload,
                             page: desk.places.page(.record), search: desk.searches, select: { desk.places.select($0) }) { page in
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
        .environment(\.openPage, OpenPage { desk.places.open($0) })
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
            TodayScreen(reads: d.reads, unit: d.unit, timeZone: d.timeZone, reload: d.reload)
        case .program:
            ProgramPane(reads: d.reads, account: d.account, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload)
        case .record:
            EmptyView()
        case .trends:
            TrainingTrendsScreen(
                reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, reload: d.reload,
                openLift: { id, name in desk.places.open(.lift(id: id, name: name)) }, openLifts: { desk.places.open(.allLifts) },
                openLoad: { desk.places.open(.load) }, openRunning: { desk.places.open(.running) }, openBody: { desk.places.open(.body) })
        case .runs:
            EnduranceScreen(reads: d.reads, timeZone: d.timeZone, reload: d.reload)
        case .season:
            SeasonScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, calendarFrom: day.adding(-14),
                         calendarTo: day.adding(28), reload: d.reload)
        }
    }
}

/// One page, the same from whichever pane it was opened.
struct PageView: View {
    let page: DeskPage
    let desktop: DeskContext
    @Environment(\.openPage) private var openPage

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
        case .load:
            TrainingLoadScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload)
        case .running:
            RunningTrendsScreen(reads: d.reads, timeZone: d.timeZone, today: day.today, reload: d.reload) { open(.zones) }
        case .zones:
            RunningZonesScreen(reads: d.reads, timeZone: d.timeZone, reload: d.reload)
        case .body:
            // Twenty-eight days ending today; a day early on the instant, so
            // no zone's first day is cut.
            WellnessScreen(reads: d.reads, timeZone: d.timeZone, unit: d.unit, today: day.today, since: day.adding(-27),
                           weighedSince: d.now().addingTimeInterval(-29 * 86_400).ISO8601Format(), reload: d.reload)
        }
    }
}
