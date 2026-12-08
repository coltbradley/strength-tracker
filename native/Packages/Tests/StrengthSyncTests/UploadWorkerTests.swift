import Foundation
import Testing
import CoreBridge
import StrengthStore
@testable import StrengthSync

private let owner = "owner-1"

actor FakeTransport: MutationTransport {
    var responses: [MutationName: [TransportError?]] = [:]
    var sent: [Mutation] = []
    var refresh: Result<Bool, Error> = .success(true)

    func respond(_ name: MutationName, _ r: [TransportError?]) { responses[name] = r }
    func setRefresh(_ r: Result<Bool, Error>) { refresh = r }

    func send(_ m: Mutation) async -> TransportError? {
        sent.append(m)
        if var queue = responses[m.name], !queue.isEmpty {
            let r = queue.removeFirst()
            responses[m.name] = queue
            return r
        }
        return nil
    }

    func refreshAuth() async throws -> Bool { try refresh.get() }
}

private func set(_ id: String = UUID().uuidString.lowercased()) throws -> SetRow {
    let b = try buildSetLoad(typedValue: 60, typedUnit: .kg, loadEntry: .total)
    return SetRow(id: id, sessionId: "s1", exerciseId: "ex", prescriptionId: "rx", setIndex: 0, setType: .working,
                  loadKg: b.loadKg, reps: 5, performedAt: "2026-12-06T10:00:00.000Z", restSecondsActual: nil,
                  loadEntry: "total", enteredLoad: 60, enteredUnit: "kg", rpe: nil, durationSeconds: nil)
}

private func worker(_ log: MutationLog, _ t: FakeTransport, user: String? = owner) -> UploadWorker {
    UploadWorker(log: log, transport: t, currentUserId: { user }, retryDelays: [.seconds(3600)])
}

private func start(_ log: MutationLog) throws {
    try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
}

@Suite struct UploadWorkerTests {
    @Test func sendsInOrderAndAcks() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        try SessionWrites.logSet(log, try set())
        await worker(log, t).flush()
        let names = await t.sent.map(\.name)
        #expect(names == [.insertSession, .logSet])
        #expect(try log.all().allSatisfy { $0.state == .acked })
    }

    @Test func unknownOrOtherIdentityHoldsAndSendsNothing() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        let w1 = worker(log, t, user: nil)
        await w1.flush()
        let w2 = worker(log, t, user: "someone-else")
        await w2.flush()
        #expect(await t.sent.isEmpty)
        #expect(await w2.status.state == .held)
        #expect(try log.all().allSatisfy { $0.state == .pending })
    }

    @Test func networkFailureStaysPendingAndStopsTheFlush() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        try SessionWrites.logSet(log, try set())
        await t.respond(.insertSession, [TransportError(message: "offline", code: nil, status: nil)])
        let w = worker(log, t)
        await w.flush()
        #expect(await t.sent.count == 1)
        #expect(try log.all().allSatisfy { $0.state == .pending })
        #expect(await w.status.state == .waitingToRetry)
    }

    @Test func constraintViolationIsDeadAndIndependentWritesKeepFlowing() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        // No session insert in this log (a session started elsewhere).
        let a = try set(), b = try set()
        try SessionWrites.logSet(log, a)
        try SessionWrites.logSet(log, b)
        await t.respond(.logSet, [TransportError(message: "check", code: "23514", status: 400), nil])
        await worker(log, t).flush()
        let states = try log.all().map(\.state)
        #expect(states == [.dead, .acked])
        let dead = try log.all()[0]
        #expect(!isRetryable(dead))
    }

    @Test func childOfADeadParentIsDeadNotRetriedForever() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        let original = try set()
        try SessionWrites.logSet(log, original)
        try log.markAcked(try log.all()[0].mutationId)
        let built = try buildSetLoad(typedValue: 70, typedUnit: .kg, loadEntry: .total)
        _ = try SessionWrites.correct(log, original: original, built: built, reps: 5, setType: .working, rpe: nil)
        await t.respond(.logSet, [TransportError(message: "bad", code: "23514", status: 400)])
        await worker(log, t).flush()
        let void = try log.all().first { $0.name == .voidSet }!
        #expect(void.state == .dead)
        #expect(void.lastErrorCode == "parent_dead")
        // The void was never sent: the original stays live on the server.
        #expect(await !t.sent.contains { $0.name == .voidSet })
    }

    @Test func authRefreshThatThrowsIsRetryableNotDead() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        await t.respond(.insertSession, [TransportError(message: "jwt expired", code: "PGRST301", status: 401)])
        await t.setRefresh(.failure(URLError(.notConnectedToInternet)))
        await worker(log, t).flush()
        #expect(try log.all()[0].state == .pending)
    }

    @Test func authRefreshThatAnswersNoIsDeadAndRetryableLater() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        await t.respond(.insertSession, [TransportError(message: "jwt expired", code: "PGRST301", status: 401)])
        await t.setRefresh(.success(false))
        let w = worker(log, t)
        await w.flush()
        let m = try log.all()[0]
        #expect(m.state == .dead)
        #expect(deadKind(code: m.lastErrorCode, status: m.lastErrorStatus) == .auth)
        let outcome = await w.retryDead()
        #expect(outcome.requeued == 1)
        #expect(try log.all()[0].state == .acked)
    }

    @Test func refreshedAuthRetriesTheSameWrite() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        await t.respond(.insertSession, [TransportError(message: "jwt expired", code: nil, status: 401), nil])
        await worker(log, t).flush()
        #expect(try log.all()[0].state == .acked)
    }

    @Test func deletedPrescriptionStripsTheLinkAndTheSetSurvives() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try SessionWrites.logSet(log, try set())
        await t.respond(.logSet, [TransportError(
            message: "insert or update on table \"sets\" violates foreign key constraint \"sets_prescription_id_fkey\"",
            code: "23503", status: 409), nil])
        await worker(log, t).flush()
        let m = try log.all()[0]
        #expect(m.state == .acked)
        #expect(try m.decodeArgs(SetRow.self).prescriptionId == nil)
    }

    @Test func missingSessionIsBlockedNotRejected() {
        #expect(deadKind(code: "23503", status: 409) == .blocked)
        #expect(deadKind(code: "23514", status: 400) == .rejected)
        #expect(deadKind(code: nil, status: 404) == .unknown)
        #expect(deadKind(code: "PGRST116", status: 406) == .blocked)
    }

    @Test func requestTooLargeIsDeadNotAStall() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let m = try SessionWrites.logSet(log, try set())
        #expect(classify(m, TransportError(message: "too big", code: nil, status: 413)) == .dead)
        #expect(classify(m, TransportError(message: "boom", code: nil, status: 503)) == .retry)
    }
}

