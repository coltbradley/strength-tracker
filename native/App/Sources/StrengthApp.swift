import StrengthStore
import StrengthSync
import SwiftUI
import UserNotifications

@main
struct StrengthApp: App {
    @State private var model = AppModel()
    @State private var rest = RestController()
    @Environment(\.scenePhase) private var scenePhase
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
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.becameActive() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    model.becameActive()
                }
        }
    }
}

/// The end-of-rest notification also shows while the app is open (once).
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.paper)
            case .signedOut:
                LoginView()
            case .misconfigured(let message):
                Text(message).padding().foregroundStyle(Theme.text)
            case .signedIn:
                MainTabs()
            }
        }
        .background(Theme.paper.ignoresSafeArea())
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("Today", systemImage: "figure.strengthtraining.traditional") {
                NavigationStack { TodayView() }
            }
            Tab("History", systemImage: "clock.arrow.circlepath") {
                NavigationStack { HistoryView() }
            }
            Tab("Settings", systemImage: "gearshape") {
                NavigationStack { SettingsView() }
            }
        }
    }
}

/// The header chip: a neutral mark until a flush has actually asked the
/// server something; never a tick on a guess.
struct SyncChip: View {
    @Environment(AppModel.self) private var model
    @State private var showQueue = false

    var body: some View {
        Button { showQueue = true } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(text).font(.footnote.weight(.medium))
            }
            .foregroundStyle(model.counts.dead > 0 ? Theme.danger : Theme.text)
            .frame(minHeight: Theme.minTarget)
        }
        .accessibilityIdentifier("sync-chip")
        .sheet(isPresented: $showQueue) { QueueView() }
    }

    var held: Bool { model.uploadStatus.state == .held }

    var icon: String {
        if model.counts.dead > 0 { return "exclamationmark.triangle" }
        if held && model.counts.pending > 0 { return "pause.circle" }
        if model.counts.pending > 0 { return model.uploadStatus.state == .sending ? "arrow.up.circle" : "iphone" }
        return model.uploadStatus.known ? "checkmark.circle" : "circle.dashed"
    }

    var text: String {
        if model.counts.dead > 0 { return "\(model.counts.dead) need review" }
        if held && model.counts.pending > 0 { return "\(model.counts.pending) held" }
        if model.counts.pending > 0 {
            return model.uploadStatus.state == .sending ? "Sending \(model.counts.pending)" : "\(model.counts.pending) on this phone"
        }
        return model.uploadStatus.known ? "All saved" : "Not checked yet"
    }
}
