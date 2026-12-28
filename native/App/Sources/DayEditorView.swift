import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

/// The plan editor for one day (pwa/src/screens/Plan.tsx). It renders BLOCKS
/// of ENTRIES (StrengthCore.Sections), never rows, so a move or a section
/// change cannot split a ramp or tear a superset. Every change is one atomic
/// server call (PlanEditService); a day a session points at is locked, and
/// the editor says so before anyone types.
struct DayEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workout: PlannedWorkout
    let onChange: () async -> Void

    @State private var rows: [ResolvedPrescription] = []
    @State private var locked: Bool?
    @State private var busy = false
    @State private var message: String?
    @State private var editing: ResolvedPrescription?
    @State private var adding = false
    @State private var renaming: PlanBlock<ResolvedPrescription>?
    @State private var newName = ""
    @State private var savingTemplate = false
    @State private var templateName = ""
    @State private var removing: ResolvedPrescription?
    /// The day's name once changed here; `workout` is as it was when opened.
    @State private var renamed: String??
    @State private var namingDay = false
    @State private var dayName = ""

    var label: String? { renamed ?? workout.label }
    var unit: LoadUnit { model.settings.unit }
    var blocks: [PlanBlock<ResolvedPrescription>] { Sections.planBlocks(rows) }
    var named: Bool { blocks.contains { $0.section != nil } }
    var canEdit: Bool { locked != true && !busy }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    Text(workout.scheduledDate.map(ProgramView.short) ?? "Saved workout").eyebrow(Theme.accent, weight: .bold)
                    HStack(alignment: .firstTextBaseline) {
                        Text(DayTitle.of(label, index: workout.dayIndex)).font(Typeface.sans(24, .heavy)).foregroundStyle(Theme.text)
                        // Not until it is known that no session holds the day: it would be refused.
                        if locked == false {
                            RenamePencil { dayName = label ?? ""; namingDay = true }
                                .disabled(busy)
                                .accessibilityIdentifier("plan-rename")
                        }
                    }
                    if locked == true {
                        Label("A session refers to this day, so its name and exercises are locked. Keep the history intact and edit a future day instead. The workout you did can have its own name, on its page in Record.",
                              systemImage: "lock")
                            .font(Typeface.sans(15)).foregroundStyle(Theme.text)
                            .padding(Tokens.s6)
                            .background(Theme.surfaceDanger, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                            .accessibilityIdentifier("plan-locked")
                    }
                    if let message {
                        Text(message).font(Typeface.sans(15)).foregroundStyle(Theme.danger).accessibilityIdentifier("plan-message")
                    }
                    let issues = Sections.supersetRunIssues(rows)
                    ForEach(issues, id: \.self) { Text($0).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                    if rows.isEmpty {
                        Text("No exercises yet. A day with none is a draft, never a missed workout.")
                            .font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                    }
                    ForEach(Array(blocks.enumerated()), id: \.element.key) { bi, block in
                        blockView(block, index: bi)
                    }
                    if locked != true {
                        Button("Add exercise") { adding = true }
                            .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                            .disabled(!canEdit)
                            .accessibilityIdentifier("plan-add")
                    }
                    if !rows.isEmpty {
                        Button("Save as a workout to reuse") { templateName = label ?? ""; savingTemplate = true }
                            .buttonStyle(LinkButtonStyle())
                            .disabled(busy)
                            .accessibilityIdentifier("plan-save-template")
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Edit day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("plan-done") } }
            .task { await reload() }
            .sheet(item: $editing) { r in
                RowEditor(row: r, unit: unit, knownSections: knownSections) { patch, section, group in
                    // Said in the sheet that asked: this screen is behind it.
                    await attempt { try PlanEditor.commitRow(rows, rowId: r.id, patch: patch, section: section, supersetGroup: group) }
                } onRemove: {
                    editing = nil
                    removing = r
                }
            }
            .sheet(isPresented: $adding) {
                PlanAddExerciseSheet(unit: unit, knownSections: knownSections, existing: rows, dayId: workout.id) { inserts in
                    await insert(inserts)
                }
            }
            .alert("Rename section", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Rename") { if let b = renaming { Task { await run { PlanEditor.renameSection(rows, blockKey: b.key, to: newName) } } } }
                Button("Remove section", role: .destructive) {
                    if let b = renaming { Task { await run { PlanEditor.renameSection(rows, blockKey: b.key, to: nil) } } }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Removing a section keeps its exercises as main work.") }
            .alert("Rename this day", isPresented: $namingDay) {
                TextField("Name", text: $dayName)
                Button("Rename") { Task { await renameDay() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("With no name it is called by its place in the program.") }
            .alert("Save as a workout", isPresented: $savingTemplate) {
                TextField("Name", text: $templateName)
                Button("Save") { Task { await saveTemplate() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("A copy you can add to any day. Editing this day later won't change it.") }
            .confirmationDialog(removing.map { "Remove \($0.exerciseName)?" } ?? "", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let r = removing { Task { await run { PlanEditor.delete(rowId: r.id) } } }
                }
            }
        }
    }

    var knownSections: [String] {
        Array(Set(rows.compactMap { Sections.normalizeSection($0.section) })).sorted()
    }

    func blockView(_ block: PlanBlock<ResolvedPrescription>, index: Int) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if let name = block.section {
                HStack {
                    Button { newName = name; renaming = block } label: {
                        Text(name.uppercased()).eyebrow(Theme.accent, weight: .bold)
                    }
                    .buttonStyle(.plain).disabled(!canEdit)
                    .accessibilityIdentifier("section-\(name)")
                    Spacer()
                    arrows(up: PlanEditor.moveBlock(rows, blockKey: block.key, by: -1),
                           down: PlanEditor.moveBlock(rows, blockKey: block.key, by: 1), label: name)
                }
            } else if named && (index == 0 || blocks[index - 1].section != nil) {
                Text("MAIN WORK").eyebrow(weight: .bold)
            }
            ForEach(block.entries, id: \.key) { entry in entryView(entry) }
        }
    }

    func entryView(_ entry: PlanEntry<ResolvedPrescription>) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Rectangle().fill(Theme.ruleHair).frame(height: 1)
            HStack(alignment: .firstTextBaseline) {
                if let g = entry.supersetGroup {
                    Text("Superset \(Sections.letter(g))").font(Typeface.mono(13, .bold)).foregroundStyle(Theme.textDim)
                } else {
                    Text(entry.rows[0].exerciseName).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                }
                Spacer()
                arrows(up: PlanEditor.move(rows, entryKey: entry.key, by: -1), down: PlanEditor.move(rows, entryKey: entry.key, by: 1),
                       label: entry.rows[0].exerciseName)
            }
            ForEach(entry.rows) { r in
                Button { if canEdit { editing = r } } label: {
                    HStack {
                        if entry.supersetGroup != nil {
                            Text(r.exerciseName).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                        }
                        if r.setType == .warmup { Text("Warm-up").eyebrow(size: 12) }
                        Spacer()
                        Text(schemeText(r, unit: unit)).font(Typeface.mono(15)).foregroundStyle(Theme.textDim)
                        if canEdit { Image(systemName: "chevron.right").foregroundStyle(Theme.textDim) }
                    }
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(r.exerciseName), \(r.setType == .warmup ? "warm-up, " : "")\(schemeText(r, unit: unit))")
                .accessibilityIdentifier("rx-\(r.id)")
            }
        }
    }

    func arrows(up: PlanEdit?, down: PlanEdit?, label: String) -> some View {
        HStack(spacing: Tokens.s2) {
            Button { if let up { Task { await run { up } } } } label: { arrow("arrow.up") }
                .disabled(!canEdit || up == nil)
                .accessibilityLabel("Move \(label) up")
            Button { if let down { Task { await run { down } } } } label: { arrow("arrow.down") }
                .disabled(!canEdit || down == nil)
                .accessibilityLabel("Move \(label) down")
        }
        .foregroundStyle(Theme.accent)
        .opacity(locked == true ? 0 : 1)
    }

    /// The frame is the label's, so all of it takes the tap.
    func arrow(_ name: String) -> some View {
        Image(systemName: name).frame(width: Theme.minTarget, height: Theme.minTarget).contentShape(Rectangle())
    }

    // MARK: writes

    func reload() async {
        guard let account = model.account else { return }
        async let l = account.plans.isDayLocked(workout.id)
        rows = (try? await account.plans.rows(of: workout.id)) ?? rows
        locked = await l
    }

    /// An edit made on this screen, its refusal said here.
    func run(_ make: () throws -> PlanEdit?) async { message = await attempt(make) }

    /// One edit, one atomic call. Returns why it was refused, or nil.
    func attempt(_ make: () throws -> PlanEdit?) async -> String? {
        guard let account = model.account else { return "Sign in again to change the plan." }
        busy = true
        defer { busy = false }
        var problem: String?
        do {
            guard let edit = try make() else { return nil }
            try await account.plans.apply(edit, to: workout.id)
            message = nil
            editing = nil
        } catch {
            problem = error.localizedDescription
        }
        await reload()
        await onChange()
        return problem
    }

    /// New rows at the end of the day. Returns why they were refused, or nil.
    func insert(_ make: ([ResolvedPrescription]) throws -> [PrescriptionInsert]) async -> String? {
        guard let account = model.account else { return "Sign in again to change the plan." }
        busy = true
        defer { busy = false }
        do {
            try await account.plans.insert(try make(rows))
        } catch {
            return error.localizedDescription
        }
        // They are in: from here a failure is this screen's to say, and never a reason to add them twice.
        do {
            await reload()
            // Appended last, which is wrong when it belongs to a part of the
            // day: store the order the editor draws (settle).
            let canonical = Sections.canonicalRowIds(rows)
            if canonical != rows.map(\.id) { try await account.plans.apply(PlanEdit(orderedIds: canonical), to: workout.id) }
            message = nil
        } catch {
            message = error.localizedDescription
        }
        adding = false
        await reload()
        await onChange()
        return nil
    }

    func renameDay() async {
        guard let account = model.account else { return }
        let typed = GivenNames.clean(dayName), name = typed.isEmpty ? nil : typed
        guard name != label else { return }
        busy = true
        defer { busy = false }
        do {
            try await account.plans.rename(workout.id, to: name)
            renamed = .some(name)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        await onChange()
    }

    func saveTemplate() async {
        guard let account = model.account else { return }
        let name = templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (label ?? "Workout") : templateName
        let intent = "save-template:\(workout.id):\(name)"
        let op = PlanOperations.id(owner: account.ownerId, intent: intent)
        busy = true
        defer { busy = false }
        do {
            let copies = rows.enumerated().map { i, r in
                PrescriptionInsert.copy(r, id: PlanOperations.rowId(op, i), plannedWorkoutId: op, position: i)
            }
            _ = try await account.plans.createDay(ownerId: account.ownerId, operationId: op, programId: workout.programId,
                                                  label: name, scheduledDate: nil, isTemplate: true, prescriptions: copies)
            PlanOperations.done(owner: account.ownerId, intent: intent)
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }
}

/// One row's sets, reps, load, rest, section and superset letter. The load
/// is typed in the lifter's unit and built by `buildSetLoad`, never rounded.
struct RowEditor: View {
    @Environment(\.dismiss) private var dismiss
    let row: ResolvedPrescription
    let unit: LoadUnit
    let knownSections: [String]
    /// Returns why the plan refused it, or nil.
    let save: (_ patch: [String: PlanValue], _ section: String?, _ group: Int?) async -> String?
    let onRemove: () -> Void

    @State private var sets = 3
    @State private var repsMin = 5
    @State private var repsMax = 5
    /// nil: the plan sets none, and saving does not make one up.
    @State private var rest: Int?
    @State private var isSaving = false
    @State private var load = ""
    @State private var loadUnit: LoadUnit = .kg
    /// The unit `load` was filled in: what it is compared in.
    @State private var filledUnit: LoadUnit = .kg
    @State private var perSide = false
    @State private var warmup = false
    @State private var section = ""
    @State private var group: Int?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            FormPage {
                Section {
                    Stepper("Sets: \(sets)", value: $sets, in: 1...20).accessibilityIdentifier("row-sets")
                    Stepper("Reps from \(repsMin)", value: $repsMin, in: 0...100)
                    Stepper("Reps to \(repsMax)", value: $repsMax, in: 0...100).accessibilityIdentifier("row-reps-max")
                    Toggle("Set a rest", isOn: Binding(get: { rest != nil }, set: { rest = $0 ? row.restSeconds ?? 120 : nil }))
                    if let rest {
                        Stepper("Rest \(rest / 60):\(String(format: "%02d", rest % 60))",
                                value: Binding(get: { self.rest ?? rest }, set: { self.rest = $0 }), in: 0...900, step: 15)
                    }
                    Toggle("Warm-up", isOn: $warmup)
                }
                Section(titled: "Load (blank = by feel)") {
                    HStack {
                        TextField("Load", text: $load).keyboardType(.decimalPad).accessibilityIdentifier("row-load")
                        Picker("Unit", selection: $loadUnit) { ForEach(LoadUnit.allCases, id: \.self) { Text($0.rawValue) } }
                            .pickerStyle(.segmented).frame(width: 110)
                    }
                    Toggle("Per hand / per side", isOn: $perSide)
                    if let pct = row.loadPctTm, load.isEmpty {
                        Text("\(PlanWords.percent(pct)) of training max. The load comes with a training max.").font(Words.note).foregroundStyle(Theme.textDim)
                    }
                }
                Section(titled: "Part of the day") {
                    TextField("Section (blank = main work)", text: $section).accessibilityIdentifier("row-section")
                    if !knownSections.isEmpty {
                        Picker("Use", selection: $section) {
                            Text("Main work").tag("")
                            ForEach(knownSections, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    Picker("Superset", selection: $group) {
                        Text("None").tag(Int?.none)
                        ForEach(1...4, id: \.self) { Text(Sections.letter($0)).tag(Int?.some($0)) }
                    }
                }
                if let error { Text(error).foregroundStyle(Theme.danger).accessibilityIdentifier("row-problem") }
                Section {
                    Button("Remove \(row.exerciseName)", role: .destructive) { onRemove() }.accessibilityIdentifier("row-remove")
                }
            }
            .navigationTitle(row.exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await commit() } }.disabled(isSaving).accessibilityIdentifier("row-save")
                }
            }
            .onAppear(perform: fill)
        }
    }

    func fill() {
        sets = row.sets
        repsMin = row.repsMin
        repsMax = row.repsMax
        rest = row.restSeconds
        warmup = row.setType == .warmup
        section = row.section ?? ""
        group = row.supersetGroup
        perSide = row.loadEntry == "per_side"
        loadUnit = row.enteredUnit.flatMap(LoadUnit.init(rawValue:)) ?? unit
        filledUnit = loadUnit
        load = shownLoad
    }

    /// The typed number as it was shown: an untouched field writes no load.
    var shownLoad: String {
        if let typed = row.enteredLoad { return jsNumberText(typed) }
        if let kg = row.loadKg { return jsNumberText(toTypedDisplay(row.loadEntry == "per_side" ? kg / 2 : kg, filledUnit)) }
        return ""
    }

    func commit() async {
        do {
            let text = load.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            let loadChanged = text != shownLoad || (!text.isEmpty && (perSide != (row.loadEntry == "per_side") || loadUnit != filledUnit))
            var built: BuiltLoad?
            if loadChanged, !text.isEmpty {
                guard let v = Double(text), v > 0 else { error = "Enter a load above zero, or leave it blank."; return }
                built = try buildSetLoad(typedValue: v, typedUnit: loadUnit, loadEntry: perSide ? .perSide : .total)
            }
            let patch = try PlanEditor.rowChanges(row, sets: sets, repsMin: repsMin, repsMax: repsMax, restSeconds: rest, load: built,
                                                  clearLoad: loadChanged && text.isEmpty, warmup: warmup)
            guard !patch.isEmpty || group != row.supersetGroup || Sections.normalizeSection(section) != Sections.normalizeSection(row.section) else {
                dismiss()
                return
            }
            isSaving = true
            error = await save(patch, section, group)
            isSaving = false
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Pick an exercise, then its scheme. A new superset needs two movements in
/// one insert, so the first pick is held until the second is chosen.
struct PlanAddExerciseSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let unit: LoadUnit
    let knownSections: [String]
    let existing: [ResolvedPrescription]
    let dayId: String
    /// Returns why the plan refused them, or nil.
    let insert: (_ make: ([ResolvedPrescription]) throws -> [PrescriptionInsert]) async -> String?

    @State private var picked: ExerciseInfo?
    @State private var held: (ExerciseInfo, [SetGroup])?
    @State private var sets = 3
    @State private var reps = 8
    @State private var load = ""
    @State private var perSide = false
    @State private var warmup = false
    @State private var section = ""
    @State private var group: Int?
    @State private var error: String?
    /// A second tap while the first is on its way would add it twice.
    @State private var isSaving = false

    var openGroups: [Int] { Array(Set(existing.compactMap(\.supersetGroup))).sorted() }

    var body: some View {
        NavigationStack {
            FormPage {
                if let held {
                    Text("Now choose the second exercise for Superset \(Sections.letter(held.1[0].supersetGroup ?? 1)) with \(held.0.name).")
                }
                if let picked {
                    Section(titled: picked.name) {
                        Stepper("Sets: \(sets)", value: $sets, in: 1...20)
                        Stepper("Reps: \(reps)", value: $reps, in: 1...100)
                        TextField("Load in \(unit.rawValue) (blank = by feel)", text: $load).keyboardType(.decimalPad)
                            .accessibilityIdentifier("add-load")
                        Toggle("Per hand / per side", isOn: $perSide)
                        Toggle("Warm-up", isOn: $warmup)
                        if held == nil {
                            TextField("Section (blank = main work)", text: $section)
                            Picker("Superset", selection: $group) {
                                Text("None").tag(Int?.none)
                                ForEach(1...4, id: \.self) { g in
                                    Text(Sections.letter(g) + (openGroups.contains(g) ? " (join)" : " (new)")).tag(Int?.some(g))
                                }
                            }
                            .accessibilityIdentifier("add-superset")
                        }
                        if let error { Text(error).foregroundStyle(Theme.danger) }
                        Button(held != nil ? "Add both" : (group != nil && !openGroups.contains(group!)) ? "Next: its partner" : "Add")
                            { Task { await add() } }
                            .disabled(isSaving)
                            .accessibilityIdentifier("add-save")
                    }
                } else {
                    // A new picker for the superset's second exercise: SwiftUI
                    // otherwise brings back the first one's search text.
                    if let account = model.account {
                        ExercisePicker(account: account, fieldId: "add-search", pick: pick).id(held?.0.id)
                    }
                }
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    func pick(_ ex: ExerciseInfo) {
        picked = ex
        perSide = defaultLoadEntry(equipment: ex.equipment, name: ex.name) == .perSide
        error = nil
    }

    func groups() throws -> [SetGroup] {
        let text = load.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        var built: BuiltLoad?
        if !text.isEmpty {
            guard let v = Double(text), v > 0 else { throw PlanEditError.refused("Enter a load above zero, or leave it blank.") }
            built = try buildSetLoad(typedValue: v, typedUnit: unit, loadEntry: perSide ? .perSide : .total)
        }
        let g = held?.1.first?.supersetGroup ?? group
        let sec = held?.1.first?.section ?? Sections.normalizeSection(section)
        return [SetGroup(sets: sets, repsMin: reps, repsMax: reps, load: built, setType: warmup ? "warmup" : "working",
                         supersetGroup: g, section: sec)]
    }

    func add() async {
        guard let picked, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let gs = try groups()
            if let (first, firstGroups) = held {
                guard first.id != picked.id else { error = "Choose a different exercise for this superset."; return }
                error = await insert { rows in
                    try PlanEditor.additionRows(plannedWorkoutId: dayId, existing: rows,
                                                additions: [(first.id, firstGroups), (picked.id, gs)])
                }
                if error == nil { dismiss() }
                return
            }
            if let g = group, !openGroups.contains(g) {
                held = (picked, gs)
                self.picked = nil
                return
            }
            error = await insert { rows in
                try PlanEditor.additionRows(plannedWorkoutId: dayId, existing: rows, additions: [(picked.id, gs)])
            }
            if error == nil { dismiss() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Saved workouts: drop one onto a day (a dateless copy becomes a dated one).
struct TemplatePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let date: String
    let programId: String?
    let onCreated: () async -> Void
    @State private var list: [TemplateSummary] = []
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            FormPage {
                if list.isEmpty { Text("No saved workouts yet. Save one from a day's editor.").foregroundStyle(Theme.textDim) }
                ForEach(list) { t in
                    Button { Task { await apply(t) } } label: {
                        HStack {
                            Text(t.label ?? "Workout").foregroundStyle(Theme.text)
                            Spacer()
                            Text("\(t.exerciseCount) exercises").foregroundStyle(Theme.textDim)
                        }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("template-\(t.label ?? t.id)")
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await remove(t) } }
                    }
                }
                if let error { Text(error).foregroundStyle(Theme.danger) }
            }
            .navigationTitle("Saved workouts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { list = (try? await model.account?.plans.templates()) ?? [] }
        }
    }

    func apply(_ t: TemplateSummary) async {
        guard let account = model.account else { return }
        let intent = "apply-template:\(t.id):\(date)"
        let op = PlanOperations.id(owner: account.ownerId, intent: intent)
        busy = true
        defer { busy = false }
        do {
            let src = try await account.plans.rows(of: t.id)
            let copies = src.enumerated().map { i, r in
                PrescriptionInsert.copy(r, id: PlanOperations.rowId(op, i), plannedWorkoutId: op, position: i)
            }
            _ = try await account.plans.createDay(ownerId: account.ownerId, operationId: op, programId: programId, label: t.label,
                                                  scheduledDate: date, isTemplate: false, prescriptions: copies)
            PlanOperations.done(owner: account.ownerId, intent: intent)
            await onCreated()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func remove(_ t: TemplateSummary) async {
        do {
            try await model.account?.plans.deleteTemplate(t.id)
            list.removeAll { $0.id == t.id }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
