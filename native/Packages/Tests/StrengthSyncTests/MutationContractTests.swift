import Foundation
import Testing
import CoreBridge
import StrengthStore
@testable import StrengthSync

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")
private let owner = "00000000-0000-4000-8000-0000000000a1"
private let session = "00000000-0000-4000-8000-0000000000b1"

private func row(_ id: String, rx: String? = "rx1") -> SetRow {
    SetRow(id: id, sessionId: session, exerciseId: "Barbell_Squat", prescriptionId: rx, setIndex: 0, setType: .working,
           loadKg: 100, reps: 5, performedAt: "2026-12-06T10:00:00.000Z", restSecondsActual: nil, loadEntry: "total",
           enteredLoad: 100, enteredUnit: "kg", rpe: nil, durationSeconds: nil)
}

private func contract(_ s: Script, _ log: MutationLog, enabled: Bool = true) -> MutationContractTransport {
    let direct = PostgRESTTransport(config: config, token: { "t" }, refresh: {}, load: { try await s.load($0) }, wait: { _ in })
    return MutationContractTransport(direct: direct, log: log, build: "9", enabled: { enabled })
}

private func envelope(_ s: Script) throws -> [String: Any] {
    let body = try JSONSerialization.jsonObject(with: s.requests.last!.httpBody!) as! [String: Any]
    return body["p_envelope"] as! [String: Any]
}

private func answer(_ m: Mutation, _ status: String, code: String? = nil, data: String = "null") -> (Int, String) {
    (200, #"{"status":"\#(status)","mutation_id":"\#(m.envelopeId)""# + (code.map { #","code":"\#($0)""# } ?? "")
        + #","data":\#(data),"replayed":false}"#)
}

@Suite struct MutationEnvelopeTests {
    @Test func sessionPatchesMapLikeMutationOps() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        func map(_ p: SessionPatch) throws -> String? {
            let m = try log.append([NewMutation(name: .patchSession, payload: p, sessionId: session, entityId: session)])[0]
            return MutationEnvelopes.mutation(for: m, replacementSetId: nil)?.name
        }
        #expect(try map(SessionPatch(sessionId: session, endedAt: "e", sessionRpe: 7)) == "finish_session")
        #expect(try map(SessionPatch(sessionId: session, discardedAt: "d")) == "discard_session")
        #expect(try map(SessionPatch(sessionId: session, notes: "n")) == "patch_session")
        #expect(try map(SessionPatch(sessionId: session, endedAt: "e", discardedAt: "d")) == nil, "a mixed discard goes direct")
        let m = try log.append([NewMutation(name: .patchSession, payload: SessionPatch(sessionId: session, endedAt: "e", sessionRpe: 7),
                                            sessionId: session, entityId: session)])[0]
        let args = try #require(MutationEnvelopes.mutation(for: m, replacementSetId: nil)?.args)
        #expect(args["precondition"] as? String == "none")
        #expect((args["field_timestamps"] as? [String: String]) == ["ended_at": m.createdAt, "session_rpe": m.createdAt])
    }

    @Test func aCorrectionVoidNamesItsReplacement() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: session, plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        let original = row("00000000-0000-4000-8000-000000000101")
        try SessionWrites.logSet(log, original)
        let next = try #require(try SessionWrites.correct(log, original: original,
                                                          built: buildSetLoad(typedValue: 102.5, typedUnit: .kg, loadEntry: .total),
                                                          reps: 5, setType: .working, rpe: nil))
        let void = try #require(try log.all().first { $0.name == .voidSet })
        #expect(MutationEnvelopes.replacementSetId(for: void, in: log) == next.id)
        let env = try #require(MutationEnvelopes.envelope(for: void, replacementSetId: next.id, client: [:]))
        #expect((env["args"] as? [String: String]) == ["set_id": original.id, "replacement_set_id": next.id])
        #expect(env["mutation_id"] as? String == void.mutationId, "the wire id starts as the log id")
    }

    @Test func checkinsHaveNoMutationYet() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let m = try log.append([NewMutation(name: .closeEpisode, payload: ["id": "e", "closed_on": "2026-12-06"],
                                            sessionId: nil, entityId: "e")])[0]
        #expect(MutationEnvelopes.envelope(for: m, replacementSetId: nil, client: [:]) == nil)
    }

    @Test func retryRotatesTheWireIdButNeverTheLogId() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let m = try log.append([NewMutation(name: .logSet, payload: row("00000000-0000-4000-8000-000000000101"),
                                            sessionId: session, entityId: "s")])[0]
        try log.markDead(m.mutationId, error: MutationError(message: "reused", code: mutationIdReusedCode, status: nil))
        try log.requeue([m.mutationId])
        let after = try #require(try log.mutation(m.mutationId))
        #expect(after.mutationId == m.mutationId, "dependents still find it")
        #expect(after.envelopeId != m.envelopeId, "asking again is a new mutation")
        try log.replaceArgs(m.mutationId, args: m.args)
        #expect(try log.mutation(m.mutationId)!.envelopeId != after.envelopeId, "new bytes, new id")
    }
}

