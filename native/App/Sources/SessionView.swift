import StrengthCoreShim
import StrengthStore
import StrengthSync
import SwiftUI

/// The live workout. The middle band (every exercise) scrolls above ONE dock:
/// the rest bar, LAST SET with its receipt, and the editor for the open entry.
struct SessionView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: SessionModel
    @State private var fixing: SetRow?
    @State private var finishing = false
    @State private var adding = false

    init(model: SessionModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let stale = model.stale, let asOf = model.asOf { StaleNote(stale: stale, asOf: asOf) }
                    if model.entries.isEmpty && !model.loading {
                        Text("No exercises yet. Add one to start logging.").foregroundStyle(Theme.textDim)
                    }
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { i, e in
                        if let section = e.section, i == 0 || model.entries[i - 1].section != section {
                            Text(section.uppercased()).font(.caption.weight(.bold)).foregroundStyle(Theme.textDim)
                                .padding(.top, 8)
                        } else if e.section == nil, i > 0, model.entries[i - 1].section != nil {
                            Text("MAIN WORK").font(.caption.weight(.bold)).foregroundStyle(Theme.textDim).padding(.top, 8)
                        }
                        EntryCard(model: model, entry: e)
                            .id(e.id)
                            .onTapGesture { model.openEntryId = e.id }
                    }
                    Button { adding = true } label: { Label("Add exercise", systemImage: "plus") }
                        .buttonStyle(SecondaryButtonStyle())
                        .padding(.top, 4)
                }
                .padding(16)
            }
            .onChange(of: model.openEntryId) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .top) } }
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { Dock(model: model, fixing: $fixing) }
        .navigationTitle(model.session.label ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SyncChip() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Unit for this workout", selection: Binding(get: { model.unit }, set: { model.setUnit($0) })) {
                        Text("kg").tag(LoadUnit.kg)
                        Text("lb").tag(LoadUnit.lb)
                    }
                    Button("Finish workout") { finishing = true }
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityIdentifier("session-menu")
            }
        }
        .sheet(item: $fixing) { s in
            CorrectionSheet(model: model, original: s)
        }
        .sheet(isPresented: $finishing) {
            FinishSheet(model: model) {
                app.setActive(nil)
                dismiss()
            }
        }
        .sheet(isPresented: $adding) { AddExerciseSheet(model: model) }
        .task {
            model.defaultRest = app.settings.defaultRestSeconds
            await model.load()
        }
        .onChange(of: app.logRevision) { _, _ in model.refreshSets() }
    }
}

struct EntryCard: View {
    @Bindable var model: SessionModel
    let entry: Entry

    var isOpen: Bool { model.openEntryId == entry.id }

    var body: some View {
        let logged = model.setsFor(entry)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let ss = model.supersetPosition(entry) {
                    Text(ss.label).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                }
                Text(entry.name).font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Text(entry.plannedSets > 0 ? "\(logged.count)/\(entry.plannedSets)" : "\(logged.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(model.isFinished(entry) ? Theme.completed : Theme.textDim)
            }
            ForEach(entry.brackets) { b in
                Text(prescriptionLine(b)).font(.footnote).foregroundStyle(Theme.textDim)
                if let n = b.notes, !n.isEmpty { Text(n).font(.footnote).foregroundStyle(Theme.text) }
            }
            ForEach(Array(logged.enumerated()), id: \.element.id) { i, s in
                HStack {
                    Text("\(i + 1)").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textDim).frame(width: 20)
                    Text(setLine(s.row)).font(.body.monospacedDigit()).foregroundStyle(Theme.text)
                    Spacer()
                    ReceiptLabel(receipt: s.receipt)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("logged-set")
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .leading) {
            if isOpen { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 4).padding(.vertical, 8) }
        }
        .contentShape(Rectangle())
        .accessibilityIdentifier("entry-\(entry.exerciseId)")
    }

    func prescriptionLine(_ b: ResolvedPrescription) -> String {
        let reps = b.tracking == "done" ? "done" : b.tracking == "time" ? "timed"
            : b.repsMin == b.repsMax ? "\(b.repsMin)" : "\(b.repsMin)–\(b.repsMax)"
        var line = "\(b.sets) × \(reps)"
        if let kg = b.resolvedLoadKg ?? b.loadKg {
            let typed = b.enteredLoad.flatMap { v in b.enteredUnit.flatMap(LoadUnit.init(rawValue:)).map { TypedValue(value: v, unit: $0) } }
            line += " @ \(formatLoadWithUnit(kg, model.unit, typed: typed))"
        } else if let pct = b.loadPctTm {
            line += " @ \(jsNumberText(pct))% TM (no TM set)"
        }
        if let t = b.setType, t != .working { line += " · \(t.rawValue)" }
        if let r = b.restSeconds { line += " · rest \(r / 60):\(String(format: "%02d", r % 60))" }
        return line
    }

    func setLine(_ s: SetRow) -> String { formatSet(s, unit: model.unit) }
}

