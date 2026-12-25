import ErrorReports
import Foundation
import Testing

@Suite struct RecentErrorsTests {
    private final class Next: ErrorReporter, @unchecked Sendable {
        var count = 0
        func report(_ event: ErrorEvent) { count += 1 }
    }

    @Test func keepsTheLastFiveAndStillPassesEveryOneOn() {
        let next = Next()
        let recent = RecentErrors(next, now: { Date(timeIntervalSince1970: 0) })
        #expect(recent.log == "none")
        for i in 1...7 { recent.report(ErrorEvents.failedRead(read: "week", status: 500 + i, code: nil)) }
        #expect(next.count == 7)
        let lines = recent.log.split(separator: "\n")
        #expect(lines.count == 5)
        #expect(lines.first == "1970-01-01T00:00:00Z Failed read: week status 503")
    }
}
