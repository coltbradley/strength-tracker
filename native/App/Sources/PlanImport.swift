// Bringing in a running coach's plan (ST-53, frames P1a to P1d): two ways in,
// the day each workout file is for, and the draft the athlete checks. The plan
// is the coach's: a correction writes a new draft, and only the filled button
// makes one live. What each screen says is StrengthPresentation/PlanImport.swift.

import StrengthPresentation
import StrengthReads
import SwiftUI
import UniformTypeIdentifiers

struct PlanImportSheet: View {
    typealias Source = any RunningPlanReads & RunningPlanWrites

    @Environment(\.dismiss) private var dismiss
    private let source: Source
    private let openCoach: () -> Void
    private let changed: () -> Void
    /// Files the app was opened with, from Files or Mail.
    private let incoming: [URL]

    @State private var state: RunningPlanState
    @State private var coach: String
    /// What the chosen files held, until a draft is written from them.
    @State private var files: PlanFilesModel?
    /// Kept so that a lost connection does not mean choosing them again.
    @State private var opened: [PlanImportFile] = []
    @State private var choosing = false
    @State private var editing: PlanEditing?
    @State private var renaming = false
    @State private var newName = ""
    @State private var askingNotThis = false
    @State private var busy = false
    @State private var problem: String?
    /// The shared files already opened, so coming back to this screen does not open them again.
    @State private var openedIncoming: [URL] = []
    /// The last draft sent, so a second try is the same draft.
    @State private var sent: PlanDraft?

    init(state: RunningPlanState, source: Source, openCoach: @escaping () -> Void, changed: @escaping () -> Void) {
        self.init(state: state, source: source, incoming: [], openCoach: openCoach, changed: changed)
    }

