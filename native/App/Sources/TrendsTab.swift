// The Trends tab, and the training week opened from the top of Program (native
// frames, decisions 3 and 4). The screens and their words are the Mac app's;
// here is only the way in. Read-only, and nothing here is needed to log a set.

import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

struct TrendsTab: View {
    enum Page: Hashable, Identifiable {
        case lift(OpenLift), lifts, load, running, body, season
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @State private var page: Page?

    /// The made-up season has its own today, or its planned days are all past.
    private static var now: Date {
        #if DEBUG
        if AppModel.isFixture { return FixtureReads.now }
        #endif
        return Date()
    }

    var body: some View {
        RunReadsView { reads, zone, reload in
            let day = AccountDay(Self.now, zone)
            let unit = model.settings.unit
            TrainingTrendsScreen(reads: reads, timeZone: zone, unit: unit, today: day.today, reload: reload,
                                 openLift: { page = .lift(OpenLift(id: $0, name: $1)) }, openLifts: { page = .lifts },
                                 openLoad: { page = .load }, openRunning: { page = .running }, openBody: { page = .body },
                                 openSeason: { page = .season })
                .paperBar()
                .navigationDestination(item: $page) { page in
                    Group {
                        switch page {
                        case .lift(let lift): LiftPageStub(lift: lift)
                        case .lifts: AllLiftsPage(reads: reads, zone: zone, unit: unit, today: day.today, reload: reload)
                        case .load: TrainingLoadScreen(reads: reads, timeZone: zone, today: day.today, reload: reload)
                        case .running: RunningPage(reads: reads, zone: zone, today: day.today, reload: reload)
                        case .body:
                            // Twenty-eight days ending today; a day early on the
                            // instant, so no zone's first day is cut.
                            WellnessScreen(reads: reads, timeZone: zone, unit: unit, today: day.today, since: day.adding(-27),
                                           weighedSince: Self.now.addingTimeInterval(-29 * 86_400).ISO8601Format(), reload: reload)
                        case .season:
                            SeasonScreen(reads: reads, timeZone: zone, unit: unit, today: day.today,
                                         calendarFrom: day.adding(-14), calendarTo: day.adding(28), reload: reload)
                        }
                    }
                    .openedPage()
                }
        }
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
    }
}

struct OpenLift: Hashable, Identifiable {
    let id: String
    let name: String
}

/// STUB: Record's page of one lift goes here, opened by the exercise's id.
private struct LiftPageStub: View {
    let lift: OpenLift

    var body: some View {
        ScrollView {
            Text(lift.name).font(Words.title).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading).padding(Theme.gutter)
        }
        .navigationTitle("Lift")
    }
}

/// These two open a page of their own, so each holds what it opened: a second
/// one set on the tab would replace the first instead of going on top.
private struct AllLiftsPage: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    @State private var lift: OpenLift?

    var body: some View {
        TrendsScreen(reads: reads, timeZone: zone, unit: unit, today: today, weeks: 26, reload: reload,
                     openLift: { lift = OpenLift(id: $0, name: $1) })
            .navigationDestination(item: $lift) { LiftPageStub(lift: $0).openedPage() }
    }
}

private struct RunningPage: View {
    let reads: RunReads.Source
    let zone: TimeZone
    let today: String
    let reload: Int
    @State private var zones = false

    var body: some View {
        RunningTrendsScreen(reads: reads, timeZone: zone, today: today, reload: reload, openZones: { zones = true })
            .navigationDestination(isPresented: $zones) { RunningZonesScreen(reads: reads, timeZone: zone, reload: reload).openedPage() }
    }
}

private extension View {
    func paperBar() -> some View {
        toolbarBackground(Theme.paper, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
    }

    func openedPage() -> some View { background(Theme.paper).pageTitle(opened: true).paperBar() }
}

/// Program's way into the whole week, lifting and running together.
struct TrainingWeekRow: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Text("Your training week").font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    Text("Lifting and running, day by day, with totals").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("open-training-week")
    }
}

struct TrainingWeekSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    var body: some View {
        RunReadsView(isSheet: true) { reads, zone, reload in
            WeekScreen(reads: reads, timeZone: zone, unit: model.settings.unit, reload: reload)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .background(Theme.paper)
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
    }
}
