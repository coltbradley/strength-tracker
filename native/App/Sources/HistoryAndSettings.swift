import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI
import UniformTypeIdentifiers

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var sessions: Cached<[SessionSummary]>?
    @State private var labels: [String: String] = [:]

    @State private var open: SessionSummary?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    Text("Record").font(Typeface.sans(34, .heavy, relativeTo: .largeTitle))
                        .tracking(34 * Tokens.trackTight).foregroundStyle(Theme.text).padding(.top, Tokens.s9)
                    if let stale = sessions?.stale, let at = sessions?.fetchedAt { StaleNote(stale: stale, asOf: at) }
                    Text("Recent sessions").eyebrow(weight: .bold).padding(.top, Tokens.s6)
                    if merged.isEmpty {
                        Text("No sessions yet.").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                    }
                    ForEach(merged) { s in
                        Button { open = s } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: Tokens.s2) {
                                    Text(s.plannedWorkoutId.flatMap { labels[$0] } ?? "Workout")
                                        .font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                                    Text(Self.when(s)).font(Typeface.mono(14)).textCase(.uppercase).foregroundStyle(Theme.textDim)
                                }
                                Spacer()
                                if let rpe = s.sessionRpe {
                                    Text("RPE \(jsNumberText(rpe))").font(Typeface.mono(14, .bold)).foregroundStyle(Theme.text)
                                }
                                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
                            }
                            .frame(minHeight: Theme.minTarget)
                            .cardStyle(radius: Tokens.radiusCard)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("history-row")
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s9)
            }
            .background(Theme.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $open) { s in SessionDetailView(summary: s) }
            .refreshable { await load() }
            .task { await load() }
        }
    }

    /// Server sessions plus any this phone started that have not reached it yet.
    var merged: [SessionSummary] {
        var byId: [String: SessionSummary] = [:]
        for s in sessions?.value ?? [] { byId[s.id] = s }
        if let log = model.account?.log, let all = try? log.all() {
            for m in all where m.name == .insertSession {
                if let s = try? m.decodeArgs(SessionInsert.self), byId[s.id] == nil {
                    let ended = all.first { $0.name == .patchSession && $0.sessionId == s.id }
                        .flatMap { try? $0.decodeArgs(SessionPatch.self) }?.endedAt
                    byId[s.id] = SessionSummary(id: s.id, plannedWorkoutId: s.plannedWorkoutId, startedAt: s.startedAt,
                                                endedAt: ended, sessionRpe: nil)
                }
            }
        }
        return byId.values.sorted { (ISOTime.date($0.startedAt) ?? .distantPast) > (ISOTime.date($1.startedAt) ?? .distantPast) }
    }

    static func when(_ s: SessionSummary) -> String {
        guard let d = ISOTime.date(s.startedAt) else { return s.startedAt }
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM · HH:mm"
        let day = f.string(from: d)
        return s.endedAt == nil ? "\(day) · open" : day
    }

    func load() async {
        guard let reads = model.account?.reads else { return }
        sessions = await reads.recentSessions()
        let ids = Array(Set(merged.compactMap(\.plannedWorkoutId)))
        if let pw = await reads.plannedWorkouts(ids: ids) {
            for w in pw.value { labels[w.id] = w.label ?? "Day \(w.dayIndex ?? 0)" }
        }
    }
}

struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    let summary: SessionSummary
    @State private var sets: [LoggedSet] = []
    @State private var names: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                Text(HistoryView.when(summary)).eyebrow(weight: .bold)
                if sets.isEmpty {
                    Text("No sets in this session.").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                }
                ForEach(grouped, id: \.0) { exerciseId, rows in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(names[exerciseId] ?? "Exercise").font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                            .padding(.bottom, Tokens.s4)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, s in
                            HStack(spacing: Tokens.s6) {
                                Text("\(i + 1)").font(Typeface.mono(14)).foregroundStyle(Theme.textDim).frame(width: 22, alignment: .leading)
                                Text(formatSet(s.row, unit: .init(rawValue: model.settings.unit) ?? .kg))
                                    .font(Typeface.mono(15)).foregroundStyle(Theme.text)
                                Spacer()
                                Text(receiptMark(s.receipt)).font(Typeface.mono(15, .bold)).foregroundStyle(receiptColor(s.receipt))
                                    .accessibilityLabel(s.receipt.label)
                            }
                            .frame(minHeight: Theme.minTarget)
                        }
                    }
                    .cardStyle(radius: Tokens.radiusCard)
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    var grouped: [(String, [LoggedSet])] {
        var order: [String] = []
        var by: [String: [LoggedSet]] = [:]
        for s in sets {
            if by[s.row.exerciseId] == nil { order.append(s.row.exerciseId) }
            by[s.row.exerciseId, default: []].append(s)
        }
        return order.map { ($0, by[$0]!) }
    }

    func load() async {
        guard let account = model.account else { return }
        let server = await account.reads.sessionSets(sessionId: summary.id)?.value ?? []
        sets = (try? SessionWrites.liveSets(account.log, sessionId: summary.id, serverSets: server,
                                            identityMatches: account.worker.identityMatches())) ?? []
        if let ex = await account.reads.exercises(ids: Array(Set(sets.map(\.row.exerciseId)))) {
            for e in ex.value { names[e.id] = e.name }
        }
    }
}

