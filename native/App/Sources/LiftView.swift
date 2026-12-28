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
    @Environment(\.tabIsShown) private var tabIsShown
    let exerciseId: String
    /// nil while not known; looked up here.
    @State private var name: String?
    @State private var nameFailed = false
    @State private var board: GoalBoard

    @State private var records: Cached<LiftRecords>?
    @State private var sets: Cached<LiftSets>?
    @State private var weeks: Cached<[String: Int]>?
    @State private var read = false
    /// The page as last built, in `body` only read.
    @State private var built: Built?

    @State private var openSession: String?

    /// `board`: the goals already on screen, so a change here shows there too.
    init(exerciseId: String, name: String? = nil, board: GoalBoard? = nil) {
        self.exerciseId = exerciseId
        _name = State(initialValue: name)
        _board = State(initialValue: board ?? GoalBoard())
    }

    var unit: LoadUnit { model.settings.unit }

    struct Built {
        var page: LiftPage
        /// Its reads had answered, so what it lacks is not there.
        var read: Bool
    }

    /// Everything the page is made from: a change to any of it builds it again.
    struct Basis: Equatable {
        var log: Int
        var read: Bool
        var records: LiftRecords?
        var sets: LiftSets?
        var setsAt: Date?
        var weeks: [String: Int]?
        var goalKg: Double?
        var unit: LoadUnit
        var today: String
    }

    /// nil out of sight; coming back always is a change.
    var basis: Basis? {
        guard tabIsShown else { return nil }
        return Basis(log: model.logRevision, read: read, records: records?.value, sets: sets?.value, setsAt: sets?.fetchedAt, weeks: weeks?.value,
                     goalKg: board.goal(exerciseId)?.targetE1rmKg, unit: unit, today: model.localDate)
    }

    /// This phone's log is laid over the sets, so one just logged is here too.
    private func build(_ b: Basis) {
        let log = (try? model.account?.log.all()) ?? []
        let facts = LiftFacts(records: b.records, sets: sets, weeks: b.weeks, goalKg: b.goalKg, exerciseId: exerciseId, log: log)
        built = Built(page: LiftPage.build(facts, unit: b.unit, today: b.today, timeZone: .current), read: b.read)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                header
                if let page = built?.page { cards(page) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationTitle("Lift")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openSession) { SessionDetailView(id: $0) }
        .onChange(of: basis, initial: true) { _, now in if let now { build(now) } }
        .task { await load() }
        .onChange(of: model.localRevision) { Task { await load() } }
        .refreshable { await load() }
    }

    @ViewBuilder
    func cards(_ page: LiftPage) -> some View {
        if let chart = page.chart { LiftChartView(chart: chart).cardStyle(radius: Tokens.radiusCard) }
        // Shown with a saved copy, but a goal is only set from what the server says now.
        if read || records != nil, let source = model.account?.records {
            LiftGoalRow(exerciseId: exerciseId, latestKg: records?.value.recentE1rms.first?.bestE1rmKg, board: board, unit: unit, source: source)
                .allowsHitTesting(read)
                .accessibilityHidden(!read)
        }
        LiftSessionsCard(sessions: page.sessions, shown: 5) { openSession = $0 }
        if let weeks = page.weeks { SetWeeksView(weeks: weeks).cardStyle(radius: Tokens.radiusCard) }
        LiftRecordsCard(page: page)
        if records?.value.truncated == true { dim(RecordWords.longLog) }
    }

    // MARK: The number

    @ViewBuilder var header: some View {
        Text(name ?? (nameFailed ? Records.unnamed : " ")).font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
        if name == nil, nameFailed { dim("Couldn’t load this lift’s name.") }
        if let records, let stale = records.stale { StaleNote(stale: stale, asOf: records.fetchedAt) }
        else if let sets, let stale = sets.stale { StaleNote(stale: stale, asOf: sets.fetchedAt) }
        if let lead = built?.page.lead {
            LiftLeadView(lead: lead)
        }
        if !read || built?.read != true {
            // With the saved copy on screen there is something to look at, and nothing more to say yet.
            if records == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
        } else if records == nil || sets == nil {
            dim(records == nil ? "Couldn’t load this lift’s records." : "Couldn’t load this lift’s sessions.")
            Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
        } else if let page = built?.page, page.lead == nil, page.sessions.isEmpty, page.allRecords.isEmpty {
            dim(RecordWords.noSetsForLift)
        }
    }

    func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }

    // MARK: Loading

    func load() async {
        guard let account = model.account else { return }
        let source = account.records
        if !read, records == nil { await showSaved(source) }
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

    /// What this phone saved of the lift, while the server is asked: its
    /// records and its sets, or neither. Its weeks only from this week, since
    /// an older copy knows nothing of the newest bar.
    private func showSaved(_ source: RecordSource) async {
        let id = exerciseId, from = LiftPage.firstWeek(today: model.localDate) ?? model.localDate
        async let lift = SavedCopy.of { await source.lift(exerciseId: id) }
        async let logged = SavedCopy.of { await source.liftSets(exerciseId: id) }
        async let counted = SavedCopy.of { await source.liftWeeks(exerciseId: id, from: from) }
        let (savedLift, savedSets, savedWeeks) = await (lift, logged, counted)
        guard !read, records == nil, let savedLift, let savedSets else { return }
        records = savedLift
        sets = savedSets
        if let savedWeeks, LiftPage.firstWeek(today: Dates.localDate(savedWeeks.fetchedAt, .current)) == from { weeks = savedWeeks }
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
