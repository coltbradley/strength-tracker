import Foundation
import Testing
@testable import StrengthCore

@Suite struct WarmUpTests {
    let kgPlates: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25]
    let lbPlates: [Double] = [45, 35, 25, 10, 5, 2.5].map { $0 * SetLoad.kgPerLb }
    func kg(_ load: Double, bar: Double = 20) -> [WarmUpStep] {
        WarmUp.steps(workingKg: load, kit: .plates(baseKg: bar, inventoryKg: kgPlates), unit: .kg)
    }

    @Test func theBarThenUpToTheWork() {
        #expect(kg(112.5) == [.init(value: 20, unit: .kg, reps: 10), .init(value: 45, unit: .kg, reps: 5),
                              .init(value: 65, unit: .kg, reps: 3), .init(value: 90, unit: .kg, reps: 2)])
        #expect(WarmUp.line(kg(112.5)) == "Warm up · 20, 45, 65, 90 kg")
    }
    @Test func aPoundsGymGetsPoundPlates() {
        let bar = 45 * SetLoad.kgPerLb
        let s = WarmUp.steps(workingKg: 225 * SetLoad.kgPerLb, kit: .plates(baseKg: bar, inventoryKg: lbPlates), unit: .lb)
        #expect(s.map(\.value) == [45, 85, 135, 175] && s.allSatisfy { $0.unit == .lb })
        // A stored load two decimals off its pounds is still the same bar.
        #expect(WarmUp.steps(workingKg: 102.06, kit: .plates(baseKg: 20.41, inventoryKg: lbPlates), unit: .lb).map(\.value) == [45, 85, 135, 175])
    }
    @Test func nothingForALightSet() {
        #expect(kg(39).isEmpty && kg(0).isEmpty && kg(.nan).isEmpty)
        #expect(kg(45, bar: 25).isEmpty, "the bar is most of it")
    }
    @Test func aLighterBarHasFewerSteps() {
        #expect(kg(50).map(\.value) == [20, 30, 40])
        #expect(kg(40).map(\.value) == [20, 30])
    }
    @Test func aSledCountsAndNoBaseHasNoEmptyStep() {
        #expect(kg(180, bar: 50).map(\.value) == [50, 70, 105, 140])
        #expect(kg(100, bar: 0).map(\.value) == [40, 60, 80])
    }
    @Test func aStackGoesUpInItsOwnSteps() {
        let s = WarmUp.steps(workingKg: 72, kit: .stack(stepKg: 5), unit: .kg)
        #expect(s.map(\.value) == [25, 40, 55] && s.map(\.reps) == [8, 5, 3])
        let lb = WarmUp.steps(workingKg: 150 * SetLoad.kgPerLb, kit: .stack(stepKg: 10 * SetLoad.kgPerLb), unit: .lb)
        #expect(lb.map(\.value) == [60, 90, 120])
        #expect(WarmUp.steps(workingKg: 72, kit: .stack(stepKg: 0), unit: .kg).isEmpty)
    }
    @Test func everyStepIsBuildableAndUnderTheWork() {
        for load in stride(from: 40.0, through: 300, by: 2.5) {
            let s = kg(load)
            #expect(s.count <= 4 && s.map(\.value) == s.map(\.value).sorted() && Set(s.map(\.value)).count == s.count)
            for x in s {
                #expect(x.kg < load)
                #expect(Plates.split(x.kg, barKg: 20, inventoryKg: kgPlates, unit: .kg).exact)
            }
        }
    }
    @Test func aGymOfOddPlates() {
        let s = WarmUp.steps(workingKg: 100, kit: .plates(baseKg: 20, inventoryKg: [20]), unit: .kg)
        #expect(s.map(\.value) == [20, 60])
        #expect(WarmUp.steps(workingKg: 100, kit: .plates(baseKg: 20, inventoryKg: []), unit: .kg).isEmpty)
    }
}
