// Settings (ST-157). What each one means, its default and its limits are the
// registry in StrengthCore's DeviceSettings, the port of the PWA's
// settings.ts. They stay on this phone; the two that belong to the account say
// so (training maxes, and an exercise's own settings). A session's own unit
// and order are the session's (SessionModel), never settings.

import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import SwiftUI
import UserNotifications

extension DeviceSettings {
    private static let storageKey = "strength-log.settings"

    static func load() -> DeviceSettings {
        let store = UserDefaults.standard
        if let data = store.data(forKey: storageKey) { return DeviceSettings(envelope: data) }
        // Builds 10 to 13 kept a flat record. It is left in place.
        if let data = store.data(forKey: "device_settings_v1") { return DeviceSettings(firstBuilds: data) }
        return DeviceSettings()
    }

    func save() {
        // Encoding a dictionary of JSON values cannot fail; a finite number is
        // the only kind the registry stores.
        if let data = try? envelope() { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }
}

extension Appearance {
    /// On the windows, so open sheets and full-screen covers follow at once.
    @MainActor func apply() {
        let style: UIUserInterfaceStyle = switch self {
        case .light: .light
        case .dark: .dark
        case .system: .unspecified
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
}

func clockText(_ seconds: Int) -> String { "\(seconds / 60):\(String(format: "%02d", seconds % 60))" }

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false
    @State private var confirmReset = false
    @State private var problem: String?
    @State private var storage = StorageModel()

    /// A picker or toggle over one key.
    func value<V>(_ key: SettingKey<V>) -> Binding<V> {
        Binding(get: { model.settings[key] }, set: { model.settings.set(key, $0) })
    }

    /// The offered starts, plus the lifter's own when it is another day.
    var weekStarts: [Int] {
        let own = model.settings[SettingKeys.weekStartsOn]
        return [1, 6, 0].contains(own) ? [1, 6, 0] : [1, 6, 0, own]
    }

    var body: some View {
        FormPage {
            Section {
                Picker("Unit", selection: Binding(get: { model.settings.unit }, set: { u in
                    do { try model.setUnit(u) } catch { problem = error.localizedDescription }
                })) {
                    ForEach(LoadUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings-unit")
                Picker("Distance", selection: value(SettingKeys.distance)) {
                    // Short, as kg and lb are: the words do not fit half a row in large type.
                    ForEach(DistanceUnit.allCases, id: \.self) { Text($0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings-distance")
                Picker("Appearance", selection: value(SettingKeys.appearance)) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .accessibilityIdentifier("settings-appearance")
                Picker("Week starts on", selection: value(SettingKeys.weekStartsOn)) {
                    ForEach(weekStarts, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0) }
                }
            } header: { FormHead("Units and look") } footer: { FormFoot {
                Text("The log keeps kilograms either way. The unit changes what you read and type; a session can still use its own. Miles also show speed in mph, pace per mile, and heights in feet. Track reps stay in metres.")
            } }
            Section {
                NavigationLink("Plates, bars and load steps") { GymSettingsView() }
                    .accessibilityIdentifier("settings-gym")
                NavigationLink("Training maxes") { TrainingMaxView() }
                    .accessibilityIdentifier("settings-training-maxes")
                NavigationLink("Exercise settings") { ExerciseOverridesView() }
                    .accessibilityIdentifier("settings-exercises")
            } header: { FormHead("Gym") } footer: { FormFoot { Text("A percentage in the plan is worked out from your training max.") } }
            Section {
                Stepper("Default rest \(clockText(model.settings[SettingKeys.defaultRest]))", value: value(SettingKeys.defaultRest),
                        in: 0...SettingKeys.maxRestSeconds, step: 15)
                    .accessibilityIdentifier("settings-rest")
                Toggle("Start rest after each set", isOn: value(SettingKeys.autoStartRest))
                    .accessibilityIdentifier("settings-auto-rest")
                Toggle("Sound when a rest or hold ends", isOn: value(SettingKeys.restSound))
                NotificationRow()
            } header: { FormHead("Rest") } footer: { FormFoot {
                Text("The default is for when neither the plan nor the exercise sets a rest. With automatic rest off, the time between sets is still recorded.")
            } }
            Section {
                // Bound to the unit it was typed in: a row that goes away on a
                // unit switch still saves its own half.
                let unit = model.settings.unit
                LoadSettingRow(label: "Load", unit: unit, kg: model.settings[SettingKeys.fallbackLoad][unit]) {
                    model.settings.change(SettingKeys.fallbackLoad, unit, $0)
                }
                .id(unit)
                .accessibilityIdentifier("settings-fallback-load")
                Stepper("\(model.settings[SettingKeys.fallbackReps]) reps", value: value(SettingKeys.fallbackReps), in: 1...100)
            } header: { FormHead("First time on an exercise") } footer: { FormFoot {
                Text("What a set opens with when there is no plan and no history.")
            } }
            CoachSettingsSection()
            Section {
                NavigationLink { GarminSettingsView() } label: {
                    LabeledContent("Garmin", value: model.garmin.summary)
                }
                .accessibilityIdentifier("settings-garmin")
            } header: { FormHead("Watch") } footer: { FormFoot {
                Text("Runs, rides, ski days, sleep and weigh-ins from your watch.")
            } }
            AppleHealthSection(isOn: Binding(
                get: { model.settings.appleHealthOn }, set: { model.settings.appleHealthOn = $0 }))
            Section(titled: "Account") {
                if let email = model.account?.email { LabeledContent("Signed in", value: email) }
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            }
            Section {
                Toggle("Send changes the current way", isOn: Binding(
                    get: { model.settings.mutationsOn }, set: { model.settings.mutationsOn = $0 }))
                    .accessibilityIdentifier("settings-mutations")
                Toggle("Keep my training on this phone (trial)", isOn: Binding(
                    get: { model.settings.localStoreOn }, set: { model.settings.localStoreOn = $0 }))
                    .accessibilityIdentifier("settings-local-store")
            } header: { FormHead("Sync") } footer: { FormFoot {
                Text("Leave the first on unless support asks you to turn it off. The trial downloads your training and plan, so Today, Program and Record open from this phone and work offline. Turning it off deletes that copy, never a set you logged.")
            } }
            StorageSettingsSection(storage: storage)
            Section {
                NavigationLink("Report a problem") { ReportProblemView(screen: "Settings") }
                    .accessibilityIdentifier("settings-report")
                LabeledContent("Version", value: Bundle.main.versionString)
                if let expiry = model.expiry { LabeledContent("TestFlight build", value: expiry.summary) }
                Button("Reset settings", role: .destructive) { confirmReset = true }
                    .accessibilityIdentifier("settings-reset")
                    .confirmationDialog("Reset settings to defaults?", isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("Reset settings", role: .destructive) { model.settings.resetAll() }
                    } message: {
                        Text("This phone's preferences only. Your workouts, training maxes and exercise settings stay.")
                    }
            } header: { FormHead("Help") }
        }
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.accessibilityIdentifier("settings-done")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .alert("Not every exercise's bar moved to the new unit", isPresented: Binding(
            get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
        } message: {
            let waiting = model.counts.pending + model.counts.dead + model.counts.held
            let garmin = model.garmin.status.connected ? " Garmin sync stops here and its key is removed from this phone." : ""
            let files = ActivityFileText.signOut(model.activityFiles.items)
            if waiting > 0 {
                Text("\(waiting) changes have not reached the server yet. They stay on this device and send when you sign back in as \(model.account?.email ?? "this account"). Export them first if you are handing this device on.\(files)\(garmin)")
            } else {
                Text((files.isEmpty ? "Everything on this phone has reached the server." : "Your workouts have reached the server.\(files)") + garmin)
            }
        }
    }
}

@MainActor func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// A load typed in `unit`, saved in kg when the field is left. A refused
/// number goes back to what was there.
struct LoadSettingRow: View {
    let label: String
    let unit: LoadUnit
    let kg: Double
    let save: (Double) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var shown: String { jsNumberText(toTypedDisplay(kg, unit)) }

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, text: $text)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                .focused($focused)
            Text(unit.rawValue).foregroundStyle(Theme.textDim)
        }
        .onAppear { text = shown }
        .onDisappear(perform: commit)
        .onChange(of: focused) { _, on in if !on { commit() } }
        .onChange(of: kg) { text = shown }
    }

    func commit() {
        guard text != shown else { return }
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite,
              save(Units.fromDisplay(v, unit)) else {
            text = shown
            return
        }
    }
}

/// Whether the end of a rest can reach a locked phone, and the way to fix it.
struct NotificationRow: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        Group {
            switch status {
            case .denied:
                Button("Rest alerts are off. Turn on in Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            case .notDetermined:
                Button("Allow rest alerts") {
                    Task {
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        await read()
                    }
                }
            case nil: LabeledContent("Rest alerts", value: "…")
            default: LabeledContent("Rest alerts", value: "On")
            }
        }
        .task(id: phase) { await read() }
    }

    func read() async { status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
}

/// Every exercise with its own bar, rest, step or way of loading. These belong
/// to the account, so clearing one clears it on the lifter's other devices.
struct ExerciseOverridesView: View {
    @Environment(AppModel.self) private var model
    @State private var prefs: [String: ExercisePref] = [:]
    @State private var names: [String: String] = [:]
    @State private var problem: String?

    var ids: [String] {
        prefs.keys.sorted { (names[$0] ?? "~\($0)").localizedCaseInsensitiveCompare(names[$1] ?? "~\($1)") == .orderedAscending }
    }

    var body: some View {
        FormPage {
            Section {
                ForEach(ids, id: \.self) { id in
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text(names[id] ?? "Exercise").foregroundStyle(Theme.text)
                        Text(Self.summary(prefs[id] ?? ExercisePref(), unit: model.settings.unit))
                            .font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                    }
                    .swipeActions { Button("Clear", role: .destructive) { clear(id) } }
                    .accessibilityAction(named: "Clear") { clear(id) }
                }
                if prefs.isEmpty { Text("None yet.").foregroundStyle(Theme.textDim) }
            } footer: { FormFoot {
                Text("Set these from an exercise's menu during a workout. Swipe to clear one. They are saved to your account and never change a logged load.")
            } }
            if let problem { Section { Text(problem).foregroundStyle(Theme.danger) } }
        }
        .navigationTitle("Exercise settings")
        .task(id: model.logRevision) {
            prefs = (model.account?.prefs.state().prefs ?? [:]).filter { !$0.value.isEmpty }
            let missing = prefs.keys.filter { names[$0] == nil }
            guard !missing.isEmpty else { return }
            for e in await model.account?.reads.exercises(ids: missing)?.value ?? [] { names[e.id] = e.name }
        }
    }

    func clear(_ id: String) {
        guard let account = model.account else { return }
        do {
            if try account.prefs.clear(id) { account.flushSoon() }
            prefs[id] = nil
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    static func summary(_ p: ExercisePref, unit: LoadUnit) -> String {
        var parts: [String] = []
        if let kg = p.barKg { parts.append(kg == 0 ? "no bar" : "\(Format.formatPlate(kg, unit)) \(unit.rawValue) base") }
        if let s = p.restSeconds { parts.append("rest \(clockText(s))") }
        if let kg = p.loadStepKg { parts.append("± \(Format.formatPlate(kg, unit)) \(unit.rawValue)") }
        if p.loadEntry == "per_side" { parts.append("typed per hand") }
        if p.loadEntry == "total" { parts.append("typed as the total") }
        if p.loadStyle == "plates" { parts.append("plates") }
        if p.loadStyle == "stack" { parts.append("pin stack") }
        return parts.joined(separator: " · ")
    }
}