// docs/rules/offline.md, "unsupported: the PWA falls back, native holds".
@Suite struct HeldWriteTests {
    @Test func unsupportedIsHeldUnderTheSameIdWhileIndependentWritesFlow() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        try SessionWrites.logSet(log, try set())
        try log.append([NewMutation(name: .insertCheckin, payload: ["id": "c1"], sessionId: nil, entityId: "c1")])
        await t.respond(.insertSession, [TransportError.held(HeldAnswer(code: "version_too_old", minVersion: 2, maxVersion: 2))])
        let w = worker(log, t)
        await w.flush()

        let session = try #require(try log.all().first { $0.name == .insertSession })
        #expect(session.state == .held, "never dead")
        #expect(session.lastErrorCode == "version_too_old" && session.minVersion == 2 && session.maxVersion == 2)
        #expect(session.lastErrorMessage == heldCopy(code: "version_too_old"))
        #expect(try log.all().first { $0.name == .logSet }?.state == .pending, "its set waits behind it, never parent_dead")
        #expect(try log.all().first { $0.name == .insertCheckin }?.state == .acked, "independent writes keep flowing")
        #expect(try log.counts().held == 1)

        // Visible as held, and in the export with what the server said.
        let rows = (try JSONSerialization.jsonObject(with: log.exportJSON()) as! [String: Any])["mutations"] as! [[String: Any]]
        let exported = try #require(rows.first { $0["name"] as? String == "insert_session" })
        #expect(exported["state"] as? String == "held" && exported["min_version"] as? Int == 2)

        // Retry is for dead rows: it neither touches nor rotates a held one.
        let r = await w.retryDead()
        #expect(r.requeued == 0)
        #expect(try log.mutation(session.mutationId)?.state == .held)

        // Foreground: asked again under the SAME wire id, and everything lands.
        await w.releaseHeld()
        let sent = await t.sent.filter { $0.name == .insertSession }.map(\.envelopeId)
        #expect(sent == [session.envelopeId, session.envelopeId])
        #expect(try log.all().allSatisfy { $0.state == .acked })
    }

    @Test func heldWritesAreAskedAgainOnABackoff() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        await t.respond(.insertSession, [TransportError.held(HeldAnswer(code: "unknown_mutation")),
                                         TransportError.held(HeldAnswer(code: "unknown_mutation"))])
        let w = UploadWorker(log: log, transport: t, currentUserId: { owner }, retryDelays: [.seconds(3600)],
                             heldRetryDelays: [.milliseconds(10), .milliseconds(20)])
        await w.flush()
        var waited = 0
        while try log.counts().acked == 0, waited < 300 {
            try await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
        #expect(try log.counts() == MutationLog.Counts(pending: 0, dead: 0, acked: 1, held: 0))
        let ids = Set(await t.sent.map(\.envelopeId))
        #expect(await t.sent.count == 3 && ids.count == 1, "three asks, one id")
    }

    @Test func aLaunchAsksHeldWritesAgain() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let t = FakeTransport()
        try start(log)
        await t.respond(.insertSession, [TransportError.held(HeldAnswer(code: "version_too_old"))])
        await worker(log, t).flush()
        #expect(try log.counts().held == 1)
        // The next launch (an app update) builds a new worker over the same log.
        let next = worker(log, FakeTransport())
        #expect(try log.counts().held == 0 && log.unsent().count == 1)
        await next.flush()
        #expect(try log.counts().acked == 1)
    }

    @Test func aHeldSetReadsAsHeldNotSaved() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let row = try set()
        let m = try SessionWrites.logSet(log, row)
        try log.markHeld(m.mutationId, error: MutationError(message: heldCopy(code: "not_implemented"), code: "not_implemented",
                                                            status: nil), minVersion: nil, maxVersion: nil)
        let live = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)
        #expect(live.map(\.receipt) == [.held])
    }
}
