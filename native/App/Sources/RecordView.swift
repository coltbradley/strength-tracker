// The Record tab: everything done in one list by week, workouts beside runs,
// ski days and the rest, under a row of filters. The goals, the lifts, the
// library, the map and the ski season are one tap from it. What the list holds
// and every word of it is `RecordList`; e1RMs come from SQL views through
// `RecordSource`.
//
// The two sides are read apart: the workouts here, the rest in `RecordRuns`.
// Neither waits for the other.

import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthReads
import StrengthSync
import StrengthUI
import SwiftUI

/// Goals on screen: a tap shows at once, writes go out in order, and the view
/// is read again once the last one has landed.
@MainActor @Observable
final class GoalBoard {
    private(set) var goals: [GoalProgress] = []
    private(set) var loaded = false
    /// Asked and not answered; before the first answer this is false too.
    private(set) var failed = false
    private(set) var stale: Cached<[GoalProgress]>?
    /// The goal just unpinned, for Undo.
    private(set) var removed: GoalProgress?
    var message: String?
    private var pending = 0
    private var last: Task<Void, Never>?

    func goal(_ exerciseId: String) -> GoalProgress? { goals.first { $0.exerciseId == exerciseId } }

    /// The goals as last saved, until the server is heard: not yet `loaded`.
    func showSaved(_ saved: [GoalProgress]) {
        guard !loaded, !failed, pending == 0, goals.isEmpty, removed == nil else { return }
        goals = saved
    }

    func load(_ source: RecordSource) async {
        let answer = await source.goals()
        // A tap made while this read was out is newer than its answer.
        guard pending == 0 else { return }
        if let answer { goals = answer.value }
        loaded = answer != nil
        failed = answer == nil
        stale = answer?.stale == nil ? nil : answer
    }

    func pin(_ exerciseId: String, e1rmKg: Double, unit: LoadUnit, _ source: RecordSource) {
        guard goal(exerciseId) == nil else { return }
        let target = Records.defaultGoalKg(e1rmKg: e1rmKg, unit: unit)
        goals.append(GoalProgress(goalId: nil, exerciseId: exerciseId, targetE1rmKg: target))
        removed = nil
        write(source) { try await source.setGoal(exerciseId: exerciseId, targetKg: target) }
    }

    func step(_ exerciseId: String, up: Bool, unit: LoadUnit, _ source: RecordSource) {
        guard let i = goals.firstIndex(where: { $0.exerciseId == exerciseId }) else { return }
        let target = Records.stepGoalKg(goals[i].targetE1rmKg, up: up, unit: unit)
        goals[i].targetE1rmKg = target
        goals[i].pctOfTarget = Records.optimisticPct(recentBestKg: goals[i].recentBestE1rmKg, targetKg: target)
        write(source) { try await source.setGoal(exerciseId: exerciseId, targetKg: target) }
    }

    func unpin(_ exerciseId: String, _ source: RecordSource) {
        guard let g = goal(exerciseId) else { return }
        goals.removeAll { $0.exerciseId == exerciseId }
        removed = g
        write(source) { try await source.removeGoal(exerciseId: exerciseId) }
    }

    func undo(_ source: RecordSource) {
        guard let g = removed else { return }
        removed = nil
        guard goal(g.exerciseId) == nil else { return }
        goals.append(g)
        write(source) { try await source.restoreGoal(g) }
    }

    private func write(_ source: RecordSource, _ op: @escaping @Sendable () async throws -> Void) {
        message = nil
        pending += 1
        let before = last
        last = Task {
            await before?.value
            do { try await op() } catch {
                message = (error as? GoalError)?.message ?? error.localizedDescription
                removed = nil
            }
            pending -= 1
            // Also what puts a refused change back: the server's (or the saved) rows.
            await load(source)
        }
    }
}

