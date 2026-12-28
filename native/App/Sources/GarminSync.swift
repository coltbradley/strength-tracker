// This phone's own Garmin sync: when the app lets it run, the background tasks,
// and its screen. What a run does, what it waits for and what it says are
// StrengthUI's GarminPull, where they are tested.
//
// It never delays anything: runs are off the main actor, none starts while a
// lifting session is running, and one that is going is cancelled when one starts.

import BackgroundTasks
import ErrorReports
import GarminPull
import StrengthSync
import Supabase
import SwiftUI

@MainActor @Observable
final class GarminSync {
    private(set) var status = GarminStatus()
    @ObservationIgnored private let account: GarminAccount?
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var run: Task<Void, Never>?
    /// Background tasks reach the app's one instance through this.
    private static weak var current: GarminSync?

    /// Fixture modes and an unconfigured build: nothing to sync with.
    init() {
        account = nil
        #if DEBUG
        if AppModel.isFixture, UserDefaults.standard.bool(forKey: "garmin-connected") {  // `-garmin-connected YES`
            status = GarminStatus(connected: true, lastSync: Date(), cameIn: "2 new activities, 1 weigh-in")
        }
        #endif
    }

    init(model: AppModel, config: SupabaseConfig, auth: AuthClient) {
        self.model = model
        account = GarminAccount.onThisPhone(project: config.url, anonKey: config.anonKey,
                                            accessToken: { try await RunReads.token(for: $0, auth) })
        Self.current = self
    }

    var summary: String { status.connected ? (status.problem == nil ? "On" : "Needs a look") : "Off" }

    /// The signed-in account this phone may sync for now, if any.
    private var owner: String? {
        guard let model, let owner = model.account?.ownerId, model.activeSession == nil,
              AppModel.liveUserId(model.client) == owner else { return nil }
        return owner
    }

    // MARK: When

    /// The app opened, came back, or a session ended.
    func opened() {
        guard let account, let signedIn = model?.account?.ownerId else { return }
        Task {
            // Someone else's key, left by an account that is gone, goes first.
            do { try await account.keepOnly(owner: signedIn) } catch { report("garmin_other_account") }
            status = await account.status()
            // Launched by iOS for a background task: that task does the syncing,
            // inside the time it was given.
            if UIApplication.shared.applicationState != .background { await sync(.opened) }
        }
    }

    func syncNow() async { await sync(.asked) }

    /// One run, with what is left of the app's time when it goes to the
    /// background; losing that cancels it, and the next one goes on from there.
    private func sync(_ reason: GarminAccount.Reason) async {
        guard let account, let owner, run == nil else { return }
        guard await account.status().connected else { return }
        guard run == nil, self.owner == owner else { return }
        status.syncing = true
        let task = Task { [weak self] in
            let after = await account.sync(reason, owner: owner)
            let isNews = self?.status.lastSync != after.lastSync
            self?.status = after
            if isNews, let model = self?.model { await model.glance.shelf.synced(model) }
        }
        run = task
        let time = UIApplication.shared.beginBackgroundTask(withName: "garmin") { task.cancel() }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        run = nil
        if time != .invalid { UIApplication.shared.endBackgroundTask(time) }
    }

    func stop() { run?.cancel() }

    // MARK: Setting up and stopping

    /// nil when it worked, or the sentence to show.
    func connect(_ pasted: String) async -> String? {
        guard let account, let owner else {
            #if DEBUG
            if AppModel.isFixture { return "This is the demo: nothing is sent." }
            #endif
            return "Finish your session first, then set this up."
        }
        do {
            try await account.connect(pasted: pasted, owner: owner)
        } catch { return error.localizedDescription }
        status = await account.status()
        Task { await sync(.asked) }
        return nil
    }

    func disconnect() async -> String? {
        guard let account else { return nil }
        stop()
        do { try await account.disconnect() } catch { return error.localizedDescription }
        status = await account.status()
        return nil
    }

    /// Sign-out: the key is off this phone when this returns.
    func end() async {
        guard let account else { return }
        stop()
        do { try await account.end() } catch { report("garmin_key_removal") }
        status = await account.status()
    }

    private func report(_ name: String) {
        model?.reporter.report(ErrorEvents.failedRead(read: name, status: nil, code: nil))
    }

