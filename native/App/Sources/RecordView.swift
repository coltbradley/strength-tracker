// The Record tab (ST-155): lifts with their goals, then every past session.
// The PWA's History.tsx. Every number comes from a SQL view through
// `RecordSource`; the order and the words are `Records` and `RecordText`.

import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI

/// Goals on screen: a tap shows at once, writes go out in order, and the view
/// is read again once the last one has landed.
@MainActor @Observable
final class GoalBoard {
    private(set) var goals: [GoalProgress] = []
    private(set) var loaded = false
    private(set) var stale: Cached<[GoalProgress]>?
    /// The goal just unpinned, for Undo.
    private(set) var removed: GoalProgress?
    var message: String?
    private var pending = 0
    private var last: Task<Void, Never>?

    func goal(_ exerciseId: String) -> GoalProgress? { goals.first { $0.exerciseId == exerciseId } }

    func load(_ source: RecordSource) async {
        let answer = await source.goals()
        // A tap made while this read was out is newer than its answer.
        guard pending == 0 else { return }
        if let answer { goals = answer.value }
        loaded = answer != nil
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
    @State private var board = GoalBoard()
    @State private var index: Cached<RecordIndex>?
    @State private var names: [String: String] = [:]
    @State private var search = ""
    @State private var allLifts = false

    @State private var history = SessionHistory()
    @State private var newest: Cached<[SessionSummary]>?
    @State private var olderStale: Cached<[SessionSummary]>?
    @State private var olderFailed = false
    @State private var loadingOlder = false
    @State private var labels: [String: String] = [:]
    /// The first reads have answered (or failed): only then is "none" true.
    @State private var read = false
    @State private var open: Destination?

    enum Destination: Hashable {
        case session(SessionSummary)
        case lift(id: String, name: String)
    }

    static let liftsShown = 6
    var unit: LoadUnit { LoadUnit(rawValue: model.settings.unit) ?? .kg }

    var body: some View {
        // Read here so a change to this phone's log redraws the overlay.
        let _ = model.logRevision
        let log = (try? model.account?.log.all()) ?? []
        let lists = Records.lists(Records.overlay(index?.value.entries ?? [], log: log, readAt: index?.fetchedAt), goals: board.goals, names: names,
                                  search: search)
        let sessions = SessionHistory.merged(history.sessions, log: log, readAt: newest?.fetchedAt)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                    Text("Record").font(Typeface.sans(34, .heavy, relativeTo: .largeTitle))
                        .tracking(34 * Tokens.trackTight).foregroundStyle(Theme.text).padding(.top, Tokens.s9)
                    TextField("Search your exercises", text: $search)
                        .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .frame(minHeight: Theme.minTarget)
                        .cardStyle(padding: Tokens.s4)
                        .accessibilityIdentifier("record-search")
                    lifts(lists)
                    if search.isEmpty { past(sessions) }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s9)
            }
            .background(Theme.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $open) { d in
                switch d {
                case .session(let s): SessionDetailView(summary: s, title: s.plannedWorkoutId.flatMap { labels[$0] })
                case .lift(let id, let name): LiftView(exerciseId: id, name: name, board: board)
                }
            }
            .refreshable { await load() }
            .task { await load() }
        }
    }

    // MARK: lifts

    @ViewBuilder
    func lifts(_ lists: (pinned: [RecordRow], recent: [RecordRow])) -> some View {
        if let index, let stale = index.stale { StaleNote(stale: stale, asOf: index.fetchedAt) }
        else if let goals = board.stale, let stale = goals.stale { StaleNote(stale: stale, asOf: goals.fetchedAt) }
        if read, index == nil {
            note("Couldn’t load your lifts. Pull down to try again.")
        }
        if read, !board.loaded { note("Couldn’t load your goals. Pull down to try again.") }
        if let m = board.message { note(m).accessibilityIdentifier("goal-message") }
        if !lists.pinned.isEmpty {
            Text("Pinned").eyebrow(weight: .bold).padding(.top, Tokens.s6)
            ForEach(lists.pinned) { liftRow($0) }
        }
        if !lists.recent.isEmpty {
            let shown = allLifts || !search.isEmpty ? lists.recent : Array(lists.recent.prefix(Self.liftsShown))
            Text("Lifts").eyebrow(weight: .bold).padding(.top, Tokens.s6)
            ForEach(shown) { liftRow($0) }
            if shown.count < lists.recent.count {
                Button("Show all \(lists.recent.count) lifts") { allLifts = true }.buttonStyle(LinkButtonStyle())
            }
        } else if !search.isEmpty, lists.pinned.isEmpty, index != nil {
            note("No lift you have logged matches “\(search)”.")
        }
        if index?.value.truncated == true { note("This is a long log: the lifts you did longest ago may be missing here.") }
    }

    func liftRow(_ r: RecordRow) -> some View {
        Button { open = .lift(id: r.exerciseId, name: r.name) } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(r.name).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                    if let g = r.goal {
                        Text(RecordText.goal(g, unit)).font(Typeface.mono(14)).foregroundStyle(Theme.text)
                    }
                    Text(meta(r)).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer()
                if r.goal == nil, let kg = r.e1rmKg {
                    VStack(alignment: .trailing, spacing: Tokens.s2) {
                        Text(RecordText.e1rm(kg, unit)).font(Typeface.mono(15, .bold)).foregroundStyle(Theme.text)
                        Text("e1RM").font(Typeface.mono(12)).foregroundStyle(Theme.textDim)
                    }
                }
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lift-\(r.exerciseId)")
    }

    func meta(_ r: RecordRow) -> String {
        guard let day = ISOTime.date(r.lastAt) else { return "Not logged yet" }
        let n = r.recentSessions
        let count = n == 0 ? "no sessions in \(Records.recentWindowDays) days"
            : "\(n) \(n == 1 ? "session" : "sessions") in \(Records.recentWindowDays) days"
        return "\(day.formatted(.dateTime.day().month(.abbreviated).year())) · \(count)"
            + (r.onPhone ? " · on phone, not sent yet" : "")
    }

    func note(_ s: String) -> some View {
        Text(s).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
    }

    // MARK: past sessions

    @ViewBuilder
    func past(_ sessions: [SessionSummary]) -> some View {
        Text("Sessions").eyebrow(weight: .bold).padding(.top, Tokens.s6)
        if let newest, let stale = newest.stale { StaleNote(stale: stale, asOf: newest.fetchedAt) }
        if read, newest == nil { note("Couldn’t load your sessions. Pull down to try again.") }
        else if read, sessions.isEmpty { note("No sessions yet.") }
        ForEach(sessions) { s in
            Button { open = .session(s) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text(s.plannedWorkoutId.flatMap { labels[$0] } ?? "Workout")
                            .font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                        Text(Self.when(s)).font(Typeface.mono(14)).textCase(.uppercase).foregroundStyle(Theme.textDim)
                    }
                    Spacer()
                    if let rpe = s.sessionRpe {
                        Text("RPE \(jsNumberText(rpe))").font(Typeface.mono(14, .bold)).foregroundStyle(Theme.text)
                    }
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
                }
                .frame(minHeight: Theme.minTarget)
                .cardStyle(radius: Tokens.radiusCard)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("history-row")
        }
        if let olderStale, let stale = olderStale.stale { StaleNote(stale: stale, asOf: olderStale.fetchedAt) }
        if olderFailed { note("Couldn’t load older sessions.") }
        if newest != nil, !history.complete {
            Button(loadingOlder ? "Loading…" : olderFailed ? "Try again" : "Show older sessions") { Task { await loadOlder() } }
                .buttonStyle(LinkButtonStyle()).disabled(loadingOlder)
                .accessibilityIdentifier("history-older")
        }
    }

    static func when(_ s: SessionSummary) -> String {
        guard let d = ISOTime.date(s.startedAt) else { return s.startedAt }
        let f = DateFormatter()
        // The year only where it is not this one: history goes back past it now.
        f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEE d MMM · HH:mm" : "EEE d MMM yyyy · HH:mm"
        let day = f.string(from: d)
        return s.endedAt == nil ? "\(day) · open" : day
    }

    // MARK: loading

    func load() async {
        guard let account = model.account else { return }
        async let sessionsDone: Void = loadNewest(account)
        async let liftsDone: Void = loadLifts(account)
        _ = await (sessionsDone, liftsDone)
        read = true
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
        let ids = Array(Set(sessions.compactMap(\.plannedWorkoutId)).filter { labels[$0] == nil })
        if let pw = await account.reads.plannedWorkouts(ids: ids) {
            for w in pw.value { labels[w.id] = w.label ?? "Day \(w.dayIndex ?? 0)" }
        }
    }

    private func loadLifts(_ account: Account) async {
        async let goalsDone: Void = board.load(account.records)
        if let i = await account.records.recordIndex() { index = i }
        await goalsDone
        let local = Records.overlay(index?.value.entries ?? [], log: (try? account.log.all()) ?? [], readAt: index?.fetchedAt)
        let ids = Set(local.map(\.exerciseId) + board.goals.map(\.exerciseId)).filter { names[$0] == nil }.sorted()
        // In pieces a URL can hold.
        for start in stride(from: 0, to: ids.count, by: 80) {
            let some = Array(ids[start..<min(start + 80, ids.count)])
            for e in await account.reads.exercises(ids: some)?.value ?? [] { names[e.id] = e.name }
        }
    }
}

