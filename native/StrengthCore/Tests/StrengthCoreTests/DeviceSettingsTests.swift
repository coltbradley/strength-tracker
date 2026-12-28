// The rules around the registry that vectors/settings.json does not hold: the
// envelope, its migration, the records builds 10 to 13 left, and the rules
// that span two keys (pwa/src/lib/settings.ts and settings.test.ts).

import Foundation
import Testing
@testable import StrengthCore

@Suite("Device settings")
struct DeviceSettingsTests {
    func stored(_ json: String) -> DeviceSettings { DeviceSettings(envelope: Data(json.utf8)) }
    func lb(_ v: Double) -> Double { Units.lbToKg(v) }

    @Test("a corrupt or empty envelope reads as defaults")
    func corrupt() {
        for text in ["", "{", "[]", #"{"v":"2","values":{"unit":"lb"}}"#, #"{"v":2}"#] {
            #expect(stored(text) == DeviceSettings())
        }
    }

    @Test("a save reads back the same, and keeps keys this build does not know")
    func roundTrip() throws {
        var s = stored(#"{"v":3,"values":{"unit":"lb","future":{"a":[1,null,true]},"firstRunDismissed":true}}"#)
        s.set(SettingKeys.defaultRest, 90)
        let back = try JSONDecoder().decode(SettingJSON.self, from: s.envelope())
        #expect(back.object?["v"] == .number(3))
        let values = back.object?["values"]?.object
        #expect(values?["future"] == .object(["a": .array([.number(1), .null, .bool(true)])]))
        #expect(values?["firstRunDismissed"] == .bool(true))
        #expect(DeviceSettings(envelope: try s.envelope()) == s)
    }

    @Test("v1's one fallback load becomes the kg half, and lb gets its own bar")
    func migrateV1() {
        let s = stored(#"{"v":1,"values":{"fallbackLoadKg":60}}"#)
        #expect(s[SettingKeys.fallbackLoad] == PerUnit(kg: 60, lb: lb(45)))
        #expect(stored(#"{"v":1,"values":{"fallbackLoadKg":"60"}}"#)[SettingKeys.fallbackLoad].kg == 20)
        #expect(stored(#"{"v":2,"values":{"fallbackLoadKg":60}}"#)[SettingKeys.fallbackLoad].kg == 20)
    }

    @Test("the record builds 10 to 13 saved carries over")
    func firstBuilds() {
        let s = DeviceSettings(firstBuilds: Data("""
        {"unit":"lb","defaultRestSeconds":180,"platesKg":{"kg":[20,10]},"barKg":{"kg":15},"barsKg":{"kg":[20,15]},
         "stepKg":{"lb":1.13398},"mutationsOff":true}
        """.utf8))
        #expect(s.unit == .lb)
        #expect(s[SettingKeys.defaultRest] == 180)
        #expect(s.plates(.kg) == [20, 10])
        #expect(s.plates(.lb) == SettingKeys.plates.defaultValue.lb)
        #expect(s.barKg(.kg) == 15)
        #expect(s.bars(.kg) == [20, 15])
        #expect(s.stepKg(.lb) == 1.13398)
        #expect(s.stepKg(.kg) == 2.5)
        #expect(!s.mutationsOn)
        #expect(DeviceSettings(firstBuilds: Data("nope".utf8)) == DeviceSettings())
    }

    @Test("a refused value changes nothing")
    func refused() {
        var s = DeviceSettings()
        #expect(s.set(SettingKeys.defaultRest, 3601) == false)
        #expect(s.set(SettingKeys.fallbackReps, 0) == false)
        #expect(s.change(SettingKeys.loadStepCoarse, .kg, 0) == false)
        #expect(s.change(SettingKeys.fallbackLoad, .lb, 1000) == false)
        #expect(s == DeviceSettings())
        #expect(s.change(SettingKeys.fallbackLoad, .kg, 0) == true)
        #expect(s[SettingKeys.fallbackLoad] == PerUnit(kg: 0, lb: lb(45)))
    }

    @Test("plates: added in order, never twice, and none is a real answer")
    func plates() {
        var s = DeviceSettings()
        #expect(s.addPlate(.kg, 2) == true)
        #expect(s.addPlate(.kg, 2) == false)
        #expect(s.addPlate(.kg, 101) == false)
        #expect(s.plates(.kg) == [25, 20, 15, 10, 5, 2.5, 2, 1.25])
        for p in s.plates(.kg) { s.removePlate(.kg, p) }
        #expect(s.plates(.kg).isEmpty)
        #expect(s.plates(.lb).count == 6)
    }

    @Test("bars: a new one is selected, the last cannot go, and the selection is repaired")
    func bars() {
        var s = DeviceSettings()
        #expect(s.addBar(.kg, 25) == true)
        #expect(s.barKg(.kg) == 25)
        #expect(s.removeBar(.kg, 25) == true)
        #expect(s.barKg(.kg) == 20)
        #expect(s.removeBar(.kg, 20) == true)
        #expect(s.removeBar(.kg, 15) == true)
        #expect(s.removeBar(.kg, 10) == false)
        #expect(s.bars(.kg) == [10] && s.barKg(.kg) == 10)
        #expect(stored(#"{"v":2,"values":{"bar":{"kg":14},"bars":{"kg":[20,10]}}}"#).barKg(.kg) == 10)
    }

    @Test("changing unit moves a listed exercise bar, never a machine's own base")
    func unitChange() {
        let s = DeviceSettings()
        #expect(s.remappedExerciseBar(20, to: .lb) == lb(45))
        #expect(s.remappedExerciseBar(20.41, to: .kg) == 20)
        #expect(s.remappedExerciseBar(20.41, to: .lb) == nil)
        #expect(s.remappedExerciseBar(34, to: .lb) == nil)
        #expect(s.remappedExerciseBar(0, to: .lb) == nil)
        #expect(s.remappedExerciseBar(nil, to: .lb) == nil)
    }

    @Test("a reset clears preferences and nothing else")
    func reset() {
        var s = stored(#"{"v":2,"values":{"unit":"lb","appearance":"dark","future":1}}"#)
        s.mutationsOn = false
        s.resetAll()
        #expect(s.unit == .kg)
        #expect(s[SettingKeys.appearance] == .light)
        #expect(!s.mutationsOn)
        #expect(s != DeviceSettings())
    }

    @Test("distances are in kilometres until miles are chosen, whatever loads are in")
    func distance() throws {
        var s = stored(#"{"v":2,"values":{"unit":"lb"}}"#)
        #expect(s.distance == .km)
        s.set(SettingKeys.distance, .mi)
        #expect(s.distance == .mi && s.unit == .lb)
        #expect(DeviceSettings(envelope: try s.envelope()) == s)
        s.setUnit(.kg)
        #expect(s.distance == .mi)
        s.resetAll()
        #expect(s.distance == .km)
        #expect(stored(#"{"v":2,"values":{"distance":"furlong"}}"#).distance == .km)
    }

    /// Off until someone turns it on; "Reset settings" is not how it goes off.
    @Test func theLocalStoreIsOffByDefault() {
        #expect(!DeviceSettings().localStoreOn)
        var s = stored(#"{"v":2,"values":{"unit":"lb"}}"#)
        #expect(!s.localStoreOn)
        s.localStoreOn = true
        s.resetAll()
        #expect(s.localStoreOn)
        s.localStoreOn = false
        #expect(s == DeviceSettings())
    }

    @Test("Apple Health is off until switched on, and leaves nothing behind when switched off")
    func appleHealth() throws {
        var s = DeviceSettings()
        #expect(!s.appleHealthOn)
        s.appleHealthOn = true
        #expect(s.appleHealthOn)
        s.appleHealthOn = false
        #expect(s == DeviceSettings())
    }
}
