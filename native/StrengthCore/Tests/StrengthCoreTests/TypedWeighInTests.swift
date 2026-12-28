import Foundation
import Testing

@testable import StrengthCore

@Suite("The weigh-in on the finish") struct TypedWeighInTests {
    @Test("a change of unit never changes what was typed") func keepsItsUnit() {
        var w = TypedWeighIn()
        w.type("180")
        #expect(w.kg(in: .lb) == 81.65)
        w.change(from: .lb, to: .kg)
        #expect(w.text == "81.6" && w.kg(in: .kg) == 81.65, "180 lb, not 180 kg")
        w.type("81.6") // the field writing back what it shows
        #expect(w.kg(in: .kg) == 81.65)
        w.change(from: .kg, to: .lb)
        #expect(w.text == "180" && w.kg(in: .lb) == 81.65)
        w.change(from: .lb, to: .kg)
        w.type("82")
        #expect(w.kg(in: .kg) == 82, "typed over, it is in the unit on screen")
    }

    @Test("blank is no answer, and what cannot be stored says so in the unit on screen") func problems() {
        var w = TypedWeighIn()
        #expect(w.kg(in: .kg) == nil && w.problem(in: .kg) == nil)
        w.change(from: .kg, to: .lb)
        #expect(w.text == "")
        w.type("81,4")
        #expect(w.kg(in: .kg) == 81.4 && w.problem(in: .kg) == nil)
        w.type("500")
        #expect(w.problem(in: .lb) == nil && w.problem(in: .kg) == "Bodyweight is between 1 and 400 kg.")
        w.type("881")
        #expect(w.problem(in: .lb) == nil)
        w.type("882")
        #expect(w.problem(in: .lb) == "Bodyweight is between 3 and 881 lb.")
        w.type("8.1.4")
        #expect(w.kg(in: .kg) == nil && w.problem(in: .kg) != nil)
    }

    @Test("a load refused says why in words") func refusal() {
        do {
            _ = try SetLoad.buildSetLoad(typedValue: 1000, typedUnit: .kg, loadEntry: .total, maxTotalKg: 999)
            Issue.record("1000 kg was taken")
        } catch {
            #expect(error.localizedDescription == "1000 kg is more than a load can hold.")
        }
    }

    @Test("kept on the phone and read back, it is still the pair that was typed") func keptAndReadBack() throws {
        var w = TypedWeighIn()
        w.type("180.5")
        w.change(from: .lb, to: .kg)
        let back = try JSONDecoder().decode(TypedWeighIn.self, from: JSONEncoder().encode(w))
        #expect(back == w && back.typed(in: .kg) == TypedLoad(value: 180.5, unit: .lb))
    }
}