/// "100 kg × 5", "30 × 2 kg × 10", typed loads read back as typed.
func formatSet(_ s: SetRow, unit: LoadUnit) -> String {
    let typed = s.enteredLoad.flatMap { v in s.enteredUnit.flatMap(LoadUnit.init(rawValue:)).map { TypedValue(value: v, unit: $0) } }
    var load: String
    if s.loadKg == 0 {
        load = "BW"
    } else if s.loadEntry == "per_side" {
        let side = typed.map { TypedValue(value: $0.value * 2, unit: $0.unit) }
        let total = formatLoad(s.loadKg, unit, typed: side)
        let each = typed.flatMap { $0.unit == unit ? jsNumberText($0.value) : nil }
            ?? jsNumberText(convertedLoadValue(s.loadKg / 2, unit))
        load = "\(each) × 2 (\(total) \(unit.rawValue))"
    } else {
        load = formatLoadWithUnit(s.loadKg, unit, typed: typed)
    }
    var out: String
    if let d = s.durationSeconds { out = "\(load) · \(d)s" } else if s.reps == 0 && s.loadKg == 0 { out = "Done" } else { out = "\(load) × \(s.reps)" }
    if let rpe = s.rpe { out += " @\(jsNumberText(rpe))" }
    if s.setType != .working { out += " · \(s.setType.rawValue)" }
    return out
}

struct ReceiptLabel: View {
    let receipt: SetReceipt
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(receipt.label)
        }
        .font(.caption)
        .foregroundStyle(color)
        .accessibilityIdentifier("receipt")
    }
    var icon: String {
        switch receipt {
        case .onThisPhone: "iphone"
        case .sending: "arrow.up.circle"
        case .saved: "checkmark.circle"
        case .correctionWaiting: "clock.arrow.2.circlepath"
        case .needsReview: "exclamationmark.triangle"
        case .held: "pause.circle"
        }
    }
    var color: Color {
        switch receipt {
        case .needsReview: Theme.danger
        case .saved: Theme.completed
        default: Theme.textDim
        }
    }
}

struct Dock: View {
    @Bindable var model: SessionModel
    @Binding var fixing: SetRow?
    @Environment(RestController.self) private var rest

