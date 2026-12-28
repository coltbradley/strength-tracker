// The Mac app: for looking back in depth, ahead over weeks, and at routes on a
// big screen. A native macOS SwiftUI target (no Catalyst) over the shared
// StrengthUI package. Sets are logged on the iPhone, never here.
//
// It shows the signed-in account's record (`MacAccount`), and the sign-in
// screen when there is none. Sample data needs a debug build launched with
// -sample-data.

import StrengthCore
import StrengthPresentation
import StrengthStyle
import SwiftUI

@main
struct StrengthMacApp: App {
    @NSApplicationDelegateAdaptor(QuitGuard.self) private var quitGuard
    @State private var account: MacAccount
    @AppStorage(PlanBoard.weekStartKey) private var weekStartsOn = PlanBoard.monday

    init() {
        // Before the first window draws.
        DistanceUnit.current = MacDistance.stored
        // Crash and error reporting (ST-159): Sentry when the build carries a
        // DSN, nothing otherwise. Refused reads report through it.
        let reporter = CrashReporting.start(dsn: Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)
        _account = State(initialValue: MacAccount(reporter: reporter))
    }

    var body: some Scene {
        WindowGroup("Strength") {
            MacWindow(account: account)
                .frame(minWidth: 980, minHeight: 620)
                .background(Theme.paper.ignoresSafeArea())
                .font(Words.body)
                .tint(Theme.accent)
                .environment(\.trackWeekStart, weekStartsOn)
        }
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            DeskCommands()
        }
        Settings {
            VStack(alignment: .leading, spacing: 0) {
                MacSettingsView()
                MacAccountSettings(account: account)
            }
            .font(Words.body)
            .tint(Theme.accent)
        }
    }
}

extension Notification.Name {
    static let strengthRefresh = Notification.Name("productions.graphite.strength.refresh")
}

/// The menu bar. Everything here acts on the window in front.
struct DeskCommands: Commands {
    @FocusedValue(\.desk) private var desk

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button("Refresh") { NotificationCenter.default.post(name: .strengthRefresh, object: nil) }
                .keyboardShortcut("r")
                .disabled(desk == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Record") { desk?.find() }
                .keyboardShortcut("f")
                .disabled(desk == nil)
        }
        CommandMenu("Go") {
            ForEach(DeskPane.allCases) { pane in
                Button(pane.title) { desk?.show(pane) }
                    .keyboardShortcut(KeyEquivalent(Character("\(pane.number)")))
            }
            .disabled(desk == nil)
            Divider()
            Button("Back") { desk?.goBack() }
                .keyboardShortcut("[")
                .disabled(desk?.canGoBack != true)
            Button("Forward") { desk?.goForward() }
                .keyboardShortcut("]")
                .disabled(desk?.places.canGoForward != true)
        }
    }
}

/// Kilometres or miles, kept on this Mac beside the unit for loads.
enum MacDistance {
    static let key = "distanceUnit"
    static var stored: DistanceUnit { UserDefaults.standard.string(forKey: key).flatMap(DistanceUnit.init) ?? .km }
}

struct MacSettingsView: View {
    @AppStorage(MacDistance.key) private var distance = DistanceUnit.km
    @AppStorage("loadUnit") private var unitRaw = LoadUnit.kg.rawValue
    /// The planning board's weeks; every count by week elsewhere is from Monday, as the server keeps it.
    @AppStorage(PlanBoard.weekStartKey) private var weekStartsOn = PlanBoard.monday

    var body: some View {
        Form {
            Picker("Show loads in", selection: $unitRaw) {
                ForEach(LoadUnit.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
            }
            Picker("Show distances in", selection: Binding(get: { distance }, set: { unit in
                // First: storing it makes the windows draw again.
                DistanceUnit.current = unit
                distance = unit
            })) {
                ForEach(DistanceUnit.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .accessibilityIdentifier("settings-distance")
            Picker("Program weeks start on", selection: $weekStartsOn) {
                ForEach(PlanBoard.weekStarts, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0) }
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
