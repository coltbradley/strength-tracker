// The Year page (StrengthUI's `TrainingYearScreen`) on the phone. It needs
// nothing, so any screen inside a NavigationStack can open it: `YearView()`.

import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

struct YearView: View {
    @Environment(AppModel.self) private var model
    @State private var reads: RunReads.Source?
    /// The account's calendar, never the phone's.
    @State private var zone: TimeZone?
    @State private var asked = false
    @State private var reload = 0
    @State private var page: DeskPage?

    var body: some View {
        Group {
            if let reads, let zone {
                TrainingYearScreen(reads: reads, timeZone: zone, unit: model.settings.unit, today: AccountDay(TrendsTab.now, zone).today,
                                   startsOn: model.settings[SettingKeys.weekStartsOn],
                                   hasUnsent: model.counts.pending + model.counts.dead + model.counts.held > 0, reload: reload) { page = $0 }
                    .refreshable { reload += 1 }
                    .navigationDestination(item: $page) { opened($0, reads, zone) }
            } else if asked {
                ContentUnavailableView {
                    Label("Nothing to show yet", systemImage: "icloud.slash")
                } description: {
                    Text("This needs a connection the first time. Your workouts do not.")
                } actions: {
                    Button("Try again") { Task { await open() } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.paper)
        .pageTitle(opened: true)
        .toolbarBackground(Theme.paper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
        .task { if zone == nil { await open() } }
    }

    private func open() async {
        reads = RunReads.source(for: model)
        let source = reads
        if let saved = AccountDay.zone(await SavedCopy.of { await source?.accountTimeZone() }), !Task.isCancelled { zone = saved }
        let answer = AccountDay.zone(await source?.accountTimeZone())
        guard !Task.isCancelled else { return }
        asked = true
        guard let answer else { return }
        if let zone, zone != answer { reload += 1 }
        zone = answer
    }

    @ViewBuilder private func opened(_ page: DeskPage, _ reads: RunReads.Source, _ zone: TimeZone) -> some View {
        switch page {
        case .session(let id): SessionDetailView(id: id)
        case .activity(let id): ActivityScreen(reads: reads, id: id, timeZone: zone, reload: reload).routeMaps().background(Theme.paper).pageTitle(opened: true)
        default: EmptyView()
        }
    }
}