/// The queue, visible: every write not yet acknowledged, its state, its age,
/// and why a dead one is dead. Retry only promises what deadKind allows.
struct QueueView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Mutation] = []
    @State private var message: String?
    /// The export being shared; written only when Export is tapped (A-9).
    @State private var exportFile: ExportFile?
    /// Kept past the sheet's close, which clears `exportFile` before `onDismiss`.
    @State private var lastExport: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Waiting to send", value: "\(model.counts.pending)")
                    LabeledContent("Need review", value: "\(model.counts.dead)")
                    if model.counts.held > 0 {
                        LabeledContent("Waiting on an update or the server", value: "\(model.counts.held)")
                    }
                    LabeledContent("Saved", value: "\(model.counts.acked)")
                    if model.uploadStatus.state == .held {
                        Text("Held: these changes belong to the account this log was made with. They send when that account is signed in.")
                            .font(.footnote).foregroundStyle(Theme.textDim)
                    }
                    if let e = model.uploadStatus.lastError { Text(e).font(.footnote).foregroundStyle(Theme.textDim) }
                }
                Section("Not yet saved") {
                    if rows.isEmpty { Text("Nothing waiting.").foregroundStyle(Theme.textDim) }
                    ForEach(rows, id: \.mutationId) { m in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(Self.title(m.name)).foregroundStyle(Theme.text)
                                Spacer()
                                Text(m.state == .dead ? "Needs review"
                                     : m.state == .held ? (m.lastErrorCode == "version_too_old" ? "Needs app update" : "Waiting")
                                     : model.uploadStatus.state == .held ? "Held" : "On this phone")
                                    .font(.caption).foregroundStyle(m.state == .dead ? Theme.danger : Theme.textDim)
                            }
                            Text(ISOTime.date(m.createdAt)?.formatted(.relative(presentation: .named)) ?? m.createdAt)
                                .font(.caption).foregroundStyle(Theme.textDim)
                            if let e = m.lastError {
                                Text(e.message).font(.caption).foregroundStyle(Theme.textDim)
                                if m.state == .dead, !isRetryable(m) {
                                    Text("The server refused this row itself; retrying would get the same answer. Export it before changing anything.")
                                        .font(.caption).foregroundStyle(Theme.danger)
                                }
                            }
                        }
                    }
                }
                if let message { Text(message).font(.footnote) }
            }
            .navigationTitle("Changes on this phone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Send now") { model.flush() }
                    if model.counts.dead > 0 {
                        Button("Retry") {
                            Task {
                                guard let w = model.account?.worker else { return }
                                let r = await w.retryDead()
                                message = r.stuck > 0
                                    ? "Re-queued \(r.requeued). \(r.stuck) can’t be fixed by retrying."
                                    : "Re-queued \(r.requeued)."
                                reload()
                            }
                        }
                    }
                    Button("Export") { export() }
                }
            }
            .onAppear {
                // A share a crash interrupted, or the file older builds wrote here.
                do { try MutationLogExport.sweep() } catch { message = "Couldn’t clear an old export: \(error.localizedDescription)" }
                reload()
            }
            .onChange(of: model.logRevision) { _, _ in reload() }
            .sheet(item: $exportFile, onDismiss: removeExport) { file in
                ShareSheet(items: [file.url]) { exportFile = nil }
            }
        }
    }

    static func title(_ n: MutationName) -> String {
        switch n {
        case .insertSession: "Workout started"
        case .logSet: "Set"
        case .voidSet: "Correction (remove original)"
        case .setNote: "Set note"
        case .patchSession: "Workout finished"
        case .insertSessionSkip: "Skipped exercise"
        case .insertCheckin: "Check-in"
        case .insertEpisode: "New injury episode"
        case .closeEpisode: "Injury cleared up"
        case .applyPlanEdit: "Plan edit"
        case .swapDayOrder: "Day order"
        case .createPlannedWorkout: "New day"
        case .setExercisePref: "Exercise setting"
        case .logBodyweight: "Weigh-in"
        case .editBodyweight: "Weigh-in correction"
        case .deleteBodyweight: "Weigh-in removed"
        }
    }

    func reload() {
        guard let log = model.account?.log else { return }
        rows = ((try? log.all()) ?? []).filter { $0.state != .acked }
    }

    /// The whole log, written now, protected, removed when the sheet closes.
    func export() {
        guard let log = model.account?.log else { return }
        do {
            let url = try MutationLogExport.write(log)
            lastExport = url
            exportFile = ExportFile(url: url)
        } catch {
            message = "Couldn’t write the export: \(error.localizedDescription)"
        }
    }

    func removeExport() {
        guard let url = lastExport else { return }
        lastExport = nil
        do { try MutationLogExport.remove(url) } catch { message = "Couldn’t remove the export: \(error.localizedDescription)" }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmSignOut = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Units (this phone)") {
                Picker("Default unit", selection: $model.settings.unit) {
                    Text("kg").tag("kg")
                    Text("lb").tag("lb")
                }
                .pickerStyle(.segmented)
                Stepper("Default rest \(model.settings.defaultRestSeconds / 60):\(String(format: "%02d", model.settings.defaultRestSeconds % 60))",
                        value: $model.settings.defaultRestSeconds, in: 30...600, step: 15)
                NavigationLink("Gym: plates, bars, load step") { GymSettingsView() }
                    .accessibilityIdentifier("settings-gym")
            }
            Section {
                NavigationLink("Training maxes") { TrainingMaxView() }
                    .accessibilityIdentifier("settings-training-maxes")
            } footer: {
                Text("The number a “% TM” prescription resolves against.")
            }
            Section("Account") {
                if let email = model.account?.email { LabeledContent("Signed in", value: email) }
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            }
            Section {
                Toggle("Send through the mutation contract", isOn: Binding(
                    get: { model.settings.mutationsOn },
                    set: { model.settings.mutationsOff = $0 ? nil : true }))
                    .accessibilityIdentifier("settings-mutations")
            } header: {
                Text("Sync")
            } footer: {
                Text("On unless support asks you to turn it off. Off sends this phone's writes the older direct way, which works until the server retires it.")
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.versionString)
            }
        }
        .navigationTitle("Settings")
        .onChange(of: model.settings) { _, s in s.save() }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
        } message: {
            if model.counts.pending + model.counts.dead + model.counts.held > 0 {
                Text("\(model.counts.pending + model.counts.dead + model.counts.held) changes have not reached the server yet. They stay on this device and send when you sign back in as \(model.account?.email ?? "this account"). Export them first if you are handing this device on.")
            } else {
                Text("Everything on this phone has reached the server.")
            }
        }
    }
}

extension Bundle {
    var versionString: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}

/// One export on its way to the share sheet.
struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet, telling us when it is done so the export can go.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in onDone() }
        return vc
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
