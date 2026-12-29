// A running coach's plan beside the lifting on Program and Today (ST-53;
// frames P2a, P2b, P3 and P4). What it says is decided in StrengthPresentation
// (PlanWeek.swift); this file lays it out and carries the two answers the
// athlete can give here: withdraw, and copy a message.
//
// Lifting never waits on any of it. Each screen loads its own plan first and
// this in a task of its own; with no answer, nothing here is drawn.

import StrengthPresentation
import StrengthReads
import StrengthUI
import SwiftUI
import UIKit

/// The running side of one screen.
@MainActor @Observable
final class RunningPlanSide {
    /// Named here so a lifting screen need not import the presentation module.
    typealias Today = PlanToday

    /// nil until an answer, or when there never was one.
    private(set) var answer: Cached<RunningPlanState>?
    /// Other weeks of the plan, by their Monday. A shown week can lie across two.
    private var weeks: [String: Cached<RunningPlanState>] = [:]
    /// The Mondays asked for, answered or not.
    private var tried: Set<String> = []
    /// The days on screen.
    private var wanted: [String] = []
    /// The first read has finished, answered or not.
    private(set) var asked = false
    private(set) var source: RunReads.Source?
    private(set) var zone: TimeZone?
    /// The server's word on today.
    private(set) var picture: TrainingPicture?
    /// The same with its age, for the line on Today. nil when nothing answered.
    private(set) var told: Cached<TrainingPicture>?
    private(set) var askedHold = false
    /// Withdrawn here: a saved answer from before it must not bring it back.
    private var withdrawn: String?
    private var lastRead = LastRead()

    var importing = false
    var withdrawing: PlanWithdrawal?

    /// `days` are the ones shown; `verdict` also reads whether the server holds running today.
    /// `isShownAgain`: the page came back into sight, and reads only what is not known from a moment ago.
    func load(_ app: AppModel, days: [String]? = nil, verdict: Bool = false, isShownAgain: Bool = false) async {
        if let days { wanted = days }
        let key = app.readKey
        if isShownAgain, lastRead.holds(key) { return }
        guard let source = RunReads.source(for: app) else { return }
        self.source = source
        async let told = Self.told(source, verdict)
        let new = await source.runningPlan(week: 0)
        guard !Task.isCancelled else { return }
        if let new, isCurrent(new) { answer = new }
        asked = true
        if zone == nil { zone = AccountDay.zone(await source.accountTimeZone()) }
        if verdict { keepVerdict(await told, app) }
        await loadOthers()
        if !Task.isCancelled { lastRead.keep(key) }
    }

    private func isCurrent(_ new: Cached<RunningPlanState>) -> Bool {
        new.stale == nil || withdrawn == nil || new.value.live?.id != withdrawn
    }

    /// Other days are on screen now.
    func show(_ days: [String]) {
        wanted = days
        Task { await loadOthers() }
    }

    /// The plan's weeks that hold the days on screen, besides the account's own.
    private func loadOthers() async {
        guard let source, let base = answer?.value.weekStart else { return }
        for monday in ProgramWeek.mondays(wanted) where monday != base {
            guard !Task.isCancelled else { return }
            guard let offset = ProgramWeek.offset(monday, from: base) else { continue }
            let new = await source.runningPlan(week: offset)
            guard !Task.isCancelled else { return }
            // Weeks are asked for by distance, so the answer says which one it is.
            if let new, new.value.weekStart == monday, isCurrent(new) { weeks[monday] = new }
            tried.insert(monday)
        }
    }

    private func keepVerdict(_ new: Cached<TrainingPicture>?, _ app: AppModel) {
        guard !Task.isCancelled else { return }
        told = new.map { Cached(value: Self.demo($0.value, day: day(device: app.localDate)), fetchedAt: $0.fetchedAt, stale: $0.stale) }
        // What was held stays held when nothing answered.
        picture = PlanToday.picture(told) ?? picture
        askedHold = true
    }

    private static func told(_ source: RunReads.Source, _ wanted: Bool) async -> Cached<TrainingPicture>? {
        wanted ? await source.picture() : nil
    }

    static func picture(_ source: RunReads.Source, day: String) async -> TrainingPicture? {
        PlanToday.picture(await source.picture()).map { demo($0, day: day) }
    }

