import Foundation
import Testing
@testable import StrengthPresentation

@Suite struct LastReadTests {
    private let noon = Date(timeIntervalSince1970: 1_798_000_000)

    @Test func holdsForAMinuteWhileNothingChanged() {
        var last = LastRead()
        #expect(!last.holds("a", now: noon), "nothing was read yet")
        last.keep("a", now: noon)
        #expect(last.holds("a", now: noon) && last.holds("a", now: noon.addingTimeInterval(59)))
        #expect(!last.holds("a", now: noon.addingTimeInterval(60)))
        #expect(!last.holds("b", now: noon), "a set, a sync, another day or a failed read")
        #expect(!last.holds("a", now: noon.addingTimeInterval(-5)), "the clock was set back")
    }
}
