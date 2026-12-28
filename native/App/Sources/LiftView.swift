// One lift's page: its estimated max, its sessions and its records. It needs
// only the exercise's id, so any screen inside a NavigationStack can open it.
// Which numbers, and every word of them, is `LiftPage`.

import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

struct LiftView: View {
    @Environment(AppModel.self) private var model
    let exerciseId: String
    /// nil while not known; looked up here.
    @State private var name: String?
    @State private var nameFailed = false
    @State private var board: GoalBoard

    @State private var records: Cached<LiftRecords>?
    @State private var sets: Cached<LiftSets>?
    @State private var weeks: Cached<[String: Int]>?
    @State private var read = false

    @State private var openSession: String?

    /// `board`: the goals already on screen, so a change here shows there too.
    init(exerciseId: String, name: String? = nil, board: GoalBoard? = nil) {
        self.exerciseId = exerciseId
        _name = State(initialValue: name)
        _board = State(initialValue: board ?? GoalBoard())
    }

    var unit: LoadUnit { model.settings.unit }

    /// This phone's log is laid over the sets, so one just logged is here too.
    var page: LiftPage {
        _ = model.logRevision
        let log = (try? model.account?.log.all()) ?? []
        let facts = LiftFacts(records: records?.value, sets: sets, weeks: weeks?.value, goalKg: board.goal(exerciseId)?.targetE1rmKg,
                              exerciseId: exerciseId, log: log)
        return LiftPage.build(facts, unit: unit, today: model.localDate, timeZone: .current)
    }

    var body: some View {
        let page = self.page
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                header(page)
                if let chart = page.chart { LiftChartView(chart: chart).cardStyle(radius: Tokens.radiusCard) }
                if read, let source = model.account?.records {
                    LiftGoalRow(exerciseId: exerciseId, latestKg: records?.value.recentE1rms.first?.bestE1rmKg, board: board, unit: unit, source: source)
                }
                LiftSessionsCard(sessions: page.sessions, shown: 5) { openSession = $0 }
                if let weeks = page.weeks { SetWeeksView(weeks: weeks).cardStyle(radius: Tokens.radiusCard) }
                LiftRecordsCard(page: page)
                if records?.value.truncated == true { dim(RecordWords.longLog) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationTitle("Lift")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openSession) { SessionDetailView(id: $0) }
        .task { await load() }
        .onChange(of: model.localRevision) { Task { await load() } }
        .refreshable { await load() }
    }

    // MARK: The number

    @ViewBuilder
    func header(_ page: LiftPage) -> some View {
        Text(name ?? (nameFailed ? Records.unnamed : " ")).font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
        if name == nil, nameFailed { dim("Couldn’t load this lift’s name.") }
        if let records, let stale = records.stale { StaleNote(stale: stale, asOf: records.fetchedAt) }
        else if let sets, let stale = sets.stale { StaleNote(stale: stale, asOf: sets.fetchedAt) }
        if let lead = page.lead {
            LiftLeadView(lead: lead)
        }
        if !read {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if records == nil || sets == nil {
            dim(records == nil ? "Couldn’t load this lift’s records." : "Couldn’t load this lift’s sessions.")
            Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
        } else if page.lead == nil, page.sessions.isEmpty, page.allRecords.isEmpty {
            dim(RecordWords.noSetsForLift)
        }
    }

    func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }

    // MARK: Loading

    func load() async {
        guard let account = model.account else { return }
        let source = account.records
        let from = LiftPage.firstWeek(today: model.localDate) ?? model.localDate
        async let lift = source.lift(exerciseId: exerciseId)
        async let logged = source.liftSets(exerciseId: exerciseId)
        async let counted = source.liftWeeks(exerciseId: exerciseId, from: from)
        async let named: Void = lookUpName(account)
        async let goals: Void = loadGoals(source)
        let (newRecords, newSets, newWeeks) = await (lift, logged, counted)
        _ = await (named, goals)
        // What was on screen stays where this read had no answer.
        if let newRecords { records = newRecords }
        if let newSets { sets = newSets }
        if let newWeeks { weeks = newWeeks }
        read = true
    }

