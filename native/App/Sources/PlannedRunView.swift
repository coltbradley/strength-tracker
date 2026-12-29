// One of a coach's planned runs, opened from Today or Program (ST-53): what the
// coach wrote, whose plan and which revision, and the finished run matched to
// it. Read-only: only the coach changes these runs. What it says is decided in
// StrengthPresentation (PlannedRunPage.swift).

import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI

extension View {
    /// Opens a planned run's page over this screen.
    func plannedRunPage(_ run: Binding<PlannedRun?>, today: String) -> some View {
        sheet(item: run) { PlannedRunSheet(run: $0, today: today) }
    }
}

struct PlannedRunSheet: View {
    let run: PlannedRun
    /// The account's day, as the screen it was opened from knows it.
    let today: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var zone: TimeZone?
    @State private var match: Cached<FinishedRun>?
    @State private var asked = false
    @State private var zones: AthleteZones?
    @State private var lately: [Fitness.ZonePace] = []
    @State private var hold: PlanHold?
    @State private var holdUnknown = false
    @State private var open: String?

    var body: some View {
        let page = PlannedRunPage.build(run, zone: zone)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    if let hold { RunHoldLine(hold: hold) } else if holdUnknown { RunHoldUnknown() }
                    head(page)
                    if hold == nil, match?.value.activity == nil {
                        RunOutlookView(reads: RunReads.source(for: model), run: run, today: today, reload: "")
                    }
                    if !page.steps.isEmpty { part("Steps") { ForEach(page.steps) { PlannedStepRow(step: $0) } } }
                    if let target = page.target { part("Target") { words(target) } }
                    if let meant = PlannedRunZone.build(run.content, zones: zones, lately: lately) {
                        part("In your zones") {
                            Text(meant.title).font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                            Text(meant.text).font(Typeface.sans(17)).foregroundStyle(Theme.text).accessibilityIdentifier("planned-run-zone")
                            Text(PlannedRunZone.source).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                        }
                    }
                    if let notes = page.notes { part("Notes") { words(notes) } }
                    if let bare = page.bare { Text(bare).font(Typeface.sans(16)).foregroundStyle(Theme.textDim) }
                    if asked { finished }
                    part("The plan") {
                        SourceMark(text: page.source)
                        if let plan = page.plan { Text(plan).font(Typeface.sans(16)).foregroundStyle(Theme.text) }
                        Text(PlanWeekCard.rule).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.gutter)
            }
            .accessibilityIdentifier("planned-run-page")
            .background(Theme.paper)
            .navigationTitle("Planned run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .navigationDestination(item: $open) { id in
                if let source = RunReads.source(for: model), let zone { ActivityScreen(reads: source, id: id, timeZone: zone, reload: 0) }
            }
        }
        .staysUpright()
        // Outside the navigation stack, as on Record.
        .routeMaps()
        .environment(\.screenColors, ScreenColors(page: Theme.paper, card: Theme.card))
        .task { await load() }
    }

    private func head(_ page: PlannedRunPage) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(page.day).eyebrow(weight: .bold)
            Text(verbatim: page.title).font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
                .accessibilityIdentifier("planned-run-title")
            if let facts = page.facts { Text(facts).font(Typeface.sans(16)).foregroundStyle(Theme.textDim) }
        }
    }

    private func part<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(title).eyebrow(weight: .bold)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
    }

    /// The coach's own, shown as text and never read as anything else.
    private func words(_ text: String) -> some View {
        Text(verbatim: text).font(Typeface.sans(17)).foregroundStyle(Theme.text).textSelection(.enabled)
    }

    @ViewBuilder private var finished: some View {
        switch PlannedRunDone.build(match, plannedOn: run.content.plannedOn, today: today, zone: zone) {
        case .run(let id, let title, let facts, let why):
            Button { open = id } label: {
                part("Done") {
                    HStack {
                        VStack(alignment: .leading, spacing: Tokens.s2) {
                            Text(verbatim: title).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                            Text(facts).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                            if let held = PlannedRunZone.held(run.content, match?.value) { Text(held).font(Typeface.sans(16)).foregroundStyle(Theme.text) }
                            Text(why).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if zone != nil { Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true) }
                    }
                    if let match, let stale = match.stale { StaleNote(stale: stale, asOf: match.fetchedAt) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(zone == nil)
            .accessibilityIdentifier("planned-run-done")
        case .note(let text):
            Text(text).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
        case nil:
            EmptyView()
        }
    }

    private func load() async {
        guard let source = RunReads.source(for: model) else { return }
        async let zone = source.accountTimeZone()
        async let match = source.finishedRun(for: run.id)
        // What was run is held against the zones it had; only a run to come needs those of now.
        async let own = run.content.plannedOn >= today ? source.runningZones()?.value.zones : nil
        let picture = run.content.plannedOn == today ? await RunningPlanSide.picture(source, day: today) : nil
        let answers = (AccountDay.zone(await zone), await match)
        guard !Task.isCancelled else { return }
        self.zone = answers.0
        self.match = answers.1
        self.zones = await own
        if run.content.plannedOn == today {
            hold = PlanToday.hold(picture, day: today, titles: [run.content.title])
            holdUnknown = PlanToday.holdIsUnknown(picture, day: today)
        }
        asked = true
        // Last, and only where the runs are already on this phone: one line is not worth reading a year for.
        guard zones != nil, let zone = answers.0, PlannedRunZone.wantsPace(run.content) else { return }
        if let found = await FitnessLoad.inZones(source, today: today, timeZone: zone, atMost: 5), !Task.isCancelled { lately = found.paces }
    }
}

struct PlannedStepRow: View {
    let step: PlanTodayStep

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.s6) {
                Text(step.name).eyebrow(size: 12).frame(minWidth: 96, alignment: .leading)
                Text(verbatim: step.detail).font(Typeface.sans(16)).foregroundStyle(Theme.text)
            }
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(step.name).eyebrow(size: 12)
                Text(verbatim: step.detail).font(Typeface.sans(16)).foregroundStyle(Theme.text)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The server did not say, so neither does the app: never a quiet all-clear.
struct RunHoldUnknown: View {
    var body: some View {
        Text(PlanHold.unknown).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            .accessibilityIdentifier("run-hold-unknown")
    }
}
