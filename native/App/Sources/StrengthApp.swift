import CoreBridge
import StrengthReads
import StrengthStore
import StrengthSync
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
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(rest)
                .tint(Theme.accent)
                #if DEBUG
                // The walkthrough asks for its theme: CI's simulator ignores the appearance setting.
                .preferredColorScheme(AppModel.fixtureScheme)
                #endif
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.becameActive() }
                }
                // A coach's workout files, shared from Files or Mail (ST-53).
                .onOpenURL { model.openPlanFile($0) }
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
    // A failure (offline, or a build without the push entitlement) has nothing
    // to do: the next launch asks again, and the rest alert is local.
}

/// The end-of-rest notification also shows while the app is open (once).
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let content = notification.request.content
        let pushed = notification.request.trigger is UNPushNotificationTrigger
        let quiet = pushed && !PushAlert.showsWhileOpen(kind: content.userInfo["kind"] as? String)
        completionHandler(quiet ? [] : [.banner, .sound])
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
                MainShell()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper.ignoresSafeArea())
        .onAppear { model.settings[SettingKeys.appearance].apply() }
        .onChange(of: model.settings[SettingKeys.appearance]) { _, a in a.apply() }
        .fullScreenCover(item: $model.presentedSession) { s in
            if let account = model.account {
                SessionView(model: SessionModel(session: s, account: account, rest: rest,
                                                deviceUnit: model.settings.unit))
            }
        }
    }
}

enum MainTab: String, CaseIterable { case train, program, record }

/// The PWA's shell: a header with the wordmark and the sync mark, the screen,
/// and a bottom bar of mono tabs (TRAIN · RECORD) with a dot over the current.
struct MainShell: View {
    @State private var tab: MainTab = .train
    @State private var showSettings = false
    /// Bumped when an import from shared files changed the running plan.
    @State private var planChanges = 0

    var body: some View {
        VStack(spacing: 0) {
            AppHeader(showSettings: $showSettings)
            Group {
                switch tab {
                case .train: TodayView()
                case .program: ProgramView().id(planChanges)
                case .record: RecordTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomTabs(tab: $tab)
        }
        .background(Theme.paper.ignoresSafeArea())
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
        .modifier(PlanFilesHandoff {
            tab = .program
            planChanges += 1
        })
    }
}

struct AppHeader: View {
    @Binding var showSettings: Bool
    @State private var showCoach = false

    var body: some View {
        HStack(spacing: Tokens.s6) {
            Text("SET").font(Typeface.mono(16, .bold)).tracking(16 * Tokens.track2).foregroundStyle(Theme.text)
            Spacer()
            SyncChip()
            Button { showCoach = true } label: {
                Label("Coach", systemImage: "bubble.left").labelStyle(.titleAndIcon)
                    .font(Typeface.mono(14, .bold)).textCase(.uppercase).foregroundStyle(Theme.textDim)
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
        .frame(minHeight: 64)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

struct BottomTabs: View {
    @Binding var tab: MainTab

    var body: some View {
        HStack {
            ForEach(MainTab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    VStack(spacing: 4) {
                        Circle().fill(tab == t ? Theme.accent : .clear).frame(width: 5, height: 5)
                        Text(t.rawValue.uppercased())
                            .font(Typeface.mono(15, .bold)).tracking(15 * Tokens.track2)
                            .foregroundStyle(tab == t ? Theme.text : Theme.textDim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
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
                .font(Typeface.mono(model.counts.pending > 0 ? 14 : 18, .bold))
                .foregroundStyle(model.counts.dead > 0 ? Theme.danger : Theme.text)
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(model.counts.dead > 0 ? Theme.danger : Theme.rule, lineWidth: 1.5))
        }
        .accessibilityIdentifier("sync-chip")
        .accessibilityLabel(label)
        .sheet(isPresented: $showQueue) { QueueView() }
    }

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
