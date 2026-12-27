// The app's composition root: auth, the per-account log and cache, the upload
// worker, and the triggers that run it (append, foreground, network, backoff).

import CoreBridge
import ErrorReports
import Foundation
import Network
import Observation
import StrengthReads
import StrengthStore
import StrengthSync
import Supabase
import SwiftUI
import UserNotifications

/// The session this device is running, kept in the account's own log file.
struct ActiveSession: Codable, Equatable, Hashable, Identifiable {
    var id: String
    var plannedWorkoutId: String?
    var startedAt: String
    var label: String?
}

/// The open account: everything is opened per owner and closed on sign-out.
final class Account {
    let ownerId: String
    let email: String?
    let log: MutationLog
    let cache: ReadCache
    let worker: UploadWorker
    let reads: StrengthSync
    /// Past sessions, records and goals (ST-155).
    let records: RecordSource
    let drafts: DraftSource
    let proposals: ProposalSource
    let plans: PlanSource
    /// The overnight sweep's server (nil in fixture mode: no server to sweep).
    let openSessions: OpenSessionPort?
    /// Background time for uploads, so a set logged just before the phone
    /// locks still reaches the server (audit A-12).
    let grace: BackgroundGrace
    /// Training maxes, read and set online (nil in fixture mode: no server).
    let trainingMaxes: TrainingMaxService?
    /// The lifter's per-exercise prefs, kept in this account's own log (ST-153).
    let prefs: ExercisePrefStore
    /// Their cross-device sync (nil in fixture mode: no server).
    let prefSync: ExercisePrefsSync?

    init(ownerId: String, email: String?, log: MutationLog, cache: ReadCache, worker: UploadWorker, reads: StrengthSync,
         records: RecordSource, drafts: DraftSource, proposals: ProposalSource, plans: PlanSource, openSessions: OpenSessionPort? = nil,
         grace: BackgroundGrace = .none, trainingMaxes: TrainingMaxService? = nil,
         prefSync: ExercisePrefsSync? = nil) {
        self.trainingMaxes = trainingMaxes
        self.prefs = ExercisePrefStore(log: log)
        self.prefSync = prefSync
        self.openSessions = openSessions
        self.grace = grace
        self.proposals = proposals
        self.plans = plans
        self.ownerId = ownerId
        self.email = email
        self.log = log
        self.cache = cache
        self.worker = worker
        self.reads = reads
        self.records = records
        self.drafts = drafts
    }

    /// Flush the upload queue inside a background task (A-12); returns at once.
    func flushSoon() {
        let worker = self.worker, grace = self.grace
        Task { await grace.run("upload") { await worker.flush() } }
    }

    /// The same, waiting for the flush (a discard reads its outcome after it).
    func flushNow() async {
        let worker = self.worker
        await grace.run("upload") { await worker.flush() }
    }
}

