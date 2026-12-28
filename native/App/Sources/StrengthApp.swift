import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI
import UserNotifications

@main
struct StrengthApp: App {
    @State private var model = AppModel()
    @State private var rest = RestController()
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    private let notificationDelegate = ForegroundNotifications()

    init() {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        GarminSync.registerBackgroundTasks()
        SystemParts.dress()
        #if DEBUG
        // A test of the race card starts without the comparison an earlier run chose.
        if ProcessInfo.processInfo.arguments.contains("-on-track-race") { UserDefaults.standard.removeObject(forKey: "on-track-beside") }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(rest)
                .tint(Theme.accent)
                // Whatever names no type of its own, a form's rows above all.
                .font(Words.body)
                #if DEBUG
                // The walkthrough asks for its theme: CI's simulator ignores the appearance setting.
                .preferredColorScheme(AppModel.fixtureScheme)
                #endif
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.becameActive() }
                    if phase == .background {
                        model.left()
                        model.garmin.schedule()
                    }
                }
                // A run or ski day, or a coach's workout files (ST-53), shared from Files or Mail.
                // Or a tap on one of the app's own widgets.
                .onOpenURL { url in
                    if let place = GlancePlace(url) { Asks.shared.place = place } else { model.activityFiles.opened(url) }
                }
                .onReceive(NotificationCenter.default.publisher(for: PushDelegate.tokenArrived)) { note in
                    if let token = note.object as? Data { model.receivedPushToken(token) }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    model.becameActive()
                }
                // A tapped load field selects its whole number, so typing
                // replaces it (62.5) instead of landing mid-value (62.560).
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                    guard let field = note.object as? UITextField, field.keyboardType == .decimalPad else { return }
                    DispatchQueue.main.async { field.selectAll(nil) }
                }
        }
    }
}

/// iOS hands the push token to the app delegate and nowhere else (ST-162).
final class PushDelegate: NSObject, UIApplicationDelegate {
    static let tokenArrived = Notification.Name("push-token-arrived")

    /// Which of Apple's push servers this build's tokens belong to.
    static let environment: PushDevice.Environment = {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        return PushDevice.Environment(profile: profile.flatMap { try? Data(contentsOf: $0) })
        #endif
    }()

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NotificationCenter.default.post(name: Self.tokenArrived, object: deviceToken)
    }

    /// Upright, but for an open map.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MapRotation.shared.mask
    }

    // A failure (offline, or a build without the push entitlement) has nothing
    // to do: the next launch asks again, and the rest alert is local.
}

/// The end-of-rest notification also shows while the app is open (once), and
/// an alert that asks how something feels opens the check-in when tapped.
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let content = notification.request.content
        let pushed = notification.request.trigger is UNPushNotificationTrigger
        let quiet = pushed && !PushAlert.showsWhileOpen(kind: content.userInfo["kind"] as? String)
        completionHandler(quiet ? [] : [.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request, kind = request.content.userInfo["kind"] as? String
        // Swiped away is not opened, and only the server's alerts have these kinds.
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, request.trigger is UNPushNotificationTrigger,
           PushAlert.opensCheckIn(kind: kind) {
            let isMorning = PushAlert.asksOfTheMorning(kind: kind)
            Task { @MainActor in
                Asks.shared.isMorningPain = isMorning
                Asks.shared.place = .checkIn
            }
        }
        completionHandler()
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(RestController.self) private var rest

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .signedOut:
                LoginView()
            case .misconfigured(let message):
                Text(message).font(Typeface.sans(16)).padding(Theme.gutter).foregroundStyle(Theme.text)
            case .signedIn:
                // One account's tabs, and what they hold, are never another's.
                MainShell().id(model.account?.ownerId)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .staysUpright()
        .background(Theme.paper.ignoresSafeArea())
        // Opened from outside the app, both can come over an open map.
        .onChange(of: model.presentedSession != nil || Asks.shared.place == .checkIn, initial: true) { _, isOver in MapRotation.shared.block(isOver) }
        .onAppear { model.settings[SettingKeys.appearance].apply() }
        .onChange(of: model.settings[SettingKeys.appearance]) { _, a in a.apply() }
        // A rest belongs to the account that was lifting: its alert goes with it.
        .onChange(of: model.phase) { _, phase in if phase == .signedOut {
            rest.stop()
            rest.endHold()
        } }
        .fullScreenCover(item: $model.presentedSession) { s in
            if let account = model.account {
                SessionView(model: SessionModel(session: s, account: account, rest: rest,
                                                deviceUnit: model.settings.unit, isOnline: { model.isOnline }))
                    .modifier(AskedCheckIn())
            }
        }
    }
}