struct RecordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @Environment(\.dynamicTypeSize) private var size

    // The workouts.
    @State private var board = GoalBoard()
    @State private var index: Cached<RecordIndex>?
    /// `index` is the saved copy: what it does not hold may still have been done.
    @State private var isIndexSaved = false
    @State private var names: [String: String] = [:]
    @State private var namesFailed = false
    @State private var history = SessionHistory()
    @State private var newest: Cached<[SessionSummary]>?
    @State private var olderStale: Cached<[SessionSummary]>?
    @State private var olderFailed = false
    @State private var loadingOlder = false
    @State private var labels: [String: String] = [:]
    /// The first reads have answered (or failed): only then is "none" true.
    @State private var read = false
    /// From the synced rows (ST-167): every session and lift, with this phone's
    /// log already laid over them. Otherwise the log is laid over in `make`.
    @State private var local: Cached<LocalRecord>?
    /// The server's e1RMs for `local`, which works none out; nil: never read.
    @State private var e1rms: Cached<[SessionE1rm]>?
    /// The last load or look to start, so an earlier one's answer is not shown over it.
    @State private var latest = 0
    @State private var lastRead = LastRead()

    /// The runs, ski days and the rest.
    @State private var runs = RecordRuns()

    // What is on screen, made off the main thread and never in `body`.
    @State private var made: Made?
    @AppStorage(RunRange.key) private var runRange = RunRange.week
    @State private var shown: RecordList.Shown?
    /// Goes up with every `shown`.
    @State private var stamp = 0

    @State private var search = ""
    @State private var open: Destination?
    /// An activity to open from outside, on a stack of its own: whatever page was open is gone.
    @State private var arriving: Destination?
    @State private var stack = 0
    @State private var isPickingLift = false
    @State private var scroll = ScrollPosition(edge: .top)

    enum Destination: Hashable {
        case session(SessionSummary)
        case lift(id: String)
        case lifts, library
        case activity(id: String)
        case skiSeason, year, climbs
    }

    private var choice: RecordChoice { model.recordChoice }
    private var isSearching: Bool { FindSessions.isAsking(search) }
    private var hasStrength: Bool { choice.side != .endurance }
    private var hasEndurance: Bool { choice.side != .strength }

    /// On a stack of its own; nil is the page itself.
    private func arrive(at place: Destination?) {
        open = nil
        arriving = place
        stack += 1
    }

    var body: some View {
        NavigationStack {
            page
                .navigationDestination(item: $open) { destination($0).id($0) }
                .onChange(of: arriving, initial: true) { _, place in
                    guard let place else { return }
                    open = place
                    arriving = nil
                }
        }
        .id(stack)
        .onChange(of: basis, initial: true) { _, now in if let now { Task { await arrange(now) } } }
        .task(id: Ask(made: made?.id, unit: model.settings.distance, choice: choice, search: isSearching ? search : "")) { await find() }
        .task { await load() }
        .task { await runs.load(model) }
        .onChange(of: model.localRevision) { Task { await load() } }
        // The tab is kept: read again when it is shown again.
        .onChange(of: tabIsShown) { _, isShown in
            guard isShown else { return }
            if !lastRead.holds(model.readKey) { Task { await load() } }
            Task { await runs.load(model, isShownAgain: true) }
        }
        // Another day, or a file added.
        .onChange(of: "\(model.localDate)|\(model.activityFiles.changes)") { Task { await runs.load(model) } }
        .onChange(of: model.logRevision) { Task { await look() } }
        .onChange(of: model.presentedSession) { Task { await look() } }
        .onChange(of: model.activityFiles.opening, initial: true) { _, id in
            guard let id else { return }
            model.activityFiles.opening = nil
            // Back from it leads to a list that has it.
            if !hasEndurance { model.recordChoice.show(.all) }
            arrive(at: .activity(id: id))
        }
        // From a widget.
        .onChange(of: tabIsShown ? Asks.shared.place : nil, initial: true) { _, place in
            switch place {
            case .runs?:
                // What it counted is runs and workouts, so all of the record, from this week down.
                model.recordChoice = RecordChoice()
                search = ""
                arrive(at: nil)
                scroll.scrollTo(edge: .top)
            case .skiSeason?: arrive(at: .skiSeason)
            case .activity(let id)?:
                if !hasEndurance { model.recordChoice.show(.all) }
                arrive(at: .activity(id: id))
            default: return
            }
            Asks.shared.place = nil
        }
        .sheet(isPresented: $isPickingLift) {
            RecordLiftPicker(lifts: Records.lists(entries, goals: [], names: names, search: "").recent) { model.recordChoice.choose($0) }
        }
    }

    // MARK: the page

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                // Very large words leave no room for a bar that stays.
                if size.isAccessibilitySize { filters }
                RecordSearchField(text: $search, prompt: "Lift, workout, run or day", id: "record-search")
                problems
                if !isSearching { ways }
                if hasStrength { strengthRows }
                list
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s4)
            .padding(.bottom, Tokens.s9)
        }
        .scrollPosition($scroll)
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) { if !size.isAccessibilitySize { filters } }
        // A stack does not hide its own page with it.
        .accessibilityHidden(!tabIsShown)
        .onChange(of: choice) { scroll.scrollTo(edge: .top) }
        .refreshable {
            async let runsDone: Void = runs.load(model)
            await load(refreshing: true)
            await runsDone
        }
    }

    private var filters: some View {
        @Bindable var model = model
        return RecordFilters(choice: $model.recordChoice, shown: shown, today: made?.list.today ?? model.localDate) { isPickingLift = true }
    }

    /// To what stands behind the list.
    private var ways: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let hasMap = hasEndurance && runs.zone != nil && !MapLink.places.isEmpty, hasSki = hasEndurance && runs.ski != nil
        return VStack(alignment: .leading, spacing: Tokens.s6) {
            if hasStrength || runs.zone != nil {
                layout {
                    if hasStrength { RecordLink(title: hasEndurance ? "Lifts" : LiftsPage.title, symbol: "dumbbell", id: "open-lifts") { open = .lifts } }
                    if !hasEndurance { RecordLink(title: "Exercise library", symbol: "books.vertical", id: "open-library") { open = .library } }
                    if hasMap, let reads = runs.reads, let zone = runs.zone { MapLink(reads: reads, timeZone: zone) }
                    if hasSki { RecordLink(title: "Ski season", symbol: "figure.skiing.downhill", id: "ski-season") { open = .skiSeason } }
                    // Beside the lifts there is no room for a fifth.
                    if !hasStrength, runs.zone != nil { RecordLink(title: "Climbs", symbol: "mountain.2", id: "open-your-climbs") { open = .climbs } }
                    if runs.zone != nil { RecordLink(title: "Year", symbol: "calendar", id: "open-year") { open = .year } }
                }
                .cardStyle(padding: 0, radius: Tokens.radiusCard)
            }
            if choice.side == .endurance {
                MapOffers()
                if choice.hasEveryRun, let reads = runs.reads, let zone = runs.zone {
                    RunTotalsCard(reads: reads, range: $runRange, timeZone: zone, today: AccountDay(TrendsTab.now, zone).today, reload: runs.reload)
                }
            }
        }
    }

    /// The goals; in a search the lifts it finds; and with one lift chosen, the way to its page.
    @ViewBuilder private var strengthRows: some View {
        if isSearching || choice.side == .strength {
            let lists = Records.lists(entries, goals: board.goals, names: names, search: search)
            if isSearching {
                LiftRows(pinned: lists.pinned, recent: lists.recent) { open = .lift(id: $0.exerciseId) }
            } else if let lift = choice.lift {
                if let row = (lists.pinned + lists.recent).first(where: { $0.exerciseId == lift.id }) { LiftRow(row: row) { open = .lift(id: lift.id) } }
            } else if !choice.isNarrowed {
                LiftRows(pinned: lists.pinned, recent: []) { open = .lift(id: $0.exerciseId) }
            }
        }
    }

    @ViewBuilder private func destination(_ d: Destination) -> some View {
        switch d {
        case .session(let s): SessionDetailView(id: s.id, summary: s, title: s.plannedWorkoutId.flatMap { labels[$0] })
        case .lift(let id): LiftView(exerciseId: id, name: names[id], board: board)
        case .lifts:
            LiftsPage(entries: entries, names: names, board: board, problems: liftProblems, weights: weights) { await load(refreshing: true) }
        case .library: ExerciseBrowser()
        case .activity(let id): runPage { reads, zone in ActivityScreen(reads: reads, id: id, timeZone: zone, reload: runs.reload) }
        case .year: YearView()
        case .climbs: runPage { reads, zone in ClimbsPlace(reads: reads, zone: zone, today: AccountDay(TrendsTab.now, zone).today, reload: runs.reload) }
        case .skiSeason: runPage { reads, zone in SkiSeasonScreen(reads: reads, timeZone: zone, reload: runs.reload) }
        }
    }

    private var weights: LiftsPage.Weights? {
        guard let reads = runs.reads, let zone = runs.zone else { return nil }
        return LiftsPage.Weights(reads: reads, zone: zone, today: AccountDay(TrendsTab.now, zone).today, reload: runs.reload)
    }

    /// A page of the endurance side, which needs the account's own time zone.
    private func runPage(@ViewBuilder _ content: (RunReads.Source, TimeZone) -> some View) -> some View {
        Group {
            if let reads = runs.reads, let zone = runs.zone {
                content(reads, zone)
            } else if runs.failed {
                ContentUnavailableView {
                    Label("Nothing to show yet", systemImage: "icloud.slash")
                } description: {
                    Text("This needs a connection the first time. Your workouts do not.")
                } actions: {
                    Button("Try again") { Task { await runs.load(model) } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .pageTitle(opened: true)
        .toolbar(.visible, for: .navigationBar)
    }

    // MARK: what went wrong

    @ViewBuilder private var problems: some View {
        if let old { StaleNote(stale: old.reason, asOf: old.at) }
        if hasStrength {
            if read, newest == nil { note("Couldn’t load your workouts. Pull down to try again.") }
            ForEach(liftProblems, id: \.self) { note($0) }
            if let m = board.message { note(m).accessibilityIdentifier("goal-message") }
        }
        if hasEndurance, runs.failed { note("Couldn’t load your runs and ski days. Pull down to try again.") }
    }

    /// The first of what is only a saved copy.
    private var old: (reason: StaleReason, at: Date)? {
        func of<T>(_ c: Cached<T>?) -> (reason: StaleReason, at: Date)? { c.flatMap { c in c.stale.map { (reason: $0, at: c.fetchedAt) } } }
        return (hasStrength ? of(index) ?? of(board.stale) ?? of(newest) ?? of(olderStale) : nil) ?? (hasEndurance ? of(runs.page) : nil)
    }

    private var liftProblems: [String] {
        guard read else { return [] }
        return [
            index == nil ? "Couldn’t load your lifts. Pull down to try again." : nil,
            local != nil && e1rms == nil ? "Couldn’t load your estimated maxes. Pull down to try again." : nil,
            namesFailed ? "Couldn’t load names. Pull down to try again." : nil,
            board.failed ? "Couldn’t load your goals. Pull down to try again." : nil,
            index?.value.truncated == true ? "This is a long log: the lifts you did longest ago may be missing here." : nil,
        ].compactMap { $0 }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(Words.note).foregroundStyle(Theme.textDim)
    }

    // MARK: the list

    @ViewBuilder private var list: some View {
        if let shown, let made {
            ForEach(shown.weeks) { week in
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Text(week.title).eyebrow(weight: .bold)
                    Text(week.sums ?? RecordList.partial).font(Words.note).foregroundStyle(week.sums == nil ? Theme.textDim : Theme.text)
                }
                .padding(.top, Tokens.s4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(week.spoken)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("record-week")
                VStack(spacing: 0) {
                    ForEach(week.entries) { entry in
                        if entry.id != week.entries.first?.id { Rectangle().fill(Theme.ruleHair).frame(height: 1) }
                        RecordEntryRow(entry: entry, today: made.list.today) { show(entry) }
                    }
                }
                .padding(.horizontal, Tokens.s6)
                .cardStyle(padding: 0, radius: Tokens.radiusCard)
            }
            if shown.weeks.isEmpty, let nothing { note(nothing) }
            if isWaiting { note(waiting).accessibilityIdentifier("record-waiting") }
            older(shown.wants)
            if isSearching, hasStrength { ExerciseLibraryLink(query: search) }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    /// Said only once all of it was looked through.
    private var nothing: String? {
        guard let made, let shown, shown.wants.isEmpty, !isWaiting else { return nil }
        if hasStrength && made.list.strength == .failed || hasEndurance && made.list.endurance == .failed { return nil }
        // Without the lifts, a workout with this one in it would not be found.
        if hasStrength, index == nil, isSearching || choice.lift != nil { return nil }
        if isSearching { return "Nothing here matches “\(search)”." }
        if choice.isNarrowed { return "Nothing with these filters." }
        switch choice.side {
        case .all: return "Nothing recorded yet."
        case .strength: return "No workouts yet."
        case .endurance: return "No activities yet. Runs, ski days, walks and hikes from your watch appear here after a sync."
        }
    }

    private var isWaiting: Bool {
        guard let list = made?.list else { return false }
        return hasStrength && list.strength == .reading || hasEndurance && list.endurance == .reading
    }

    private var waiting: String { hasStrength && made?.list.strength == .reading ? "Loading your workouts…" : "Loading your runs and ski days…" }

    /// What is further back, for the side that holds this list up. It comes by
    /// itself as the end comes into sight, once for each answer.
    @ViewBuilder private func older(_ wants: Set<RecordChoice.Side>) -> some View {
        if !wants.isEmpty {
            let lifted = wants.contains(.strength), ran = wants.contains(.endurance)
            let what = lifted && ran ? "older ones" : lifted ? "older workouts" : "older runs and ski days"
            let failed = lifted && olderFailed || ran && runs.olderFailed
            let isLoading = lifted && loadingOlder || ran && runs.isLoadingOlder
            if failed, !isLoading { note("Couldn’t load \(what).") }
            Button(isLoading ? "Loading \(what)…" : failed ? "Try again" : "Load \(what)") { more(wants) }
                .buttonStyle(LinkButtonStyle()).disabled(isLoading)
                .accessibilityIdentifier("history-older")
                .task(id: stamp) { if !failed, !isLoading, lifted || runs.goesOn { more(wants) } }
        }
    }

    private func more(_ wants: Set<RecordChoice.Side>) {
        if wants.contains(.strength) { Task { await loadOlder() } }
        if wants.contains(.endurance) { Task { await runs.older(model, all: isSearching || choice.isNarrowed) } }
    }

    private func show(_ entry: RecordList.Entry) {
        guard entry.isSession else {
            open = .activity(id: entry.source)
            return
        }
        // With the row's own facts, so the page has its first line at once.
        let log = (try? model.account?.log.all()) ?? []
        let all = local == nil ? SessionHistory.merged(history.sessions, log: log, readAt: newest?.fetchedAt) : history.sessions
        if let summary = all.first(where: { $0.id == entry.source }) { open = .session(summary) }
    }

    // MARK: making it

    /// Everything the list is made from: a change to any of it makes it again.
    private struct Basis: Equatable {
        var owner: String?
        var log: Int
        var isLocal: Bool
        var index: RecordIndex?
        var indexAt: Date?
        var isStale: Bool
        var history: SessionHistory
        var newestAt: Date?
        var strength: RecordList.Reach
        var runs: Int
        var endurance: RecordList.Reach
        var labels: [String: String]
        var names: [String: String]
        /// The names the person gave (`GivenNames`): the search finds them.
        var given: Int
        var today: String
        var zone: TimeZone
        var startsOn: Int
    }

    private struct Made {
        var id: Int
        /// The lifts with this phone's log laid over them.
        var entries: [RecordIndexEntry]
        var list: RecordList
        var zone: TimeZone
    }

    private struct Ask: Equatable {
        var made: Int?
        /// The sums are words, with their unit.
        var unit: DistanceUnit
        var choice: RecordChoice
        var search: String
    }

    private var entries: [RecordIndexEntry] { made?.entries ?? [] }

    /// nil out of sight, where nothing is worked out; coming back always is a change.
    private var basis: Basis? {
        guard tabIsShown else { return nil }
        // One calendar for both sides. Until the account's is known only workouts are listed, on this phone's.
        let zone = runs.zone
        return Basis(owner: model.account?.ownerId, log: model.logRevision, isLocal: local != nil, index: index?.value, indexAt: index?.fetchedAt,
                     isStale: index?.stale != nil || isIndexSaved, history: history, newestAt: newest?.fetchedAt,
                     strength: newest == nil ? (read ? .failed : .reading) : .back(history.complete ? nil : history.cursor.flatMap { Records.at($0.startedAt) }),
                     runs: runs.revision, endurance: runs.reach, labels: labels, names: names, given: GivenNames.revision,
                     today: zone.map { AccountDay(Date(), $0).today } ?? model.localDate, zone: zone ?? .current, startsOn: model.settings[SettingKeys.weekStartsOn])
    }

    @State private var arranging = 0

    private func arrange(_ b: Basis) async {
        arranging += 1
        let mine = arranging, log = model.account?.log, activities = runs.activities
        let new = await Task.detached(priority: .userInitiated) { Self.make(b, (try? log?.all()) ?? [], activities, mine) }.value
        // Asked again meanwhile: only the last one is shown.
        if mine == arranging { made = new }
    }

    /// The sessions with what is known of each: a count only where the lifts'
    /// lists are as new as the sessions, so "no sets" is never a guess.
    nonisolated private static func make(_ b: Basis, _ log: [Mutation], _ activities: [Activity], _ id: Int) -> Made {
        let held = b.index?.entries ?? []
        let entries = b.isLocal ? held : Records.overlay(held, log: log, readAt: b.indexAt)
        let all = b.isLocal ? b.history.sessions : SessionHistory.merged(b.history.sessions, log: log, readAt: b.newestAt)
        let unsent = Set(log.filter { $0.state != .acked }.compactMap(\.sessionId))
        let contents = Records.contents(entries), isWhole = b.index?.truncated == false && !b.isStale
        var sets: [String: [String: Int]] = [:]
        for e in entries { for s in e.sessions { sets[s.id, default: [:]][e.exerciseId] = s.sets } }
        let sessions = all.compactMap { s -> PastSession? in
            guard let started = Records.at(s.startedAt) else { return nil }
            let held = contents[s.id]
            return PastSession(id: s.id, started: started, ended: s.endedAt.flatMap(Records.at), label: s.plannedWorkoutId.flatMap { b.labels[$0] },
                               lifts: (held?.lifts ?? []).compactMap { b.names[$0] }, liftSets: sets[s.id] ?? [:],
                               sets: held?.sets ?? (isWhole ? 0 : nil), isUnsent: unsent.contains(s.id))
        }
        return Made(id: id, entries: entries,
                    list: .build(sessions: sessions, strength: b.strength, activities: activities, endurance: b.endurance,
                                 today: b.today, timeZone: b.zone, startsOn: b.startsOn), zone: b.zone)
    }

    private func find() async {
        guard let made else { return }
        let choice = choice, search = search
        let found = await Task.detached(priority: .userInitiated) { made.list.shown(choice, search: search, timeZone: made.zone) }.value
        guard !Task.isCancelled else { return }
        shown = found
        stamp += 1
    }

    // MARK: loading

    func load(refreshing: Bool = false) async {
        guard let account = model.account else { return }
        latest += 1
        let mine = latest, key = model.readKey
        defer { if mine == latest, !Task.isCancelled { lastRead.keep(key) } }
        if let rows = await account.localRows(refreshing: refreshing, online: model.isOnline), let answer = await rows.record() {
            if mine == latest { show(answer) }
            async let goalsDone: Void = board.load(account.records)
            if let best = await account.records.sessionE1rms() { e1rms = best }
            await goalsDone
            if let local { show(local) }
            await name((index?.value.entries ?? []).map(\.exerciseId), account)
            read = true
            return
        }
        guard mine == latest else { return }
        if local != nil { return await leaveLocal(account, mine) }
        if !read, newest == nil, index == nil {
            await showSaved(account, mine)
            guard mine == latest else { return }
        }
        async let sessionsDone: Void = loadNewest(account)
        async let liftsDone: Void = loadLifts(account)
        _ = await (sessionsDone, liftsDone)
        read = true
    }

    /// What this phone saved of the last visit, while the server is asked. All
    /// of it or none: a page that gets its names, its goals or its titles late
    /// moves under the finger.
    private func showSaved(_ account: Account, _ mine: Int) async {
        let reads = account.reads, records = account.records
        async let savedPage = SavedCopy.of { await reads.recentSessions() }
        async let savedIndex = SavedCopy.of { await records.recordIndex() }
        async let savedGoals = SavedCopy.of { await records.goals() }
        guard let page = await savedPage, let lifts = await savedIndex, let goals = await savedGoals?.value,
              !page.value.isEmpty, !lifts.value.entries.isEmpty else { return }
        let log = (try? account.log.all()) ?? []
        let days = Self.days(SessionHistory.merged(page.value, log: log, readAt: page.fetchedAt))
        let ids = Set(Records.overlay(lifts.value.entries, log: log, readAt: lifts.fetchedAt).map(\.exerciseId) + goals.map(\.exerciseId))
        guard let titles = await SavedCopy.of({ await reads.plannedWorkouts(ids: days) })?.value else { return }
        var known: [String: String] = [:]
        for some in Self.pieces(ids.sorted()) {
            guard let found = await SavedCopy.of({ await reads.exercises(ids: some) })?.value else { return }
            for e in found { known[e.id] = e.name }
        }
        guard mine == latest, newest == nil, index == nil else { return }
        for w in titles { labels[w.id] = DayTitle.of(w.label, index: w.dayIndex) }
        names.merge(known) { $1 }
        board.showSaved(goals)
        isIndexSaved = true
        index = lifts
        newest = page
        history.refresh(page.value)
    }

    /// The synced rows were on screen and do not answer now: read the way the
    /// app did before them. Swapped in one step, because the rows already have
    /// this phone's log in them and these answers still need it laid over.
    private func leaveLocal(_ account: Account, _ mine: Int) async {
        async let newestPage = account.reads.recentSessions()
        async let newestIndex = account.records.recordIndex()
        let (page, lifts) = await (newestPage, newestIndex)
        guard mine == latest else { return }
        local = nil
        history = SessionHistory()
        newest = page
        index = lifts
        isIndexSaved = false
        if let page {
            history.refresh(page.value)
            await label(SessionHistory.merged(page.value, log: (try? account.log.all()) ?? [], readAt: page.fetchedAt), account)
        }
        await board.load(account.records)
        await name((lifts?.value.entries ?? []).map(\.exerciseId), account)
        read = true
    }

    /// This phone's log changed: the synced rows with the log as it is now. Not
    /// under an open workout; it is looked at again when that closes.
    private func look() async {
        guard local != nil, model.presentedSession == nil else { return }
        latest += 1
        let mine = latest
        let answer = await model.account?.local.sync?.record()
        guard mine == latest else { return }
        if let answer { show(answer) } else { await load() }
    }

    private func show(_ answer: Cached<LocalRecord>) {
        local = answer
        history = SessionHistory(whole: answer.value.sessions)
        newest = Cached(value: answer.value.sessions, fetchedAt: answer.fetchedAt, stale: answer.stale)
        olderStale = nil
        olderFailed = false
        isIndexSaved = false
        labels.merge(answer.value.labels) { $1 }
        names.merge(answer.value.names) { $1 }
        index = Cached(value: answer.value.index(e1rms: e1rms?.value ?? []), fetchedAt: answer.fetchedAt, stale: answer.stale)
    }

    private func loadNewest(_ account: Account) async {
        guard let page = await account.reads.recentSessions() else { return }
        newest = page
        history.refresh(page.value)
        olderFailed = false
        await label(SessionHistory.merged(page.value, log: (try? account.log.all()) ?? [], readAt: page.fetchedAt), account)
    }

    private func loadOlder() async {
        guard let account = model.account, let last = history.cursor, !loadingOlder else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        let page = await account.records.sessions(before: last)
        olderFailed = page == nil
        guard let page else { return }
        olderStale = page.stale == nil ? nil : page
        history.append(page.value, after: last)
        await label(page.value, account)
    }

    private func label(_ sessions: [SessionSummary], _ account: Account) async {
        // All of them when one is not known, or none is but from the saved copy: that
        // answer is saved whole, for the next first look.
        let ids = Self.days(sessions)
        guard !read || ids.contains(where: { labels[$0] == nil }) else { return }
        if let pw = await account.reads.plannedWorkouts(ids: ids) {
            for w in pw.value { labels[w.id] = DayTitle.of(w.label, index: w.dayIndex) }
        }
    }

    private static func days(_ sessions: [SessionSummary]) -> [String] { Set(sessions.compactMap(\.plannedWorkoutId)).sorted() }

    /// In pieces a URL can hold.
    private static func pieces(_ ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: 80).map { Array(ids[$0..<min($0 + 80, ids.count)]) }
    }

    private func loadLifts(_ account: Account) async {
        async let goalsDone: Void = board.load(account.records)
        if let i = await account.records.recordIndex() {
            index = i
            isIndexSaved = false
        }
        await goalsDone
        let shown = Records.overlay(index?.value.entries ?? [], log: (try? account.log.all()) ?? [], readAt: index?.fetchedAt)
        await name(shown.map(\.exerciseId), account)
    }

    /// The names of these lifts and the pinned ones. As `label`: all or nothing is asked for.
    private func name(_ lifts: [String], _ account: Account) async {
        let ids = Set(lifts + board.goals.map(\.exerciseId)).sorted()
        guard !read || ids.contains(where: { names[$0] == nil }) else {
            namesFailed = false
            return
        }
        for some in Self.pieces(ids) {
            for e in await account.reads.exercises(ids: some)?.value ?? [] { names[e.id] = e.name }
        }
        namesFailed = ids.contains { names[$0] == nil }
    }
}