    init(state: RunningPlanState, source: Source, incoming: [URL], openCoach: @escaping () -> Void, changed: @escaping () -> Void) {
        self.source = source
        self.openCoach = openCoach
        self.changed = changed
        self.incoming = incoming
        _state = State(initialValue: state)
        _coach = State(initialValue: state.draft?.sourceLabel ?? state.live?.sourceLabel ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) { stage }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, Tokens.s9)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(busy).accessibilityIdentifier("running-plan-close")
                }
            }
        }
        .interactiveDismissDisabled(busy)
        // Any file can be picked: one that is not a workout is told why.
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): open(urls)
            case .failure: problem = PlanImportText.notOpened
            }
        }
        .task(id: incoming) { await openIncoming() }
        .sheet(item: $editing) { e in
            PlanRunEditor(form: e.form, isNew: e.runId == nil, canSaveUnchanged: e.answering != nil,
                          firstGuess: state.draft?.coversFrom ?? state.today, busy: busy, problem: problem) { run in
                correct(.save(run, replacing: e.runId, answering: e.answering))
            } remove: {
                if let id = e.runId { correct(.remove(id)) }
            }
        }
        .sheet(isPresented: $askingNotThis) {
            PlanNotThisSheet(lines: PlanCheckModel.notThis(state), busy: busy, problem: problem) { notThis() }
        }
        .alert("Whose plan is it?", isPresented: $renaming) {
            TextField("Your coach’s name", text: $newName).accessibilityIdentifier("running-plan-name")
            Button("Save") { correct(.rename(newName)) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The name your running coach or their company goes by.") }
    }

    @ViewBuilder
    private var stage: some View {
        if let files {
            if files.runs.isEmpty { nothingRead(files) } else { days(files) }
        } else if let check = PlanCheckModel(state) {
            draftCheck(check)
        } else {
            waysIn
        }
    }

    @ViewBuilder
    private var said: some View {
        if let problem {
            Text(problem).font(Typeface.sans(15)).foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("running-plan-problem")
        }
    }

    // MARK: P1a, two ways in

    @ViewBuilder
    private var waysIn: some View {
        PlanTitle(eyebrow: nil, title: "Bring in a running plan")
        Text("For a plan your running coach wrote. You check every run before it counts, and nobody here can change it afterwards.")
            .font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        said
        if problem != nil && !opened.isEmpty {
            Button("Try again") { tryAgain() }.buttonStyle(PrimaryButtonStyle()).disabled(busy)
        }
        wayIn("Workout files", "FIT files, or a ZIP of them, from your coach or their app. You can also share them here from Files or Mail.") {
            problem = nil
            choosing = true
        }
        .accessibilityIdentifier("running-plan-files")
        wayIn("Screenshot or text", "Opens Coach. Claude reads the week and fills in a draft for you to check.") { goToCoach() }
            .accessibilityIdentifier("running-plan-coach")
        if busy { PlanWorking(text: "Reading the files") }
        Text("Nothing shows in Today or Week until you confirm it.").eyebrow(size: 12)
    }

    private func wayIn(_ title: String, _ detail: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: Tokens.s3) {
                HStack {
                    Text(title).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                    Spacer()
                    PlanChevron()
                }
                .frame(minHeight: Theme.minTarget)
                Text(detail).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: P1d, nothing could be read

    @ViewBuilder
    private func nothingRead(_ files: PlanFilesModel) -> some View {
        PlanTitle(eyebrow: "Workout files", title: "None of these could be read")
        Text("Nothing was saved, and your current plan has not changed.").font(Typeface.sans(16)).foregroundStyle(Theme.text)
        rejected(files)
        Text("A PDF or a picture works another way: give it to Coach, and Claude drafts the week for you to check.")
            .font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        said
        if busy { PlanWorking(text: "Reading the files") }
        VStack(spacing: Tokens.s4) {
            Button("Choose other files") { choosing = true }.buttonStyle(PrimaryButtonStyle())
            Button("Open Coach") { goToCoach() }.buttonStyle(PlanOutlineStyle())
        }
        .disabled(busy)
    }

    private func rejected(_ files: PlanFilesModel) -> some View {
        VStack(spacing: 0) {
            ForEach(files.rejected) { r in
                PlanListRow(day: "–", month: nil) {
                    Text(verbatim: r.file).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                    Text(r.why).font(Typeface.mono(12)).textCase(.uppercase).foregroundStyle(Theme.textDim)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: The day each file is for (not drawn; P1b's style)

    @ViewBuilder
    private func days(_ files: PlanFilesModel) -> some View {
        PlanTitle(eyebrow: "Workout files · nothing saved yet", title: "Which day is each run for?")
        Text(files.runs.count == 1
             ? "A workout file does not say its day. Give it the day your coach did."
             : "A workout file does not say its day. Give each one the day your coach did.")
            .font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        PlanField("Whose plan") {
            TextField("Your coach’s name", text: $coach)
                .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                .textInputAutocapitalization(.words).autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier("running-plan-coach-name")
        }
        VStack(spacing: 0) {
            ForEach(files.runs) { run in fileRow(run) }
        }
        if !files.rejected.isEmpty {
            Text("Not read").eyebrow(Theme.text, weight: .bold)
            rejected(files)
        }
        if state.draft != nil {
            Text("A draft is already waiting. This one takes its place.").font(Typeface.sans(15)).foregroundStyle(Theme.text)
        }
        said
        if busy { PlanWorking(text: "Working") }
        VStack(spacing: Tokens.s4) {
            Button("Make the draft to check") { importFiles() }.buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("running-plan-make-draft")
            Button("Choose other files") { choosing = true }.buttonStyle(PlanOutlineStyle())
        }
        .disabled(busy)
    }

    private func fileRow(_ run: PlanFilesModel.Run) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Rectangle().fill(Theme.ruleHair).frame(height: 1)
            Text(verbatim: run.run.title).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text).padding(.top, Tokens.s4)
            Text(verbatim: run.facts).font(Typeface.mono(12)).textCase(.uppercase).foregroundStyle(Theme.textDim)
            Text(verbatim: run.file).font(Typeface.mono(12)).foregroundStyle(Theme.textDim)
            if let unread = run.unread {
                Text(verbatim: unread).font(Typeface.sans(14)).foregroundStyle(Theme.text)
            }
            ViewThatFits(in: .horizontal) {
                HStack { fileDay(run); Spacer(); leaveOut(run) }
                VStack(alignment: .leading) { fileDay(run); leaveOut(run) }
            }
        }
        .padding(.bottom, Tokens.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func leaveOut(_ run: PlanFilesModel.Run) -> some View {
        Button("Leave out") {
            files?.leaveOut(run.id)
            // Nothing left: back to the two ways in, not "none could be read".
            if files?.runs.isEmpty == true { files = nil }
        }
        .buttonStyle(LinkButtonStyle(color: Theme.textDim)).disabled(busy)
        .accessibilityLabel("Leave out \(run.run.title)")
    }

    @ViewBuilder
    private func fileDay(_ run: PlanFilesModel.Run) -> some View {
        if let day = run.day {
            PlanDayPicker(label: "Day of \(run.run.title)", day: day) { files?.setDay(run.id, $0) }.disabled(busy)
        } else {
            Button("Choose the day") {
                let guess = files?.suggestedDay(run.id, today: state.today) ?? state.today
                files?.setDay(run.id, guess)
            }
                .buttonStyle(LinkButtonStyle()).disabled(busy)
                .accessibilityLabel("Choose the day of \(run.run.title)")
        }
    }

    // MARK: P1b, the draft

    @ViewBuilder
    private func draftCheck(_ check: PlanCheckModel) -> some View {
        PlanTitle(eyebrow: "Draft · not live yet", title: "Is this your coach’s plan?")
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(verbatim: check.coach).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("running-plan-source")
                Text(check.facts).eyebrow(size: 12)
            }
            Spacer()
            Button {
                problem = nil
                newName = check.coach
                renaming = true
            } label: {
                Text("Rename").eyebrow(Theme.text, size: 12, weight: .bold)
                    .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(busy)
            .accessibilityIdentifier("running-plan-rename")
        }
        ForEach(check.unread) { u in unreadCard(u) }
        VStack(spacing: 0) {
            ForEach(Array(check.runs.enumerated()), id: \.element.id) { i, run in
                runRow(run).accessibilityIdentifier("running-plan-run-\(i)")
            }
        }
        // Not drawn: a run the import never saw has no unread line to tap.
        Button("Add a run") { edit(PlanEditing(runId: nil, answering: nil, form: PlanRunForm(day: nil))) }
            .buttonStyle(LinkButtonStyle()).disabled(busy)
            .accessibilityIdentifier("running-plan-add")
        if !check.questions.isEmpty { questions(check.questions) }
        said
        if busy { PlanWorking(text: "Working") }
        VStack(spacing: Tokens.s4) {
            Button("Confirm as my coach’s plan") { confirm(check.planId) }.buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("running-plan-confirm")
            Button("Not this") { problem = nil; askingNotThis = true }.buttonStyle(PlanOutlineStyle())
                .accessibilityIdentifier("running-plan-not-this")
        }
        .disabled(busy)
    }

    private func unreadCard(_ u: PlanCheckModel.Unread) -> some View {
        let day = u.day.map { Text(verbatim: "\($0) · ").font(Typeface.sans(15, .bold)) } ?? Text(verbatim: "")
        return Button { open(u) } label: {
            HStack {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text("Could not read").eyebrow(Theme.text, size: 12, weight: .bold)
                    (day + Text(verbatim: u.text).font(Typeface.sans(15)))
                        .foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                }
                Spacer()
                PlanChevron()
            }
            .padding(Tokens.s8)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(Theme.card)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.accent).frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.ruleHair, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityIdentifier("running-plan-unread-\(u.id)")
    }

    private func runRow(_ run: PlanCheckModel.Run) -> some View {
        Button {
            guard let content = state.draftRuns.first(where: { $0.id == run.id })?.content else { return }
            edit(PlanEditing(runId: run.id, answering: nil, form: PlanRunForm(content)))
        } label: {
            PlanListRow(day: run.day, month: run.month, chevron: true) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Tokens.s3) { runName(run) }
                    VStack(alignment: .leading, spacing: Tokens.s2) { runName(run) }
                }
                Text(verbatim: run.facts).font(Typeface.mono(12)).textCase(.uppercase).foregroundStyle(Theme.textDim)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy)
    }

    @ViewBuilder
    private func runName(_ run: PlanCheckModel.Run) -> some View {
        Text(verbatim: run.title).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
        ForEach(run.tags, id: \.self) { tag in
            Text(tag).font(Typeface.mono(11, .bold)).textCase(.uppercase).foregroundStyle(Theme.text)
                .padding(.horizontal, Tokens.s3).padding(.vertical, Tokens.s1)
                .overlay(RoundedRectangle(cornerRadius: Tokens.rSeg).stroke(Theme.text, lineWidth: 1))
        }
    }

    private func questions(_ list: [PlanCheckModel.Question]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Worth asking your coach").eyebrow(Theme.text, size: 12, weight: .bold)
            ForEach(list) { q in
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    if let about = q.about { Text(verbatim: about).font(Typeface.sans(15, .bold)) }
                    Text(verbatim: q.text).font(Typeface.sans(15))
                }
                .foregroundStyle(Theme.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    /// An unread day opens a new run on it; something unread about a run opens that run.
    private func open(_ u: PlanCheckModel.Unread) {
        if let id = u.runId, let run = state.draftRuns.first(where: { $0.id == id }) {
            edit(PlanEditing(runId: id, answering: u.id, form: PlanRunForm(run.content)))
        } else if let unread = state.draft?.unreadable, unread.indices.contains(u.id) {
            edit(PlanEditing(runId: nil, answering: u.id, form: PlanRunForm(day: unread[u.id].on)))
        }
    }

    private func edit(_ e: PlanEditing) {
        problem = nil
        editing = e
    }

    private func goToCoach() {
        dismiss()
        openCoach()
    }

    // MARK: Files

    private func open(_ urls: [URL]) {
        guard !busy, !urls.isEmpty else { return }
        busy = true
        problem = nil
        Task {
            opened = await PlanImportFile.read(urls)
            await readOpened()
            busy = false
        }
    }

    private func tryAgain() {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            await readOpened()
            busy = false
        }
    }

    /// Several shared files arrive one at a time: wait for the last of them.
    private func openIncoming() async {
        guard !incoming.isEmpty, incoming != openedIncoming else { return }
        repeat {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        } while busy
        openedIncoming = incoming
        open(incoming)
    }

    /// One file at a time, so one that cannot be read never costs the others.
    private func readOpened() async {
        var results: [PlanFileResult] = []
        for file in opened {
            guard let data = file.data else {
                results.append(.rejected(name: file.name, why: file.why ?? PlanImportText.notOpened))
                continue
            }
            guard PlanFilesModel.looksLikeWorkouts(data) else {
                results.append(PlanFilesModel.notWorkouts(file.name))
                continue
            }
            do {
                let read = try await source.readPlanFiles(name: file.name, data: data)
                results += read
            } catch RunningPlanError.refused(let why) {
                results.append(.rejected(name: file.name, why: why))
            } catch RunningPlanError.signedOut {
                files = nil
                problem = PlanImportText.signedOut
                return
            } catch RunningPlanError.offline {
                files = nil
                problem = PlanImportText.offline
                return
            } catch {
                files = nil
                problem = PlanImportText.failed
                return
            }
        }
        files = PlanFilesModel(results)
    }

    // MARK: Writes. `busy` is set before any work starts, so a second tap does nothing.

    private func importFiles() {
        guard !busy, let files else { return }
        do {
            let draft = PlanImportEdit.retrying(sent, try files.draft(coach: coach, state: state))
            write { try await source.importPlan(draft) } then: { await wrote(draft, fromFiles: true) }
            sent = draft
        } catch {
            problem = (error as? PlanImportProblem)?.text ?? PlanImportText.failed
        }
    }

    private func correct(_ change: PlanImportEdit.Change) {
        guard !busy else { return }
        do {
            let draft = PlanImportEdit.retrying(sent, try PlanImportEdit.draft(change, of: state))
            write { try await source.correctPlan(draft) } then: { await wrote(draft, fromFiles: false) }
            sent = draft
        } catch {
            problem = (error as? PlanImportProblem)?.text ?? PlanImportText.failed
        }
    }

    private func confirm(_ id: String) {
        write { try await source.confirmPlan(id: id) } then: {
            changed()
            dismiss()
        }
    }

    private func notThis() {
        guard let id = state.draft?.id else { return }
        write { try await source.dismissPlan(id: id) } then: {
            askingNotThis = false
            changed()
            dismiss()
        }
    }

    /// A draft was written: show it as the server has it.
    private func wrote(_ draft: PlanDraft, fromFiles: Bool) async {
        if let now = await readAgain() {
            state = now
        } else {
            state = PlanImportEdit.written(draft, over: state, fromFiles: fromFiles)
            problem = PlanImportText.savedNotRead
        }
        coach = draft.sourceLabel
        sent = nil
        files = nil
        opened = []
        editing = nil
        changed()
    }

    private func write(_ work: @escaping () async throws -> Void, then: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true
        problem = nil
        let shown = state.draft?.id
        Task {
            do {
                try await work()
                await then()
            } catch RunningPlanError.refused(let why) {
                await refused(why, shown)
            } catch RunningPlanError.signedOut {
                problem = PlanImportText.signedOut
            } catch RunningPlanError.offline {
                problem = PlanImportText.offline
            } catch {
                problem = PlanImportText.failed
            }
            busy = false
        }
    }

    /// The server said no: read the plan again, so what is on screen is what is there.
    private func refused(_ why: String, _ shown: String?) async {
        let now = await readAgain()
        problem = PlanImportText.afterRefusal(why, shown: shown, now: now, fromFiles: files != nil)
        guard let now else { return }
        state = now
        if now.draft?.id != shown {
            // What was open is about a draft that is gone.
            editing = nil
            askingNotThis = false
            changed()
        }
    }

    /// Only a fresh answer counts: a saved copy is from before the write.
    private func readAgain() async -> RunningPlanState? {
        guard let now = await source.runningPlan(week: 0), now.stale == nil else { return nil }
        return now.value
    }
}

/// The run the correction sheet is open on.
private struct PlanEditing: Identifiable {
    let id = UUID()
    /// nil: a run being added.
    var runId: String?
    /// The unread item it was opened from.
    var answering: Int?
    var form: PlanRunForm
}

// MARK: P1c, correct one run

private struct PlanRunEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var form: PlanRunForm
    let isNew: Bool
    /// Opened from something unread: "it is right as it is" is an answer too.
    let canSaveUnchanged: Bool
    /// Where the calendar opens for a run that has no day yet.
    let firstGuess: String
    let busy: Bool
    let problem: String?
    let save: (RunContent) -> Void
    let remove: () -> Void

    @State private var typed: String?
    @State private var path: [Int] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    PlanTitle(eyebrow: "Correct the draft", title: form.heading, size: 22)
                    VStack(spacing: 0) { fields }
                    if let words = form.original?.description {
                        VStack(alignment: .leading, spacing: Tokens.s2) {
                            Text("Your coach wrote").eyebrow(size: 12)
                            Text(verbatim: words).font(Typeface.sans(15)).foregroundStyle(Theme.text)
                        }
                    }
                    Text("Saves a new draft. After you confirm, changes come only from your coach: import the new version.").eyebrow(size: 12)
                    if let said = typed ?? problem {
                        Text(said).font(Typeface.sans(15)).foregroundStyle(Theme.danger).accessibilityIdentifier("running-run-problem")
                    }
                    if busy { PlanWorking(text: "Saving") }
                    buttons
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s9)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.raised.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) } }
            .navigationDestination(for: Int.self) { i in
                if form.steps.indices.contains(i) {
                    PlanStepEditor(step: form.steps[i]) { step in
                        form.setStep(i, step)
                        path = []
                    } remove: {
                        path = []
                        form.removeStep(i)
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var fields: some View {
        PlanField("Day") {
            if let day = form.day {
                PlanDayPicker(label: "Day", day: day) { form.day = $0 }
            } else {
                Button("Choose the day") { form.day = firstGuess }.buttonStyle(LinkButtonStyle())
            }
        }
        PlanField("Name") {
            TextField("Easy", text: $form.title).planTyping()
                .textInputAutocapitalization(.sentences).autocorrectionDisabled().submitLabel(.done)
                .accessibilityIdentifier("running-run-title")
        }
        ForEach(Array(form.steps.enumerated()), id: \.offset) { i, step in
            Button { path = [i] } label: {
                PlanField(PlanImportText.kind(step.kind)) {
                    HStack {
                        Text(verbatim: PlanImportText.step(step)).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.trailing)
                        PlanChevron()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("running-run-step-\(i)")
        }
        if form.showsTotals { totals }
        PlanField("Coach calls it") {
            Menu {
                ForEach(PlanRunForm.labels, id: \.self) { label in
                    Toggle(label.capitalized, isOn: Binding(get: { form.called.contains(label) }, set: { form.call(label, $0) }))
                }
            } label: {
                Text(form.calledText).font(Typeface.sans(16)).foregroundStyle(Theme.accent)
                    .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget).contentShape(Rectangle())
            }
            .accessibilityLabel("Coach calls it \(form.calledText)")
        }
    }

    @ViewBuilder
    private var totals: some View {
        PlanField(form.distanceLabel) {
            TextField("not given", text: $form.distance).planTyping().keyboardType(.decimalPad)
                .accessibilityIdentifier("running-run-distance")
        }
        PlanField("Time") {
            TextField("45 or 2:50", text: $form.time).planTyping().keyboardType(.numbersAndPunctuation)
                .accessibilityIdentifier("running-run-time")
        }
        PlanField("Target") {
            TextField("not given", text: $form.target).planTyping().autocorrectionDisabled()
                .accessibilityIdentifier("running-run-target")
        }
    }

    private var buttons: some View {
        VStack(spacing: Tokens.s4) {
            Button(isNew ? "Add to the draft" : "Save correction") { commit() }.buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("running-run-save")
            if !isNew {
                Button("Remove this run") { typed = nil; remove() }.buttonStyle(PlanOutlineStyle())
                    .accessibilityIdentifier("running-run-remove")
            }
        }
        .disabled(busy)
    }

    private func commit() {
        typed = nil
        if form.isUnchanged && !canSaveUnchanged { dismiss(); return }
        do {
            save(try form.content())
        } catch {
            typed = (error as? PlanImportProblem)?.text ?? PlanImportText.failed
        }
    }
}

/// One step, field by field, so its shape is never lost to free text.
private struct PlanStepEditor: View {
    @State private var form: PlanStepForm
    @State private var typed: String?
    private let done: (PlanStep) -> Void
    private let remove: () -> Void

    init(step: PlanStep, done: @escaping (PlanStep) -> Void, remove: @escaping () -> Void) {
        _form = State(initialValue: PlanStepForm(step))
        self.done = done
        self.remove = remove
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                PlanTitle(eyebrow: "Correct the draft", title: PlanImportText.kind(form.original.kind), size: 22)
                VStack(spacing: 0) {
                    PlanField("Times") {
                        TextField("1", text: $form.repeats).planTyping().keyboardType(.numberPad).accessibilityIdentifier("running-step-times")
                    }
                    PlanField("Time, min") {
                        TextField("4 or 4:30", text: $form.time).planTyping().keyboardType(.numbersAndPunctuation)
                            .accessibilityIdentifier("running-step-time")
                    }
                    PlanField("Distance, m") {
                        TextField("not given", text: $form.metres).planTyping().keyboardType(.decimalPad)
                    }
                    PlanField("Target") {
                        TextField("not given", text: $form.target).planTyping().autocorrectionDisabled()
                    }
                }
                if let typed { Text(typed).font(Typeface.sans(15)).foregroundStyle(Theme.danger) }
                VStack(spacing: Tokens.s4) {
                    Button("Done") {
                        do { done(try form.step()) } catch { typed = (error as? PlanImportProblem)?.text ?? PlanImportText.failed }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("running-step-done")
                    Button("Remove this step", action: remove).buttonStyle(PlanOutlineStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Tokens.s9)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.raised.ignoresSafeArea())
    }
}

/// "Not this" asks first, in the shape of frame P2b.
private struct PlanNotThisSheet: View {
    @Environment(\.dismiss) private var dismiss
    let lines: [String]
    let busy: Bool
    let problem: String?
    let drop: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                PlanTitle(eyebrow: "Not this", title: "Throw this draft away?", size: 22)
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                        Text("–").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                        Text(verbatim: line).foregroundStyle(Theme.text)
                    }
                    .font(Typeface.sans(15))
                }
                if let problem { Text(problem).font(Typeface.sans(15)).foregroundStyle(Theme.danger) }
                VStack(spacing: Tokens.s4) {
                    Button("Throw it away", action: drop).buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("running-plan-throw-away")
                    Button("Keep it") { dismiss() }.buttonStyle(PlanOutlineStyle())
                }
                .disabled(busy)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s9)
        }
        .background(Theme.raised.ignoresSafeArea())
        .interactiveDismissDisabled(busy)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: Pieces

private struct PlanTitle: View {
    let eyebrow: String?
    let title: String
    var size: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            if let eyebrow { Text(eyebrow).eyebrow(Theme.accent, weight: .bold) }
            Text(verbatim: title).font(Typeface.sans(size, .heavy, relativeTo: .title2)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, Tokens.s4)
    }
}

