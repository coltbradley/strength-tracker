// The app's composition root: auth, the per-account log and cache, the upload
// worker, and the triggers that run it (append, foreground, network, backoff).

import CryptoKit
import CoreBridge
import ErrorReports
import Foundation
import Network
import Observation
import StrengthPresentation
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
    /// The planned day's name (`DayTitle`); nil with no plan, and then `SessionPage.title` names it.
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
    /// The synced rows, while the switch in Settings is on (ST-167). Empty, and
    /// every screen reads as it did before, until they have opened.
    let local: LocalLink

    init(ownerId: String, email: String?, log: MutationLog, cache: ReadCache, worker: UploadWorker, reads: StrengthSync,
         records: RecordSource, drafts: DraftSource, proposals: ProposalSource, plans: PlanSource, openSessions: OpenSessionPort? = nil,
         grace: BackgroundGrace = .none, trainingMaxes: TrainingMaxService? = nil,
         prefSync: ExercisePrefsSync? = nil, local: LocalLink = LocalLink()) {
        self.local = local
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

    /// The synced rows, if they may answer a screen now. nil: read the server.
    func localRows(refreshing: Bool, online: Bool) async -> LocalSync? {
        guard let sync = local.sync, await sync.canAnswer(refreshing: refreshing, online: online) else { return nil }
        return sync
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
    var activeSession: ActiveSession? {
        // Nothing syncs from Garmin, and no pull runs (LocalKeeper), while a session is running.
        didSet {
            keeper?.live = activeSession != nil
            if activeSession == nil { if oldValue != nil { garmin.opened() } } else { garmin.stop() }
        }
    }
    /// This phone's own Garmin sync (GarminSync.swift).
    private(set) var garmin = GarminSync()
    /// What the widgets and Siri's answers may say (GlanceKeeper.swift).
    let glance = GlanceKeeper()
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
    /// What the Record tab lists, kept while the app runs. A fresh start is everything.
    var recordChoice = RecordChoice()
    /// Runs and ski days from files (ActivityFiles.swift). Never the workout log.
    let activityFiles = ActivityFiles()
    /// When the overnight sweep may run (Today.tsx's re-run rule).
    private var sweepGate = SweepGate()
    var uploadStatus = UploadStatus(state: .idle, known: false, lastError: nil, lastSyncedAt: nil)
    var counts = MutationLog.Counts(pending: 0, dead: 0, acked: 0)
    /// Bumped whenever the log changes, so views re-read their local state.
    var logRevision = 0
    /// Bumped when a pull has ended, so views read the synced rows again.
    private(set) var localRevision = 0
    var localDate = AppModel.today()

    /// All that makes a page read again when it is shown again a moment later
    /// (`LastRead`): the account, the day, the log, a pull, a return to the
    /// app, a file or a watch's sync, a write, and a read that failed.
    var readKey: String {
        #if DEBUG
        if Self.isFixture { return UUID().uuidString } // Its writes are sent nowhere, so nothing counts them.
        #endif
        return "\(account?.ownerId ?? "")|\(localDate)|\(logRevision)|\(localRevision)|\(activityFiles.changes)|"
            + "\(garmin.status.lastSync?.timeIntervalSince1970 ?? 0)|\(Unsettled.count)"
    }
    /// This phone's settings (SettingsView.swift). Every change is saved here.
    var settings = DeviceSettings.load() {
        didSet {
            guard settings != oldValue else { return }
            // Before any page is drawn again: MainShell makes every kept tab anew for it.
            DistanceUnit.current = settings.distance
            #if DEBUG
            if Self.isFixture || Self.isSignInScreen { return }
            #endif
            settings.save()
            // The widgets' words are written by Today, so it reads again.
            if settings.unit != oldValue.unit || settings.distance != oldValue.distance || settings[SettingKeys.weekStartsOn] != oldValue[SettingKeys.weekStartsOn] { localRevision += 1 }
            if settings.localStoreOn != oldValue.localStoreOn {
                keepLocalStore()
                localRevision += 1 // Read again, from where the switch now says.
            }
        }
    }

    let client: SupabaseClient?
    /// Crash and error reporting (ST-159): Sentry when the build carries a DSN
    /// (Info.plist SentryDSN, from Secrets.xcconfig), nothing otherwise.
    var reporter: ErrorReporter { errors }
    /// The same reports, the last few kept for "Report a problem".
    let errors: RecentErrors
    let openedAt = Date()
    let config: SupabaseConfig?
    /// The coach edge function (or the demo's), nil when unconfigured.
    private(set) var coach: CoachSource?
    /// This phone's registration for the open account's push alerts (ST-162);
    /// nil in fixture mode.
    private var push: PushRegistration?
    private var pushToken: Data?
    private let pathMonitor = NWPathMonitor()
    private var authTask: Task<Void, Never>?
    /// Opens and closes the synced rows (nil in fixture mode: no server).
    private var keeper: LocalKeeper?
    var isOnline: Bool { pathMonitor.currentPath.status == .satisfied }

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
    /// Screenshot mode for the sign-in screen: no client, nothing sent.
    static var isSignInScreen: Bool { ProcessInfo.processInfo.arguments.contains("-login") }
    /// The fixtures' settings: defaults, following the simulator's light or
    /// dark so the walkthrough can photograph both. Never saved.
    private static var fixtureSettings: DeviceSettings {
        var s = DeviceSettings()
        s.set(SettingKeys.appearance, .system)
        return s
    }
    #endif

    init() {
        // A first value does not reach `didSet`.
        DistanceUnit.current = DeviceSettings.load().distance
        let info = Bundle.main.infoDictionary ?? [:]
        #if DEBUG
        errors = RecentErrors(AppModel.isFixture ? NoErrorReporter() : CrashReporting.start(dsn: info["SentryDSN"] as? String))
        #else
        errors = RecentErrors(CrashReporting.start(dsn: info["SentryDSN"] as? String))
        #endif
        let host = (info["SupabaseHost"] as? String) ?? ""
        let key = (info["SupabaseAnonKey"] as? String) ?? ""
        #if DEBUG
        if AppModel.isFixture || AppModel.isSignInScreen {
            settings = AppModel.fixtureSettings
            DistanceUnit.current = AppModel.fixtureSettings.distance
        }
        if AppModel.isSignInScreen {
            client = nil
            config = nil
            phase = .signedOut
            return
        }
        if AppModel.isFixture {
            // A film left by an earlier run would answer for this one's.
            if ProcessInfo.processInfo.arguments.contains("-short-film") { try? FileManager.default.removeItem(at: FilmExporter.folder) }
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
        let auth = client.auth
        keeper = LocalKeeper(directory: AppModel.dataDirectory.appendingPathComponent("synced", isDirectory: true), config: config,
                             token: { try await RunReads.token(for: $0, auth) }, reporter: errors,
                             onChange: { [weak self] in Task { @MainActor in self?.localRevision += 1 } })
        garmin = GarminSync(model: self, config: config, auth: client.auth)
        watchAuth()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                self?.flush()
                self?.activityFiles.send()
                await self?.account?.local.sync?.pull()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "net"))
    }

    /// Change the display unit. An exercise's own bar that came from the other
    /// unit's list moves to the nearest bar here, saved to the account like any
    /// other change to it (settings.ts `repairBarsForUnit`).
    func setUnit(_ unit: LoadUnit) throws {
        settings.setUnit(unit)
        guard let account else { return }
        var changed = false
        for (id, pref) in account.prefs.state().prefs {
            guard let bar = settings.remappedExerciseBar(pref.barKg, to: unit) else { continue }
            if try account.prefs.update(id, { $0.barKg = bar }) { changed = true }
        }
        if changed { account.flushSoon() }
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
                        self.glance.forget(self.reporter)
                        self.keepLocalStore() // What a sign-out cut short left.
                    }
                case .signedOut:
                    await self.garmin.end()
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
        glance.opened(ownerId, reporter)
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
            // A write that skips the log says so to the synced rows.
            let local = LocalLink()
            install(Account(ownerId: ownerId, email: email, log: log, cache: cache, worker: worker, reads: reads,
                            records: RecordService(reads: reads, ownerId: ownerId),
                            drafts: MarkedDrafts(base: CoachDraftService(config: config, auth: client.auth), local: local),
                            proposals: InjuryProposalService(config: config, auth: client.auth),
                            plans: MarkedPlans(base: PlanEditService(config: config, auth: client.auth, build: build, log: log), local: local),
                            openSessions: MarkedOpenSessions(
                                SupabaseOpenSessions(config: config, auth: client.auth, log: log, build: build,
                                                     useContract: { DeviceSettings.load().mutationsOn }), local),
                            grace: uploadGrace,
                            trainingMaxes: TrainingMaxService(config: config, auth: client.auth, cache: cache),
                            prefSync: prefSync, local: local))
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
            Task { @MainActor in self?.refreshLocalSoon() }
        }
        Task {
            await account.worker.onStatus { status in
                Task { @MainActor [weak self] in self?.uploadStatus = status }
                Task { await account.local.sync?.uploads(status) }
            }
        }
        refreshLocal()
        phase = .signedIn
        flush()
        syncPrefs(force: true)
        Task { await names.ask(self) }
        garmin.opened()
        activityFiles.open(for: self)
        keepLocalStore()
    }

    /// The signed-in account's synced rows, or none on this phone (ST-167).
    private func keepLocalStore() {
        keeper?.keep(settings.localStoreOn ? account.map { (link: $0.local, log: $0.log) } : nil)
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
        activityFiles.close()
        recordChoice = RecordChoice()
        account = nil
        _ = names.lay(nil)
        keepLocalStore()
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

    /// One set is three changes to the log within moments (written, sending,
    /// saved): the screens draw them once.
    private func refreshLocalSoon() {
        guard !refreshIsDue else { return }
        refreshIsDue = true
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            refreshIsDue = false
            refreshLocal()
        }
    }
    @ObservationIgnored private var refreshIsDue = false

    func refreshLocal() {
        guard let account else { return }
        counts = (try? account.log.counts()) ?? counts
        if names.lay(account) { namesChanged() }
        logRevision += 1
    }

    /// The names of runs and workouts given on this phone or read from the account (Renaming.swift).
    let names = NamesKeeper()

    /// What is worked out once and kept is worked out again.
    func namesChanged() { localRevision += 1 }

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

    /// When this TestFlight build stops opening (ST-190); nil in a development
    /// build. Read again when `localDate` changes.
    var expiry: BuildExpiry? {
        _ = localDate
        var built = Bundle.main.object(forInfoDictionaryKey: "BuildDate") as? String
        #if DEBUG
        if Self.isFixture { built = UserDefaults.standard.string(forKey: "build-date") }  // `-build-date 2026-10-01`
        #endif
        return BuildExpiry(buildDate: built)
    }

    /// When the app last left the front.
    @ObservationIgnored private var leftAt: Date?

    func left() { leftAt = Date() }

    func becameActive() {
        localDate = AppModel.today()
        // Back after a while: the screens read again, as a coach or the Mac may have changed the plan.
        if let leftAt, Date().timeIntervalSince(leftAt) > 60 {
            localRevision += 1
            Task { await names.ask(self) }
        }
        leftAt = nil
        // Back in the foreground: held writes are asked again (offline.md).
        if let account {
            let worker = account.worker, grace = account.grace
            Task { await grace.run("upload") { await worker.releaseHeld() } }
        }
        flush()
        syncPrefs()
        if let sync = account?.local.sync { Task { await sync.pull(ifOlderThan: 10) } }
        garmin.opened()
        activityFiles.send()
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
        await garmin.end()
        await push?.end()
        try? await client?.auth.signOut(scope: .local)
        close()
        forgetRuns()
        forgetPush()
        phase = .signedOut
    }

    /// The routes, heart rate and sleep saved for offline reading go at sign-out.
    private func forgetRuns() {
        activityFiles.forgetEarly()
        glance.forget(reporter)
        do { try RunReads.forget() } catch {
            // Another account's sign-in empties the folder again before using it.
            reporter.report(ErrorEvents.failedRead(read: "clear_saved_runs", status: nil, code: nil))
        }
    }

    // MARK: starting a workout

    /// The session insert is durable in the log BEFORE the pointer to it exists.
    /// False, with the reason in `notice`, when this phone could not save it.
    @discardableResult
    func startSession(_ w: PlannedWorkout?) -> Bool {
        guard let log = account?.log, activeSession == nil else { return true }
        let s = ActiveSession(id: UUID().uuidString.lowercased(), plannedWorkoutId: w?.id, startedAt: ISOTime.string(Date()),
                              label: w.map { DayTitle.of($0.label, index: $0.dayIndex) })
        do {
            try SessionWrites.startSession(log, SessionInsert(id: s.id, plannedWorkoutId: s.plannedWorkoutId, startedAt: s.startedAt))
        } catch {
            notice = "Couldn’t start. This phone could not save the session: \(error.localizedDescription)"
            return false
        }
        notice = nil
        setActive(s)
        flush()
        RestController.requestPermission()
        presentedSession = s
        return true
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
        let key = "\(account?.ownerId ?? "")|\(localDate)"
        // Asked twice at once, by Today and by a start from outside: one sweep answers both.
        if let sweep, sweep.key == key { return await sweep.task.value }
        let task = Task { await sweepOpenSessions() }
        sweep = (key, task)
        await task.value
        if sweep?.key == key { sweep = nil }
        sweeps += 1
    }
    @ObservationIgnored private var sweep: (key: String, task: Task<Void, Never>)?
    @ObservationIgnored private var sweeps = 0

    /// Whether another open session has been looked for, as well as this phone
    /// can: false when nothing was heard in eight seconds.
    func openSessionsChecked() async -> Bool {
        let before = sweeps
        Task { await reconcileOpenSessions() }
        for _ in 0..<80 {
            if sweeps != before { return true }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        return false
    }

    private func sweepOpenSessions() async {
        guard let account, let port = account.openSessions else { return }
        let held = activeSession
        guard sweepGate.shouldRun(holdingLiveSession: held != nil) else { return }
        // Flush first, so a finish or discard queued offline is not mistaken
        // for an abandoned session; whatever is still queued is excluded.
        let begun = startedHere(account)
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
            // Asked before this answer: a workout may have started, or closed, meanwhile.
            orphan = OpenSessions.unclaimed(r.orphan, activeId: activeSession?.id, startedSince: startedHere(account).subtracting(begun),
                                            pendingUpdateIds: try SessionWrites.pendingUpdateSessionIds(account.log))
            refreshLocal()
        } catch {
            // Offline or refused: the next run reconciles.
        }
    }

    /// Planned days finished on this phone that a plan read at `readAt` cannot show yet.
    func finishedHere(readAt: Date?) -> Set<String> {
        // Read here, so a change to the log redraws what asks.
        let key = "\(logRevision)|\(readAt?.timeIntervalSince1970 ?? 0)|\(account?.ownerId ?? "")"
        if let finishedDays, finishedDays.key == key { return finishedDays.days }
        guard let log = try? account?.log.named([.insertSession, .patchSession]) else { return [] }
        let days = SessionHistory.finishedDays(log, readAt: readAt)
        finishedDays = (key, days)
        return days
    }
    /// The last answer: a screen asks once for every day it draws.
    @ObservationIgnored private var finishedDays: (key: String, days: Set<String>)?

    private func startedHere(_ account: Account) -> Set<String> {
        Set(((try? account.log.named([.insertSession])) ?? []).compactMap(\.sessionId))
    }

    /// The orphan card's Resume and Finish: take the open session over on this
    /// phone. The session screen reads its sets from the server; if that read
    /// fails, LOG stays off (this phone did not start it).
    func adoptOrphan(_ o: OpenSessionRow, finish: Bool) async {
        guard let account else { return }
        var label: String?
        if let pw = o.plannedWorkoutId, let days = await account.reads.plannedWorkouts(ids: [pw]) {
            label = days.value.first.map { DayTitle.of($0.label, index: $0.dayIndex) }
        }
        let s = ActiveSession(id: o.id, plannedWorkoutId: o.plannedWorkoutId, startedAt: o.startedAt, label: label)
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
        // The session in hand is never also one to pick up or discard.
        if s != nil { orphan = nil }
        refreshLocal()
        glance.session(self)
        activityFiles.send()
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

/// Answering a draft changes the plan on the server, past the log (LocalLink).
struct MarkedDrafts: DraftSource {
    let base: DraftSource
    let local: LocalLink
    func drafts(ownerId: String, today: String) async throws -> [CoachDraft] { try await base.drafts(ownerId: ownerId, today: today) }
    func confirm(_ draft: CoachDraft, now: Date) async throws {
        try await local.write([.plan]) { try await base.confirm(draft, now: now) }
    }
    func discard(_ draft: CoachDraft, now: Date) async throws {
        try await local.write([.plan]) { try await base.discard(draft, now: now) }
    }
}

/// Coach-proposed injury history: read and answered online.
protocol ProposalSource: Sendable {
    func proposals(ownerId: String) async throws -> [InjuryProposal]
    func confirm(_ id: String) async throws
    func dismiss(_ id: String) async throws
}

extension InjuryProposalService: ProposalSource {}

/// The plan editor's writes: each one atomic and online (never queued).
protocol PlanSource: Sendable {
    func isDayLocked(_ plannedWorkoutId: String) async -> Bool?
    func apply(_ edit: PlanEdit, to plannedWorkoutId: String) async throws
    func insert(_ rows: [PrescriptionInsert]) async throws
    func swapOrder(_ first: String, _ second: String) async throws
    func rename(_ plannedWorkoutId: String, to name: String?) async throws
    func createDay(ownerId: String, operationId: String, programId: String?, label: String?,
                   scheduledDate: String?, isTemplate: Bool, prescriptions: [PrescriptionInsert]) async throws -> CreatedDay
    func templates() async throws -> [TemplateSummary]
    func rows(of plannedWorkoutId: String) async throws -> [ResolvedPrescription]
    func deleteTemplate(_ id: String) async throws
}

extension PlanEditService: PlanSource {}

/// The editor's writes go straight to the server, past the log (LocalLink).
struct MarkedPlans: PlanSource {
    let base: PlanSource
    let local: LocalLink
    func isDayLocked(_ plannedWorkoutId: String) async -> Bool? { await base.isDayLocked(plannedWorkoutId) }
    func templates() async throws -> [TemplateSummary] { try await base.templates() }
    func rows(of plannedWorkoutId: String) async throws -> [ResolvedPrescription] { try await base.rows(of: plannedWorkoutId) }
    func apply(_ edit: PlanEdit, to plannedWorkoutId: String) async throws {
        try await local.write([.plan]) { try await base.apply(edit, to: plannedWorkoutId) }
    }
    func insert(_ rows: [PrescriptionInsert]) async throws {
        try await local.write([.plan]) { try await base.insert(rows) }
    }
    func swapOrder(_ first: String, _ second: String) async throws {
        try await local.write([.plan]) { try await base.swapOrder(first, second) }
    }
    func rename(_ plannedWorkoutId: String, to name: String?) async throws {
        try await local.write([.plan]) { try await base.rename(plannedWorkoutId, to: name) }
    }
    func createDay(ownerId: String, operationId: String, programId: String?, label: String?, scheduledDate: String?,
                   isTemplate: Bool, prescriptions: [PrescriptionInsert]) async throws -> CreatedDay {
        try await local.write([.plan]) {
            try await base.createDay(ownerId: ownerId, operationId: operationId, programId: programId, label: label,
                                     scheduledDate: scheduledDate, isTemplate: isTemplate, prescriptions: prescriptions)
        }
    }
    func deleteTemplate(_ id: String) async throws {
        try await local.write([.plan]) { try await base.deleteTemplate(id) }
    }
}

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

    /// The id of a copy's nth row. The same at every try: a resend that differs
    /// in anything is refused as another change (`mutation_id_reused`).
    static func rowId(_ operation: String, _ n: Int) -> String {
        var b = Array(SHA256.hash(data: Data("\(operation):\(n)".utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x80
        b[8] = (b[8] & 0x3F) | 0x80
        let id = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        return id.uuidString.lowercased()
    }

    static func done(owner: String, intent: String) {
        UserDefaults.standard.removeObject(forKey: "plan-op:\(owner):\(intent)")
    }
}
