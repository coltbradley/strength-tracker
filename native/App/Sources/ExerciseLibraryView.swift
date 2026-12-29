// Finding an exercise and adding a private one (ST-156): the PWA's
// ExercisePicker and NewExerciseSheet. How one is done is ExerciseDemoView.

import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI

/// The one exercise search, for use inside a `Form`. It searches the whole
/// library held on the phone, so it works offline after the first load.
struct ExercisePicker: View {
    let account: Account
    var fieldId = "exercise-search"
    var allowsNew = true
    /// Nothing is listed until something is typed, where a shorter list leads.
    var isQuiet = false
    /// Where one lift takes another's place: which are left out, and which are listed but not to be picked.
    var choice: (String) -> SwapChoice = { _ in .open }
    /// The list, once it is here: what this phone holds first, then the server's.
    var onLoad: (([ExerciseInfo]) -> Void)?
    let pick: (ExerciseInfo) -> Void

    @State private var query = ""
    /// The last search answered, and what was typed for it.
    @State private var found: [LibraryLift] = []
    @State private var answered = ""
    @State private var adding = false
    /// Let go before another sheet opens: the keyboard would come up again over that one.
    @FocusState private var isTyping: Bool
    /// Delivered once the new-exercise sheet has gone, so two sheets never close at once.
    @State private var chosen: ExerciseInfo?

    nonisolated static let shown = 30

    var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var shelf: ExerciseShelf { ExerciseShelf.of(account) }

    var results: [LibraryLift] {
        guard typed.isEmpty else { return found }
        return isQuiet ? [] : Array((shelf.index?.lifts ?? []).prefix(Self.shown))
    }

    var body: some View {
        let matches = self.results
        let results = matches.filter { choice($0.id) != .current }
        Section {
            field
            ForEach(results) { x in
                PickerRow(account: account, lift: x, isHere: choice(x.id) == .inWorkout, leave: { isTyping = false }) { if let info = shelf.info(x.id) { pick(info) } }
            }
            if shelf.index == nil {
                Text(shelf.failed ? "The exercise list isn’t on this phone yet. It needs a connection the first time." : "Loading exercises…")
                    .foregroundStyle(Theme.textDim)
            } else if results.isEmpty, !typed.isEmpty, answered == typed {
                Text(matches.isEmpty ? ExerciseWords.nothing(.init(query: typed)) : "Nothing else matches “\(typed)”.").foregroundStyle(Theme.textDim)
            }
            if allowsNew, !typed.isEmpty {
                Button(matches.isEmpty ? "Add “\(typed)” as a new exercise" : "Not here? Add “\(typed)”") {
                    isTyping = false
                    adding = true
                }
                    .accessibilityIdentifier("new-exercise")
            }
        }
    }

    var field: some View {
        TextField("Search exercises", text: $query)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            .focused($isTyping)
            .accessibilityIdentifier(fieldId)
            .task { await shelf.load(account, fresh: true) }
            .task(id: LibraryAsk(ask: .init(query: typed), revision: shelf.revision)) { await search(typed) }
            .onChange(of: shelf.revision, initial: true) { if !shelf.infos.isEmpty { onLoad?(shelf.infos) } }
            .sheet(isPresented: $adding, onDismiss: deliver) {
                NewExerciseSheet(account: account, initialName: typed) {
                    chosen = $0
                    adding = false
                }
            }
    }

    func search(_ text: String) async {
        guard !text.isEmpty, let index = shelf.index else {
            found = []
            return
        }
        let answer = await Task.detached(priority: .userInitiated) { index.search(text, limit: Self.shown) }.value
        guard !Task.isCancelled else { return }
        found = answer
        answered = text
    }

    func deliver() {
        guard let x = chosen else { return }
        chosen = nil
        pick(x)
    }
}

/// An exercise in any list: its name, what it trains and what it uses.
struct ExerciseRow: View {
    let lift: LibraryLift
    /// Said in place of what it trains.
    var note: String?