enum MainTab: String, CaseIterable { case train, program, record, trends }

private struct TabIsShownKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False inside a tab that is kept but not on screen. A tab is built once,
    /// so what must be fresh when it is shown again reads this.
    var tabIsShown: Bool {
        get { self[TabIsShownKey.self] }
        set { self[TabIsShownKey.self] = newValue }
    }
}

/// The PWA's shell: a header with the wordmark and the sync mark, the screen,
/// and a bottom bar of mono tabs (TRAIN · PROGRAM · RECORD · TRENDS) with a dot over the current.
/// A tab is built when first opened and kept from then on: its scroll, its
/// search and its open page are there on the way back. Tapping the current tab
/// builds it anew, at its first page.
struct MainShell: View {
    @Environment(AppModel.self) private var model
    @State private var tab: MainTab = .train
    @State private var showSettings = false
    /// Bumped when an import from shared files changed the running plan.
    @State private var planChanges = 0
    @State private var visited: Set<MainTab> = [.train]
    /// Bumped to send a tab back to its first page.
    @State private var roots: [MainTab: Int] = [:]

    var body: some View {
        VStack(spacing: 0) {
            AppHeader(screen: tab.rawValue.capitalized, showSettings: $showSettings)
            // Laid over, so a page that is too wide widens itself at most, never the bars and the other tabs.
            Color.clear.overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(MainTab.allCases, id: \.self) { t in
                        if t == tab || visited.contains(t) { kept(t) }
                    }
                }
            }
            FilmChip()
            BottomTabs(tab: tab, choose: choose)
        }
        .onChange(of: tab) { _, t in visited.insert(t) }
        // A film goes on whatever screen is open, but never while lifting.
        .task(id: model.account?.ownerId) { FilmExporter.shared.attach(model) }
        .onChange(of: model.activeSession != nil) { _, isLifting in FilmExporter.shared.lifting(isLifting) }
        .background(Theme.paper.ignoresSafeArea())
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
        .modifier(PlanFilesHandoff {
            tab = .program
            planChanges += 1
        })
        .modifier(ActivityFilesHandoff { tab = .record })
        .modifier(AskedCheckIn(isOnTop: model.presentedSession == nil && !showSettings))
        .onChange(of: Asks.shared.place, initial: true) { _, place in if let place { go(place) } }
        .onChange(of: RaceNews.count) { model.glance.shelf.soon(model) }
        .onChange(of: Asks.shared.start, initial: true) { _, asked in if asked != nil { go(.today) } }
    }

    /// Asked for from outside the app. A workout on screen stays on screen.
    private func go(_ place: GlancePlace) {
        // Said by the sheet itself, over whatever is open (AskedCheckIn).
        if place == .checkIn {
            showSettings = false
            return
        }
        guard model.presentedSession == nil else {
            Asks.shared.place = nil
            return
        }
        showSettings = false
        switch place { // These tabs take the place themselves.
        case .program: tab = .program
        case .runs, .skiSeason, .activity: tab = .record
        case .race, .races, .body: tab = .trends
        case .today, .session, .checkIn: goToday(place)
        }
    }

    private func goToday(_ place: GlancePlace) {
        tab = .train
        Asks.shared.place = nil
        if place == .session { model.presentedSession = model.activeSession }
    }

    private func choose(_ t: MainTab) {
        if t == tab { roots[t, default: 0] += 1 } else { tab = t }
    }

    /// One tab, out of sight, out of reach and out of VoiceOver's way unless it is the current one.
    private func kept(_ t: MainTab) -> some View {
        let isShown = t == tab
        return screen(t)
            // Kilometres and miles are in the words a page has made: another choice makes every page again.
            .id("\(roots[t, default: 0]) \(model.settings.distance.rawValue)")
            .environment(\.tabIsShown, isShown)
            .trackWeeks(from: model.settings)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .zIndex(isShown ? 1 : 0)
    }

    @ViewBuilder private func screen(_ t: MainTab) -> some View {
        switch t {
        case .train: TodayView()
        case .program: ProgramView().id(planChanges)
        case .record: RecordTab()
        case .trends: TrendsTab()
        }
    }
}