    var body: some View {
        VStack(spacing: 10) {
            if let r = rest.rest, r.sessionId == model.session.id {
                RestBar(rest: r)
            }
            if let last = model.lastSet {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LAST SET · \(model.entryName(for: last.row.exerciseId))").font(.caption.weight(.bold))
                            .foregroundStyle(Theme.textDim).lineLimit(1)
                        Text(formatSet(last.row, unit: model.unit)).font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.text)
                        ReceiptLabel(receipt: last.receipt)
                    }
                    Spacer()
                    Button("Fix last") { fixing = last.row }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("fix-last")
                }
            }
            if let reason = model.blockedReason {
                HStack {
                    Text(reason).font(.callout).foregroundStyle(Theme.danger)
                    Spacer()
                    Button("Reload") { Task { await model.load() } }.buttonStyle(SecondaryButtonStyle())
                }
            }
            if let error = model.error, error != model.blockedReason {
                Text(error).font(.callout).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let id = model.openEntryId, let e = model.entries.first(where: { $0.id == id }) {
                Editor(model: model, entry: e)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

struct RestBar: View {
    let rest: RestState
    @Environment(RestController.self) private var controller

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("REST").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    if rest.endsAt > ctx.date {
                        Text(timerInterval: ctx.date...rest.endsAt, countsDown: true)
                            .font(.title.monospacedDigit().weight(.semibold))
                    } else {
                        Text("Rest over").font(.title3.weight(.semibold))
                    }
                }
                .foregroundStyle(Theme.text)
            }
            Spacer()
            Button("+30 s") { controller.add(seconds: 30) }.buttonStyle(SecondaryButtonStyle())
            Button("End rest") { controller.stop(cancelNotification: true) }.buttonStyle(SecondaryButtonStyle())
        }
        .padding(10)
        .background(Theme.restSurface, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The one editor for the open entry.
struct Editor: View {
    @Bindable var model: SessionModel
    let entry: Entry
    @State private var showRpe = false
    @FocusState private var loadFocused: Bool

    static let rpeChoices: [Double] = [6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10]

    var draft: Binding<Draft> {
        Binding(get: { model.draft(for: entry) }, set: { model.drafts[entry.id] = $0 })
    }

    var step: Double {
        let perSide = draft.wrappedValue.loadEntry == .perSide
        switch model.unit {
        case .kg: return perSide ? 1 : 2.5
        case .lb: return perSide ? 2.5 : 5
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(entry.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Text("Set \(model.setsFor(entry).count + 1)").font(.subheadline).foregroundStyle(Theme.textDim)
            }
            if !entry.isTick {
                HStack(spacing: 8) {
                    Button { bump(-step) } label: { Image(systemName: "minus") }.buttonStyle(SecondaryButtonStyle())
                        .accessibilityLabel("Less weight")
                    VStack(spacing: 0) {
                        TextField("0", text: draft.load)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.center)
                            .font(.title2.monospacedDigit().weight(.semibold))
                            .focused($loadFocused)
                            .accessibilityIdentifier("load-field")
                        Text(unitCaption).font(.caption).foregroundStyle(Theme.textDim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.input, in: RoundedRectangle(cornerRadius: 12))
                    Button { bump(step) } label: { Image(systemName: "plus") }.buttonStyle(SecondaryButtonStyle())
                        .accessibilityLabel("More weight")
                    if entry.isTimed {
                        Stepper("\(draft.wrappedValue.durationSeconds)s", value: draft.durationSeconds, in: 5...7200, step: 5)
                            .fixedSize()
                    } else {
                        RepsControl(reps: draft.reps)
                    }
                }
                HStack {
                    if model.offersPerSide(entry) {
                        Picker("Load", selection: Binding(get: { draft.wrappedValue.loadEntry }, set: { v in
                            model.entryOverride[entry.exerciseId] = v
                            draft.wrappedValue.loadEntry = v
                        })) {
                            Text("Total").tag(LoadEntryMode.total)
                            Text("Per hand").tag(LoadEntryMode.perSide)
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 200)
                    }
                    Spacer()
                    Button(draft.wrappedValue.rpe.map { "RPE \(jsNumberText($0))" } ?? "RPE") { showRpe.toggle() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if showRpe {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Self.rpeChoices, id: \.self) { v in
                                Button(jsNumberText(v)) { draft.wrappedValue.rpe = draft.wrappedValue.rpe == v ? nil : v }
                                    .buttonStyle(SecondaryButtonStyle())
                                    .overlay(RoundedRectangle(cornerRadius: 12)
                                        .stroke(draft.wrappedValue.rpe == v ? Theme.accent : .clear, lineWidth: 2))
                            }
                        }
                    }
                }
            }
            Button(entry.isTick ? "Done" : "Log set") {
                loadFocused = false
                if model.log(entry, draft: draft.wrappedValue) { showRpe = false }
            }
            .buttonStyle(PrimaryButtonStyle(tint: model.blockedReason == nil ? Theme.accent : Theme.completed))
            .disabled(model.blockedReason != nil)
            .accessibilityIdentifier("log-set")
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { loadFocused = false }
            }
        }
    }

    var unitCaption: String {
        var s = draft.wrappedValue.loadEntry == .perSide ? "\(model.unit.rawValue) per hand" : model.unit.rawValue
        if let source = draft.wrappedValue.source { s += " · \(source)" }
        return s
    }

    func bump(_ delta: Double) {
        let current = Double(draft.wrappedValue.load.replacingOccurrences(of: ",", with: ".")) ?? 0
        let next = max(0, ((current + delta) * 1000).rounded() / 1000)
        draft.wrappedValue.load = jsNumberText(next)
        draft.wrappedValue.source = nil
        draft.wrappedValue.carried = nil
    }
}

