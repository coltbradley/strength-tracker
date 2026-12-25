import CoreBridge
import Testing

@Suite("Prefill without a planned load")
struct PrefillTests {
    let defaults = DeviceSettings()

    func field(_ last: (loadKg: Double, entry: LoadEntryMode?, typed: TypedLoad?)?, _ unit: LoadUnit,
               mode: LoadEntryMode = .total, equipment: String? = "barbell") -> PrefillField {
        Prefill.field(last: last, fallbackKg: defaults[SettingKeys.fallbackLoad][unit], equipment: equipment, mode: mode,
                      unit: unit, stepKg: defaults.stepKg(unit))
    }

    @Test("no history: the empty bar in the unit on screen, nothing on a bodyweight movement")
    func fallback() {
        #expect(field(nil, .kg) == PrefillField(text: "20", source: nil))
        #expect(field(nil, .lb) == PrefillField(text: "45", source: nil))
        #expect(field(nil, .kg, mode: .perSide) == PrefillField(text: "10", source: nil))
        #expect(field(nil, .kg, equipment: "body only") == PrefillField(text: "", source: nil))
    }

    @Test("the last set comes back as typed, and quoted when it crossed units")
    func last() {
        let typed: (Double, LoadEntryMode?, TypedLoad?) = (65.77, .total, TypedLoad(value: 145, unit: .lb))
        #expect(field(typed, .lb) == PrefillField(text: "145", source: nil))
        #expect(field(typed, .kg) == PrefillField(text: "65", source: "last 145 lb"))
        // An unloaded last set is history: the fallback does not replace it.
        #expect(field((0, .total, nil), .kg) == PrefillField(text: "", source: nil))
    }

    @Test("a number typed for one implement is not reused for the other convention")
    func convention() {
        #expect(field((60, .perSide, TypedLoad(value: 30, unit: .kg)), .kg, mode: .perSide).text == "30")
        #expect(field((60, .perSide, TypedLoad(value: 30, unit: .kg)), .kg).text == "60")
    }

    @Test("the gym read from settings is the calculator's own default")
    func gym() {
        for u in LoadUnit.allCases { #expect(GymInventory(defaults, u) == GymInventory.defaults(u)) }
    }
}