private struct PlanChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(Typeface.sans(14, .bold)).foregroundStyle(Theme.textDim).accessibilityHidden(true)
    }
}

private struct PlanWorking: View {
    let text: String
    var body: some View {
        HStack(spacing: Tokens.s4) {
            ProgressView()
            Text(text).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
        }
    }
}

/// "MON 7", then the run. Stacked when the type is very large.
private struct PlanListRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let day: String
    let month: String?
    var chevron = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.ruleHair).frame(height: 1)
            HStack(spacing: Tokens.s5) {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Tokens.s2) { when; content() }
                } else {
                    when.frame(minWidth: 56, alignment: .leading)
                    VStack(alignment: .leading, spacing: Tokens.s2) { content() }
                }
                Spacer(minLength: 0)
                if chevron { PlanChevron() }
            }
            .padding(.vertical, Tokens.s5)
            .frame(minHeight: 60)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var when: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(day)
            if let month { Text(month) }
        }
        .font(Typeface.mono(12, .bold)).textCase(.uppercase).foregroundStyle(Theme.textDim)
        .fixedSize()
    }
}

/// A label and what is typed or chosen for it, side by side while it fits.
private struct PlanField<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let label: String
    private let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.ruleHair).frame(height: 1)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).eyebrow(size: 12)
                    content
                }
                .padding(.vertical, Tokens.s4)
            } else {
                HStack(spacing: Tokens.s6) {
                    Text(label).eyebrow(size: 12).fixedSize()
                    Spacer(minLength: 0)
                    content.multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 52)
            }
        }
    }
}

