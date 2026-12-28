import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI
import UniformTypeIdentifiers

/// One past session: what was done, planned, noted and skipped. It needs only
/// the session's id, so any screen inside a NavigationStack can open it.
struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var summary: SessionSummary?
    @State private var title: String?
    /// Its sets and their notes, which can be fixed from here.
    @State private var record: FinishedSession
    @State private var fixing: SetRow?
    @State private var skips: [SessionSkipInsert] = []
    @State private var planned: [AskedLift] = []
    @State private var stale: Cached<[SetRow]>?
    /// Reads that gave neither an answer nor a saved copy.
    @State private var missing: [String] = []
    @State private var read = false
    @State private var namesFailed = false
    @State private var openLift: String?
    /// Each lift's past: what its bests are judged by, and what it is read against.
    @State private var histories: [String: LiftHistory] = [:]
    @State private var pasts: [String: LiftPast] = [:]
    @State private var knowsPasts = false
    /// The other sessions of this day of the plan.
    @State private var sameWorkout: Set<String> = []
    @State private var sharing: SharedSession?
    @AppStorage(Folds.key) private var folds = ""
    /// Lifts opened or closed by hand on this visit, against the choice kept for all of them.
    @State private var turned: Set<String> = []
    @State private var renaming = false

    /// The unit the session was logged in, when it has just ended; else the account's.
    private let loggedIn: LoadUnit?

    init(id: String, summary: SessionSummary? = nil, title: String? = nil, unit: LoadUnit? = nil) {
        self.id = id
        loggedIn = unit
        _summary = State(initialValue: summary)
        _title = State(initialValue: title)
        _record = State(initialValue: FinishedSession(id: id))
    }

    var sets: [LoggedSet] { record.sets }
    var notes: [String: String] { record.notes }
    var names: [String: String] { record.names }

    var unit: LoadUnit { loggedIn ?? model.settings.unit }

    var page: SessionPage {
        SessionPage.build(sets: sets.compactMap { RecordSet($0.row, receipt: $0.receipt) }, notes: notes, planned: planned, unit: unit)
    }

    var body: some View {
        let page = self.page, bests = self.bests, against = self.against
        let last = LastTime.unknown(against.values.filter { $0 == .unknown }.count, of: against.count)
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                header(page)
                problems
                if let last { dim(last) }
                if read {
                    if page.lifts.count > 1 { foldAll(page.lifts) }
                    ForEach(page.lifts) { lift in
                        SessionLiftCard(lift: lift, name: names[lift.id], review: SetReceipt.needsReview("").label,
                                        best: Bests.words(bests[lift.id] ?? []), last: against[lift.id]?.lastTime, isOpen: isOpen(lift.id),
                                        fix: canFix ? { id in fixing = sets.first { $0.id == id }?.row } : nil) { openLift = lift.id }
                    }
                }
                if !skips.isEmpty { SessionSkipsCard(skips: skipped) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
        .background(Theme.paper)
        .navigationTitle("Session")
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
        .sheet(item: $fixing) { CorrectionSheet(model: record, original: $0) }
        .task { await load() }
        .onChange(of: unit) { _, now in record.unit = now }
        .onChange(of: model.localRevision) { Task { await load() } }
        .onChange(of: model.logRevision) {
            // A mark for a set not saved goes as soon as it is.
            guard let account = model.account, sets.contains(where: { $0.receipt != .saved }) else { return }
            Task { await loadSets(account) }
        }
    }

    @ViewBuilder
    func header(_ page: SessionPage) -> some View {
        let lifts = page.lifts.compactMap { names[$0.id] }, name = SessionPage.title(session: id, label: title, lifts: lifts)
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s3) {
            Text(name)
                .font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("session-title")
            // Once its own name is known: an open one is still the plan's day.
            if read, summary?.endedAt != nil {
                RenamePencil { renaming = true }
                    .accessibilityIdentifier("session-rename")
                    .sheet(isPresented: $renaming) {
                        RenameSheet(.session, id: id, title: name, original: SessionPage.original(label: title, lifts: lifts))
                    }
            }
        }
        if let line { Text(line).font(Words.body).foregroundStyle(Theme.textDim).accessibilityIdentifier("session-line") }
        if let note = summary?.notes, !note.isEmpty {
            Text(note).font(Words.body).foregroundStyle(Theme.text)
        }
    }

    // MARK: Folding

    private func isOpen(_ lift: String) -> Binding<Bool> {
        Binding(get: { Folds.isOpen(.sessionLifts, in: folds) != turned.contains(lift) },
                set: { _ in turned.formSymmetricDifference([lift]) })
    }

    /// All of them to one line each, or back; how it is left is how the next workout opens.
    private func foldAll(_ lifts: [SessionPage.Lift]) -> some View {
        let anyOpen = lifts.contains { !$0.staysOpen && isOpen($0.id).wrappedValue }
        return HStack {
            Text("\(lifts.count) lifts").eyebrow(weight: .bold).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(anyOpen ? "Fold all" : "Open all") {
                turned = []
                folds = Folds.setting(.sessionLifts, open: !anyOpen, in: folds)
            }
            .buttonStyle(LinkButtonStyle())
            .accessibilityIdentifier("fold-session-lifts")
        }
    }

    func shared(_ page: SessionPage) -> SharedSession? { picture(page).map { SharedSession(picture: $0, bar: heaviestBar) } }

    func picture(_ page: SessionPage) -> SessionPicture? {
        let started = summary.flatMap { ISOTime.date($0.startedAt) }
        return SessionPicture.build(page: page, title: SessionPage.title(session: id, label: title, lifts: page.lifts.compactMap { names[$0.id] }),
                                    names: names, bests: bests, day: started.map { Dates.localDate($0, .current) } ?? model.localDate,
                                    started: started, ended: summary?.endedAt.flatMap(ISOTime.date))
    }

    // MARK: Against last time, and the bests

    private func done(_ lift: String) -> [SetRow] { sets.map(\.row).filter { $0.exerciseId == lift } }

    private func isHandHeld(_ lift: String) -> Bool {
        Bests.isHandHeld(equipment: record.kits[lift]?.equipment, name: record.kits[lift]?.name ?? "")
    }

    /// The reps each lift was the most ever for, as it stood that day.
    var bests: [String: [Int]] {
        histories.reduce(into: [:]) { all, h in
            all[h.key] = Bests.standing(session: done(h.key).compactMap { PastSet($0) }, history: h.value, isHandHeld: isHandHeld(h.key))
        }
    }

    /// Empty until the past has been asked for.
    var against: [String: LastTime.Answer] {
        guard knowsPasts else { return [:] }
        return Set(sets.map(\.row.exerciseId)).reduce(into: [:]) { all, lift in
            all[lift] = LastTime.read(done(lift).compactMap { RecordSet($0) }, past: pasts[lift], sameWorkout: sameWorkout,
                                      isHandHeld: isHandHeld(lift), unit: unit, today: model.localDate, timeZone: .current)
        }
    }

    /// An open session is fixed in the workout itself.
    var canFix: Bool { summary?.endedAt != nil && record.canFix }

    /// The heaviest bar of the session as this gym loads it, when there was one.
    var heaviestBar: PlateLoadout? {
        let prefs = model.account?.prefs.state().prefs ?? [:], gym = GymInventory(model.settings, unit)
        let bars = sets.map(\.row).filter { $0.setType != .warmup && record.kits[$0.exerciseId]?.equipment == "barbell" }
        guard let top = bars.max(by: { $0.loadKg < $1.loadKg }), let kit = record.kits[top.exerciseId] else { return nil }
        let p = LoadPresentation.resolve(equipment: kit.equipment, name: kit.name, prescribed: nil,
                                         overrides: LoadOverrides(barKg: prefs[top.exerciseId]?.barKg), unit: unit, gym: gym)
        guard let split = p.plateSplit(totalKg: top.loadKg, inventoryKg: gym.platesKg, unit: unit), split.exact, !split.plates.isEmpty
        else { return nil }
        return PlateLoadout(split: split, baseKg: p.baseKg, unit: unit, baseName: p.baseName)
    }

    var line: String? {
        guard let s = summary, let started = ISOTime.date(s.startedAt) else { return nil }
        return SessionPage.line(day: Dates.localDate(started, .current), started: started, ended: s.endedAt.flatMap(ISOTime.date),
                                sets: read && !missing.contains("sets") ? sets.count : nil,
                                warmups: sets.filter { $0.row.setType == .warmup }.count, rpe: s.sessionRpe, today: model.localDate)
    }

    @ViewBuilder var problems: some View {
        if let stale, let why = stale.stale { StaleNote(stale: why, asOf: stale.fetchedAt) }
        if !missing.isEmpty {
            dim("Couldn’t load this session’s \(missing.formatted(.list(type: .and))).")
            Button("Try again") { Task { await load() } }.buttonStyle(LinkButtonStyle())
        }
        if namesFailed { dim("Couldn’t load names.") }
        if !read { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
        if read, sets.isEmpty, !missing.contains("sets") { dim(RecordWords.noSetsInSession) }
    }

    var skipped: [SessionRead.Skip] {
        skips.map { SessionRead.Skip(id: $0.id, words: RecordWords.skip(names[$0.exerciseId], warmupsOnly: $0.scope == .warmups, reason: $0.reason)) }
    }

    func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }

    // MARK: Loading

    func load() async {
        guard let account = model.account else { return }
        record.fixer = account
        record.unit = unit
        if summary == nil { summary = await find(account) }
        await loadSets(account)
        await nameExercises(account)
        read = true
        async let plan = account.records.planned(sessionId: id)
        await nameDay(account)
        // Only said when it is known: a session without it is still whole.
        if let answer = await plan { planned = answer.value }
        await findPasts(account)
    }

    /// Each lift's past, from the reads its own page is made of.
    private func findPasts(_ account: Account) async {
        let ids = page.lifts.map(\.id), log = (try? account.log.all()) ?? []
        guard !ids.isEmpty else { return }
        for x in await account.reads.exercises(ids: ids.sorted())?.value ?? [] { record.kits[x.id] = x }
        // All asked for together: a session of eight lifts is one wait, not eight.
        let records = account.records, session = id
        let asked = ids.map { lift in
            (lift, Task { () -> (LiftPast, LiftHistory?)? in
                guard let read = await records.liftSets(exerciseId: lift) else { return nil }
                return (LiftPast(read, exerciseId: lift, log: log),
                        await records.history(of: lift, from: read, besides: session, log: log))
            })
        }
        var past: [String: LiftPast] = [:], history: [String: LiftHistory] = [:]
        for (lift, answer) in asked {
            guard let got = await answer.value else { continue }
            past[lift] = got.0
            history[lift] = got.1
        }
        sameWorkout = await others(account, among: Set(past.values.flatMap(\.sets).map(\.sessionId)))
        (pasts, histories, knowsPasts) = (past, history, true)
    }

    /// The sessions of the same day of the plan, among the newest that did any of these lifts.
    private func others(_ account: Account, among did: Set<String>) async -> Set<String> {
        guard let day = summary?.plannedWorkoutId else { return [] }
        let rows = await account.localRows(refreshing: false, online: model.isOnline)
        // A page opened from long ago is read against what came before it.
        let began = summary.flatMap { ISOTime.date($0.startedAt) } ?? Date()
        let near = await account.sessions(rows).filter { s in
            did.contains(s.id) && s.id != id && s.plannedWorkoutId != nil && (ISOTime.date(s.startedAt) ?? began) < began
        }.prefix(30)
        guard !near.isEmpty else { return [] }
        let days = Set(near.compactMap(\.plannedWorkoutId) + [day]).sorted()
        // With no answer, the last session that has the lift is still there to read against.
        return SessionHistory.sameWorkout(as: day, in: Array(near), days: await account.reads.plannedWorkouts(ids: days)?.value ?? [])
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
        let fixes = record.changes
        // The synced rows (ST-167), with this phone's log already over them.
        let rows = await account.localRows(refreshing: false, online: model.isOnline)
        // Asked before the rows are read. Older ones are shown while a pull runs, and the page reads again after it.
        let isCaughtUp = await rows?.isCaughtUp == true
        if let rows, let answer = await rows.session(id, identityMatches: account.worker.identityMatches()) {
            // Read before a set was fixed here, they would put the old one back.
            guard record.changes == fixes else { return await loadSets(account) }
            record.sets = answer.value.sets
            record.notes = answer.value.notes
            record.knowsServerNotes = answer.stale == nil
            record.isFresh = answer.stale == nil && isCaughtUp
            skips = answer.value.skips
            stale = answer.stale == nil ? nil : Cached(value: [], fetchedAt: answer.fetchedAt, stale: answer.stale)
            missing = []
            record.names.merge(answer.value.names) { $1 }
            return
        }
        // What the server had been given before it was asked: a set among it that is not in a fresh answer was fixed elsewhere.
        let sent = Set((try? account.log.ackedIds()) ?? [])
        let server = await account.reads.sessionSets(sessionId: id)
        record.isFresh = server != nil && server?.stale == nil
        let before = Set(sets.map(\.id))
        record.sets = (try? SessionWrites.liveSets(account.log, sessionId: id, serverSets: server?.value ?? [],
                                                   identityMatches: account.worker.identityMatches(),
                                                   settled: record.isFresh ? sent : [])) ?? []
        // The note of a set not seen before is not known until it is read, and fixing the set would lose it.
        if !before.isSuperset(of: sets.map(\.id)) { record.knowsServerNotes = false }
        async let notesAnswer = account.records.setNotes(sessionId: id, setIds: sets.map(\.id))
        async let skipsAnswer = account.records.skips(sessionId: id)
        // The names of the lifts are known to be needed now; those only skipped are asked for after.
        async let named: Void = nameExercises(account)
        let savedNotes = await notesAnswer, savedSkips = await skipsAnswer
        await named
        record.knowsServerNotes = savedNotes != nil && savedNotes?.stale == nil
        stale = server?.stale == nil ? nil : server
        // Begun here, all of it is in this phone's log: nothing is missing offline.
        let begunHere = ((try? account.log.forSession(id)) ?? []).contains { $0.name == .insertSession }
        missing = begunHere ? [] : [server == nil ? "sets" : nil, savedNotes == nil ? "notes" : nil, savedSkips == nil ? "skipped exercises" : nil]
            .compactMap { $0 }

        // This phone's own copies last: what it wrote is newer than what it read.
        record.notes = Dictionary((savedNotes?.value ?? []).map { ($0.setId, $0.note) }, uniquingKeysWith: { a, _ in a })
            .merging((try? SessionWrites.localNotes(account.log, sessionId: id)) ?? [:]) { _, mine in mine }
        let mine = ((try? account.log.forSession(id)) ?? []).filter { $0.name == .insertSessionSkip }
            .compactMap { try? $0.decodeArgs(SessionSkipInsert.self) }
        let known = savedSkips?.value ?? []
        skips = known + mine.filter { m in !known.contains { $0.id == m.id } }
    }

    private func nameExercises(_ account: Account) async {
        let ids = Set(sets.map(\.row.exerciseId) + skips.map(\.exerciseId)).filter { names[$0] == nil }.sorted()
        if !ids.isEmpty, let ex = await account.reads.exercises(ids: ids) {
            for e in ex.value { record.names[e.id] = e.name }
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
        case .logRunFuel: "Fuel on a run"
        case .addFuelPreset: "New fuel product"
        case .retireFuelPreset: "Fuel product removed"
        case .skipFuelPrompt: "Fuel question put away"
        case .renameActivity, .renameSession, .renamePlannedWorkout: "New name"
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
