// A person's own names for their runs, ski days and workouts: the sheet that
// changes one, and the keeper that lays them over what every page reads
// (StrengthPresentation, GivenNames.swift). A rename is written to this phone's
// log first and sent when there is signal (StrengthStore, Renames.swift).

import StrengthPresentation
import StrengthReads
import StrengthStore
import SwiftUI

/// Keeps `GivenNames.current` for the open account.
@MainActor final class NamesKeeper {
    private var owner: String?
    /// The workouts' names as last read, and when.
    private var read: (names: [String: String], at: Date)?

    /// From the log, after any change to it. True when a name changed.
    func lay(_ account: Account?) -> Bool {
        if owner != account?.ownerId { (owner, read) = (account?.ownerId, nil) }
        let before = GivenNames.revision
        let log = (try? account?.log.named([.renameActivity, .renameSession])) ?? []
        GivenNames.current = GivenNames(sessions: read?.names ?? [:], readAt: read?.at, renames: log.compactMap(Self.rename))
        return GivenNames.revision != before
    }

    /// The names on the server: what was saved here first, then its answer.
    func ask(_ model: AppModel) async {
        guard let account = model.account, let reads = RunReads.source(for: model) else { return }
        if read == nil { take(await SavedCopy.of { await reads.sessionNames() }, account, model) }
        take(await reads.sessionNames(), account, model)
    }

    private func take(_ answer: Cached<[String: String]>?, _ account: Account, _ model: AppModel) {
        guard let answer, model.account === account, owner == account.ownerId else { return }
        read = (answer.value, answer.fetchedAt)
        if lay(account) { model.namesChanged() }
    }

    /// A refused one never happened; the sheet and the list of unsent changes say so.
    private static func rename(_ m: Mutation) -> GivenNames.Rename? {
        guard m.state != .dead, let r = try? m.decodeArgs(Rename.self) else { return nil }
        return .init(m.name == .renameSession ? .session : .activity, r.id, shows: m.name == .renameSession ? r.name : r.shows, was: r.was,
                     sent: m.state == .acked ? m.ackedAt.flatMap(ISOTime.date) ?? .distantPast : nil)
    }
}

struct RenameSheet: View {
    enum Of { case activity, session }

    private let of: Of
    private let id: String
    /// As shown when the sheet opened.
    private let title: String
    @State private var typed: String
    /// What it goes back to, once known.
    @State private var original: String?
    @State private var problem: String?
    @FocusState private var isTyping: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// `original`: known already for a workout; an activity's is asked for.
    init(_ of: Of, id: String, title: String, original: String? = nil) {
        self.of = of
        self.id = id
        self.title = title
        _typed = State(initialValue: title)
        _original = State(initialValue: original)
    }

    private var isGiven: Bool { of == .session ? GivenNames.current.sessions[id] != nil : GivenNames.current.hasRenamed(activity: id) }
    private var name: String { GivenNames.clean(typed) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    TextField("Name", text: $typed)
                        .font(Typeface.sans(20, .bold)).foregroundStyle(Theme.text)
                        .focused($isTyping)
                        .submitLabel(.done)
                        .onSubmit { save() }
                        .frame(minHeight: Theme.minTarget)
                        .cardStyle()
                        .accessibilityIdentifier("rename-name")
                    if let original, original != title {
                        back("Back to “\(original)”")
                    } else if original == nil, isGiven {
                        back("Use the original name again")
                    }
                    Text(footnote).font(Words.note).foregroundStyle(Theme.textDim)
                    if let problem = problem ?? refused {
                        Text(problem).font(Words.plain).foregroundStyle(Theme.danger).accessibilityIdentifier("rename-problem")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.gutter)
            }
            .background(Theme.paper)
            .navigationTitle("Rename")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("rename-save") }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { isTyping = true }
        .task {
            guard of == .activity, let read = await RunReads.source(for: model)?.sourceName(activity: id) else { return }
            original = read.value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    private func back(_ words: String) -> some View {
        Button(words) { keep(nil) }
            .buttonStyle(LinkButtonStyle())
            .accessibilityIdentifier("rename-back")
    }

    private var footnote: String {
        let what = of == .session ? "Only this workout is renamed; the plan keeps its own name." : "A new sync keeps your name."
        return "\(what) With no signal it is kept on this phone and sent later."
    }

    /// The last rename of this one, where the server would not have it.
    private var refused: String? {
        let mine = (try? model.account?.log.named([of == .session ? .renameSession : .renameActivity]))?.last { $0.entityId == id }
        guard let mine, mine.state == .dead else { return nil }
        return "The last name was not saved: \(mine.lastErrorMessage ?? "the server refused it.")"
    }

    private func save() {
        // Unchanged, a name longer than one may type stays whole.
        if typed == title || name == title { return dismiss() }
        keep(name.isEmpty || name == original ? nil : name)
    }

    /// nil: the original again.
    private func keep(_ name: String?) {
        guard name != nil || isGiven || original != title else { return dismiss() }
        guard let account = model.account else { return }
        let rename = Rename(id: id, name: name, shows: name ?? original, was: title)
        do {
            try of == .session ? SessionWrites.renameSession(account.log, rename) : SessionWrites.renameActivity(account.log, rename)
        } catch {
            problem = "This phone could not save the name: \(error.localizedDescription)"
            return
        }
        // Now, not when the log says so: the page behind the sheet has the new name as it closes.
        model.refreshLocal()
        account.flushSoon()
        dismiss()
    }
}
