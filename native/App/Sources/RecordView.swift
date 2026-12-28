// The Record tab (ST-155): the goals, then either every past session by week or
// every lift. Every number comes from a SQL view through `RecordSource`; the
// order and the words are `Records`, `RecordText` and `PastWeek`.

import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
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
    /// Stands above the record, and is covered by a page opened from it.
    let top: AnyView
    @Environment(AppModel.self) private var model
    @State private var board = GoalBoard()
    @State private var index: Cached<RecordIndex>?
    /// `index` is the saved copy: what it does not hold may still have been done.
    @State private var isIndexSaved = false
    @State private var names: [String: String] = [:]
    @State private var namesFailed = false
    @State private var page: Page = .sessions
    @State private var search = ""
    @Environment(\.tabIsShown) private var tabIsShown

    @State private var history = SessionHistory()
    @State private var newest: Cached<[SessionSummary]>?
    @State private var olderStale: Cached<[SessionSummary]>?
    @State private var olderFailed = false
    @State private var loadingOlder = false
    @State private var labels: [String: String] = [:]
    /// The first reads have answered (or failed): only then is "none" true.
    @State private var read = false
    @State private var open: Destination?

    /// From the synced rows (ST-167): every session and lift, with this phone's
    /// log already laid over them. Otherwise the log is laid over in `body`.
    @State private var local: Cached<LocalRecord>?
    /// The server's e1RMs for `local`, which works none out; nil: never read.
    @State private var e1rms: Cached<[SessionE1rm]>?
    /// The last load or look to start, so an earlier one's answer is not shown over it.
    @State private var latest = 0
    @State private var lastRead = LastRead()

    /// What the lists are made of, worked out when `Basis` changes and never in `body`.
    @State private var entries: [RecordIndexEntry] = []
    @State private var weeks: [PastWeek] = []

    /// The runs, ski days and the rest a search also looks through; read when one begins.
    @State private var activities: RecordTimeline?
    @State private var activitiesRead: Cached<ActivityPage>?
    @State private var activitiesFailed = false
    @FocusState private var isTyping: Bool
    static let activitiesSearched = ActivityListModel.reach

    enum Destination: Hashable {
        case session(SessionSummary)
        case lift(id: String)
    }

    enum Page: String, CaseIterable { case sessions, lifts }

    var unit: LoadUnit { model.settings.unit }
    /// One search over both pages: its answers take the place of either.
    var isSearching: Bool { search.contains { $0.isLetter || $0.isNumber } }

    var body: some View {
        let lists = Records.lists(entries, goals: board.goals, names: names, search: search)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                    header
                    searchField
                    problems
                    if page == .lifts, !isSearching { ExerciseLibraryLink() }
                    goals(lists.pinned)
                    if isSearching {
                        let found = self.found
                        if !lists.recent.isEmpty { lifts(lists.recent, hasGoals: !lists.pinned.isEmpty) }
                        else if lists.pinned.isEmpty, found.isEmpty, read { note(nothing) }
                        results(found)
                        ExerciseLibraryLink(query: search)
                    } else {
                        switch page {
                        case .sessions: past
                        case .lifts: lifts(lists.recent, hasGoals: !lists.pinned.isEmpty)
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s9)
            }
            .background(Theme.paper)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { top }
            // A stack does not hide its own page with it.
            .accessibilityHidden(!tabIsShown)
            .navigationDestination(item: $open) { d in
                switch d {
                case .session(let s): SessionDetailView(id: s.id, summary: s, title: s.plannedWorkoutId.flatMap { labels[$0] })
                case .lift(let id): LiftView(exerciseId: id, name: names[id], board: board)
                }
            }
            .refreshable { await load(refreshing: true) }
            .onChange(of: basis, initial: true) { _, now in if let now { arrange(now) } }
            .task(id: lookingFor) { await findActivities() }
            .task { await load() }
            .onChange(of: model.localRevision) { Task { await load() } }
            // The tab is kept: read again when it is shown again.
            .onChange(of: tabIsShown) { _, isShown in if isShown, !lastRead.holds(model.readKey) { Task { await load() } } }
            .onChange(of: model.logRevision) { Task { await look() } }
            .onChange(of: model.presentedSession) { Task { await look() } }
        }
    }

    // MARK: the top

    var header: some View {
        // Side by side where they fit; one under the other in large type.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Tokens.s8) {
                title
                Spacer(minLength: 0)
                pages.frame(width: 190)
            }
            VStack(alignment: .leading, spacing: Tokens.s4) {
                title
                pages
            }
        }
        .padding(.top, Tokens.s9)
    }

    var title: some View {
        Text("Record").font(Typeface.sans(30, .heavy, relativeTo: .largeTitle)).tracking(30 * Tokens.trackTight).accessibilityAddTraits(.isHeader)
            .tracking(34 * Tokens.trackTight).foregroundStyle(Theme.text)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    var pages: some View {
        Picker("Show", selection: $page) {
            Text("Sessions").tag(Page.sessions)
            Text("Lifts").tag(Page.lifts)
        }
        .pickerStyle(.segmented)
        .frame(minHeight: Theme.minTarget)
        // Its place is kept, so the field does not move under the first letter typed.
        .opacity(isSearching ? 0 : 1)
        .disabled(isSearching)
        .accessibilityHidden(isSearching)
    }

    var searchField: some View {
        HStack(spacing: Tokens.s4) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            TextField("Find a lift, a session, a run or a day", text: $search, prompt: Text("Lift, session, run or day").foregroundStyle(Theme.placeholder))
                .font(Words.body).foregroundStyle(Theme.text)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($isTyping)
                .accessibilityIdentifier("record-search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark").foregroundStyle(Theme.textDim)
                        .frame(width: Theme.minTarget, height: Theme.minTarget)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Tokens.s6)
        .frame(minHeight: Tokens.tap)
        .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1))
    }

    /// Only what went wrong.
    @ViewBuilder var problems: some View {
        if let index, let stale = index.stale { StaleNote(stale: stale, asOf: index.fetchedAt) }
        else if let goals = board.stale, let stale = goals.stale { StaleNote(stale: stale, asOf: goals.fetchedAt) }
        else if page == .sessions || isSearching, let newest, let stale = newest.stale { StaleNote(stale: stale, asOf: newest.fetchedAt) }
        if read, index == nil { note("Couldn’t load your lifts. Pull down to try again.") }
        if read, page == .lifts || isSearching, local != nil, e1rms == nil { note("Couldn’t load your estimated maxes. Pull down to try again.") }
        if namesFailed { note("Couldn’t load names. Pull down to try again.") }
        if board.failed { note("Couldn’t load your goals. Pull down to try again.") }
        if let m = board.message { note(m).accessibilityIdentifier("goal-message") }
    }

    func note(_ s: String) -> some View {
        Text(s).font(Words.note).foregroundStyle(Theme.textDim)
    }

    // MARK: goals and lifts

    // Ids by section: a lift that gains or loses its goal moves between two lists
    // of one lazy stack, and a row with the same id in both keeps its old words.

    @ViewBuilder
    func goals(_ rows: [RecordRow]) -> some View {
        if !rows.isEmpty {
            Text("Goals").eyebrow(weight: .bold).padding(.top, Tokens.s4)
            ForEach(rows.map { SectionRow(section: "goal", row: $0) }) { r in goalRow(r.row) }
        }
    }

    @ViewBuilder
    func lifts(_ rows: [RecordRow], hasGoals: Bool) -> some View {
        if !rows.isEmpty {
            Text(hasGoals ? "Other lifts" : "Lifts").eyebrow(weight: .bold).padding(.top, Tokens.s4)
            ForEach(rows.map { SectionRow(section: "lift", row: $0) }) { r in liftRow(r.row) }
        } else if !hasGoals, index != nil {
            note("No lifts logged yet.")
        }
        if index?.value.truncated == true { note("This is a long log: the lifts you did longest ago may be missing here.") }
    }

    struct SectionRow: Identifiable {
        let section: String
        let row: RecordRow
        var id: String { "\(section)|\(row.exerciseId)" }
    }

    func goalRow(_ r: RecordRow) -> some View {
        Button { open = .lift(id: r.exerciseId) } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(r.name).font(Words.strong).foregroundStyle(Theme.text)
                    if let g = r.goal {
                        Text(RecordText.goal(g, unit)).font(Words.plain).foregroundStyle(Theme.textDim)
                        if let pct = g.pctOfTarget {
                            ProgressView(value: min(max(pct, 0), 100), total: 100).tint(Theme.accent).accessibilityHidden(true)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer()
                chevron
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lift-\(r.exerciseId)")
    }

    func liftRow(_ r: RecordRow) -> some View {
        Button { open = .lift(id: r.exerciseId) } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(r.name).font(Words.strong).foregroundStyle(Theme.text)
                    Text(RecordText.lift(r, today: model.localDate, timeZone: .current)).font(Words.note).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer()
                if let kg = r.e1rmKg {
                    VStack(alignment: .trailing, spacing: Tokens.s2) {
                        Text(RecordText.e1rm(kg, unit)).font(Typeface.mono(15, .bold)).foregroundStyle(Theme.text)
                        Text("Estimated max").font(Words.small).foregroundStyle(Theme.textDim)
                    }
                }
                chevron
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lift-\(r.exerciseId)")
    }

    var chevron: some View {
        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
    }

    // MARK: past sessions

    /// Everything `entries` and `weeks` are made from: a change to any of it makes them again.
    struct Basis: Equatable {
        var owner: String?
        var log: Int
        var isLocal: Bool
        var index: RecordIndex?
        var indexAt: Date?
        var isStale: Bool
        var history: SessionHistory
        var newestAt: Date?
        var labels: [String: String]
        var names: [String: String]
        var today: String
        var startsOn: Int
    }

    /// nil out of sight, where nothing is worked out; coming back always is a change.
    var basis: Basis? {
        guard tabIsShown else { return nil }
        return Basis(owner: model.account?.ownerId, log: model.logRevision, isLocal: local != nil, index: index?.value, indexAt: index?.fetchedAt,
                     isStale: index?.stale != nil || isIndexSaved, history: history, newestAt: newest?.fetchedAt, labels: labels, names: names,
                     today: model.localDate, startsOn: model.settings[SettingKeys.weekStartsOn])
    }

    /// The log is read here, once a change, and laid over what was not local.
    private func arrange(_ b: Basis) {
        let log = b.isLocal ? [] : (try? model.account?.log.all()) ?? []
        let held = b.index?.entries ?? []
        let laid = b.isLocal ? held : Records.overlay(held, log: log, readAt: b.indexAt)
        entries = laid
        weeks = byWeek(b, laid, log)
    }

    /// The sessions with what is known of each: a count only where the lifts'
    /// lists are as new as the sessions, so "no sets" is never a guess.
    private func byWeek(_ b: Basis, _ entries: [RecordIndexEntry], _ log: [Mutation]) -> [PastWeek] {
        let all = b.isLocal ? b.history.sessions : SessionHistory.merged(b.history.sessions, log: log, readAt: b.newestAt)
        let contents = Records.contents(entries)
        let isWhole = b.index?.truncated == false && !b.isStale
        let past = all.compactMap { s -> PastSession? in
            guard let started = Records.at(s.startedAt) else { return nil }
            let held = contents[s.id]
            return PastSession(id: s.id, started: started, ended: s.endedAt.flatMap(Records.at), label: s.plannedWorkoutId.flatMap { b.labels[$0] },
                               lifts: (held?.lifts ?? []).compactMap { b.names[$0] }, sets: held?.sets ?? (isWhole ? 0 : nil))
        }
        return PastWeek.list(past, today: b.today, timeZone: .current, startsOn: b.startsOn)
    }

    @ViewBuilder var past: some View {
        if read, newest == nil { note("Couldn’t load your sessions. Pull down to try again.") }
        else if read, weeks.isEmpty { note("No sessions yet.") }
        weekCards(FoundWeek.list(weeks, []), marked: false)
        older
    }

    // MARK: a search

    /// Past sessions, runs, ski days and the rest that match, in one list.
    var found: [FoundWeek] {
        let done = activities?.weeks(.all, search: search, startsOn: model.settings[SettingKeys.weekStartsOn]) ?? []
        return FoundWeek.list(FindSessions.matching(search, in: weeks), done)
    }

    var nothing: String {
        activities == nil && !activitiesFailed ? "Looking through your runs and ski days…" : "Nothing here matches “\(search)”."
    }

    /// Read again when a search begins, a file was added, or it is another day.
    var lookingFor: String? {
        guard isSearching, tabIsShown else { return nil }
        return "\(model.account?.ownerId ?? "")|\(model.localDate)|\(model.activityFiles.changes)|\(GivenNames.revision)"
    }

    /// The Endurance page's own list, from the same reads and in the account's
    /// time zone. The lifts and sessions never wait for it.
    private func findActivities() async {
        guard lookingFor != nil, let reads = RunReads.source(for: model) else {
            activitiesFailed = lookingFor != nil
            return
        }
        async let answer = reads.activities(limit: Self.activitiesSearched)
        async let named = reads.accountTimeZone()
        let (page, zone) = await (answer, AccountDay.zone(named))
        guard !Task.isCancelled else { return }
        if let page, let zone {
            // Thousands of rows are put into words here: not on the thread the letters are typed on.
            let made = await Task.detached(priority: .userInitiated) {
                RecordTimeline.build(history: nil, activities: page.value, lifts: nil, today: AccountDay(Date(), zone).today, timeZone: zone)
            }.value
            guard !Task.isCancelled else { return }
            activitiesRead = page
            activities = made
        }
        activitiesFailed = page == nil || zone == nil
    }

    /// What a search found. What was not searched, it says.
    @ViewBuilder
    func results(_ weeks: [FoundWeek]) -> some View {
        if read, newest == nil { note("Couldn’t load your sessions. Pull down to try again.") }
        weekCards(weeks, marked: true)
        if activitiesFailed {
            note(activities == nil ? "Couldn’t load your runs and ski days, so they were not searched." : "Couldn’t load your newest runs and ski days.")
        } else if newest?.stale == nil, let activitiesRead, let stale = activitiesRead.stale {
            StaleNote(stale: stale, asOf: activitiesRead.fetchedAt)
        }
        if activities?.hasOlderActivities == true { note("Only the newest \(Self.activitiesSearched) runs and ski days are searched.") }
        if index?.value.truncated == true, weeks.isEmpty { note("This is a long log: the lifts you did longest ago may be missing here.") }
        if newest != nil, !history.complete { note("Older sessions are not searched until they are shown.") }
        older
    }

    /// `marked`: with a sign and a colour for what each row is, where there is more than one kind.
    func weekCards(_ weeks: [FoundWeek], marked: Bool) -> some View {
        ForEach(weeks) { week in
            Text(week.title).eyebrow(weight: .bold).padding(.top, Tokens.s4)
            VStack(spacing: 0) {
                ForEach(week.rows) { row in
                    if row.id != week.rows.first?.id { Rectangle().fill(Theme.ruleHair).frame(height: 1) }
                    switch row {
                    case .session(let s): sessionRow(s, marked: marked)
                    case .activity(let a): activityRow(a)
                    }
                }
            }
            .padding(.horizontal, Tokens.s8)
            .cardStyle(padding: 0, radius: Tokens.radiusCard)
        }
    }

    @ViewBuilder var older: some View {
        if let olderStale, let stale = olderStale.stale { StaleNote(stale: stale, asOf: olderStale.fetchedAt) }
        if olderFailed { note("Couldn’t load older sessions.") }
        if newest != nil, !history.complete {
            Button(loadingOlder ? "Loading…" : olderFailed ? "Try again" : "Show older sessions") { Task { await loadOlder() } }
                .buttonStyle(LinkButtonStyle()).disabled(loadingOlder)
                .accessibilityIdentifier("history-older")
        }
    }

    func sessionRow(_ row: PastWeek.Row, marked: Bool) -> some View {
        Button { openSession(row.session) } label: {
            words(row.title, row.line(today: model.localDate), symbol: marked ? "dumbbell" : nil, Theme.accent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("history-row")
    }

    /// Opens on the Endurance side, where its page is.
    func activityRow(_ row: RecordTimeline.Row) -> some View {
        Button {
            isTyping = false
            model.activityFiles.opening = row.source
        } label: {
            words(row.title, row.line, symbol: row.symbol, Theme.info)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens it under Endurance")
        .accessibilityIdentifier("found-\(row.source)")
    }

    func words(_ title: String, _ line: String, symbol: String?, _ tint: Color) -> some View {
        HStack(spacing: Tokens.s6) {
            if let symbol { Image(systemName: symbol).foregroundStyle(tint).frame(width: 24).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(title).font(Words.strong).foregroundStyle(Theme.text)
                Text(line).font(Words.note).foregroundStyle(Theme.textDim)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            chevron
        }
        .padding(.vertical, Tokens.s6)
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }

    /// With the row's own facts, so the page has its first line at once.
    private func openSession(_ s: PastSession) {
        let log = (try? model.account?.log.all()) ?? []
        let all = local == nil ? SessionHistory.merged(history.sessions, log: log, readAt: newest?.fetchedAt) : history.sessions
        if let summary = all.first(where: { $0.id == s.id }) { open = .session(summary) }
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