private extension View {
    func planTyping() -> some View {
        font(Typeface.sans(16)).foregroundStyle(Theme.text).frame(minHeight: Theme.minTarget)
    }
}

/// `.bo` in the frames: an outlined button under the filled one.
private struct PlanOutlineStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(16, .bold))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(configuration.isPressed ? Theme.keyPress : .clear, in: RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
            .contentShape(Rectangle())
    }
}

/// Picks a calendar day. A day has no time zone, so this one works in UTC
/// throughout and never slips a day on the phone's own.
private struct PlanDayPicker: View {
    let label: String
    let day: String
    let pick: (String) -> Void

    private static let utc = TimeZone(identifier: "UTC") ?? .gmt
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        c.locale = Locale.current
        return c
    }()

    var body: some View {
        DatePicker(label, selection: Binding(
            get: { Date(timeIntervalSince1970: Double(Dates.dayNumber(day) ?? 0) * 86_400) },
            set: { pick(Dates.localDate($0, Self.utc)) }), displayedComponents: .date)
            .labelsHidden()
            .datePickerStyle(.compact)
            .environment(\.timeZone, Self.utc)
            .environment(\.calendar, Self.calendar)
            .frame(minHeight: Theme.minTarget)
    }
}

// MARK: Reading files off the device

struct PlanImportFile: Sendable {
    var name: String
    var data: Data?
    /// Why there is no data.
    var why: String?