/// UIKit's background task API, for `BackgroundGrace` (A-12).
let uploadGrace = BackgroundGrace(
    begin: { name, expired in
        let id = UIApplication.shared.beginBackgroundTask(withName: name) { expired() }
        return id == .invalid ? nil : id.rawValue
    },
    end: { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: $0)) })

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case loading, signedOut, signedIn, misconfigured(String) }

    var phase: Phase = .loading
    private(set) var account: Account?
    var activeSession: ActiveSession?
    /// The session screen, shown over everything while open.
    var presentedSession: ActiveSession?
    /// Open the presented session straight on its End screen (the orphan card's Finish).
    var presentedSessionOpensAtEnd = false
    /// A same-day open session this phone does not hold (Today's orphan card).
    var orphan: OpenSessionRow?
    /// A one-line outcome for Today ("Session discarded", the sweep's result).
    var notice: String?
    /// Workout files the app was opened with, until the plan import is closed (ST-53).
    private(set) var openedPlanFiles: [URL] = []
    /// When the overnight sweep may run (Today.tsx's re-run rule).
    private var sweepGate = SweepGate()
    var uploadStatus = UploadStatus(state: .idle, known: false, lastError: nil, lastSyncedAt: nil)
    var counts = MutationLog.Counts(pending: 0, dead: 0, acked: 0)
    /// Bumped whenever the log changes, so views re-read their local state.
    var logRevision = 0
    var localDate = AppModel.today()
    var settings = DeviceSettings.load()

    let client: SupabaseClient?
    /// Crash and error reporting (ST-159): Sentry when the build carries a DSN
    /// (Info.plist SentryDSN, from Secrets.xcconfig), nothing otherwise.
    let reporter: ErrorReporter
    let config: SupabaseConfig?
    /// The coach edge function (or the demo's), nil when unconfigured.
    private(set) var coach: CoachSource?
    /// This phone's registration for the open account's push alerts (ST-162);
    /// nil in fixture mode.
    private var push: PushRegistration?
    private var pushToken: Data?
    private let pathMonitor = NWPathMonitor()
    private var authTask: Task<Void, Never>?

    // The fixture modes exist in Debug builds only (ST-174, audit A-13): a
    // Release build has neither the launch arguments nor the fixtures.
    #if DEBUG
    static var isUITest: Bool { ProcessInfo.processInfo.arguments.contains("-uitest") }
    static var isDemo: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    /// Either fixture mode: an offline account with the demo plan, no server, no sign-in.
    static var isFixture: Bool { isUITest || isDemo }
    static var fixtureScheme: ColorScheme? {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-dark") ? .dark : arguments.contains("-light") ? .light : nil
    }
    #endif

    init() {
        let info = Bundle.main.infoDictionary ?? [:]
        #if DEBUG
        reporter = AppModel.isFixture ? NoErrorReporter() : CrashReporting.start(dsn: info["SentryDSN"] as? String)
        #else
        reporter = CrashReporting.start(dsn: info["SentryDSN"] as? String)
        #endif
        let host = (info["SupabaseHost"] as? String) ?? ""
        let key = (info["SupabaseAnonKey"] as? String) ?? ""
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-login") {
            // Screenshot mode for the sign-in screen: no client, nothing sent.
            client = nil
            config = nil
            phase = .signedOut
            return
        }
        if AppModel.isFixture {
            client = nil
            config = nil
            coach = FixtureCoach()
            openUITestAccount()
            return
        }
        #endif
        guard !host.isEmpty, !host.contains("$("), !key.isEmpty, let url = URL(string: "https://\(host)") else {
            client = nil
            config = nil
            phase = .misconfigured("This build has no Supabase configuration. Run native/scripts/write-secrets.sh and rebuild.")
            return
        }
        let config = SupabaseConfig(url: url, anonKey: key)
        self.config = config
        let client = SupabaseClient(
            supabaseURL: url, supabaseKey: key,
            options: SupabaseClientOptions(auth: .init(emitLocalSessionAsInitialSession: true)))
        self.client = client
        coach = CoachClient(config: config, auth: client.auth)
        watchAuth()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.flush() }
        }
        pathMonitor.start(queue: DispatchQueue(label: "net"))
    }

    static func today() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// The live identity as the stored session states it. Identity, never
    /// authorization: every request still carries the real token.
    nonisolated static func liveUserId(_ client: SupabaseClient?) -> String? {
        client?.auth.currentUser?.id.uuidString.lowercased()
    }

    private func watchAuth() {
        guard let client else { return }
        authTask = Task { [weak self] in
            for await (event, session) in client.auth.authStateChanges {
                guard let self else { return }
                switch event {
                case .initialSession, .signedIn, .tokenRefreshed, .userUpdated:
                    if let session {
                        self.open(ownerId: session.user.id.uuidString.lowercased(), email: session.user.email)
                    } else if event == .initialSession {
                        self.phase = .signedOut
                    }
                case .signedOut:
                    self.close()
                    self.forgetRuns()
                    self.forgetPush()
                    self.phase = .signedOut
                default:
                    break
                }
            }
        }
    }

    nonisolated static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Strength", isDirectory: true)
    }

    private func open(ownerId: String, email: String?) {
        if let account, account.ownerId == ownerId {
            phase = .signedIn
            flush()
            return
        }
        close()
        guard let client, let config else { return }
        do {
            let dir = AppModel.dataDirectory
            let log = try MutationLog(directory: dir, ownerId: ownerId)
            let cache = try ReadCache(directory: dir, ownerId: ownerId)
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "native"
            // The mutation contract (PR #66). An `unsupported` answer (the
            // server-side kill switch, mutation_versions) is HELD in the log and
            // asked again, never written directly (docs/rules/offline.md). This
            // phone's Settings toggle still sends direct (DeviceSettings.load()
            // reads it live).
            let transport = MutationContractTransport(
                direct: PostgRESTTransport(config: config, auth: client.auth), log: log, build: build,
                enabled: { DeviceSettings.load().mutationsOn })
            let worker = UploadWorker(log: log, transport: transport, currentUserId: { AppModel.liveUserId(client) },
                                      reporter: reporter)
            let reads = SupabaseReads(config: config, auth: client.auth, cache: cache, reporter: reporter)
            let prefSync = ExercisePrefsSync(store: ExercisePrefStore(log: log),
                                             fetch: { try await reads.exercisePrefRows() },
                                             currentUserId: { AppModel.liveUserId(client) })
            install(Account(ownerId: ownerId, email: email, log: log, cache: cache, worker: worker, reads: reads,
                            records: RecordService(reads: reads, ownerId: ownerId),
                            drafts: CoachDraftService(config: config, auth: client.auth),
                            proposals: InjuryProposalService(config: config, auth: client.auth),
                            plans: PlanEditService(config: config, auth: client.auth, build: build, log: log),
                            openSessions: SupabaseOpenSessions(config: config, auth: client.auth, log: log, build: build,
                                                               useContract: { DeviceSettings.load().mutationsOn }),
                            grace: uploadGrace,
                            trainingMaxes: TrainingMaxService(config: config, auth: client.auth, cache: cache),
                            prefSync: prefSync))
            push = PushRegistration(config: PostgRESTConfig(url: config.url, anonKey: config.anonKey),
                                    accessToken: { try await RunReads.token(for: ownerId, client.auth) })
            // Needs no permission. The token arrives in receivedPushToken.
            UIApplication.shared.registerForRemoteNotifications()
            registerPush()
        } catch {
            phase = .misconfigured("Could not open this phone's workout log: \(error.localizedDescription)")
        }
    }

    private func install(_ account: Account) {
        self.account = account
        sweepGate = SweepGate()
        orphan = nil
        notice = nil
        activeSession = try? account.log.value(ActiveSession.self, for: "active_session")
        account.log.onChange { [weak self] in
            Task { @MainActor in self?.refreshLocal() }
        }
        Task {
            await account.worker.onStatus { status in
                Task { @MainActor [weak self] in self?.uploadStatus = status }
            }
        }
        refreshLocal()
        phase = .signedIn
        flush()
        syncPrefs(force: true)
    }

    /// Pull the lifter's exercise prefs and queue what the server is behind
    /// on; on foreground at most every five minutes (exercisePrefsSync.ts).
    func syncPrefs(force: Bool = false) {
        guard let account, let sync = account.prefSync else { return }
        Task {
            let outcome = force ? await sync.reconcile() : await sync.reconcileIfDue()
            if case .merged(let queued) = outcome, queued > 0 { account.flushSoon() }
        }
    }

    private func close() {
        if let worker = account?.worker { Task { await worker.stop() } }
        account = nil
        push = nil
        activeSession = nil
        // A server-side sign-out (revoked or deleted session) arrives while a
        // workout may be on screen: the cover must go with the account, or it
        // stays up blank over the sign-in screen (audit A-8). The log is durable.
        presentedSession = nil
        presentedSessionOpensAtEnd = false
        orphan = nil
        notice = nil
    }

    func refreshLocal() {
        guard let account else { return }
        counts = (try? account.log.counts()) ?? counts
        logRevision += 1
    }

    func flush() {
        account?.flushSoon()
    }

    func openPlanFile(_ url: URL) {
        guard url.isFileURL, !openedPlanFiles.contains(url) else { return }
        openedPlanFiles.append(url)
    }

    /// iOS copies a shared file into the app's Inbox and leaves it there.
    func forgetPlanFiles() {
        let done = openedPlanFiles.filter { $0.deletingLastPathComponent().lastPathComponent == "Inbox" }
        openedPlanFiles = []
        // One that stays costs a few kilobytes and is never read again.
        for url in done { try? FileManager.default.removeItem(at: url) }
    }

    func becameActive() {
        localDate = AppModel.today()
        // Back in the foreground: held writes are asked again (offline.md).
        if let account {
            let worker = account.worker, grace = account.grace
            Task { await grace.run("upload") { await worker.releaseHeld() } }
        }
        flush()
        syncPrefs()
        registerPush()
        AppleHealth.shared.saveWaiting()
    }

    // MARK: push alerts (ST-162)

    func receivedPushToken(_ token: Data) {
        pushToken = token
        registerPush()
    }

    /// Tell the server where to alert this account, and whether this phone
    /// would show it. Asked again on every return: the answer can change in iOS
    /// Settings. Nothing is sent when nothing changed.
    private func registerPush() {
        guard let push, let token = pushToken else { return }
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            await push.update(PushDevice(token: token, environment: PushDelegate.environment,
                                         alertsAllowed: status == .authorized || status == .provisional))
        }
    }

    /// Signed out: iOS drops the token itself, so a phone that was offline
    /// stops getting the last account's alerts too.
    private func forgetPush() {
        pushToken = nil
        UIApplication.shared.unregisterForRemoteNotifications()
    }

    // MARK: auth

    /// Invite-only (ST-173): the app never creates an account. An email the
    /// server will not sign in throws `NoAccount` (no account, or an invite
    /// not accepted yet), which the sign-in screen shows as an answer.
    func sendCode(email: String) async throws {
        guard let client else { return }
        do {
            try await client.auth.signInWithOTP(email: email.trimmingCharacters(in: .whitespaces), shouldCreateUser: false)
        } catch {
            if let refusal = NoAccount.from(error) { throw refusal }
            throw error
        }
    }

    func verify(email: String, code: String) async throws {
        guard let client else { return }
        _ = try await client.auth.verifyOTP(email: email.trimmingCharacters(in: .whitespaces),
                                            token: code.trimmingCharacters(in: .whitespaces), type: .email)
    }

    /// Never deletes the log: unsent changes stay on this device for this account.
    func signOut() async {
        await push?.end()
        try? await client?.auth.signOut(scope: .local)
        close()
        forgetRuns()
        forgetPush()
        phase = .signedOut
    }

    /// The routes, heart rate and sleep saved for offline reading go at sign-out.
    private func forgetRuns() {
        do { try RunReads.forget() } catch {
            // Another account's sign-in empties the folder again before using it.
            reporter.report(ErrorEvents.failedRead(read: "clear_saved_runs", status: nil, code: nil))
        }
    }

    // MARK: starting a workout

    /// The session insert is durable in the log BEFORE the pointer to it exists.
    func startSession(_ w: PlannedWorkout?) {
        guard let log = account?.log, activeSession == nil else { return }
        let s = ActiveSession(id: UUID().uuidString.lowercased(), plannedWorkoutId: w?.id,
                              startedAt: ISOTime.string(Date()), label: w?.label ?? "Workout")
        do {
            try SessionWrites.startSession(log, SessionInsert(id: s.id, plannedWorkoutId: s.plannedWorkoutId, startedAt: s.startedAt))
        } catch {
            return
        }
        setActive(s)
        flush()
        RestController.requestPermission()
        presentedSession = s
    }

    // MARK: open sessions (ST-148: the overnight sweep and the orphan card)

    /// Reconcile open sessions with the calendar (OpenSessions.sync): a past
    /// day's open session auto-completes at its last set, or is discarded if
    /// it is empty by the server AND this phone holds it; a stale pointer is
    /// cleared; a same-day session this phone does not hold becomes the
    /// orphan card. The first run after an account opens always goes; a later
    /// one (the day changed) stands down while a live session is held here,
    /// so a 23:50 start is never auto-completed at midnight. Online only: a
    /// failure waits for the next run.
    func reconcileOpenSessions() async {
        guard let account, let port = account.openSessions else { return }
        let held = activeSession
        guard sweepGate.shouldRun(holdingLiveSession: held != nil) else { return }
        // Flush first, so a finish or discard queued offline is not mistaken
        // for an abandoned session; whatever is still queued is excluded.
        await account.flushNow()
        do {
            let pending = try SessionWrites.pendingUpdateSessionIds(account.log)
            let r = try await OpenSessions.sync(activeId: held?.id, today: localDate, pendingUpdateIds: pending, port: port)
            // A different account, or a pointer that moved meanwhile, is not ours to touch.
            guard self.account === account else { return }
            if r.clearedActive, let held, activeSession?.id == held.id {
                if presentedSession?.id == held.id { presentedSession = nil }
                setActive(nil)
            }
            if r.autoDiscarded > 0 {
                notice = "An empty unfinished session was cleaned up"
            } else if r.autoCompleted > 0 {
                notice = r.autoCompleted == 1 ? "An unfinished session from a past day was auto-completed"
                    : "\(r.autoCompleted) unfinished sessions were auto-completed"
            }
            orphan = r.orphan
            refreshLocal()
        } catch {
            // Offline or refused: the next run reconciles.
        }
    }

    /// The orphan card's Resume and Finish: take the open session over on this
    /// phone. The session screen reads its sets from the server; if that read
    /// fails, LOG stays off (this phone did not start it).
    func adoptOrphan(_ o: OpenSessionRow, finish: Bool) async {
        guard let account else { return }
        var label: String?
        if let pw = o.plannedWorkoutId, let days = await account.reads.plannedWorkouts(ids: [pw]) {
            label = days.value.first?.label
        }
        let s = ActiveSession(id: o.id, plannedWorkoutId: o.plannedWorkoutId, startedAt: o.startedAt,
                              label: label ?? "Workout")
        setActive(s)
        orphan = nil
        presentedSessionOpensAtEnd = finish
        presentedSession = s
    }

    /// The orphan card's Discard (armed in the view). Queued like every
    /// session write; Postgres refuses it if the session has sets (23514), and
    /// the card stays when it does.
    func discardOrphan(_ o: OpenSessionRow) async {
        guard let account else { return }
        do {
            let m = try SessionWrites.discard(account.log, sessionId: o.id)
            await account.flushNow()
            switch try SessionWrites.discardOutcome(account.log, mutationId: m.mutationId) {
            case .refused:
                notice = "The server won’t discard a session that has sets. Open it to finish it instead."
                return
            case .queued:
                notice = "Discard saved on this phone. It applies when you’re back online."
            case .discarded:
                notice = "Session discarded"
            }
            orphan = nil
        } catch {
            notice = "Couldn’t discard this session: \(error.localizedDescription)"
        }
    }

    // MARK: session pointer

    func setActive(_ s: ActiveSession?) {
        try? account?.log.setValue(s, for: "active_session")
        activeSession = s
    }

    #if DEBUG
    // MARK: UI test harness

    /// `-uitest` / `-demo`: an offline account with the demo plan, so a set can
    /// be logged without a network or a sign-in (see Fixtures.swift).
    private func openUITestAccount() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-\(UUID().uuidString)")
        do {
            let owner = "00000000-0000-0000-0000-00000000000a"
            let log = try MutationLog(directory: dir, ownerId: owner)
            let cache = try ReadCache(directory: dir, ownerId: owner)
            let transport: MutationTransport = AppModel.isDemo ? DemoAckTransport() : OfflineTransport()
            let worker = UploadWorker(log: log, transport: transport, currentUserId: { owner })
            install(Account(ownerId: owner, email: "demo@example.com", log: log, cache: cache, worker: worker,
                            reads: DemoReads(), records: FixtureRecords(), drafts: FixtureDrafts(), proposals: FixtureProposals(),
                            plans: FixturePlans.shared))
        } catch {
            phase = .misconfigured(error.localizedDescription)
        }
    }
    #endif
}