struct RepsControl: View {
    @Binding var reps: Int
    var body: some View {
        HStack(spacing: 4) {
            Button { reps = max(0, reps - 1) } label: { Image(systemName: "minus") }
                .buttonStyle(SecondaryButtonStyle()).accessibilityLabel("Fewer reps")
            VStack(spacing: 0) {
                Text("\(reps)").font(.title2.monospacedDigit().weight(.semibold)).accessibilityIdentifier("reps-value")
                Text("reps").font(.caption).foregroundStyle(Theme.textDim)
            }
            .frame(minWidth: 44)
            Button { reps = min(100, reps + 1) } label: { Image(systemName: "plus") }
                .buttonStyle(SecondaryButtonStyle()).accessibilityLabel("More reps")
        }
    }
}

/// Fix a logged set: a void plus a new row at the same place, in the SET's
/// own load convention. Never reads or writes the staged next-set draft.
struct CorrectionSheet: View {
    @Bindable var model: SessionModel
    let original: SetRow
    @Environment(\.dismiss) private var dismiss
    @State private var load = ""
    @State private var reps = 0
    @State private var rpe: Double?
    @State private var setType: SetType = .working

    var unit: LoadUnit { SessionModel.correctionPrefill(original).unit }
    var mode: LoadEntryMode { LoadEntryMode(rawValue: original.loadEntry ?? "total") ?? .total }

    var body: some View {
        NavigationStack {
            Form {
                Section("Was") { Text(formatSet(original, unit: model.unit)).monospacedDigit() }
                Section(mode == .perSide ? "Weight (\(unit.rawValue) per hand)" : "Weight (\(unit.rawValue))") {
                    TextField("0", text: $load).keyboardType(.decimalPad).accessibilityIdentifier("fix-load")
                }
                Section("Reps") { Stepper("\(reps)", value: $reps, in: 0...100) }
                Section("RPE") {
                    Picker("RPE", selection: $rpe) {
                        Text("Not rated").tag(Double?.none)
                        ForEach([5, 5.5, 6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10] as [Double], id: \.self) {
                            Text(jsNumberText($0)).tag(Double?.some($0))
                        }
                    }
                }
                Section("Type") {
                    Picker("Type", selection: $setType) {
                        ForEach(SetType.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let e = model.error { Text(e).foregroundStyle(Theme.danger) }
            }
            .navigationTitle("Fix set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if model.correct(original, load: load, reps: reps, rpe: rpe, setType: setType) { dismiss() }
                    }
                    .accessibilityIdentifier("fix-save")
                }
            }
            .onAppear {
                load = SessionModel.correctionPrefill(original).text
                reps = original.reps
                rpe = original.rpe
                setType = original.setType
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct FinishSheet: View {
    @Bindable var model: SessionModel
    let onFinished: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rpe: Double?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(model.sets.count) set\(model.sets.count == 1 ? "" : "s") logged").foregroundStyle(Theme.text)
                Text("How hard was the whole session? (optional)").foregroundStyle(Theme.textDim)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44)), count: 6), spacing: 8) {
                    ForEach(0...10, id: \.self) { v in
                        Button("\(v)") { rpe = rpe == Double(v) ? nil : Double(v) }
                            .buttonStyle(SecondaryButtonStyle())
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(rpe == Double(v) ? Theme.accent : .clear, lineWidth: 2))
                    }
                }
                if let e = model.error { Text(e).foregroundStyle(Theme.danger) }
                Spacer()
                Button("Finish workout") {
                    if model.finish(sessionRpe: rpe) {
                        dismiss()
                        onFinished()
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("finish")
            }
            .padding(20)
            .navigationTitle("Finish")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not yet") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct AddExerciseSheet: View {
    @Bindable var model: SessionModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [ExerciseInfo] = []

    var body: some View {
        NavigationStack {
            List(results) { x in
                Button {
                    model.addExtra(x)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(x.name).foregroundStyle(Theme.text)
                        if let eq = x.equipment { Text(eq).font(.caption).foregroundStyle(Theme.textDim) }
                    }
                    .frame(minHeight: 44)
                }
            }
            .searchable(text: $query, prompt: "Search exercises")
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(250))
                results = await model.account.reads.searchExercises(query)
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