/// One lift: its goal, its best e1RM, the most reps at each load, and recent e1RMs.
struct LiftView: View {
    @Environment(AppModel.self) private var model
    let exerciseId: String
    let name: String
    let board: GoalBoard
    @State private var records: Cached<LiftRecords>?
    @State private var read = false
    @State private var confirmUnpin = false

    var unit: LoadUnit { LoadUnit(rawValue: model.settings.unit) ?? .kg }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                Text(name).font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
                if let records, let stale = records.stale { StaleNote(stale: stale, asOf: records.fetchedAt) }
                if let source = model.account?.records { goalCard(source) }
                if let r = records?.value {
                    if let best = r.bestE1rm {
                        section("Best e1RM") { line(RecordText.e1rm(best.bestE1rmKg, unit), day(best.performedAt)) }
                    }
                    if !r.reps.isEmpty {
                        section("Best set at each load") {
                            ForEach(r.reps) { p in
                                let t = RecordText.best(p, unit)
                                line("\(t.load) · \(t.value)", day(p.performedAt))
                            }
                        }
                        .accessibilityIdentifier("rep-records")
                    }
                    if !r.recentE1rms.isEmpty {
                        section("Recent e1RM") {
                            ForEach(r.recentE1rms) { line(RecordText.e1rm($0.bestE1rmKg, unit), day($0.performedAt)) }
                        }
                    }
                    if r.bestE1rm == nil, r.reps.isEmpty { dim("No working sets saved for this lift yet.") }
                    if r.truncated { dim("This is a long log: a record from its oldest part may be missing here.") }
                } else if read {
                    dim("Couldn’t load this lift’s records.")
                    Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    func load() async {
        guard let source = model.account?.records else { return }
        if let r = await source.lift(exerciseId: exerciseId) { records = r }
        read = true
    }

    // MARK: goal

    @ViewBuilder
    func goalCard(_ source: RecordSource) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Goal").eyebrow(weight: .bold)
            if let g = board.goal(exerciseId) {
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
                dim(RecordText.goal(g, unit) + (g.targetDate.map { " · by \(TrainingMaxView.dayText($0))" } ?? ""))
                // `goals` does not say who set a row, and only the coach sets a date.
                if confirmUnpin, let by = g.targetDate {
                    dim("\(RecordText.load(g.targetE1rmKg, unit)) by \(TrainingMaxView.dayText(by)) may be your coach’s goal. Tap again to remove it.")
                }
                Button("Unpin goal") {
                    if g.targetDate != nil, !confirmUnpin { confirmUnpin = true; return }
                    confirmUnpin = false
                    board.unpin(exerciseId, source)
                }
                .buttonStyle(LinkButtonStyle()).accessibilityIdentifier("goal-unpin")
            } else if board.removed?.exerciseId == exerciseId {
                dim("Goal removed.")
                Button("Undo") { board.undo(source) }.buttonStyle(LinkButtonStyle()).accessibilityIdentifier("goal-undo")
            } else if !board.loaded {
                dim("Your goals couldn’t be loaded, so there may already be one here.")
            } else if let kg = records?.value.recentE1rms.first?.bestE1rmKg {
                Button("Pin a goal") { board.pin(exerciseId, e1rmKg: kg, unit: unit, source) }
                    .buttonStyle(LinkButtonStyle()).accessibilityIdentifier("goal-pin")
            } else {
                dim("A goal needs an e1RM first: a working set of 1 to 8 reps with a load.")
            }
            if let m = board.message { dim(m).accessibilityIdentifier("goal-message") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
    }

    // MARK: pieces

    func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).eyebrow(weight: .bold).padding(.bottom, Tokens.s4)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
    }

    func line(_ value: String, _ when: String) -> some View {
        HStack {
            Text(value).font(Typeface.mono(15)).foregroundStyle(Theme.text)
            Spacer()
            Text(when).font(Typeface.mono(14)).foregroundStyle(Theme.textDim)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
    }

    func dim(_ s: String) -> some View { Text(s).font(Typeface.sans(14)).foregroundStyle(Theme.textDim) }

    func day(_ iso: String) -> String {
        ISOTime.date(iso)?.formatted(.dateTime.day().month(.abbreviated).year()) ?? ""
    }
}