/// Coach drafts: read and decided online (never queued).
protocol DraftSource: Sendable {
    func drafts(ownerId: String, today: String) async throws -> [CoachDraft]
    func confirm(_ draft: CoachDraft, now: Date) async throws
    func discard(_ draft: CoachDraft, now: Date) async throws
}

extension CoachDraftService: DraftSource {}

/// Coach-proposed injury history: read and answered online.
protocol ProposalSource: Sendable {
    func proposals(ownerId: String) async throws -> [InjuryProposal]
    func confirm(_ id: String) async throws
    func dismiss(_ id: String) async throws
}

extension InjuryProposalService: ProposalSource {}

/// Device-local settings (AGENTS: settings never sync; only the per-exercise
/// ExercisePref does, through the account's log).
struct DeviceSettings: Codable, Equatable {
    var unit: String = "kg"
    var defaultRestSeconds: Int = 120
    /// This gym, per display unit, in kg (the PWA's `plates`, `bar`, `bars`
    /// and `loadStepCoarse`). nil = the defaults, so older saved settings
    /// still decode. Presentation only: none of it reaches `load_kg`.
    var platesKg: [String: [Double]]?
    var barKg: [String: Double]?
    var barsKg: [String: [Double]]?
    var stepKg: [String: Double]?
    /// The per-device kill switch for the mutation contract (the PWA's
    /// `strength-log.mutations = off`). nil = on (the default); stored only
    /// when someone turns it off, so older saved settings still decode.
    var mutationsOff: Bool?
    /// Save finished workouts to Apple Health (ST-162). nil = off (the
    /// default); stored only when turned on.
    var appleHealth: Bool?

