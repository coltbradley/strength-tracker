// Training maxes (ST-154): the PWA's TrainingMaxSheet. The number a "% TM"
// prescription resolves against, dated: the most recent date on or before
// today is the one in force, older rows stay as the progression, a future
// date is scheduled. Set online, as the PWA does (no mutation exists yet).
//
// The day is the clock's, not the day the screen opened (useLocalToday): a
// screen left open past midnight must not call today's max scheduled or
// default the next value to yesterday.

import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI

struct TrainingMaxView: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [TrainingMaxRow] = []
    @State private var stale: StaleReason?
    @State private var needed: [UnresolvedTm] = []
    @State private var names: [String: String] = [:]
    @State private var loading = true
    /// A date the lifter chose; nil = today, whichever day that now is.
    @State private var picked: Date?
    @State private var entering: Target?
    @State private var armed: String?
    @State private var message: String?
    @State private var adding = false

    struct Target: Identifiable, Equatable {
        var exerciseId: String
        var name: String
        var id: String { exerciseId }
    }

    var unit: LoadUnit { LoadUnit(rawValue: model.settings.unit) ?? .kg }

    var body: some View {
        // Re-evaluated every minute, so "today" keeps up with the clock.
        TimelineView(.everyMinute) { _ in
            content(today: AppModel.today())
        }
        .navigationTitle("Training maxes")
        .task { await load() }
        .sheet(item: $entering) { t in
            TrainingMaxEntry(target: t, unit: unit, effective: effectiveText(AppModel.today()),
                             initial: TrainingMaxes.current(TrainingMaxes.grouped(rows)[t.exerciseId] ?? [],
                                                            today: AppModel.today())?.valueKg) { kg in
                await set(t, kg: kg, today: AppModel.today())
            }
        }
        .sheet(isPresented: $adding) {
            ExerciseSearchSheet { info in
                names[info.id] = info.name
                adding = false
                entering = Target(exerciseId: info.id, name: info.name)
            }
        }
    }

    func effectiveText(_ today: String) -> String {
        picked.map(Self.isoDay) ?? today
    }

    @ViewBuilder
    func content(today: String) -> some View {
        let effective = effectiveText(today)
        let grouped = TrainingMaxes.grouped(rows)
        let ids = grouped.keys.sorted { (names[$0] ?? $0).localizedCompare(names[$1] ?? $1) == .orderedAscending }
        let still = TrainingMaxes.stillNeeded(needed, rows: rows, today: today)
        Form {
            Section {
                EmptyView()
            } footer: {
                Text("The number a “% TM” prescription resolves against. The most recent date on or before today is the one the plan uses; older ones stay as the progression. Stored on the server, so Claude reads the same numbers.")
            }
            if let stale, case .offline = stale {
                Section { Text("Offline · showing saved values").foregroundStyle(Theme.textDim) }
            } else if stale != nil {
                Section { Text("Couldn’t refresh · showing saved values").foregroundStyle(Theme.danger) }
            }
            Section {
                DatePicker("Effective from", selection: Binding(
                    get: { picked ?? Self.date(today) ?? Date() },
                    set: { picked = Self.isoDay($0) == today ? nil : $0 }), displayedComponents: .date)
                    .accessibilityIdentifier("tm-effective")
                if effective != today {
                    Button("Today") { picked = nil }
                }
            } footer: {
                Text("The date the next value you set takes effect. A future date is scheduled: the plan keeps the older value until that day.")
            }
            if !still.isEmpty {
                Section {
                    ForEach(still) { n in
                        Button { entering = Target(exerciseId: n.exerciseId, name: n.exerciseName) } label: {
                            LabeledContent(n.exerciseName, value: "No TM set")
                        }
                    }
                } header: { Text("Needed by the plan") } footer: {
                    Text("These lifts are prescribed as a percentage of a training max that does not exist yet, so they show no load.")
                }
            }
            Section("By lift") {
                if loading && rows.isEmpty { ProgressView() }
                if !loading && ids.isEmpty {
                    Text("None set. Add one below, or ask Claude to set it.").foregroundStyle(Theme.textDim)
                }
                ForEach(ids, id: \.self) { exerciseId in
                    let list = grouped[exerciseId] ?? []
                    let cur = TrainingMaxes.current(list, today: today)
                    let name = names[exerciseId] ?? exerciseId
                    Button { entering = Target(exerciseId: exerciseId, name: name) } label: {
                        LabeledContent {
                            Text(cur.map { "\(formatLoad($0.valueKg, unit)) \(unit.rawValue)" } ?? "Not in force")
                        } label: {
                            Text(name)
                            Text(cur.map { "from \(Self.dayText($0.effectiveDate))" } ?? "tap to type")
                        }
                    }
                    .accessibilityIdentifier("tm-\(exerciseId)")
                    // No remove on the value in force: re-setting its date replaces
                    // it, and every mistake has a route out without that delete.
                    ForEach(list.filter { $0.id != cur?.id }) { r in
                        HStack {
                            Text("\(formatLoad(r.valueKg, unit)) \(unit.rawValue) · \(Self.dayText(r.effectiveDate))"
                                 + (r.effectiveDate > today ? " · scheduled" : ""))
                                .font(Typeface.mono(14)).foregroundStyle(Theme.textDim)
                            Spacer()
                            Button(armed == r.id ? "Remove?" : "Remove") {
                                if armed == r.id { Task { await remove(r) } } else { armed = r.id }
                            }
                            .buttonStyle(LinkButtonStyle())
                        }
                    }
                }
                Button("Add a lift") { adding = true }
            }
            if let message {
                Section { Text(message).foregroundStyle(Theme.text).accessibilityIdentifier("tm-message") }
            }
        }
        .refreshable { await load() }
    }

    func load() async {
        guard let tms = model.account?.trainingMaxes else { loading = false; return }
        loading = true
        defer { loading = false }
        if let r = await tms.rows() {
            rows = r.value
            stale = r.stale
        }
        needed = await tms.unresolved()
        for n in needed { names[n.exerciseId] = n.exerciseName }
        let missing = Array(Set(rows.map(\.exerciseId)).subtracting(names.keys))
        if !missing.isEmpty, let ex = await model.account?.reads.exercises(ids: missing) {
            for e in ex.value { names[e.id] = e.name }
        }
    }

    func set(_ t: Target, kg: Double, today: String) async -> String? {
        guard let tms = model.account?.trainingMaxes else { return "Not signed in." }
        let effective = effectiveText(today)
        do {
            try await tms.set(exerciseId: t.exerciseId, valueKg: kg, effectiveDate: effective)
            message = "\(t.name) training max \(formatLoad(kg, unit)) \(unit.rawValue) from \(Self.dayText(effective))"
            await load()
            return nil
        } catch let e as TrainingMaxError {
            return e.message
        } catch {
            return error.localizedDescription
        }
    }

    func remove(_ r: TrainingMaxRow) async {
        guard let tms = model.account?.trainingMaxes else { return }
        do {
            try await tms.delete(id: r.id)
            armed = nil
            message = "Training max entry removed"
            await load()
        } catch let e as TrainingMaxError {
            armed = nil
            message = e.message
        } catch {
            message = error.localizedDescription
        }
    }

    static func isoDay(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func date(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day)
    }

    static func dayText(_ day: String) -> String {
        date(day)?.formatted(.dateTime.day().month(.abbreviated).year()) ?? day
    }
}