    /// The server's own limit (endurance-sync, handler.ts).
    private static let maxBytes = 25 * 1024 * 1024

    /// Off the main actor: a file in iCloud may have to be fetched first.
    static func read(_ urls: [URL]) async -> [PlanImportFile] {
        await Task.detached(priority: .userInitiated) { urls.map { read($0) } }.value
    }

    private static func read(_ url: URL) -> PlanImportFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var file = PlanImportFile(name: url.lastPathComponent, data: nil, why: PlanImportText.notOpened)
        var refused: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &refused) { at in
            if let size = try? at.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes {
                file.why = PlanImportText.tooBig
                return
            }
            file.data = try? Data(contentsOf: at)
        }
        return file
    }
}

// MARK: Files opened from Files or Mail

/// Shows the import when the app is opened with workout files. It waits while
/// a workout is on screen: a running plan never comes between a lifter and a set.
struct PlanFilesHandoff: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Coach opens once this sheet is gone: one sheet at a time.
    @State private var coachNext = false
    @State private var showCoach = false
    let changed: () -> Void

    func body(content: Content) -> some View {
        // Read here, so a change to either draws this again.
        let show = !model.openedPlanFiles.isEmpty && model.presentedSession == nil
        content
            .sheet(isPresented: Binding(get: { show }, set: { if !$0 { model.forgetPlanFiles() } }), onDismiss: {
                showCoach = coachNext
                coachNext = false
            }) {
                OpenedPlanFiles(files: model.openedPlanFiles, openCoach: { coachNext = true }, changed: changed)
            }
            .sheet(isPresented: $showCoach) { CoachView() }
    }
}

/// The import needs to know what is live and what is waiting before it starts.
private struct OpenedPlanFiles: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let files: [URL]
    let openCoach: () -> Void
    let changed: () -> Void

    @State private var ready: (state: RunningPlanState, source: PlanImportSheet.Source)?
    @State private var asked = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let ready {
                PlanImportSheet(state: ready.state, source: ready.source, incoming: files, openCoach: openCoach, changed: changed)
            } else {
                NavigationStack {
                    Group {
                        if asked {
                            ContentUnavailableView {
                                Label("Your running plan could not be read", systemImage: "icloud.slash")
                            } description: {
                                Text("Nothing changed. Bringing in a plan needs a connection.")
                            } actions: {
                                Button("Try again") { asked = false; attempt += 1 }
                            }
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.paper.ignoresSafeArea())
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                }
            }
        }
        .task(id: attempt) {
            guard ready == nil else { return }
            if let source = RunReads.source(for: model), let plan = await source.runningPlan(week: 0) {
                ready = (plan.value, source)
            }
            asked = true
        }
    }
}
