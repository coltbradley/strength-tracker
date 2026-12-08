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
        let k = unit == .kg ? v : v * kgPerLb
        return (k * 10_000).rounded() / 10_000
    }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    var body: some View {
        @Bindable var model = model
        let gym = model.settings.gym(unit)
        let plateRows = (standardPlates + gym.platesKg.filter { p in !standardPlates.contains { near($0, p) } })
            .sorted(by: >)
        Form {
            Section {
                Picker("Unit", selection: $unit) {
                    Text("kg").tag(LoadUnit.kg)
                    Text("lb").tag(LoadUnit.lb)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Each unit keeps its own plates and bars: a kg session draws kg plates.")
            }
            Section {
                ForEach(plateRows, id: \.self) { p in
                    Toggle(shown(p), isOn: Binding(
                        get: { gym.platesKg.contains { near($0, p) } },
                        set: { on in
                            model.settings.setGym(unit) { g in
                                g.platesKg = on ? g.platesKg + [p] : g.platesKg.filter { !near($0, p) }
                            }
                        }))
                }
                HStack {
                    TextField("Add a plate", text: $newPlate).keyboardType(.decimalPad)
                    Button("Add") {
                        if let k = kg(newPlate) { model.settings.setGym(unit) { $0.platesKg.append(k) } }
                        newPlate = ""
                    }
                    .disabled(kg(newPlate) == nil)
                }
            } header: { Text("Plates on hand") } footer: {
                Text("The plate calculator only uses these. With none, it says what it cannot build.")
            }
            Section {
                ForEach(model.settings.bars(unit), id: \.self) { b in
                    Button {
                        model.settings.setGym(unit) { $0.barKg = b }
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
                    let keep = list.enumerated().filter { !idx.contains($0.offset) }.map(\.element)
                    guard !keep.isEmpty else { return }
                    model.settings.setBars(unit, keep)
                    if !keep.contains(where: { near($0, gym.barKg) }) { model.settings.setGym(unit) { $0.barKg = keep[0] } }
                }
                HStack {
                    TextField("Add a bar", text: $newBar).keyboardType(.decimalPad)
                    Button("Add") {
                        if let k = kg(newBar) { model.settings.setBars(unit, model.settings.bars(unit) + [k]) }
                        newBar = ""
                    }
                    .disabled(kg(newBar) == nil)
                }
            } header: { Text("Bars") } footer: {
                Text("A barbell exercise loads onto the ticked bar unless you chose another for that exercise.")
            }
            Section {
                let step = Plates.plateDisplayValue(gym.stepKg, unit)
                let grid: Double = unit == .kg ? 0.25 : 0.5
                Stepper("± \(jsNumberText(step)) \(unit.rawValue)", value: Binding(
                    get: { step },
                    set: { v in model.settings.setGym(unit) { $0.stepKg = (unit == .kg ? v : v * kgPerLb) } }),
                        in: grid...50, step: grid)
            } header: { Text("Load step") } footer: {
                Text("The ± buttons on the load. Two dumbbells step 1 kg / 2.5 lb per hand unless an exercise sets its own.")
            }
        }
        .navigationTitle("Gym")
        .onAppear { unit = LoadUnit(rawValue: model.settings.unit) ?? .kg }
        .onChange(of: model.settings) { _, s in s.save() }
    }
}
