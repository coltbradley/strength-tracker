// The exercise library to browse, and one exercise's page. What is found, in
// what order and in what words is `ExerciseIndex`; the lifter's own numbers are
// `LiftPage`, the same as on the lift's page.

import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

/// The way in, as one row: it readies the library, so the page opens at once.
struct ExerciseLibraryLink: View {
    @Environment(AppModel.self) private var model
    /// A search that goes on in the library.
    var query = ""
    var opened: () -> Void = {}

    var body: some View {
        NavigationLink { ExerciseBrowser(query: query).onAppear(perform: opened) } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text("Exercise library").font(Words.strong).foregroundStyle(Theme.text)
                    Text(query.isEmpty ? "How each one is done, and others like it" : "Look for “\(query)” in every exercise")
                        .font(Words.note).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle(radius: Tokens.radiusCard)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("open-library")
        .task {
            guard let account = model.account else { return }
            await ExerciseShelf.of(account).load(account)
        }
    }
}

struct ExerciseBrowser: View {
    @Environment(AppModel.self) private var model
    @State private var ask: ExerciseIndex.Ask
    @State private var found: ExerciseIndex.Found?
    @State private var scroll = ScrollPosition(edge: .top)

    /// The same exercise can be the lifter's own and in the list, so its own row has an id of its own.
    private struct Line: Identifiable {
        let place: String
        let lift: LibraryLift
        var note: String?
        var id: String { "\(place)|\(lift.id)" }
    }

    init(query: String = "") { _ask = State(initialValue: ExerciseIndex.Ask(query: query)) }

    private var shelf: ExerciseShelf? { model.account.map { ExerciseShelf.of($0) } }

