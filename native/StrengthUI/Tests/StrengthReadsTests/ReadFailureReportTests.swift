import ErrorReports
import Foundation
import Testing
@testable import StrengthReads

// ST-159: a refused read is reported with the read's name, the status and
// the code: never its query (ids, dates), its message or the token.

final class RecordingReporter: ErrorReporter, @unchecked Sendable {
    private let lock = NSLock()
    private var events: [ErrorEvent] = []
    var reported: [ErrorEvent] { lock.lock(); defer { lock.unlock() }; return events }
    func report(_ event: ErrorEvent) { lock.lock(); events.append(event); lock.unlock() }
}

private func reads(_ server: StubServer, _ reporter: ErrorReporter,
                   token: @escaping @Sendable () async throws -> String = { "user-token" }) -> PostgRESTAnalysisReads {
    PostgRESTAnalysisReads(
        config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
        accessToken: token, cache: InMemoryReadCache(), send: server.send,
        now: { Date(timeIntervalSince1970: 1_000) }, reporter: reporter)
}

@Suite struct ReadFailureReportTests {
    @Test func aRefusedReadIsReportedWithItsNameStatusAndCodeOnly() async {
        let server = StubServer()
        let reporter = RecordingReporter()
        let secret = "Sm1th's Private Press"
        server.route("sessions", 400, #"{"code":"22P02","message":"invalid input syntax for type uuid: \"\#(secret)\""}"#)
        _ = await reads(server, reporter).history(limit: 30)
        #expect(reporter.reported.count == 1)
        let event = reporter.reported[0]
        #expect(event.tags == ["kind": "failed_read", "read": "history", "status": "400", "code": "22P02"])
        let all = ([event.title] + event.tags.values + event.fingerprint).joined(separator: " ")
        #expect(!all.contains("Sm1th"))
        #expect(!all.contains("user-token"))
        #expect(!all.contains("started_at"))   // the query's select list
        #expect(!all.contains("30"))           // the query's limit
    }

    @Test func anUnreadableAnswerIsReportedAndOfflineOrSignedOutIsNot() async {
        let server = StubServer()
        let reporter = RecordingReporter()
        server.route("training_plans", 200, #"{"not":"a list"}"#)
        _ = await reads(server, reporter).season()
        #expect(reporter.reported.map(\.tags["undecodable"]) == ["true"])

        let quiet = RecordingReporter()
        let offline = StubServer()
        offline.offline = true
        _ = await reads(offline, quiet).season()
        struct NoSession: Error {}
        _ = await reads(StubServer(), quiet, token: { throw NoSession() }).season()
        #expect(quiet.reported.isEmpty)
    }
}
