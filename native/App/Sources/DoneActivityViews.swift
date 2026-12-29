// The runs and ski days a watch recorded, beside the lifting on Today: a word in
// the week strip and a quiet line that opens the day. What it says is decided in
// StrengthPresentation (DoneActivities.swift).
//
// Lifting never waits on any of it, as with a coach's planned runs
// (RunningPlanViews.swift): it is read in a task of its own, with no answer
// nothing is drawn, and it never counts a lifting day as done.

import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

@MainActor @Observable
final class DoneActivitySide {
    /// Named here so a lifting screen need not import the presentation module.
    typealias Days = [String: [DoneActivity]]

    private(set) var days: Days = [:]
    private(set) var source: RunReads.Source?
    private(set) var zone: TimeZone?
    private(set) var owner: String?
    private var lastRead = LastRead()
    /// The newest activity read: another one makes the last run's line old.
    private(set) var newest: String?
    /// What the latest run said, for its row.
    private(set) var status: RunStatus?

    /// `isShownAgain`: the page came back into sight, and what was read a moment ago stands.
    func load(_ app: AppModel, isShownAgain: Bool = false) async {
        let key = app.readKey
        if isShownAgain, lastRead.holds(key) { return }
        if owner != app.account?.ownerId {
            // One person's days are never drawn for another.
            owner = app.account?.ownerId
            days = [:]
            newest = nil
            status = nil
            self.source = nil
        }
        guard let source = RunReads.source(for: app) else { return }
        self.source = source
        // The account's own calendar, never the phone's in its place.
        guard let zone = AccountDay.zone(await source.accountTimeZone()), !Task.isCancelled else { return }
        guard let page = await source.activities(limit: 30), !Task.isCancelled else { return }
        self.zone = zone
        days = DoneActivities.byDay(page.value, timeZone: zone)
        newest = page.value.activities.first?.id
        lastRead.keep(key)
    }

    /// Yesterday's run, where there is something to say of it.
    func yesterday(_ today: String) -> DoneActivity? { DoneActivities.yesterday(days, status, today: today) }

    /// Beside the rows, which never wait for it.
    func loadStatus() async {
        guard newest != nil, let source, let owner else { return }
        let answer = await source.runStatus(id: nil)
        if !Task.isCancelled, self.owner == owner, let answer { status = answer.value }
    }
}

/// What was done on one day, one line each. Nothing when there was nothing.
struct DoneActivityRows: View {
    let items: [DoneActivity]
    let source: RunReads.Source?
    let zone: TimeZone?
    var title = "Recorded today"
    var status: RunStatus?

    @State private var open: DoneActivity?

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                Text(title).eyebrow(weight: .bold)
                ForEach(items) { row($0) }
            }
            .padding(.top, Tokens.s4)
            .sheet(item: $open) { page($0) }
        }
    }

    private func row(_ item: DoneActivity) -> some View {
        Button { open = item } label: {
            HStack(spacing: Tokens.s5) {
                Image(systemName: item.symbol).foregroundStyle(Theme.textDim).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Text(verbatim: GivenNames.current.title(ofActivity: item.id, item.title)).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                    if item.id == status?.activityId, let found = RunStatusLine.finding(status) {
                        Text(found).font(Typeface.sans(15)).foregroundStyle(Theme.text)
                    }
                    if let facts = item.facts { Text(facts).font(Typeface.sans(15)).foregroundStyle(Theme.textDim) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("done-activity-\(item.id)")
    }

    @ViewBuilder private func page(_ item: DoneActivity) -> some View {
        if let source, let zone {
            NavigationStack {
                ActivityScreen(reads: source, id: item.id, timeZone: zone, reload: 0)
                    .background(Theme.paper)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { open = nil } } }
            }
            .staysUpright()
            .routeMaps()
        }
    }
}

extension View {
    /// The app's map, colours and fuel log for the endurance pages. Set outside the
    /// navigation stack: a pushed page does not see what is set inside it.
    func routeMaps() -> some View {
        environment(\.routeMap) { AnyView(RunMap(asked: $0)) }
            .environment(\.renameActivity) { AnyView(RenameSheet(.activity, id: $0, title: $1)) }
            .environment(\.skiMap) { SkiGround.pack(for: $0) }
            .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
            .modifier(FuelDeskModifier())
    }
}