    /// `day` is only for the demo, whose made-up answer has a day of its own.
    private static func demo(_ picture: TrainingPicture, day: String) -> TrainingPicture {
        #if DEBUG
        if AppModel.isFixture {
            var demo = picture
            demo.asOf = day
            if ProcessInfo.processInfo.arguments.contains("-run-held") {
                demo.runningHold = .held(Verdict(row: 4, sentence: "Hold running: left shin 4/10 today.", side: "running",
                                                 params: VerdictFacts(site: "left shin", nrs: 4, day: day)))
            }
            return demo
        }
        #endif
        return picture
    }

    func day(device: String) -> String {
        guard let answer else { return device }
        return PlanToday.day(answer.value, saved: answer.stale != nil, device: device)
    }

    func week(device: String) -> PlanWeekModel? {
        answer.map { PlanWeekModel.build($0.value, today: day(device: device), zone: zone) }
    }

    private var states: [Cached<RunningPlanState>] { [answer].compactMap { $0 } + Array(weeks.values) }

    /// What the plan says about these days. nil: no answer about a plan at all.
    func shown(_ days: [String], device: String) -> ShownRuns? {
        guard answer != nil else { return nil }
        return ShownRuns.build(days, from: states.map(\.value), today: day(device: device))
    }

    /// A part of these days has not been asked for yet.
    func isReading(_ days: [String]) -> Bool {
        ProgramWeek.mondays(days).contains { $0 != answer?.value.weekStart && !tried.contains($0) }
    }

    /// A saved answer behind these days, when there is one.
    func saved(_ days: [String]) -> Cached<RunningPlanState>? {
        states.first { state in state.stale != nil && days.contains { state.value.covers($0) } }
    }

    func strip(_ days: [String], device: String) -> [String: String] { shown(days, device: device)?.strip ?? [:] }

    func today(device: String) -> PlanToday? {
        answer.flatMap { PlanToday.build($0.value, day: day(device: device), picture: picture, asked: askedHold) }
    }

    /// The plan has something to say about `date`, a run or an unread day.
    func speaks(on date: String) -> Bool {
        states.first { $0.value.covers(date) }.map { PlanToday.build($0.value, day: date, picture: nil) != nil } ?? false
    }

    func withdraw() async throws {
        guard let source, let live = answer?.value.live else { return }
        try await source.withdrawPlan(id: live.id)
        withdrawn = live.id
        if let state = answer?.value { answer?.value = PlanWeekModel.withdrawn(state) }
        for (monday, held) in weeks { weeks[monday]?.value = PlanWeekModel.withdrawn(held.value) }
    }
}

// MARK: - Program

/// The week's planned runs, the plan's card, and the way in when there is none.
struct RunningPlanSection: View {
    @Environment(AppModel.self) private var model
    @Bindable var running: RunningPlanSide
    /// The days Program shows, and how many weeks from this one they are.
    let days: [String]
    let away: Int
    /// The month lists a day's runs itself.
    var showsRuns = true

    var body: some View {
        let week = running.week(device: model.localDate)
        let shown = running.shown(days, device: model.localDate)
        VStack(alignment: .leading, spacing: Tokens.s6) {
            if showsRuns, let shown, week?.card != nil || !shown.days.isEmpty { runs(shown) }
            if let card = week?.card { planCard(card) }
            if running.asked && week?.card == nil && week?.draft == nil {
                Button { running.importing = true } label: {
                    HStack {
                        Text("Bring in a running plan").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(Theme.textDim)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("running-plan-bring-in")
            }
        }
    }

    func runs(_ shown: ShownRuns) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Planned runs").eyebrow(Theme.accent, weight: .bold).padding(.top, Tokens.s4)
            if let saved = running.saved(days), let stale = saved.stale { StaleNote(stale: stale, asOf: saved.fetchedAt) }
            if running.isReading(days) {
                ProgressView()
            } else if let note = shown.note(away: away) {
                Text(note).font(Words.plain).foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier("planned-runs-note")
            }
            ForEach(shown.days) { PlannedDayRow(day: $0, today: running.day(device: model.localDate)) }
        }
    }