    // MARK: In the background

    private static let refreshId = "productions.graphite.strength.garmin.refresh"
    private static let catchUpId = "productions.graphite.strength.garmin.catchup"

    /// Before the app finishes launching, as iOS requires.
    static func registerBackgroundTasks() {
        for (id, reason) in [(refreshId, GarminAccount.Reason.refresh), (catchUpId, .catchUp)] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
                MainActor.assumeIsolated {
                    let work = Task { @MainActor in
                        await current?.background(reason)
                        task.setTaskCompleted(success: !Task.isCancelled)
                    }
                    task.expirationHandler = { work.cancel() }
                }
            }
        }
    }

    private func background(_ reason: GarminAccount.Reason) async {
        // iOS may have launched the app for this: the account opens first.
        for _ in 0..<25 where model?.phase == .loading { try? await Task.sleep(for: .milliseconds(200)) }
        await sync(reason)
        if let account { status = await account.status() }
        schedule()
    }

    /// Ask iOS for the next chance. It decides whether and when.
    func schedule() {
        guard account != nil else { return }
        guard status.connected else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshId)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.catchUpId)
            return
        }
        let refresh = BGAppRefreshTaskRequest(identifier: Self.refreshId)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        // Refused where background refresh is off, and in the simulator:
        // opening the app still syncs, and Settings says so.
        try? BGTaskScheduler.shared.submit(refresh)
        guard status.workLeft else { return }
        let catchUp = BGProcessingTaskRequest(identifier: Self.catchUpId)
        catchUp.requiresNetworkConnectivity = true
        catchUp.earliestBeginDate = Date(timeIntervalSinceNow: 900)
        try? BGTaskScheduler.shared.submit(catchUp)
    }
}

struct GarminSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var busy = false
    @State private var problem: String?
    @State private var confirmDisconnect = false

    var body: some View {
        let garmin = model.garmin, status = garmin.status
        FormPage {
            if let sentence = problem ?? status.problem {
                Section { Text(sentence).foregroundStyle(Theme.text).accessibilityIdentifier("garmin-problem") }
            }
            if status.connected {
                Section {
                    LabeledContent("Last sync") {
                        if let last = status.lastSync {
                            Text(last, format: .relative(presentation: .named))
                        } else {
                            Text(status.syncing ? "Now" : "Not yet")
                        }
                    }
                    if let cameIn = status.cameIn { LabeledContent("Came in", value: cameIn) }
                    Button(status.syncing ? "Syncing…" : "Sync now") {
                        problem = nil
                        Task { await garmin.syncNow() }
                    }
                    .disabled(status.syncing || busy)
                    .accessibilityIdentifier("garmin-sync")
                } footer: { FormFoot {
                    Text("Opening the app always syncs, at most every 15 minutes and never during a lifting session. In between, iOS decides when, and may not for hours.\(status.workLeft ? " There is more to fetch; it carries on each time." : "")")
                } }
            }
            Section {
                PasteButton(payloadType: String.self) { pasted in
                    Task { @MainActor in await connect(pasted.first ?? "") }
                }
                .disabled(busy || status.syncing)
                .frame(minHeight: Theme.minTarget)
                .accessibilityIdentifier("garmin-paste")
                if busy { ProgressView("Asking Garmin…") }
            } header: { FormHead(status.connected ? "Use a new key" : "Set up") } footer: { FormFoot {
                Text("Copy your Garmin Personal API key, all \(GarminKey.usualLength) characters, then tap Paste. It is kept in this phone's Keychain, sent only to Garmin, and removed when you disconnect or sign out.\(status.connected ? "" : " This phone then takes over from a Mac that syncs Garmin for you.")")
            } }
            if status.connected {
                Section {
                    Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                        .disabled(busy)
                        .accessibilityIdentifier("garmin-disconnect")
                        .confirmationDialog("Disconnect Garmin?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) {
                                Task {
                                    busy = true
                                    problem = await garmin.disconnect()
                                    busy = false
                                }
                            }
                        } message: { Text("The key is removed from this phone and nothing more comes in. Your activities stay.") }
                }
            }
        }
        .navigationTitle("Garmin")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func connect(_ pasted: String) async {
        guard !busy else { return }
        busy = true
        problem = await model.garmin.connect(pasted)
        busy = false
    }
}