    var mutationsOn: Bool { mutationsOff != true }
    var appleHealthOn: Bool { appleHealth == true }

    /// This phone's gym for one display unit.
    func gym(_ unit: LoadUnit) -> GymInventory {
        let d = GymInventory.defaults(unit)
        return GymInventory(platesKg: platesKg?[unit.rawValue] ?? d.platesKg, barKg: barKg?[unit.rawValue] ?? d.barKg,
                            stepKg: stepKg?[unit.rawValue] ?? d.stepKg)
    }

    /// The bars on hand for one unit, the selected one included. Never empty:
    /// the plate calculator needs a bar to exist (settings.ts `bars`).
    func bars(_ unit: LoadUnit) -> [Double] {
        let defaults: [Double] = unit == .kg ? [20, 15, 10] : [45, 35, 15].map { $0 * kgPerLb }
        var list = barsKg?[unit.rawValue] ?? defaults
        let selected = gym(unit).barKg
        if !list.contains(where: { abs($0 - selected) < 1e-6 }) { list.append(selected) }
        return list.sorted(by: >)
    }

    mutating func setGym(_ unit: LoadUnit, _ change: (inout GymInventory) -> Void) {
        var g = gym(unit)
        change(&g)
        g.platesKg = Self.inventory(g.platesKg, max: ExercisePrefs.maxPlateKg)
        platesKg = (platesKg ?? [:]).merging([unit.rawValue: g.platesKg]) { $1 }
        if g.barKg.isFinite, g.barKg >= 0, g.barKg <= ExercisePrefs.maxBarKg {
            barKg = (barKg ?? [:]).merging([unit.rawValue: g.barKg]) { $1 }
        }
        if g.stepKg.isFinite, g.stepKg >= 1e-6, g.stepKg <= ExercisePrefs.maxPlateKg {
            stepKg = (stepKg ?? [:]).merging([unit.rawValue: g.stepKg]) { $1 }
        }
    }

