import Foundation
import Testing
@testable import StrengthStore

// ST-156: errors.ts buildBugDiagnostics and sendBugReport are the reference.

@Suite struct BugReportTests {
    private func facts() -> BugFacts {
        var f = BugFacts()
        f.now = Date(timeIntervalSince1970: 1_798_200_000)
        f.openedAt = f.now.addingTimeInterval(-185 * 60)
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        f.workout = .init(id: "s1", label: "Lower A", startedAt: f.now.addingTimeInterval(-12 * 60))
        f.syncState = "waitingToRetry"
        return f
    }

    private func value(_ label: String, _ f: BugFacts) -> String? { BugReport.rows(f).first { $0.label == label }?.value }

    @Test func rowsReadAsAPersonWouldSayThem() {
        var f = facts()
        #expect(value("Workout in progress", f) == "Lower A · started 12 min ago · s1")
        #expect(value("App open for", f) == "3h 05m")
        #expect(value("Waiting to sync", f) == "nothing waiting · waitingToRetry")
        f.queued = 2
        f.failed = 1
        f.syncError = "timed out"
        #expect(value("Waiting to sync", f) == "2 queued · 1 failed · 0 held · waitingToRetry · last error: timed out")
        f.workout = nil
        #expect(value("Workout in progress", f) == "none")
    }

    @Test func whatWasShownIsWhatIsQueued() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        var f = facts()
        f.recentErrors = String(repeating: "x", count: 5_000)
        let rows = BugReport.rows(f)
        #expect(rows.allSatisfy { $0.value.unicodeScalars.count <= 512 })
        try BugReport.send(log, message: "  The load\nchanged  ", rows: rows, id: "r1")
        let m = try #require(try log.all().first)
        #expect(m.name == .sendFeedback && m.state == .pending)
        let sent = try m.decodeArgs(FeedbackInsert.self)
        #expect(sent.title == "The load changed" && sent.detail == "The load\nchanged")
        #expect(sent.context == rows.map { "\($0.label): \($0.value)" }.joined(separator: "\n"))
        // The table's own limits and the PWA's columns: no user_id.
        #expect(sent.context.unicodeScalars.count <= 16_000)
        let body = try #require(JSONSerialization.jsonObject(with: m.args) as? [String: Any])
        #expect(Set(body.keys) == ["id", "kind", "title", "detail", "context", "source"])
        #expect(sent.kind == "bug" && sent.source == "user")
    }

    @Test func anEmptyOrOverlongReportIsRefusedBeforeItIsQueued() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        #expect(throws: SetWriteRefused.self) { try BugReport.send(log, message: " \n ", rows: []) }
        #expect(throws: SetWriteRefused.self) { try BugReport.send(log, message: String(repeating: "a", count: 4_001), rows: []) }
        #expect(try log.all().isEmpty)
        try BugReport.send(log, message: String(repeating: "👍🏽", count: 1_000), rows: [])
        let title = try log.all()[0].decodeArgs(FeedbackInsert.self).title
        #expect(title.unicodeScalars.count == 200, "Postgres counts code points, not what looks like one character")
    }
}
