// The rows of the Record tab: one thing done, a lift with its estimated max, a
// goal, and the ways to what stands behind the list. And the page of every lift.

import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

/// A workout, a run, a ski day: all alike, told apart by the sign and the words.
struct RecordEntryRow: View {
    let entry: RecordList.Entry
    let today: String
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let isLarge = size.isAccessibilitySize
        Button(action: open) {
            HStack(alignment: isLarge ? .top : .center, spacing: Tokens.s6) {
                Image(systemName: entry.symbol).font(Words.body)
                    .foregroundStyle(entry.isSession ? Theme.accent : Theme.info)
                    .frame(minWidth: 26)
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    if isLarge {
                        Text(entry.title).font(Words.strong)
                        Text(entry.date(today: today)).font(Words.note).foregroundStyle(Theme.textDim)
                        Text(entry.facts).font(Words.note).foregroundStyle(Theme.textDim)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                            Text(entry.title).font(Words.strong).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(entry.date(today: today)).font(Words.note).foregroundStyle(Theme.textDim).fixedSize()
                        }
                        Text(entry.facts).font(Words.note).monospacedDigit().foregroundStyle(Theme.textDim).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.leading)
                if isLarge { Spacer(minLength: 0) }
            }
            .padding(.vertical, Tokens.s5)
            .frame(minHeight: Tokens.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(entry.spoken(today: today))
        .accessibilityIdentifier(entry.isSession ? "history-row" : "activity-\(entry.source)")
    }
}

struct LiftRow: View {
    let row: RecordRow
    let open: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(action: open) {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(row.name).font(Words.strong).foregroundStyle(Theme.text)
                    Text(RecordText.lift(row, today: model.localDate, timeZone: .current)).font(Words.note).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer()
                if let kg = row.e1rmKg {
                    VStack(alignment: .trailing, spacing: Tokens.s2) {
                        Text(RecordText.e1rm(kg, model.settings.unit)).font(Typeface.mono(15, .bold)).foregroundStyle(Theme.text)
                        Text("Estimated max").font(Words.small).foregroundStyle(Theme.textDim)
                    }
                }
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lift-\(row.exerciseId)")
    }
}

struct GoalRow: View {
    let row: RecordRow
    let open: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(action: open) {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(row.name).font(Words.strong).foregroundStyle(Theme.text)
                    if let g = row.goal {
                        Text(RecordText.goal(g, model.settings.unit)).font(Words.plain).foregroundStyle(Theme.textDim)
                        if let pct = g.pctOfTarget {
                            ProgressView(value: min(max(pct, 0), 100), total: 100).tint(Theme.accent).accessibilityHidden(true)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lift-\(row.exerciseId)")
    }
}

// Ids by section: a lift that gains or loses its goal moves between two lists
// of one lazy stack, and a row with the same id in both keeps its old words.
private struct SectionRow: Identifiable {
    let section: String
    let row: RecordRow
    var id: String { "\(section)|\(row.exerciseId)" }
}

/// The goals, then the other lifts.
struct LiftRows: View {
    let pinned: [RecordRow]
    let recent: [RecordRow]
    let open: (RecordRow) -> Void

    var body: some View {
        if !pinned.isEmpty {
            Text("Goals").eyebrow(weight: .bold).padding(.top, Tokens.s4).accessibilityAddTraits(.isHeader)
            ForEach(pinned.map { SectionRow(section: "goal", row: $0) }) { r in GoalRow(row: r.row) { open(r.row) } }
        }
        if !recent.isEmpty {
            Text(pinned.isEmpty ? "Lifts" : "Other lifts").eyebrow(weight: .bold).padding(.top, Tokens.s4).accessibilityAddTraits(.isHeader)
            ForEach(recent.map { SectionRow(section: "lift", row: $0) }) { r in LiftRow(row: r.row) { open(r.row) } }
        }
    }
}

/// Every lift with its records, the ones done at one weight, and the exercise
/// library. The one page of all lifts: from Record, and from Strength (`LiftsPlace`).
struct LiftsPage: View {
    /// What "At one weight" is read with.
    struct Weights {
        let reads: RunReads.Source
        let zone: TimeZone
        let today: String
        let reload: Int
    }

    let entries: [RecordIndexEntry]
    let names: [String: String]
    let board: GoalBoard
    /// What could not be read, in words.
    let problems: [String]
    /// nil until the account's time zone is known.
    let weights: Weights?
    let refresh: () async -> Void
    @Environment(AppModel.self) private var model

    @State private var search = ""
    @State private var open: Opened?

    static let title = "Lifts and records"

    private struct Opened: Hashable { var id: String }

    var body: some View {
        let lists = Records.lists(entries, goals: board.goals, names: names, search: search)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                RecordSearchField(text: $search, prompt: "Find a lift", id: "lifts-search")
                ForEach(problems, id: \.self) { Text($0).font(Words.note).foregroundStyle(Theme.textDim) }
                ExerciseLibraryLink(query: search)
                LiftRows(pinned: lists.pinned, recent: lists.recent) { open = Opened(id: $0.exerciseId) }
                if search.isEmpty, let w = weights {
                    OneWeightCard(reads: w.reads, timeZone: w.zone, unit: model.settings.unit, today: w.today, reload: w.reload) { id, _ in open = Opened(id: id) }
                }
                if lists.pinned.isEmpty, lists.recent.isEmpty, problems.isEmpty {
                    Text(search.isEmpty ? "No lifts logged yet." : "No lift is called that.").font(Words.note).foregroundStyle(Theme.textDim)
                }
            }
            .padding(Theme.gutter)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.paper)
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $open) { LiftView(exerciseId: $0.id, name: names[$0.id], board: board) }
        .refreshable { await refresh() }
    }
}