    var body: some View {
        let shelf = self.shelf
        let shown = ask.isBlank ? shelf?.index?.everything : found
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let shelf, let shown { list(shelf, shown) }
                else if shelf?.failed == true, shelf?.index == nil {
                    note("The exercise list isn’t on this phone yet. It needs a connection the first time.")
                    Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Tokens.s9)
        }
        .scrollPosition($scroll)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) { top(shown) }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Exercises")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task(id: LibraryAsk(ask: ask, revision: shelf?.revision ?? 0)) { await find() }
        .onChange(of: ask) { scroll.scrollTo(edge: .top) }
        .onChange(of: model.logRevision) { if let account = model.account { shelf?.list(account) } }
    }

    // MARK: What to look for

    private func top(_ shown: ExerciseIndex.Found?) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            searchField
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Tokens.s4) { filters(shown) }
                VStack(alignment: .leading, spacing: Tokens.s2) { filters(shown) }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, Tokens.s4)
        .background(Theme.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.ruleHair).frame(height: 1) }
    }

    private var searchField: some View {
        HStack(spacing: Tokens.s4) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            TextField("Search exercises", text: $ask.query, prompt: Text("Search exercises").foregroundStyle(Theme.placeholder))
                .font(Words.body).foregroundStyle(Theme.text)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityIdentifier("library-search")
            if !ask.query.isEmpty {
                Button { ask.query = "" } label: {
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

    @ViewBuilder
    private func filters(_ shown: ExerciseIndex.Found?) -> some View {
        filter("Muscle", every: "All muscles", chosen: $ask.muscle, title: ExerciseWords.muscle, choices: shown?.muscles ?? [])
            .accessibilityIdentifier("library-muscle")
        filter("Equipment", every: "All equipment", chosen: $ask.equipment, title: ExerciseWords.equipment, choices: shown?.equipment ?? [])
            .accessibilityIdentifier("library-equipment")
    }

    private func filter(_ name: String, every: String, chosen: Binding<String?>, title: (String) -> String,
                        choices: [ExerciseIndex.Choice]) -> some View {
        let value = chosen.wrappedValue
        let label = value.map(title) ?? name
        return Menu {
            Picker(name, selection: chosen) {
                Text(every).tag(String?.none)
                ForEach(choices) { c in Text(c.label).tag(String?.some(c.id)) }
            }
        } label: {
            HStack(spacing: Tokens.s2) {
                Text(label).font(Words.plainStrong).fixedSize()
                Image(systemName: "chevron.down").font(Words.smallStrong).accessibilityHidden(true)
            }
            .padding(.horizontal, Tokens.s6)
            .frame(minHeight: Theme.minTarget)
            .foregroundStyle(value == nil ? Theme.text : Theme.onAccent)
            .background(value == nil ? Theme.key : Theme.accent, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        }
        .accessibilityLabel(value == nil ? name : "\(name), \(label)")
    }

    // MARK: What there is

    @ViewBuilder
    private func list(_ shelf: ExerciseShelf, _ shown: ExerciseIndex.Found) -> some View {
        if ask.isBlank {
            let mine = own(shelf)
            if !mine.isEmpty {
                head("Your lifts")
                ForEach(mine) { row($0) }
            }
        } else if shown.count > 0 {
            head(ExerciseWords.count(shown.count))
        } else {
            note(ExerciseWords.nothing(ask))
        }
        ForEach(shown.groups) { group in
            // One letter under a filter's own heading would be a second title.
            if !group.title.isEmpty { head(group.title) }
            ForEach(group.lifts) { row(Line(place: "all", lift: $0)) }
        }
    }

    private func own(_ shelf: ExerciseShelf) -> [Line] {
        guard let index = shelf.index else { return [] }
        return shelf.logged.prefix(5).compactMap { r -> Line? in
            guard let lift = index[r.exerciseId] else { return nil }
            return Line(place: "own", lift: lift, note: RecordText.lift(r, today: model.localDate, timeZone: .current))
        }
    }

    private func head(_ title: String) -> some View {
        Text(title).eyebrow(weight: .bold).padding(.top, Tokens.s8).padding(.bottom, Tokens.s2)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ line: Line) -> some View {
        NavigationLink { ExercisePage(id: line.lift.id, name: line.lift.name) } label: {
            ExerciseLinkRow(lift: line.lift, note: line.note)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("library-\(line.place)-\(line.lift.id)")
    }

    private func note(_ s: String) -> some View {
        Text(s).font(Words.body).foregroundStyle(Theme.textDim).padding(.top, Tokens.s8)
    }

    // MARK: Loading

    private func load() async {
        guard let account = model.account, let shelf else { return }
        await shelf.load(account)
        await shelf.loadLogged(account)
    }

    private func find() async {
        guard !ask.isBlank, let index = shelf?.index else { return }
        let ask = self.ask
        let answer = await Task.detached(priority: .userInitiated) { index.find(ask) }.value
        if !Task.isCancelled { found = answer }
    }
}

/// A library row that leads to the exercise.
private struct ExerciseLinkRow: View {
    let lift: LibraryLift
    var note: String?

    var body: some View {
        HStack {
            ExerciseRow(lift: lift, note: note)
            Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .padding(.vertical, Tokens.s4)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.ruleHair).frame(height: 1) }
    }
}

/// One exercise: how it is done, what the lifter has done of it, and others like it.
struct ExercisePage: View {
    @Environment(AppModel.self) private var model
    let id: String
    let name: String

    @State private var demo: ExerciseDemo?
    @State private var demoFailed = false
    @State private var records: Cached<LiftRecords>?
    @State private var sets: Cached<LiftSets>?
    @State private var similar: [LibraryLift] = []

    private var shelf: ExerciseShelf? { model.account.map { ExerciseShelf.of($0) } }
    private var lift: LibraryLift? { shelf?.index?[id] }

    /// The lift page's own numbers; this phone's log is laid over the sets.
    private var page: LiftPage {
        _ = model.logRevision
        let log = (try? model.account?.log.all()) ?? []
        let facts = LiftFacts(records: records?.value, sets: sets, weeks: nil, goalKg: nil, exerciseId: id, log: log)
        return LiftPage.build(facts, unit: model.settings.unit, today: model.localDate, timeZone: .current)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                header
                if let media = demo?.media { ExerciseMotion(media: media, name: name) }
                own(page)
                howTo
                others
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadDemo() }
        .task { await loadOwn() }
        .task(id: shelf?.revision) { await findSimilar() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(name).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            if let lift, !ExerciseWords.line(lift).isEmpty {
                Text(ExerciseWords.line(lift)).font(Words.body).foregroundStyle(Theme.text)
            }
            if let also = ExerciseWords.alsoWorks(lift, demo?.secondaryMuscles) { dim(also) }
        }
    }

    /// Nothing where nothing has been logged: the page is about the movement.
    @ViewBuilder
    private func own(_ page: LiftPage) -> some View {
        if page.lead != nil || !page.sessions.isEmpty {
            NavigationLink { LiftView(exerciseId: id, name: name) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: Tokens.s4) {
                        Text("Your lift").eyebrow(weight: .bold)
                        if let lead = page.lead {
                            VStack(alignment: .leading, spacing: Tokens.s1) {
                                Text(lead.figure).font(Words.heading).foregroundStyle(Theme.text)
                                Text(lead.label).font(Words.note).foregroundStyle(Theme.text)
                                dim(lead.best)
                            }
                        }
                        if let last = page.sessions.first {
                            VStack(alignment: .leading, spacing: Tokens.s1) {
                                dim("Last time · \(last.day)")
                                Text(last.sets).font(Words.strong).foregroundStyle(Theme.text)
                            }
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                }
                .cardStyle(radius: Tokens.radiusCard)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityIdentifier("exercise-own")
        }
    }

    @ViewBuilder private var howTo: some View {
        if let demo {
            let steps = ExerciseSteps(demo.instructions)
            if !steps.whole.isEmpty {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    Text("How to do it").eyebrow(weight: .bold)
                    ExerciseStepsView(steps: steps)
                }
            } else if demo.media == nil {
                dim("No pictures or steps for this one yet.")
            }
        } else if demoFailed {
            dim("Couldn’t load how it is done. It needs a connection the first time; after that the steps stay on this phone.")
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var others: some View {
        if !similar.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Similar").eyebrow(weight: .bold)
                ForEach(similar) { x in
                    NavigationLink { ExercisePage(id: x.id, name: x.name) } label: { ExerciseLinkRow(lift: x) }
                        .buttonStyle(RowButtonStyle())
                        .accessibilityIdentifier("similar-\(x.id)")
                }
            }
        }
    }

    private func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }

    // MARK: Loading

    private func loadDemo() async {
        guard demo == nil, let account = model.account else { return }
        demo = await account.reads.exerciseDemo(id: id)?.value
        demoFailed = demo == nil
    }

    private func loadOwn() async {
        guard let source = model.account?.records else { return }
        async let best = source.lift(exerciseId: id)
        async let logged = source.liftSets(exerciseId: id)
        let (newRecords, newSets) = await (best, logged)
        // What was on screen stays where this read had no answer.
        if let newRecords { records = newRecords }
        if let newSets { sets = newSets }
    }

    private func findSimilar() async {
        guard let shelf, let index = shelf.index else { return }
        let id = self.id, done = shelf.logged.map(\.exerciseId)
        similar = await Task.detached(priority: .userInitiated) { index.similar(to: id, done: done) }.value
    }
}