/// As in the system's own bars, the words here stop growing: wider than the
/// screen they would push every page off its side (`Typeface.bar`).
struct AppHeader: View {
    /// The tab under it, for a report.
    let screen: String
    @Binding var showSettings: Bool
    @State private var showCoach = false

    var body: some View {
        HStack(spacing: Tokens.s4) {
            Text("SET").font(Typeface.bar(16, .bold)).tracking(16 * Tokens.track2).foregroundStyle(Theme.text)
            Spacer()
            SyncChip()
            BugBarButton(screen: screen).inBar
            Button { showCoach = true } label: {
                Label("Coach", systemImage: "bubble.left").labelStyle(.titleAndIcon)
                    .font(Typeface.bar(14, .bold)).textCase(.uppercase).foregroundStyle(Theme.textDim)
                    .frame(minHeight: Theme.minTarget)
            }
            .accessibilityIdentifier("open-coach")
            .sheet(isPresented: $showCoach) { CoachView() }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.system(size: 20)).foregroundStyle(Theme.textDim)
                    .frame(width: Theme.minTarget, height: Theme.minTarget)
            }
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, Theme.gutter)
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

struct BottomTabs: View {
    let tab: MainTab
    let choose: (MainTab) -> Void

    var body: some View {
        HStack {
            ForEach(MainTab.allCases, id: \.self) { t in
                Button { choose(t) } label: {
                    VStack(spacing: 4) {
                        Circle().fill(tab == t ? Theme.accent : .clear).frame(width: 5, height: 5)
                        Text(t.rawValue.uppercased())
                            .font(Typeface.bar(15, .bold)).tracking(15 * Tokens.track2)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(tab == t ? Theme.text : Theme.textDim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab-\(t.rawValue)")
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .background(Theme.paper)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

/// The header's sync mark: a neutral mark until a flush has actually asked
/// the server something; never a tick on a guess. Held needs pending > 0.
struct SyncChip: View {
    @Environment(AppModel.self) private var model
    @State private var showQueue = false

    var body: some View {
        Button { showQueue = true } label: {
            Text(mark)
                .font(Typeface.bar(model.counts.pending > 0 ? 13 : 17, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(model.counts.dead > 0 ? Theme.danger : isWaiting ? Theme.text : Theme.textDim)
                .frame(width: 30, height: 30)
                // Ringed only while something waits or is wrong.
                .overlay(Circle().stroke(model.counts.dead > 0 ? Theme.danger : isWaiting ? Theme.controlOutline : .clear, lineWidth: 1.5))
                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("sync-chip")
        .accessibilityLabel(label)
        .sheet(isPresented: $showQueue) { QueueView() }
    }

    var isWaiting: Bool { model.counts.pending + model.counts.dead + model.counts.held > 0 }
    var held: Bool { model.uploadStatus.state == .held && model.counts.pending > 0 }

    var mark: String {
        if model.counts.dead > 0 { return "!" }
        if model.counts.pending > 0 { return held ? "‖" : "\(model.counts.pending)" }
        // Waiting on an app update or the server (unsupported): never a tick.
        if model.counts.held > 0 { return "‖" }
        return model.uploadStatus.known ? "✓" : "·"
    }

    var label: String {
        if model.counts.dead > 0 { return "\(model.counts.dead) need review" }
        if held { return "\(model.counts.pending) held" }
        if model.counts.pending > 0 { return "\(model.counts.pending) on this phone" }
        if model.counts.held > 0 { return "\(model.counts.held) waiting on an update or the server" }
        return model.uploadStatus.known ? "All saved" : "Not checked yet"
    }
}
