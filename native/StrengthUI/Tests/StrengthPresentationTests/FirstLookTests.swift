import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite struct FirstLookTests {
    @Test func onlyACopySavedTheSameDayIsAFirstLook() async throws {
        let zone = TimeZone(identifier: "America/Denver")!
        let saved = try #require(Dates.instant("2026-12-28T06:30:00Z")) // 23:30 on the 27th in Denver
        let read: @Sendable () async -> Cached<Int>? = { SavedCopy.isOn ? Cached(value: 1, fetchedAt: saved, stale: nil) : nil }
        #expect(await SavedCopy.ofToday(zone, now: saved.addingTimeInterval(1_000), read)?.value == 1)
        #expect(await SavedCopy.ofToday(zone, now: saved.addingTimeInterval(2_000), read) == nil, "past midnight, where the account is")
        #expect(await SavedCopy.ofToday(zone, now: saved, { nil as Cached<Int>? }) == nil)
    }
}