    private func loadGoals(_ source: RecordSource) async {
        if !board.loaded { await board.load(source) }
    }

    private func lookUpName(_ account: Account) async {
        guard name == nil else { return }
        if let found = await account.reads.exercises(ids: [exerciseId])?.value.first {
            name = found.name
        } else if let found = await account.reads.exerciseLibrary()?.value.first(where: { $0.id == exerciseId }) {
            name = found.name // Offline: the library is on the phone after its first search.
        }
        nameFailed = name == nil
    }
}

/// The goal, as one row; a tap opens the keys that move it.
struct LiftGoalRow: View {
    let exerciseId: String
    let latestKg: Double?
    let board: GoalBoard
    let unit: LoadUnit
    let source: RecordSource
    @State private var editing = false
    @State private var confirmUnpin = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if let g = board.goal(exerciseId) {
                row(g)
                if editing { editor(g) }
            } else if board.removed?.exerciseId == exerciseId {
                dim("Goal removed.")
                Button("Undo") { board.undo(source) }.buttonStyle(LinkButtonStyle()).accessibilityIdentifier("goal-undo")
            } else if board.failed {
                dim("Couldn’t load your goals, so there may already be one here.")
            } else if board.loaded, let latestKg {
                Button("Set a goal") {
                    board.pin(exerciseId, e1rmKg: latestKg, unit: unit, source)
                    editing = true
                }
                .buttonStyle(LinkButtonStyle()).accessibilityIdentifier("goal-pin")
            }
            if let m = board.message { dim(m).accessibilityIdentifier("goal-message") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func row(_ g: GoalProgress) -> some View {
        Button { editing.toggle() } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Text("Goal \(RecordText.load(g.targetE1rmKg, unit))").font(Words.strong).foregroundStyle(Theme.text)
                    Text(progress(g)).font(Words.note).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: editing ? "chevron.up" : "chevron.down").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityHint(editing ? "Closes the goal" : "Changes the goal")
        .accessibilityIdentifier("goal-row")
    }

    func progress(_ g: GoalProgress) -> String {
        let now = g.recentBestE1rmKg == nil ? "No estimate in the last 45 days" : RecordText.goal(g, unit)
        return now + (g.targetDate.map { " · by \(day($0))" } ?? "")
    }

    @ViewBuilder
    func editor(_ g: GoalProgress) -> some View {
        HStack(spacing: Tokens.s6) {
            Button("−") { board.step(exerciseId, up: false, unit: unit, source) }
                .buttonStyle(KeyButtonStyle()).frame(width: 64)
                .accessibilityLabel("Lower goal").accessibilityIdentifier("goal-down")
            Text(RecordText.load(g.targetE1rmKg, unit)).font(Typeface.mono(22, .bold)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity).accessibilityIdentifier("goal-target")
            Button("+") { board.step(exerciseId, up: true, unit: unit, source) }
                .buttonStyle(KeyButtonStyle()).frame(width: 64)
                .accessibilityLabel("Raise goal").accessibilityIdentifier("goal-up")
        }
        // `goals` does not say who set a row, and only the coach sets a date.
        if confirmUnpin, let by = g.targetDate {
            dim("\(RecordText.load(g.targetE1rmKg, unit)) by \(day(by)) may be your coach’s goal. Tap again to remove it.")
        }
        Button("Remove goal") {
            if g.targetDate != nil, !confirmUnpin { confirmUnpin = true; return }
            confirmUnpin = false
            board.unpin(exerciseId, source)
        }
        .buttonStyle(LinkButtonStyle()).accessibilityIdentifier("goal-unpin")
    }

    func day(_ date: String) -> String { Dates.day(date, today: AppModel.today()) }
    func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }
}
