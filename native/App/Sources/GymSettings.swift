// This phone's gym (ST-153): plates on hand, bars and the load step, per
// display unit, as the PWA's SettingsSheet GYM group (settings.ts `plates`,
// `bars`, `bar`, `loadStepCoarse`). Device-local, never synced: only the
// per-exercise prefs sync. Presentation only: none of it reaches `load_kg`.

import CoreBridge
import SwiftUI

struct GymSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var unit: LoadUnit = .kg
    @State private var newPlate = ""
    @State private var newBar = ""

    /// The plates a gym usually has, offered as switches (plus any custom one).
    var standardPlates: [Double] {
        unit == .kg ? [25, 20, 15, 10, 5, 2.5, 2, 1.25, 1, 0.5] : [55, 45, 35, 25, 10, 5, 2.5, 1.25].map { $0 * kgPerLb }
    }

    func shown(_ kg: Double) -> String { "\(Format.formatPlate(kg, unit)) \(unit.rawValue)" }
    func kg(_ text: String) -> Double? {
        guard let v = Double(text.replacingOccurrences(of: ",", with: ".")), v.isFinite, v > 0 else { return nil }
        return Units.fromDisplay(v, unit)
    }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    var body: some View {
        let gym = GymInventory(model.settings, unit)
        let plateRows = (standardPlates + gym.platesKg.filter { p in !standardPlates.contains { near($0, p) } })
            .sorted(by: >)
        FormPage {
            Section {
                Picker("Unit", selection: $unit) {
                    Text("kg").tag(LoadUnit.kg)
                    Text("lb").tag(LoadUnit.lb)
                }
                .pickerStyle(.segmented)
            } footer: { FormFoot {
                Text("Each unit keeps its own plates and bars: a kg session draws kg plates.")
            } }
            Section {
                ForEach(plateRows, id: \.self) { p in
                    Toggle(shown(p), isOn: Binding(
                        get: { gym.platesKg.contains { near($0, p) } },
                        set: { on in
                            if on { model.settings.addPlate(unit, p) } else { model.settings.removePlate(unit, p) }
                        }))
                }
                HStack {
                    TextField("Add a plate", text: $newPlate).keyboardType(.decimalPad)
                    Button("Add") {
                        if let k = kg(newPlate) { model.settings.addPlate(unit, k) }
                        newPlate = ""
                    }
                    .disabled(kg(newPlate) == nil)
                }
            } header: { FormHead("Plates on hand") } footer: { FormFoot {
                Text("The plate calculator only uses these. With none, it says what it cannot build.")
            } }
            Section {
                ForEach(model.settings.bars(unit), id: \.self) { b in
                    Button {
                        model.settings.setBar(unit, b)
                    } label: {
                        HStack {
                            Text(shown(b)).foregroundStyle(Theme.text)
                            Spacer()
                            if near(b, gym.barKg) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                    }
                }
                .onDelete { idx in
                    let list = model.settings.bars(unit)
                    for i in idx { model.settings.removeBar(unit, list[i]) }
                }
                HStack {
                    TextField("Add a bar", text: $newBar).keyboardType(.decimalPad)
                    Button("Add") {
                        if let k = kg(newBar) { model.settings.addBar(unit, k) }
                        newBar = ""
                    }
                    .disabled(kg(newBar) == nil)
                }
            } header: { FormHead("Bars") } footer: { FormFoot {
                Text("A barbell exercise loads onto the ticked bar unless you chose another for that exercise. The last bar stays.")
            } }
            Section {
                stepRow("Step", SettingKeys.loadStepCoarse, id: "settings-step")
                stepRow("Fine step", SettingKeys.loadStepFine, id: "settings-fine-step")
            } header: { FormHead("Load step") } footer: { FormFoot {
                Text("Step is the ± buttons beside the load. Two dumbbells step 1 kg / 2.5 lb per hand unless an exercise sets its own. Fine step is above the keyboard while you type a load.")
            } }
        }
        .navigationTitle("Gym")
        .onAppear { unit = model.settings.unit }
    }

    func stepRow(_ label: String, _ key: SettingKey<PerUnit<Double>>, id: String) -> some View {
        LoadSettingRow(label: label, unit: unit, kg: model.settings[key][unit]) { model.settings.change(key, unit, $0) }
            .id("\(id)-\(unit.rawValue)")
            .accessibilityIdentifier(id)
    }
}