    func planCard(_ card: PlanWeekCard) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Running plan").eyebrow(weight: .bold)
                    Spacer(minLength: Tokens.s4)
                    SourceMark(text: card.source)
                }
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text("Running plan").eyebrow(weight: .bold)
                    SourceMark(text: card.source)
                }
            }
            Text(card.facts).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                .accessibilityIdentifier("running-plan-facts")
            ForEach(Array(card.unread.enumerated()), id: \.offset) { _, item in
                Text(verbatim: "Not read from the plan: \(item)").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            }
            Text(PlanWeekCard.rule).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Tokens.s6) { actions }
                VStack(alignment: .leading, spacing: Tokens.s2) { actions }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
    }

    @ViewBuilder
    var actions: some View {
        Button("Import new version") { running.importing = true }
            .buttonStyle(KeyButtonStyle(size: 16)).fixedSize()
            .accessibilityIdentifier("running-plan-import")
        Button("Withdraw") { running.withdrawing = running.answer?.value.live.map { PlanWithdrawal(sourceLabel: $0.sourceLabel) } }
            .buttonStyle(LinkButtonStyle(color: Theme.textDim)).fixedSize()
            .accessibilityIdentifier("running-plan-withdraw")
    }
}

/// "Tue 8 Dec", then each run with whose plan it is.
struct PlannedDayRow: View {
    let day: PlanWeekDay
    /// The account's day.
    let today: String
    @State private var open: PlannedRun?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Rectangle().fill(Theme.ruleHair).frame(height: 1)
            Text(day.title).eyebrow(day.isToday ? Theme.accent : Theme.textDim, size: 12, weight: .bold)
            ForEach(day.runs) { run in
                Button { open = run.planned } label: {
                    HStack(spacing: Tokens.s4) {
                        VStack(alignment: .leading, spacing: Tokens.s1) {
                            (Text("Run ").font(Typeface.sans(16, .bold)) + Text(verbatim: run.detail).font(Typeface.sans(16)))
                                .foregroundStyle(Theme.text)
                            SourceMark(text: run.source)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(Theme.textDim).accessibilityHidden(true)
                    }
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("planned-run-\(day.id)")
            }
            if let unread = day.unread {
                Text(unread).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .plannedRunPage($open, today: today)
    }
}

/// The lock and "From Hollis Running": this is the coach's, not the app's.
struct SourceMark: View {
    let text: String

    var body: some View {
        HStack(spacing: Tokens.s2) {
            Image(systemName: "lock").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
            Text(verbatim: text).font(Typeface.mono(12)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(Theme.textDim)
        .accessibilityElement(children: .combine)
    }
}

/// A draft that waits for a yes or no. The whole card opens it.
struct RunningPlanDraftCard: View {
    let draft: PlanWeekDraft
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Tokens.s6) {
                VStack(alignment: .leading, spacing: Tokens.s3) {
                    Text("Running plan · Not live yet").eyebrow(Theme.accent, weight: .bold)
                    Text("Is this your coach’s plan?").font(Typeface.sans(22, .bold)).foregroundStyle(Theme.text)
                    SourceMark(text: draft.source)
                    Text(draft.facts).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textDim)
                    .accessibilityHidden(true)
            }
            .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("running-plan-draft")
    }
}

/// Withdrawing asks first (frame P2b).
struct WithdrawPlanSheet: View {
    @Environment(\.dismiss) private var dismiss
    let question: PlanWithdrawal
    let withdraw: () async throws -> Void
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                Text("Withdraw the running plan").eyebrow(Theme.accent, weight: .bold)
                Text(verbatim: question.title).font(Typeface.sans(24, .heavy, relativeTo: .title2)).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("withdraw-title")
                ForEach(PlanWithdrawal.lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                        Text("–").accessibilityHidden(true)
                        Text(line)
                    }
                    .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                }
                if let error {
                    Text(error).font(Typeface.sans(15)).foregroundStyle(Theme.danger)
                        .accessibilityIdentifier("withdraw-error")
                }
                Button(busy ? "Withdrawing…" : error == nil ? "Withdraw plan" : "Try again") { Task { await act() } }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 18, enabled: !busy))
                    .disabled(busy)
                    .accessibilityIdentifier("withdraw-confirm")
                Button("Keep it") { dismiss() }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                    .disabled(busy)
                    .accessibilityIdentifier("withdraw-keep")
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s9)
        }
        .background(Theme.paper.ignoresSafeArea())
        .presentationDetents([.fraction(0.65), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    private func act() async {
        busy = true
        defer { busy = false }
        do {
            try await withdraw()
            dismiss()
        } catch {
            self.error = PlanWeekText.failure(error)
        }
    }
}

/// The three sheets Program opens for the running plan. Coach opens after the
/// import closes: one sheet cannot open over another that is leaving.
struct RunningPlanSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @Bindable var running: RunningPlanSide
    /// The plan may have changed: what else shows it reads it again.
    var changed: () -> Void = {}
    @State private var coachNext = false
    @State private var showCoach = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $running.importing, onDismiss: afterImport) {
                if let source = running.source {
                    PlanImportSheet(state: running.answer?.value ?? empty, source: source, openCoach: {
                        coachNext = true
                        running.importing = false
                    }, changed: reload)
                }
            }
            .sheet(item: $running.withdrawing) { question in
                WithdrawPlanSheet(question: question) {
                    do {
                        try await running.withdraw()
                    } catch {
                        // It may have landed without an answer: ask again.
                        reload()
                        throw error
                    }
                    reload()
                }
            }
            // Claude may have written a draft in there.
            .sheet(isPresented: $showCoach, onDismiss: reload) { CoachView() }
    }

    /// No answer yet about a plan: the ways in still work.
    private var empty: RunningPlanState {
        RunningPlanState(today: model.localDate, weekStart: Dates.weekStart(model.localDate) ?? model.localDate)
    }

    private func afterImport() {
        guard coachNext else { return }
        coachNext = false
        showCoach = true
    }

    private func reload() {
        model.glance.planChanged(model)
        changed()
        Task { await running.load(model) }
    }
}