@Suite struct MutationContractTransportTests {
    func logWithSet(rx: String? = "rx1") throws -> (MutationLog, Mutation) {
        let log = try MutationLog.inMemory(ownerId: owner)
        let m = try log.append([NewMutation(name: .logSet, payload: row("00000000-0000-4000-8000-000000000101", rx: rx),
                                            sessionId: session, entityId: "00000000-0000-4000-8000-000000000101")])[0]
        return (log, m)
    }

    @Test func acceptedIsAckedAndTheEnvelopeIsThePWAs() async throws {
        let (log, m) = try logWithSet()
        let s = Script([answer(m, "accepted")])
        #expect(await contract(s, log).send(m) == nil)
        #expect(s.requests.last?.url?.path == "/rest/v1/rpc/apply_mutation")
        let e = try envelope(s)
        #expect(e["name"] as? String == "log_set" && e["version"] as? Int == 1 && e["mutation_id"] as? String == m.envelopeId)
        #expect(e["issued_at"] as? String == m.createdAt)
        #expect((e["client"] as? [String: String]) == ["platform": "ios", "build": "9"])
    }

    @Test func aDroppedPrescriptionIsDroppedLocallyToo() async throws {
        let (log, m) = try logWithSet()
        let s = Script([answer(m, "accepted", data: #"{"prescription_dropped":true}"#)])
        #expect(await contract(s, log).send(m) == nil)
        let landed = try log.mutation(m.mutationId)!.decodeArgs(SetRow.self)
        #expect(landed.prescriptionId == nil)
    }

    @Test func answersBecomeTheErrorsClassifyReads() async throws {
        let (log, m) = try logWithSet()
        func one(_ a: (Int, String)) async -> TransportError? { await contract(Script([a]), log).send(m) }

        let rejected = await one(answer(m, "rejected", code: "23514"))
        #expect(rejected?.code == "23514" && rejected?.status == 400)
        #expect(classify(m, rejected!) == .dead && deadKind(code: rejected?.code, status: rejected?.status) == .rejected)

        let policy = await one(answer(m, "rejected", code: "42501"))
        #expect(policy?.status == 403 && deadKind(code: policy?.code, status: policy?.status) == .blocked)

        let reused = await one(answer(m, "rejected", code: "mutation_id_reused"))
        #expect(classify(m, reused!) == .dead && deadKind(code: reused?.code, status: reused?.status) == .blocked)

        let parent = await one(answer(m, "retry", code: "parent_missing"))
        #expect(classify(m, parent!) == .dead && deadKind(code: parent?.code, status: parent?.status) == .blocked)

        let fault = await one(answer(m, "retry", code: "42703"))
        #expect(fault?.status == 500 && classify(m, fault!) == .dead)
        #expect(deadKind(code: fault?.code, status: fault?.status) == .unknown, "a server bug: Retry offered")

        let transient = await one(answer(m, "retry", code: "40001"))
        #expect(transient?.code == nil && classify(m, transient!) == .retry, "retry is never a no")

        let other = await one((200, #"{"status":"accepted","mutation_id":"00000000-0000-4000-8000-000000000999","replayed":false}"#))
        #expect(other != nil && classify(m, other!) == .retry, "an answer about another write is not an ack")
    }

    // docs/rules/offline.md, "unsupported: the PWA falls back, native holds".
    @Test func unsupportedIsHeldAndNeverWrittenDirect() async throws {
        let (log, m) = try logWithSet()
        let tooOld = Script([(200, #"{"status":"unsupported","mutation_id":"\#(m.envelopeId)","code":"version_too_old","min_version":2,"max_version":3,"replayed":false}"#)])
        let err = try #require(await contract(tooOld, log).send(m))
        #expect(err.held == HeldAnswer(code: "version_too_old", minVersion: 2, maxVersion: 3))
        #expect(classify(m, err) == .hold, "never dead, never a plain retry")
        #expect(err.code == "version_too_old" && err.message == heldCopy(code: "version_too_old"))
        #expect(err.message.contains("app update"))
        #expect(tooOld.requests.map { $0.url!.path } == ["/rest/v1/rpc/apply_mutation"], "no direct write")

        // The operator's kill switch (no mutation_versions row): held, not rerouted.
        let switched = Script([answer(m, "unsupported", code: "unknown_mutation")])
        let off = try #require(await contract(switched, log).send(m))
        #expect(off.held == HeldAnswer(code: "unknown_mutation"))
        #expect(off.message.contains("server") && !off.message.contains("app update"))
        #expect(switched.requests.count == 1)

        // No apply_mutation at all.
        let missing = Script([(404, #"{"code":"PGRST202","message":"no function"}"#)])
        #expect(try #require(await contract(missing, log).send(m)).held == HeldAnswer(code: "no_contract"))
        #expect(missing.requests.count == 1)
        let bare = Script([(404, "")])
        #expect(try #require(await contract(bare, log).send(m)).held == HeldAnswer(code: "no_contract"))
    }

    @Test func aPlanEditIsSentOnlyAsAMutation() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let p = try log.append([NewMutation(name: .swapDayOrder, payload: ["first_id": "d1", "second_id": "d2"],
                                            sessionId: nil, entityId: nil)])[0]
        let s = Script([answer(p, "accepted")])
        #expect(await contract(s, log, enabled: false).send(p) == nil, "the Settings toggle never sends a plan edit direct")
        #expect(s.requests.map { $0.url!.path } == ["/rest/v1/rpc/apply_mutation"])
        let e = try envelope(s)
        #expect(e["name"] as? String == "swap_day_order" && e["mutation_id"] as? String == p.envelopeId)
        #expect(e["args"] as? [String: String] == ["first_id": "d1", "second_id": "d2"])
    }

    @Test func aRenameIsSentOnlyAsAMutationAndKeepsWhatIsThisPhonesOwn() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: session, plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        try SessionWrites.renameSession(log, Rename(id: session, name: nil, shows: nil, was: "Mine"))
        try SessionWrites.renameActivity(log, Rename(id: "a1", name: "Canyon loop", shows: "Canyon loop", was: "Morning Run"))
        let start = try log.all()[0], workout = try log.all()[1], run = try log.all()[2]
        #expect(workout.dependencies == [start.mutationId], "behind the workout's own start")

        // The Settings toggle is off: still never a table.
        let s = Script([answer(run, "accepted"), answer(workout, "accepted"), (404, "")])
        let transport = contract(s, log, enabled: false)
        #expect(await transport.send(run) == nil)
        var e = try envelope(s)
        #expect(e["name"] as? String == "rename_activity" && e["mutation_id"] as? String == run.envelopeId)
        #expect(e["args"] as? [String: String] == ["activity_id": "a1", "name": "Canyon loop"], "nothing but the id and the name")
        #expect(await transport.send(workout) == nil)
        e = try envelope(s)
        let args = try #require(e["args"] as? [String: Any])
        #expect(args["session_id"] as? String == session && args["name"] is NSNull && args.count == 2, "back to the plan's name is said, not left out")
        // A server without it yet: held, and asked again.
        #expect(await transport.send(run) == .held(HeldAnswer(code: "no_contract")))
    }

    @Test func offOrUnmappedGoesDirect() async throws {
        let (log, m) = try logWithSet()
        let s = Script([(201, "")])
        #expect(await contract(s, log, enabled: false).send(m) == nil)
        #expect(s.requests.last?.url?.path == "/rest/v1/sets")
        let c = try log.append([NewMutation(name: .closeEpisode, payload: ["id": "e", "closed_on": "2026-12-06"],
                                            sessionId: nil, entityId: "e")])[0]
        let s2 = Script([(200, #"[{"id":"e"}]"#)])
        #expect(await contract(s2, log).send(c) == nil)
        #expect(s2.requests.last?.url?.path == "/rest/v1/symptom_episodes")
    }

    @Test func aWorkerRetryOfAReusedIdSendsAFreshOne() async throws {
        let (log, m) = try logWithSet()
        let s = Script([answer(m, "rejected", code: "mutation_id_reused")])
        let worker = UploadWorker(log: log, transport: contract(s, log), currentUserId: { owner })
        await worker.flush()
        #expect(try log.mutation(m.mutationId)?.state == .dead)
        let rotated = try #require(try log.mutation(m.mutationId))
        s.answers = [(200, #"{"status":"accepted","replayed":false}"#)]
        let r = await worker.retryDead()
        #expect(r.requeued == 1)
        #expect(try envelope(s)["mutation_id"] as? String != rotated.envelopeId)
        #expect(try log.mutation(m.mutationId)?.state == .acked)
    }
}
