import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI
import UniformTypeIdentifiers

struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    let summary: SessionSummary
    var title: String?
    @State private var sets: [LoggedSet] = []
    @State private var notes: [String: String] = [:]
    @State private var skips: [SessionSkipInsert] = []
    @State private var stale: Cached<[SetRow]>?
    /// Reads that gave neither an answer nor a saved copy.
    @State private var missing: [String] = []
    @State private var read = false
    @State private var names: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                if let title { Text(title).font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text) }
                Text(RecordView.when(summary)).eyebrow(weight: .bold)
                if let rpe = summary.sessionRpe {
                    Text("Session RPE \(jsNumberText(rpe))").font(Typeface.mono(15, .bold)).foregroundStyle(Theme.text)
                }
                if let stale, let why = stale.stale { StaleNote(stale: why, asOf: stale.fetchedAt) }
                if !missing.isEmpty {
                    Text("Couldn’t load this session’s \(missing.formatted(.list(type: .and))).")
                        .font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                    Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
                }
                if read, sets.isEmpty, !missing.contains("sets") {
                    Text("No sets in this session.").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                }
                ForEach(grouped, id: \.0) { exerciseId, rows in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(names[exerciseId] ?? "Exercise").font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                            .padding(.bottom, Tokens.s4)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, s in
                            HStack(spacing: Tokens.s6) {
                                Text("\(i + 1)").font(Typeface.mono(14)).foregroundStyle(Theme.textDim).frame(width: 22, alignment: .leading)
                                Text(formatSet(s.row, unit: model.settings.unit))
                                    .font(Typeface.mono(15)).foregroundStyle(Theme.text)
                                Spacer()
                                Text(receiptMark(s.receipt)).font(Typeface.mono(15, .bold)).foregroundStyle(receiptColor(s.receipt))
                                    .accessibilityLabel(s.receipt.label)
                            }
                            .frame(minHeight: Theme.minTarget)
                            if let note = notes[s.id], !note.isEmpty {
                                Text(note).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                                    .padding(.leading, 22 + Tokens.s6).padding(.bottom, Tokens.s4)
                            }
                        }
                    }
                    .cardStyle(radius: Tokens.radiusCard)
                }
                if !skips.isEmpty {
                    VStack(alignment: .leading, spacing: Tokens.s4) {
                        Text("Skipped").eyebrow(weight: .bold)
                        ForEach(skips, id: \.id) { k in
                            Text((names[k.exerciseId] ?? "Exercise") + (k.scope == .warmups ? " · warmups" : "")
                                 + (k.reason.map { " · \($0)" } ?? ""))
                                .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle(radius: Tokens.radiusCard)
                    .accessibilityIdentifier("session-skips")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: model.localRevision) { Task { await load() } }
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
        // The synced rows (ST-167), with this phone's log already over them.
        if let rows = await account.localRows(refreshing: false, online: model.isOnline),
           let answer = await rows.session(summary.id, identityMatches: account.worker.identityMatches()) {
            sets = answer.value.sets
            notes = answer.value.notes
            skips = answer.value.skips
            stale = answer.stale == nil ? nil : Cached(value: [], fetchedAt: answer.fetchedAt, stale: answer.stale)
            missing = []
            names.merge(answer.value.names) { $1 }
            await nameExercises(account)
            read = true
            return
        }
        let server = await account.reads.sessionSets(sessionId: summary.id)
        sets = (try? SessionWrites.liveSets(account.log, sessionId: summary.id, serverSets: server?.value ?? [],
                                            identityMatches: account.worker.identityMatches())) ?? []
        let savedNotes = await account.records.setNotes(sessionId: summary.id, setIds: sets.map(\.id))
        let savedSkips = await account.records.skips(sessionId: summary.id)
        stale = server?.stale == nil ? nil : server
        missing = [server == nil ? "sets" : nil, savedNotes == nil ? "notes" : nil, savedSkips == nil ? "skipped exercises" : nil]
            .compactMap { $0 }

        // This phone's own copies last: what it wrote is newer than what it read.
        notes = Dictionary((savedNotes?.value ?? []).map { ($0.setId, $0.note) }, uniquingKeysWith: { a, _ in a })
        notes.merge((try? SessionWrites.localNotes(account.log, sessionId: summary.id)) ?? [:]) { _, mine in mine }
        let mine = ((try? account.log.forSession(summary.id)) ?? []).filter { $0.name == .insertSessionSkip }
            .compactMap { try? $0.decodeArgs(SessionSkipInsert.self) }
        let known = savedSkips?.value ?? []
        skips = known + mine.filter { m in !known.contains { $0.id == m.id } }

        await nameExercises(account)
        read = true
    }

    private func nameExercises(_ account: Account) async {
        let ids = Set(sets.map(\.row.exerciseId) + skips.map(\.exerciseId)).filter { names[$0] == nil }.sorted()
        guard !ids.isEmpty, let ex = await account.reads.exercises(ids: ids) else { return }
        for e in ex.value { names[e.id] = e.name }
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
                            .font(Words.small).foregroundStyle(Theme.textDim)
                    }
                    if let e = model.uploadStatus.lastError { Text(e).font(Words.small).foregroundStyle(Theme.textDim) }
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
                                    .font(Words.small).foregroundStyle(m.state == .dead ? Theme.danger : Theme.textDim)
                            }
                            Text(ISOTime.date(m.createdAt)?.formatted(.relative(presentation: .named)) ?? m.createdAt)
                                .font(Words.small).foregroundStyle(Theme.textDim)
                            if let e = m.lastError {
                                Text(e.message).font(Words.small).foregroundStyle(Theme.textDim)
                                if m.state == .dead, !isRetryable(m) {
                                    Text("The server refused this row itself; retrying would get the same answer. Export it before changing anything.")
                                        .font(Words.small).foregroundStyle(Theme.danger)
                                }
                            }
                        }
                    }
                }
                if let message { Text(message).font(Words.small) }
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
        case .sendFeedback: "Problem report"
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