// MARK: - Today

/// The safety line above everything else, because it is about today.
struct RunHoldLine: View {
    let hold: PlanHold

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger).accessibilityLabel("Safety")
            Text(verbatim: hold.sentence).foregroundStyle(Theme.text)
        }
        .font(Typeface.sans(20, .bold, relativeTo: .title3))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("run-hold")
    }
}

/// Today's planned run, and on a hold the message to send (frames P3 and P4).
struct RunningTodayCard: View {
    let today: PlanToday
    @Environment(AppModel.self) private var model
    @State private var copied = false
    @State private var open: PlannedRun?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            if today.holdUnknown != nil { RunHoldUnknown() }
            ForEach(today.runs) { run in runCard(run) }
            if let unread = today.unread { unreadCard(unread) }
            if let hold = today.hold { messageCard(hold) }
        }
        .padding(.top, Tokens.s4)
        .plannedRunPage($open, today: open?.content.plannedOn ?? "")
    }

    func runCard(_ run: PlanTodayRun) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(today.hold == nil ? "Today · Run" : "Today · Run · On hold").eyebrow(weight: .bold)
                .accessibilityIdentifier("today-run")
            Text(verbatim: run.title).font(Typeface.sans(22, .bold, relativeTo: .title2)).foregroundStyle(Theme.text)
            if let facts = run.facts { Text(facts).font(Typeface.sans(15)).foregroundStyle(Theme.textDim) }
            // On a hold there is no run to choose an hour for.
            if today.hold == nil {
                RunOutlookView(reads: RunReads.source(for: model), run: run.planned, today: model.localDate, reload: model.readKey)
            }
            ForEach(run.steps) { PlannedStepRow(step: $0) }
            ForEach(Array(run.words.enumerated()), id: \.offset) { _, words in
                Text(verbatim: words).font(Typeface.sans(16)).foregroundStyle(Theme.text)
            }
            SourceMark(text: run.source)
            Button("Open run") { open = run.planned }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("open-planned-run")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
        .contentShape(Rectangle())
        .onTapGesture { open = run.planned }
        .overlay {
            if today.hold != nil { RoundedRectangle(cornerRadius: Tokens.radiusCard).stroke(Theme.danger, lineWidth: 1.5) }
        }
    }

    func unreadCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Today · Run").eyebrow(weight: .bold)
            Text(text).font(Typeface.sans(16)).foregroundStyle(Theme.text)
            if let source = today.source { SourceMark(text: source) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
    }

    func messageCard(_ hold: PlanHold) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("To send your coach").eyebrow(weight: .bold)
            Text(verbatim: "“\(hold.message)”").font(Typeface.sans(16)).foregroundStyle(Theme.text)
            Button(copied ? "Copied" : "Copy message") {
                UIPasteboard.general.string = hold.message
                copied = true
            }
            .buttonStyle(KeyButtonStyle())
            .accessibilityIdentifier("run-hold-copy")
            Text(PlanHold.rule).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
        .onChange(of: hold.message) { copied = false }
    }
}
