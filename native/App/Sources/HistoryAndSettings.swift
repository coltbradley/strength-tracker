import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import SwiftUI
import UniformTypeIdentifiers

/// One past session: what was done, planned, noted and skipped. It needs only
/// the session's id, so any screen inside a NavigationStack can open it.
struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var summary: SessionSummary?
    @State private var title: String?
    @State private var sets: [LoggedSet] = []
    @State private var notes: [String: String] = [:]
    @State private var skips: [SessionSkipInsert] = []
    @State private var planned: [AskedLift] = []
    @State private var stale: Cached<[SetRow]>?
    /// Reads that gave neither an answer nor a saved copy.
    @State private var missing: [String] = []
    @State private var read = false
    @State private var names: [String: String] = [:]
    @State private var namesFailed = false
    @State private var openLift: String?
    /// The reps each lift was the most ever for, where it was.
    @State private var bests: [String: [Int]] = [:]
    /// What each lift uses, to draw its bar.
    @State private var kits: [String: ExerciseInfo] = [:]
    @State private var sharing: SharedSession?

    init(id: String, summary: SessionSummary? = nil, title: String? = nil) {
        self.id = id
        _summary = State(initialValue: summary)
        _title = State(initialValue: title)
    }

    var unit: LoadUnit { model.settings.unit }

    var page: SessionPage {
        SessionPage.build(sets: sets.compactMap { RecordSet($0.row, receipt: $0.receipt) }, notes: notes, planned: planned, unit: unit)
    }

    var body: some View {
        let page = self.page
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                header(page)
                problems
                if read { ForEach(page.lifts) { liftCard($0) } }
                if !skips.isEmpty { skipped }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openLift) { LiftView(exerciseId: $0, name: names[$0]) }
        .toolbar {
            if read, !namesFailed, summary?.endedAt != nil, picture(page) != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sharing = shared(page) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share a picture")
                    .accessibilityIdentifier("session-share")
                }
            }
        }
        // As it is now: a best read after the sheet opened is still drawn on it.
        .sheet(item: $sharing) { SessionPictureSheet(shared: shared(page) ?? $0) }
        .task { await load() }
        .onChange(of: model.localRevision) { Task { await load() } }
        .onChange(of: model.logRevision) {
            // A mark for a set not saved goes as soon as it is.
            guard let account = model.account, sets.contains(where: { $0.receipt != .saved }) else { return }
            Task { await loadSets(account) }
        }
    }

    @ViewBuilder
    func header(_ page: SessionPage) -> some View {
        Text(SessionPage.title(label: title, lifts: page.lifts.compactMap { names[$0.id] }))
            .font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
        if let line { Text(line).font(Words.body).foregroundStyle(Theme.textDim).accessibilityIdentifier("session-line") }
        if let note = summary?.notes, !note.isEmpty {
            Text(note).font(Words.body).foregroundStyle(Theme.text)
        }
    }

    func shared(_ page: SessionPage) -> SharedSession? { picture(page).map { SharedSession(picture: $0, bar: heaviestBar) } }

    func picture(_ page: SessionPage) -> SessionPicture? {
        let started = summary.flatMap { ISOTime.date($0.startedAt) }
        return SessionPicture.build(page: page, title: SessionPage.title(label: title, lifts: page.lifts.compactMap { names[$0.id] }),
                                    names: names, bests: bests, day: started.map { Dates.localDate($0, .current) } ?? model.localDate,
                                    started: started, ended: summary?.endedAt.flatMap(ISOTime.date))
    }

    /// The heaviest bar of the session as this gym loads it, when there was one.
    var heaviestBar: PlateLoadout? {
        let prefs = model.account?.prefs.state().prefs ?? [:], gym = GymInventory(model.settings, unit)
        let bars = sets.map(\.row).filter { $0.setType != .warmup && kits[$0.exerciseId]?.equipment == "barbell" }
        guard let top = bars.max(by: { $0.loadKg < $1.loadKg }), let kit = kits[top.exerciseId] else { return nil }
        let p = LoadPresentation.resolve(equipment: kit.equipment, name: kit.name, prescribed: nil,
                                         overrides: LoadOverrides(barKg: prefs[top.exerciseId]?.barKg), unit: unit, gym: gym)
        guard let split = p.plateSplit(totalKg: top.loadKg, inventoryKg: gym.platesKg, unit: unit), split.exact, !split.plates.isEmpty
        else { return nil }
        return PlateLoadout(split: split, baseKg: p.baseKg, unit: unit, baseName: p.baseName)
    }

    var line: String? {
        guard let s = summary, let started = ISOTime.date(s.startedAt) else { return nil }
        return SessionPage.line(day: Dates.localDate(started, .current), started: started, ended: s.endedAt.flatMap(ISOTime.date),
                                sets: read && !missing.contains("sets") ? sets.count : nil, rpe: s.sessionRpe, today: model.localDate)
    }

    @ViewBuilder var problems: some View {
        if let stale, let why = stale.stale { StaleNote(stale: why, asOf: stale.fetchedAt) }
        if !missing.isEmpty {
            dim("Couldn’t load this session’s \(missing.formatted(.list(type: .and))).")
            Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
        }
        if namesFailed { dim("Couldn’t load names.") }
        if !read { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
        if read, sets.isEmpty, !missing.contains("sets") { dim("No sets in this session.") }
    }

    func liftCard(_ lift: SessionPage.Lift) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Button { openLift = lift.id } label: {
                HStack {
                    Text(names[lift.id] ?? Records.unnamed).font(Words.strong).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                }
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("session-lift-\(lift.id)")
            ForEach(lift.lines) { setLine($0) }
            if let best = Bests.words(bests[lift.id] ?? []) {
                Text(best).font(Words.noteStrong).foregroundStyle(Theme.accent).accessibilityIdentifier("session-best")
            }
            if let planned = lift.planned { dim(planned) }
            ForEach(lift.notes) { n in
                VStack(alignment: .leading, spacing: 0) {
                    Text("Note on \(n.set)").font(Words.small).foregroundStyle(Theme.textDim)
                    Text(n.text).font(Words.plain).foregroundStyle(Theme.text)
                }
            }
            ForEach(lift.unsaved, id: \.self) { u in
                let isReview = u.hasSuffix(SetReceipt.needsReview("").label)
                Text("\(isReview ? "!" : "◐") \(u)").font(Typeface.mono(13)).foregroundStyle(isReview ? Theme.danger : Theme.textDim)
                    .accessibilityLabel(u)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
    }

    func setLine(_ l: SessionPage.Line) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            if let label = l.label { Text(label).font(Words.small).foregroundStyle(Theme.textDim) }
            Text(l.words).font(l.label == nil ? Words.heading : Words.body).foregroundStyle(Theme.text)
            if let rpe = l.rpe { dim(rpe) }
        }
        .accessibilityElement(children: .combine)
    }

    var skipped: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Skipped").eyebrow(weight: .bold)
            ForEach(skips, id: \.id) { k in
                Text((names[k.exerciseId] ?? Records.unnamed) + (k.scope == .warmups ? " · warm-ups" : "") + (k.reason.map { " · \($0)" } ?? ""))
                    .font(Words.body).foregroundStyle(Theme.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
        .accessibilityIdentifier("session-skips")
    }

    func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }

    // MARK: Loading

    func load() async {
        guard let account = model.account else { return }
        if summary == nil { summary = await find(account) }
        await loadSets(account)
        await nameExercises(account)
        read = true
        await nameDay(account)
        // Only said when it is known: a session without it is still whole.
        if let answer = await account.records.planned(sessionId: id) { planned = answer.value }
        await findBests(account)
    }

    /// Each lift's bests as they stood that day, from the reads its own page is made of.
    private func findBests(_ account: Account) async {
        let ids = page.lifts.map(\.id), log = (try? account.log.all()) ?? []
        guard !ids.isEmpty else { return }
        for x in await account.reads.exercises(ids: ids.sorted())?.value ?? [] { kits[x.id] = x }
        for lift in ids {
            let done = sets.map(\.row).filter { $0.exerciseId == lift }.compactMap { PastSet($0) }
            let history = await account.records.history(of: lift, besides: id, log: log)
            let kit = kits[lift]
            bests[lift] = Bests.standing(session: done, history: history, isHandHeld: Bests.isHandHeld(equipment: kit?.equipment, name: kit?.name ?? ""))
        }
    }

    /// The session's own row, for a page opened by its id alone.
    private func find(_ account: Account) async -> SessionSummary? {
        if let rows = await account.localRows(refreshing: false, online: model.isOnline), let all = await rows.record()?.value.sessions,
           let held = all.first(where: { $0.id == id }) { return held }
        let server = await account.records.session(id: id)
        let log = (try? account.log.all()) ?? []
        return SessionHistory.merged(server?.value ?? [], log: log, readAt: server?.fetchedAt).first { $0.id == id }
    }

    private func nameDay(_ account: Account) async {
        guard title == nil, let day = summary?.plannedWorkoutId, let pw = await account.reads.plannedWorkouts(ids: [day])?.value.first else { return }
        title = DayTitle.of(pw.label, index: pw.dayIndex)
    }

    private func loadSets(_ account: Account) async {
        // The synced rows (ST-167), with this phone's log already over them.
        if let rows = await account.localRows(refreshing: false, online: model.isOnline),
           let answer = await rows.session(id, identityMatches: account.worker.identityMatches()) {
            sets = answer.value.sets
            notes = answer.value.notes
            skips = answer.value.skips
            stale = answer.stale == nil ? nil : Cached(value: [], fetchedAt: answer.fetchedAt, stale: answer.stale)
            missing = []
            names.merge(answer.value.names) { $1 }
            return
        }
        let server = await account.reads.sessionSets(sessionId: id)
        sets = (try? SessionWrites.liveSets(account.log, sessionId: id, serverSets: server?.value ?? [],
                                            identityMatches: account.worker.identityMatches())) ?? []
        let savedNotes = await account.records.setNotes(sessionId: id, setIds: sets.map(\.id))
        let savedSkips = await account.records.skips(sessionId: id)
        stale = server?.stale == nil ? nil : server
        missing = [server == nil ? "sets" : nil, savedNotes == nil ? "notes" : nil, savedSkips == nil ? "skipped exercises" : nil]
            .compactMap { $0 }

        // This phone's own copies last: what it wrote is newer than what it read.
        notes = Dictionary((savedNotes?.value ?? []).map { ($0.setId, $0.note) }, uniquingKeysWith: { a, _ in a })
        notes.merge((try? SessionWrites.localNotes(account.log, sessionId: id)) ?? [:]) { _, mine in mine }
        let mine = ((try? account.log.forSession(id)) ?? []).filter { $0.name == .insertSessionSkip }
            .compactMap { try? $0.decodeArgs(SessionSkipInsert.self) }
        let known = savedSkips?.value ?? []
        skips = known + mine.filter { m in !known.contains { $0.id == m.id } }
    }

    private func nameExercises(_ account: Account) async {
        let ids = Set(sets.map(\.row.exerciseId) + skips.map(\.exerciseId)).filter { names[$0] == nil }.sorted()
        if !ids.isEmpty, let ex = await account.reads.exercises(ids: ids) {
            for e in ex.value { names[e.id] = e.name }
        }
        namesFailed = ids.contains { names[$0] == nil }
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
