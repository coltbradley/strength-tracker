import Foundation
import Testing

@testable import StrengthCore

@Suite("The live workout's keys") struct LiveSessionTests {
    @Test("RPE rates the set just done, until the rest is over") func rpe() {
        #expect(RpeKey.ratesLastSet(isResting: true, isMidRound: false, canRateLast: true))
        #expect(RpeKey.ratesLastSet(isResting: false, isMidRound: true, canRateLast: true))
        #expect(!RpeKey.ratesLastSet(isResting: false, isMidRound: false, canRateLast: true))
        #expect(!RpeKey.ratesLastSet(isResting: true, isMidRound: false, canRateLast: false), "nothing logged, or only ticked")
        #expect(RpeKey.question(last: "Squat · Set 2 · 100 kg × 5") == "How hard was Squat · Set 2 · 100 kg × 5?")
    }
}