    mutating func setBars(_ unit: LoadUnit, _ list: [Double]) {
        let clean = Self.inventory(list, max: ExercisePrefs.maxBarKg)
        guard !clean.isEmpty else { return }
        barsKg = (barsKg ?? [:]).merging([unit.rawValue: clean]) { $1 }
    }

    /// kg values, deduped, heaviest first; an empty list is a real answer
    /// ("a bar and nothing else"), as the PWA's `loadList` keeps it.
    static func inventory(_ raw: [Double], max: Double) -> [Double] {
        var out: [Double] = []
        for v in raw where v.isFinite && v >= 1e-6 && v <= max && !out.contains(where: { abs($0 - v) < 1e-6 }) {
            out.append(v)
        }
        return out.sorted(by: >)
    }

    static func load() -> DeviceSettings {
        guard let data = UserDefaults.standard.data(forKey: "device_settings_v1"),
              let s = try? JSONDecoder().decode(DeviceSettings.self, from: data) else { return DeviceSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "device_settings_v1") }
    }
}

/// The plan editor's writes: each one atomic and online (never queued).
protocol PlanSource: Sendable {
    func isDayLocked(_ plannedWorkoutId: String) async -> Bool?
    func apply(_ edit: PlanEdit, to plannedWorkoutId: String) async throws
    func insert(_ rows: [PrescriptionInsert]) async throws
    func swapOrder(_ first: String, _ second: String) async throws
    func createDay(ownerId: String, operationId: String, programId: String?, label: String?,
                   scheduledDate: String?, isTemplate: Bool, prescriptions: [PrescriptionInsert]) async throws -> CreatedDay
    func templates() async throws -> [TemplateSummary]
    func rows(of plannedWorkoutId: String) async throws -> [ResolvedPrescription]
    func deleteTemplate(_ id: String) async throws
}

extension PlanEditService: PlanSource {}

/// An ambiguous create (no answer) keeps its operation id, so the retry
/// replays it on the server instead of making a second day.
enum PlanOperations {
    static func id(owner: String, intent: String) -> String {
        let key = "plan-op:\(owner):\(intent)"
        if let held = UserDefaults.standard.string(forKey: key) { return held }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    static func done(owner: String, intent: String) {
        UserDefaults.standard.removeObject(forKey: "plan-op:\(owner):\(intent)")
    }
}
