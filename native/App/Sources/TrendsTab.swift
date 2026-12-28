// The Trends tab, and the training week opened from the top of Program (native
// frames, decisions 3 and 4). The screens and their words are the Mac app's;
// here is only the way in. Read-only, and nothing here is needed to log a set.

import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

struct TrendsTab: View {
    enum Page: String, Hashable, Identifiable {
        case lifts, body, season, zones
        var id: String { rawValue }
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
                                 openLifts: { page = .lifts }, openBody: { page = .body },
                                 openSeason: { page = .season }, openZones: { page = .zones })
                .toolbarBackground(Theme.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .navigationDestination(item: $page) { page in
                    Group {
                        switch page {
                        case .lifts: TrendsScreen(reads: reads, timeZone: zone, unit: unit, weeks: 26, reload: reload)
                        case .body: BodySignals(reads: reads, timeZone: zone, unit: unit, reload: reload)
                        case .season:
                            SeasonScreen(reads: reads, timeZone: zone, unit: unit, today: day.today,
                                         calendarFrom: day.adding(-14), calendarTo: day.adding(28), reload: reload)
                        case .zones: RunningZonesScreen(reads: reads, timeZone: zone, reload: reload)
                        }
                    }
                    .background(Theme.paper)
                    .pageTitle(opened: true)
                    .toolbarBackground(Theme.paper, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                }
        }
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
    }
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

    var body: some View {
        RunReadsView(isSheet: true) { reads, zone, reload in
            WeekScreen(reads: reads, timeZone: zone, reload: reload)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .background(Theme.paper)
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
    }
}