    var body: some View {
        let line = note ?? ExerciseWords.line(lift)
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(lift.name).font(Words.strong).foregroundStyle(Theme.text)
            if !line.isEmpty { Text(line).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A row to choose, with how it is done beside it.
private struct PickerRow: View {
    let account: Account
    let lift: LibraryLift
    /// Already in the workout, so there is nothing to choose.
    let isHere: Bool
    /// Puts the keyboard away.
    let leave: () -> Void
    let choose: () -> Void
    /// On the row, which is on screen when it is tapped; the search field may not be.
    @State private var demo: ExerciseDemoSheet.Target?

    var body: some View {
        HStack(spacing: Tokens.s4) {
            Button(action: choose) { ExerciseRow(lift: lift, note: isHere ? SwapChoice.hereAlready : nil) }
                .buttonStyle(.plain)
                .disabled(isHere)
                .accessibilityIdentifier("add-pick-\(lift.id)")
            Button {
                leave()
                demo = .init(id: lift.id, name: lift.name)
            } label: {
                Image(systemName: "info.circle").font(Words.heading).foregroundStyle(Theme.textDim)
                    .frame(width: Theme.minTarget, height: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("How to do \(lift.name)")
            .accessibilityIdentifier("add-demo-\(lift.id)")
        }
        .sheet(item: $demo) { ExerciseDemoSheet(account: account, target: $0) }
    }
}

struct NewExerciseSheet: View {
    let account: Account
    let done: (ExerciseInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var new: NewExercise
    @State private var saving = false
    @State private var error: String?

    /// Close to the name typed.
    @State private var near: [LibraryLift] = []

    var shelf: ExerciseShelf { ExerciseShelf.of(account) }

    init(account: Account, initialName: String, done: @escaping (ExerciseInfo) -> Void) {
        self.account = account
        self.done = done
        _new = State(initialValue: NewExercise(name: initialName))
    }

    var body: some View {
        NavigationStack {
            FormPage {
                Section {
                    TextField("Name", text: $new.name).accessibilityIdentifier("new-exercise-name")
                } footer: { FormFoot {
                    if !new.trimmedName.isEmpty, let problem = new.nameProblem { Text(problem).foregroundStyle(Theme.danger) }
                } }
                if !near.isEmpty {
                    Section {
                        ForEach(near) { x in
                            Button { if let info = shelf.info(x.id) { done(info) } } label: { ExerciseRow(lift: x) }
                                .accessibilityIdentifier("near-\(x.id)")
                        }
                    } header: { FormHead("Already in your library?") } footer: { FormFoot {
                        Text("Tap one to use it instead. Two entries for one movement split its history and the weight it suggests.")
                    } }
                }
                Section {
                    choice("What it uses", $new.equipment, NewExercise.equipmentChoices).accessibilityIdentifier("new-exercise-equipment")
                    choice("Main muscle", $new.muscle, NewExercise.muscles).accessibilityIdentifier("new-exercise-muscle")
                    Picker("Size of movement", selection: $new.compound) {
                        Text("Isolation").tag(false)
                        Text("Compound").tag(true)
                    }
                } footer: { FormFoot {
                    Text("What it uses sets the plate maths and whether you type one side. Choose Other if you’re unsure.")
                } }
                Section {
                    if let error { Text(error).foregroundStyle(Theme.danger).accessibilityIdentifier("new-exercise-error") }
                    Button(saving ? "Adding…" : near.isEmpty ? "Add to library" : "None of those, add it") { Task { await save() } }
                        .disabled(saving || !new.isComplete)
                        .accessibilityIdentifier("new-exercise-save")
                } footer: { FormFoot { Text("Only you can see it.") } }
            }
            .navigationTitle("New exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .task(id: LibraryAsk(ask: .init(query: new.trimmedName), revision: shelf.revision)) { await findNear(new.trimmedName) }
        }
    }

    /// Two entries for one movement split its history.
    func findNear(_ name: String) async {
        guard !name.isEmpty, let index = shelf.index else {
            near = []
            return
        }
        let answer = await Task.detached(priority: .userInitiated) { index.search(name, limit: 5) }.value
        if !Task.isCancelled { near = answer }
    }

    func choice(_ label: String, _ value: Binding<String?>, _ options: [String]) -> some View {
        Picker(label, selection: value) {
            Text("Choose").tag(String?.none)
            ForEach(options, id: \.self) { Text($0.capitalized).tag(String?.some($0)) }
        }
    }

    func save() async {
        saving = true
        defer { saving = false }
        do {
            let made = try await account.reads.addExercise(new, ownerId: account.ownerId)
            await shelf.added(made)
            done(made)
        } catch {
            self.error = error.localizedDescription
            // It may have landed: a fresh list puts it under "Already in your library?".
            if error as? NewExerciseError == .noAnswer { await shelf.load(account, fresh: true) }
        }
    }
}
