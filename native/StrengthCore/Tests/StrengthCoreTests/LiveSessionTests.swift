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

    @Test("the plan suggests a warm-up, the lifter decides") func kind() {
        func next(_ chosen: BracketKind? = nil, done: Int, work: Int = 0, planned: Int = 3, skipped: Bool = false) -> BracketKind {
            NextKind.of(chosen: chosen, warmupsPlanned: 2, warmupsDone: done, workPlanned: planned, workDone: work, warmupsSkipped: skipped)
        }
        #expect(next(done: 1) == .warmup && next(done: 2) == .working && next(done: 0, skipped: true) == .working)
        #expect(next(.working, done: 1) == .working && next(.warmup, done: 2) == .warmup)
        #expect(next(done: 1, work: 1) == .working, "the second working set is not stored as the warm-up still owed")
        #expect(next(done: 1, work: 1, planned: 0) == .warmup, "a plan of warm-ups alone")
        #expect(SessionWords.logLabel(isTick: false, isWarmup: true) == "Log warm-up" && SessionWords.logLabel(isTick: true, isWarmup: false) == "Done")
    }
}