/// `LiftsPage` from outside Record, which has read all of this already.
struct LiftsPlace: View {
    let weights: LiftsPage.Weights
    @Environment(AppModel.self) private var model
    @State private var entries: [RecordIndexEntry] = []
    @State private var names: [String: String] = [:]
    @State private var board = GoalBoard()
    @State private var problems: [String] = []
    @State private var isRead = false

    var body: some View {
        Group {
            if isRead {
                LiftsPage(entries: entries, names: names, board: board, problems: problems, weights: weights) { await load(refreshing: true) }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).navigationTitle(LiftsPage.title)
            }
        }
        .task(id: weights.reload) { await load() }
    }

    /// As Record: the synced rows where there are any, else the server's, with this phone's log laid over.
    private func load(refreshing: Bool = false) async {
        guard let account = model.account else { return }
        async let goalsDone: Void = board.load(account.records)
        var found: [RecordIndexEntry]?, known: [String: String] = [:], said: [String] = []
        if let rows = await account.localRows(refreshing: refreshing, online: model.isOnline), let answer = await rows.record() {
            let best = await account.records.sessionE1rms()
            if best == nil { said.append("Couldn’t load your estimated maxes. Pull down to try again.") }
            found = answer.value.index(e1rms: best?.value ?? []).entries
            known = answer.value.names
        } else if let index = await account.records.recordIndex() {
            found = Records.overlay(index.value.entries, log: (try? account.log.all()) ?? [], readAt: index.fetchedAt)
            if index.value.truncated { said.append("This is a long log: the lifts you did longest ago may be missing here.") }
        }
        await goalsDone
        let missing = Set((found ?? []).map(\.exerciseId) + board.goals.map(\.exerciseId)).filter { known[$0] == nil }.sorted()
        for start in stride(from: 0, to: missing.count, by: 80) {
            let some = Array(missing[start..<min(start + 80, missing.count)])
            for e in await account.reads.exercises(ids: some)?.value ?? [] { known[e.id] = e.name }
        }
        guard !Task.isCancelled else { return }
        if found == nil { said.insert("Couldn’t load your lifts. Pull down to try again.", at: 0) }
        if missing.contains(where: { known[$0] == nil }) { said.append("Couldn’t load names. Pull down to try again.") }
        if board.failed { said.append("Couldn’t load your goals. Pull down to try again.") }
        // What was there stays when a refresh fails.
        if let found { entries = found }
        names.merge(known) { $1 }
        problems = said
        isRead = true
    }
}

/// One of a few ways on, side by side in one card.
struct RecordLink: View {
    let title: String
    let symbol: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { RecordLinkFace(title: title, symbol: symbol) }
            .buttonStyle(RowButtonStyle())
            .accessibilityIdentifier(id)
    }
}

struct RecordLinkFace: View {
    let title: String
    let symbol: String
    @Environment(\.dynamicTypeSize) private var size
    // One box for every symbol, so that the names under or beside them line up.
    @ScaledMetric(relativeTo: .body) private var box: CGFloat = 24

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: Tokens.s6)) : AnyLayout(VStackLayout(spacing: Tokens.s2))
        layout {
            Image(systemName: symbol).font(Words.body).foregroundStyle(Theme.accent).frame(minWidth: box).frame(height: box).accessibilityHidden(true)
            Text(title).font(Words.noteStrong).foregroundStyle(Theme.text)
            if size.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .padding(.vertical, Tokens.s5)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }
}