/// Type one training max, in the unit on screen.
struct TrainingMaxEntry: View {
    let target: TrainingMaxView.Target
    let unit: LoadUnit
    let effective: String
    let initial: Double?
    let save: (Double) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?
    @State private var busy = false

    var kg: Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        let k = TrainingMaxes.storedKg(typed: v, unit: unit)
        return k > 0 && k <= TrainingMaxes.maxKg ? k : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Training max", text: $text).keyboardType(.decimalPad)
                            .font(Typeface.sans(28, .heavy).monospacedDigit())
                            .accessibilityIdentifier("tm-value")
                        Text(unit.rawValue).foregroundStyle(Theme.textDim)
                    }
                } footer: {
                    Text("From \(TrainingMaxView.dayText(effective)). Between 0 and \(formatLoad(TrainingMaxes.maxKg, unit)) \(unit.rawValue).")
                }
                if let problem {
                    Section { Text(problem).foregroundStyle(Theme.text).accessibilityIdentifier("tm-problem") }
                }
            }
            .navigationTitle(target.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        guard let kg else { return }
                        busy = true
                        Task {
                            problem = await save(kg)
                            busy = false
                            if problem == nil { dismiss() }
                        }
                    }
                    .disabled(kg == nil || busy)
                    .accessibilityIdentifier("tm-save")
                }
            }
            .onAppear { text = initial.map { jsNumberText(DisplayLoad.displayLoadNumber($0, unit)) } ?? "" }
        }
        .presentationDetents([.medium])
    }
}

/// Pick a lift to set a training max for (the library search the plan editor uses).
struct ExerciseSearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pick: (ExerciseInfo) -> Void
    @State private var query = ""
    @State private var results: [ExerciseInfo] = []

    var body: some View {
        NavigationStack {
            Form {
                TextField("Search exercises", text: $query).accessibilityIdentifier("tm-search")
                ForEach(results) { ex in Button(ex.name) { pick(ex) } }
            }
            .navigationTitle("Add a lift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: query) {
                guard let reads = model.account?.reads, query.count >= 2 else { results = []; return }
                results = await reads.searchExercises(query)
            }
        }
    }
}
