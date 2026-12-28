// One exercise's own settings (ST-153): the PWA's PlateSheet and the
// per-exercise rows of SettingsSheet. Base weight (a bar, or a plate-loaded
// machine's sled), plates or pin stack, one or two implements, rest and the
// load step. Synced to the account through `set_exercise_pref`; presentation
// only: none of it changes a logged load, which stays the total system load.

import CoreBridge
import StrengthStore
import SwiftUI

struct ExercisePrefsSheet: View {
    @Bindable var model: SessionModel
    @Environment(AppModel.self) private var app
    let entry: Entry
    @Environment(\.dismiss) private var dismiss
    @State private var baseText = ""

    var p: LoadPresentation { model.presentation(entry) }
    var pref: ExercisePref { model.pref(entry) }
    var unit: LoadUnit { model.unit }

    /// kg -> the number a lifter types in `unit` (45 lb, never 44.99).
    func shown(_ kg: Double) -> Double { Plates.plateDisplayValue(kg, unit) }
    func kg(_ shown: Double) -> Double { unit == .kg ? shown : shown * kgPerLb }

    var body: some View {
        NavigationStack {
            FormPage {
                if p.style != nil { baseSection }
                if p.style != nil && (p.canSwitchStyle || pref.loadStyle != nil) {
                    Section {
                        Picker("Loaded with", selection: Binding(
                            get: { p.style ?? .plates },
                            set: { model.setLoadStyle(entry, $0) })) {
                            Text("Plates").tag(LoadStyleMode.plates)
                            Text("Pin stack").tag(LoadStyleMode.stack)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("pref-style")
                    } header: { FormHead("Plates or stack") } footer: { FormFoot {
                        Text("A pin stack shows the number on the pin; plates show what to load per side.")
                    } }
                }
                if p.canToggleEntry {
                    Section {
                        Picker("Implements", selection: Binding(
                            get: { p.mode },
                            set: { model.setLoadEntry(entry, $0) })) {
                            Text("Two · type one").tag(LoadEntryMode.perSide)
                            Text("One · the total").tag(LoadEntryMode.total)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("pref-entry")
                    } header: { FormHead("One or two \(p.bellWord ?? "implement")s") } footer: { FormFoot {
                        Text("With two, you type the weight of one and the log stores both.")
                    } }
                }
                restSection
                stepSection
                if !pref.isEmpty {
                    Section {
                        Button("Reset \(entry.name)", role: .destructive) { model.clearPrefs(entry) }
                            .accessibilityIdentifier("pref-reset")
                    } footer: { FormFoot {
                        Text("Goes back to the gym settings and the guess from the equipment.")
                    } }
                }
                Section {
                    EmptyView()
                } footer: { FormFoot {
                    Text("Saved to your account, so your other devices use it too. It changes how a load is typed and drawn, never the weight logged.")
                } }
            }
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { baseText = p.baseKnown ? jsNumberText(shown(p.baseKg)) : "" }
        }
        .presentationDetents([.medium, .large])
    }

    var baseSection: some View {
        let name = p.baseName == .bar ? "Bar" : "Sled"
        return Section {
            if p.baseName == .bar {
                Picker("Bar", selection: Binding(
                    get: { p.baseKg },
                    set: { model.setBaseKg(entry, $0); baseText = jsNumberText(shown($0)) })) {
                    ForEach(app.settings.bars(unit), id: \.self) { b in
                        Text("\(Format.formatPlate(b, unit)) \(unit.rawValue)").tag(b)
                    }
                    if pref.barKg != nil, !app.settings.bars(unit).contains(where: { abs($0 - p.baseKg) < 1e-6 }) {
                        Text("\(Format.formatPlate(p.baseKg, unit)) \(unit.rawValue)").tag(p.baseKg)
                    }
                }
                .accessibilityIdentifier("pref-bar")
            }
            HStack {
                Text("\(name) weight")
                Spacer()
                TextField("Not set", text: $baseText)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                    .accessibilityIdentifier("pref-base")
                    .onSubmit(saveBase)
                Text(unit.rawValue).foregroundStyle(Theme.textDim)
            }
            Button("Save \(name.lowercased()) weight", action: saveBase)
                .disabled(Double(baseText.replacingOccurrences(of: ",", with: ".")) == nil)
            if pref.barKg != nil {
                Button(p.baseName == .bar ? "Use the gym's bar" : "Clear sled weight") {
                    model.setBaseKg(entry, nil)
                    baseText = model.presentation(entry).baseKnown ? jsNumberText(shown(model.presentation(entry).baseKg)) : ""
                }
            }
        } header: { FormHead(p.baseName == .bar ? "Bar" : "Sled") } footer: { FormFoot {
            Text(p.baseName == .bar
                 ? "The plate calculator loads onto this bar."
                 : "What the empty sled or carriage weighs, so the plates per side add up. 0 if the number you load is plates only.")
        } }
    }

    func saveBase() {
        guard let v = Double(baseText.replacingOccurrences(of: ",", with: ".")), v.isFinite, v >= 0 else { return }
        model.setBaseKg(entry, kg(v))
    }

    var restSection: some View {
        Section {
            Toggle("Own rest for this exercise", isOn: Binding(
                get: { pref.restSeconds != nil },
                set: { model.setRest(entry, $0 ? max(15, model.settings[SettingKeys.defaultRest]) : nil) }))
            if let r = pref.restSeconds {
                Stepper("Rest \(r / 60):\(String(format: "%02d", r % 60))",
                        value: Binding(get: { r }, set: { model.setRest(entry, $0) }), in: 15...600, step: 15)
                    .accessibilityIdentifier("pref-rest")
            }
        } header: { FormHead("Rest") } footer: { FormFoot {
            Text("A rest the coach wrote into the plan still comes first.")
        } }
    }

    var stepSection: some View {
        let grid: Double = unit == .kg ? 0.25 : 0.5
        return Section {
            Toggle("Own load step", isOn: Binding(
                get: { pref.loadStepKg != nil },
                set: { model.setStep(entry, $0 ? p.stepKg : nil) }))
            if pref.loadStepKg != nil {
                let v = shown(p.stepKg)
                Stepper("± \(jsNumberText(v)) \(unit.rawValue)", value: Binding(
                    get: { v },
                    set: { model.setStep(entry, kg(max(grid, ($0 / grid).rounded() * grid))) }),
                        in: grid...50, step: grid)
                    .accessibilityIdentifier("pref-step")
            }
        } header: { FormHead("Load step") } footer: { FormFoot {
            Text("What the ± buttons add, and the grid a planned load is staged on.")
        } }
    }
}
