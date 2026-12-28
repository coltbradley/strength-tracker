// Finding an exercise, adding a private one, and seeing how it is done
// (ST-156): the PWA's ExercisePicker, NewExerciseSheet and ExerciseDemoSheet.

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
    var choice: (ExerciseInfo) -> SwapChoice = { _ in .open }
    /// The list, once it is here: what this phone holds first, then the server's.
    var onLoad: (([ExerciseInfo]) -> Void)?
    let pick: (ExerciseInfo) -> Void

    @State private var query = ""
    @State private var library: [ExerciseInfo] = []
    @State private var failed = false
    @State private var adding = false
    /// Delivered once the new-exercise sheet has gone, so two sheets never close at once.
    @State private var chosen: ExerciseInfo?

    var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let found = isQuiet && typed.isEmpty ? [] : ExerciseLibrary.search(library, query)
        let results = found.filter { choice($0) != .current }
        Section {
            TextField("Search exercises", text: $query)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityIdentifier(fieldId)
                .task { await load() }
                .sheet(isPresented: $adding, onDismiss: deliver) {
                    NewExerciseSheet(account: account, library: $library, initialName: typed, reload: load) {
                        chosen = $0
                        adding = false
                    }
                }
            ForEach(results) { x in
                let isHere = choice(x) == .inWorkout
                Button { pick(x) } label: { ExerciseRowLabel(x, instead: isHere ? SwapChoice.hereAlready : nil) }
                    .disabled(isHere)
                    .accessibilityIdentifier("add-pick-\(x.id)")
            }
            if library.isEmpty {
                Text(failed ? "The exercise list isn’t on this phone yet. It needs a connection the first time." : "Loading exercises…")
                    .foregroundStyle(Theme.textDim)
            } else if results.isEmpty, !typed.isEmpty {
                Text(found.isEmpty ? "No exercise matches “\(typed)”." : "Nothing else matches “\(typed)”.").foregroundStyle(Theme.textDim)
            }
            if allowsNew, !typed.isEmpty {
                Button(found.isEmpty ? "Add “\(typed)” as a new exercise" : "Not here? Add “\(typed)”") { adding = true }
                    .accessibilityIdentifier("new-exercise")
            }
        }
    }

    func load() async {
        if library.isEmpty, let held = account.reads.heldLibrary() { show(held) }
        let read = await account.reads.exerciseLibrary()
        if let read { show(read.value) }
        failed = read == nil
    }

    func show(_ rows: [ExerciseInfo]) {
        library = rows
        onLoad?(rows)
    }

    func deliver() {
        guard let x = chosen else { return }
        chosen = nil
        pick(x)
    }
}

struct ExerciseRowLabel: View {
    let x: ExerciseInfo
    /// Why it cannot be picked, said in place of its equipment.
    let instead: String?
    init(_ x: ExerciseInfo, instead: String? = nil) {
        self.x = x
        self.instead = instead
    }
    var body: some View {
        VStack(alignment: .leading) {
            Text(x.name).font(Typeface.sans(17, .bold)).foregroundStyle(instead == nil ? Theme.text : Theme.textDim)
            if let instead {
                Text(instead).font(Words.note).foregroundStyle(Theme.textDim)
            } else if let eq = x.equipment { Text(eq).font(Typeface.mono(13)).foregroundStyle(Theme.textDim) }
        }
        .frame(minHeight: 44)
    }
}

struct NewExerciseSheet: View {
    let account: Account
    @Binding var library: [ExerciseInfo]
    let reload: () async -> Void
    let done: (ExerciseInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var new: NewExercise
    @State private var saving = false
    @State private var error: String?

    init(account: Account, library: Binding<[ExerciseInfo]>, initialName: String, reload: @escaping () async -> Void,
         done: @escaping (ExerciseInfo) -> Void) {
        self.account = account
        _library = library
        self.reload = reload
        self.done = done
        _new = State(initialValue: NewExercise(name: initialName))
    }

    var body: some View {
        let near = ExerciseLibrary.near(library, new.name)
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
                            Button { done(x) } label: { ExerciseRowLabel(x) }.accessibilityIdentifier("near-\(x.id)")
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
        }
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
            done(try await account.reads.addExercise(new, ownerId: account.ownerId))
        } catch {
            self.error = error.localizedDescription
            // It may have landed: a fresh list puts it under "Already in your library?".
            if error as? NewExerciseError == .noAnswer { await reload() }
        }
    }
}

/// The seed's photos and steps for one movement. The steps are kept on the
/// phone; the photos are fetched each time and never stored.
struct ExerciseDemoSheet: View {
    struct Target: Identifiable {
        let id: String, name: String
    }
    let account: Account
    let target: Target
    @Environment(\.dismiss) private var dismiss
    @State private var demo: ExerciseDemo?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    if let demo {
                        if demo.photos.isEmpty && demo.instructions.isEmpty {
                            Text("No demo for this one. Exercises added by hand have no photos or steps.")
                        }
                        ForEach(Array(demo.photos.enumerated()), id: \.offset) { i, url in
                            DemoPhoto(url: url, label: "\(target.name), " + (i == 0 ? "start position" : i == 1 ? "end position" : "photo \(i + 1)"))
                        }
                        ForEach(Array(demo.instructions.enumerated()), id: \.offset) { i, step in
                            HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                                Text("\(i + 1)").font(Typeface.mono(15)).foregroundStyle(Theme.textDim)
                                Text(step)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if !demo.photos.isEmpty {
                            Text("The steps are kept on this phone. Photos need a connection.")
                                .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                        }
                    } else if failed {
                        Text("Couldn’t load the demo. It needs a connection the first time; after that the steps stay on this phone.")
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .font(Typeface.sans(17)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(target.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("demo-done") }
            }
            .task {
                demo = await account.reads.exerciseDemo(id: target.id)?.value
                failed = demo == nil
            }
        }
    }
}

/// One photo, absent when it cannot load.
private struct DemoPhoto: View {
    let url: URL
    let label: String
    @State private var image: UIImage?

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.rCard))
                    .accessibilityLabel(label)
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: url) {
            guard let (data, response) = try? await Self.session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            image = UIImage(data: data)
        }
    }
}
