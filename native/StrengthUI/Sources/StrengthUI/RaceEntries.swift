// The ways to a race: the card on Season with every race and "Add a race", the
// offer on a run's own page, and the one form behind both. Words and rules are
// StrengthPresentation's (RaceDraft.swift).

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct RaceForm: Identifiable {
    let draft: RaceDraft
    var id: String { draft.id }

    /// A race's id is made here, once: sent twice it is still one race.
    static func newId() -> String { UUID().uuidString.lowercased() }
}

struct RacesCard: View {
    /// What is shown, once for each answer.
    struct Found: Sendable {
        var races: [RaceEntry]
        var list: RaceList?
        var longest: [Activity]
        var guesses: [RaceGuess]
    }

    let reads: any AnalysisReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    @State private var found: Found?
    @State private var form: RaceForm?
    @State private var showsAll = false
    @Environment(\.openRace) private var openRace

    var body: some View {
        VStack(spacing: 0) {
            if let desk = reads as? any RaceDesk {
                Group {
                    if let found {
                        card(found)
                        // With a race to come this is on its page, and one line leads there.
                        if found.list?.ahead.isEmpty ?? true { OnTrackCard(reads: reads, timeZone: timeZone, today: today, reload: reload).padding(.horizontal, 16) }
                    } else {
                        Color.clear.frame(height: 0)
                    }
                }
                .task(id: reload + RaceChanges.shared.count) { await read(desk) }
                .sheet(item: $form) { RaceFormSheet(writes: desk, form: $0) }
            }
        }
    }

    private func read(_ desk: any RaceDesk) async {
        let zone = timeZone, today = today
        if found == nil, let saved = await SavedCopy.of({ await Self.load(desk, zone, today) }), !Task.isCancelled { found = saved.value }
        if let answer = await Self.load(desk, zone, today), !Task.isCancelled { found = answer.value }
    }

    private static func load(_ desk: any RaceDesk, _ zone: TimeZone, _ today: String) async -> Cached<Found>? {
        guard let races = await desk.races() else { return nil }
        let list = RaceList.build(races.value, today: today)
        // With a race that was run on record there is nothing to guess.
        var longest: [Activity] = []
        if list?.past.isEmpty ?? true, let runs = await desk.longestRuns() { longest = runs.value }
        return Cached(value: Found(races: races.value, list: list, longest: longest,
                                   guesses: RaceGuess.build(longest, races: races.value, today: today, timeZone: zone)),
                      fetchedAt: races.fetchedAt, stale: races.stale)
    }

    private func card(_ found: Found) -> some View {
        let isComing = found.list?.ahead.isEmpty == false
        return CardFrame(title: "Races") {
            if !isComing {
                NoteText("No race is coming up. Add the one you train for, to see your weeks beside what it asks.")
                add(found).buttonStyle(PrimaryButtonStyle())
            }
            if let list = found.list {
                if !list.ahead.isEmpty { RaceRows(rows: list.ahead) }
                if let next = list.ahead.first, let openRace {
                    CardLink("Your last 6 weeks, for \(next.title)") { openRace(next.id) }.accessibilityIdentifier("open-on-track")
                }
                if !list.past.isEmpty {
                    if !list.ahead.isEmpty { Text("Run").font(Words.noteStrong).foregroundStyle(Theme.textDim) }
                    RaceRows(rows: showsAll ? list.past : Array(list.past.prefix(RaceList.shown)))
                    if list.past.count > RaceList.shown, !showsAll {
                        Button("Show all \(list.past.count)") { showsAll = true }.buttonStyle(LinkButtonStyle())
                    }
                }
            }
            if isComing { add(found).buttonStyle(LinkButtonStyle()) }
            if !found.guesses.isEmpty {
                Divider()
                Text(RaceGuess.title).font(Words.strong)
                NoteText("Your longest runs. Pick one to save it as a race.")
                ForEach(found.guesses) { guess in
                    Button { pick(guess.id, found) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(guess.title).font(Words.plainStrong)
                            NoteText(guess.detail)
                        }
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("race-guess-\(guess.id)")
                }
            }
        }
        .padding([.horizontal, .bottom], 16)
    }

    private func add(_ found: Found) -> some View {
        Button("Add a race") { form = RaceForm(draft: .next(id: RaceForm.newId(), today: today, races: found.races)) }
            .accessibilityIdentifier("race-add")
    }

    private func pick(_ id: String, _ found: Found) {
        guard let run = found.longest.first(where: { $0.id == id }) else { return }
        form = RaceForm(draft: .from(run, id: RaceForm.newId(), races: found.races, timeZone: timeZone))
    }
}

/// On a run's page: the race it was, or the way to say that it was one. In
/// plain sight only where the run stands out from the weeks before it.
struct RaceRunEntry: View {
    struct Found: Sendable {
        var offer: RaceOffer?
        var run: Activity?
        var races: [RaceEntry]
    }

    let reads: any EnduranceReads
    let id: String
    let timeZone: TimeZone
    @State private var found: Found?
    @State private var form: RaceForm?
    @Environment(\.openRace) private var openRace

