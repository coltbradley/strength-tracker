import ErrorReports
import Foundation
import Testing
import CoreBridge
import StrengthStore
@testable import StrengthSync

// ST-159 on the iPhone: a dead mutation and a refused read are reported with
// names, codes and statuses only: nothing from a payload, a query, a message,
// the account or the session.

final class CollectingReporter: ErrorReporter, @unchecked Sendable {
    private let lock = NSLock()
    private var events: [ErrorEvent] = []
    var reported: [ErrorEvent] { lock.lock(); defer { lock.unlock() }; return events }
    func report(_ event: ErrorEvent) { lock.lock(); events.append(event); lock.unlock() }
}

private let owner = "0b9d6a4e-2f7c-4f0e-9c1b-8a7d6e5f4c3b"
private let sessionId = "5e551011-aaaa-4bbb-8ccc-000000000001"
private let setId = "5e7aaaaa-bbbb-4ccc-8ddd-000000000002"
private let secret = "Sm1th's Private Press"

private func everything(_ events: [ErrorEvent]) -> String {
    events.flatMap { [$0.title] + $0.tags.keys + $0.tags.values + $0.fingerprint }.joined(separator: "\n")
}

@Suite struct ErrorReportingTests {
    @Test func aDeadMutationIsReportedWithItsNameCodeAndStatusOnly() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: sessionId, plannedWorkoutId: nil, startedAt: "2026-12-08T09:00:00.000Z"))
        let b = try buildSetLoad(typedValue: 102.5, typedUnit: .kg, loadEntry: .total)
        try SessionWrites.logSet(log, SetRow(
            id: setId, sessionId: sessionId, exerciseId: "secret_exercise", prescriptionId: nil, setIndex: 0,
            setType: .working, loadKg: b.loadKg, reps: 7, performedAt: "2026-12-08T09:05:00.000Z",
            restSecondsActual: nil, loadEntry: "total", enteredLoad: 102.5, enteredUnit: "kg", rpe: nil,
            durationSeconds: nil))
        let t = FakeTransport()
        // The server refuses the set for good, quoting a value in its message.
        await t.respond(.logSet, [TransportError(message: "new row violates check constraint Failing row contains (\(secret), 7)",
                                                 code: "23514", status: 400)])
        let reporter = CollectingReporter()
        await UploadWorker(log: log, transport: t, currentUserId: { owner }, retryDelays: [.seconds(3600)],
                           reporter: reporter).flush()
        #expect(reporter.reported.count == 1)
        #expect(reporter.reported.first?.tags == ["kind": "dead_mutation", "mutation": "log_set", "code": "23514",
                                                  "status": "400", "dead_kind": "rejected"])
        let all = everything(reporter.reported)
        for leak in [secret, "Sm1th", owner, sessionId, setId, "secret_exercise", "102.5", "Failing row"] {
            #expect(!all.contains(leak), "leaked \(leak): \(all)")
        }
    }

    @Test func aChildOfADeadWriteIsReportedAsParentDead() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: sessionId, plannedWorkoutId: nil, startedAt: "2026-12-08T09:00:00.000Z"))
        try SessionWrites.finish(log, sessionId: sessionId, endedAt: Date(), sessionRpe: nil)
        let t = FakeTransport()
        await t.respond(.insertSession, [TransportError(message: "permission denied", code: "42501", status: 403)])
        let reporter = CollectingReporter()
        await UploadWorker(log: log, transport: t, currentUserId: { owner }, retryDelays: [.seconds(3600)],
                           reporter: reporter).flush()
        #expect(reporter.reported.map { $0.tags["mutation"] } == ["insert_session", "patch_session"])
        #expect(reporter.reported.map { $0.tags["code"] } == ["42501", "parent_dead"])
        #expect(!everything(reporter.reported).contains(sessionId))
    }

    @Test func aRefusedReadIsReportedByNameAndAnOfflineOneIsNot() async throws {
        let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")
        let s = Script([(400, #"{"code":"22P02","message":"invalid input syntax for type uuid: \"\#(secret)\""}"#), (-1, "")])
        let reporter = CollectingReporter()
        let reads = SupabaseReads(config: config, cache: try ReadCache.inMemory(), token: { "t" },
                                  load: { try await s.load($0) }, reporter: reporter)
        _ = await reads.sessionSets(sessionId: sessionId)
        _ = await reads.sessionSets(sessionId: sessionId) // offline: not reported
        #expect(reporter.reported.count == 1)
        #expect(reporter.reported.first?.tags == ["kind": "failed_read", "read": "session_sets", "status": "400",
                                                  "code": "22P02"])
        let all = everything(reporter.reported)
        #expect(!all.contains(sessionId))
        #expect(!all.contains("Sm1th"))
    }
}