    var body: some View {
        if let desk = reads as? any RaceDesk {
            Group {
                switch found?.offer {
                case nil: Color.clear.frame(height: 0)
                case .race(let race, let name)?:
                    CardLink("Race: \(name)") { openRace?(race) }.accessibilityIdentifier("run-open-race")
                case .ask(let why?)?:
                    CardFrame(title: "Was this a race?") {
                        NoteText(why)
                        ask
                    }
                case .ask(nil)?: ask
                }
            }
            .task(id: "\(id) \(RaceChanges.shared.count)") { await read(desk) }
            .sheet(item: $form) { RaceFormSheet(writes: desk, form: $0) }
        }
    }

    private var ask: some View {
        Button(RaceOffer.action) {
            guard let found, let run = found.run else { return }
            form = RaceForm(draft: .from(run, id: RaceForm.newId(), races: found.races, timeZone: timeZone))
        }
        .buttonStyle(LinkButtonStyle())
        .accessibilityIdentifier("run-was-race")
    }

    /// Without both answers nothing is offered: the run may be a race already.
    private func read(_ desk: any RaceDesk) async {
        let id = id
        async let allRaces = desk.races()
        async let question = desk.raceRunInQuestion(id: id)
        guard let races = await allRaces?.value, let answer = await question, let build = answer.value, !Task.isCancelled else { return }
        found = Found(offer: RaceOffer.build(build, races: races), run: build.run, races: races)
    }
}

struct RaceFormSheet: View {
    let writes: any RaceWrites
    @State private var draft: RaceDraft
    @State private var problem: String?
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    init(writes: any RaceWrites, form: RaceForm) {
        self.writes = writes
        _draft = State(initialValue: form.draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem {
                    Text(problem).foregroundStyle(Theme.danger).accessibilityIdentifier("race-form-problem")
                }
                Section {
                    TextField("Name", text: $draft.name).accessibilityIdentifier("race-name")
                    CivilDayPicker(title: "Date", day: $draft.day).accessibilityIdentifier("race-date")
                }
                Section {
                    figure("Distance, \(draft.unit.symbol)", $draft.distance, "race-distance", decimal: true)
                    figure("Climb, \(draft.unit.heightSymbol)", $draft.climb, "race-climb")
                    figure("Descent, \(draft.unit.heightSymbol)", $draft.descent, "race-descent")
                    Picker("Ground", selection: $draft.terrain) {
                        Text("Not said").tag(String?.none)
                        ForEach(RaceDraft.terrains, id: \.0) { Text($0.1).tag(String?.some($0.0)) }
                        if draft.terrain == "treadmill" { Text("Treadmill").tag(String?.some("treadmill")) }
                    }
                }
                Section("How important is it?") {
                    Picker("How important is it?", selection: $draft.priority) {
                        ForEach(RaceDraft.priorities, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.inline)
                }
                Section("Goal") {
                    Picker("Goal", selection: $draft.goal) {
                        ForEach(RaceDraft.GoalKind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    if draft.goal == .time {
                        figure("Hours", $draft.hours, "race-goal-hours")
                        figure("Minutes", $draft.minutes, "race-goal-minutes")
                        figure("Seconds", $draft.seconds, "race-goal-seconds")
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isSaving)
            // What stood in the way may be put right now.
            .onChange(of: draft) { problem = nil }
            .navigationTitle(draft.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(isSaving).accessibilityIdentifier("race-save")
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        #if os(macOS)
        .frame(width: 460, height: 620)
        #endif
    }

    private func figure(_ label: String, _ text: Binding<String>, _ id: String, decimal: Bool = false) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text("Not said"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                #endif
                .accessibilityIdentifier(id)
        }
    }

    private func save() {
        let race: RaceEvent
        switch draft.event() {
        case .failure(let error):
            problem = error.message
            return
        case .success(let event): race = event
        }
        problem = nil
        isSaving = true
        let isNew = draft.isNew, was = draft.was
        Task {
            do {
                try await writes.saveRace(race, was: was, isNew: isNew)
                RaceChanges.shared.count += 1
                dismiss()
            } catch let error as RaceWriteError {
                problem = error.message
            } catch {
                problem = "The race was not saved. Try again."
            }
            isSaving = false
        }
    }
}

/// A civil day: picked and kept in UTC, so no zone moves it.
struct CivilDayPicker: View {
    let title: String
    @Binding var day: String
    var latest: String?
    private static let utc = TimeZone(identifier: "UTC")!
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        c.locale = Locale.current
        return c
    }()

    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Self.date(day) },
            set: { day = Dates.localDate($0, Self.utc) }), in: Date.distantPast...(latest.map(Self.date) ?? .distantFuture), displayedComponents: .date)
            .environment(\.timeZone, Self.utc)
            .environment(\.calendar, Self.calendar)
    }

    private static func date(_ day: String) -> Date { Date(timeIntervalSince1970: Double(Dates.dayNumber(day) ?? 0) * 86_400) }
}
#endif
