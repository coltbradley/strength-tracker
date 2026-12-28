import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthCore
import Testing
@testable import StrengthReads

private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [URLRequest] = []
    private let answer: (URLRequest) throws -> (Int, String)
    init(_ answer: @escaping (URLRequest) throws -> (Int, String)) { self.answer = answer }
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return kept }
    var reads: PostgRESTAnalysisReads {
        PostgRESTAnalysisReads(config: PostgRESTConfig(url: URL(string: "https://example.test")!, anonKey: "anon"), accessToken: { "h.e30.s" },
                               cache: InMemoryReadCache(), send: { [self] req in try self.reply(req) }, skewDelay: .zero)
    }
    private func reply(_ req: URLRequest) throws -> (Data, Int) {
        lock.lock(); defer { lock.unlock() }
        kept.append(req)
        let (status, body) = try answer(req)
        return (Data(body.utf8), status)
    }
}

private func path(_ r: URLRequest) -> String { r.url!.path.replacingOccurrences(of: "/rest/v1/", with: "") }
private func query(_ r: URLRequest) -> String { r.url!.query?.removingPercentEncoding ?? "" }
/// `pages` asks until a page is empty.
private func isFirstPage(_ r: URLRequest) -> Bool { !query(r).contains("offset=") || query(r).contains("offset=0") }

private let edit = PlanRequest(id: "m1", at: Date(timeIntervalSince1970: 1_798_538_400.25),
                               write: .edit(PlanEdit(orderedIds: ["r1"], targetId: "r1", patch: ["sets": .int(4)]), day: "d1"))

private func failure(_ status: Int, _ body: String, _ request: PlanRequest = edit) async -> PlanWriteError? {
    let server = Server { _ in (status, body) }
    do { try await server.reads.send(request); return nil } catch { return error as? PlanWriteError }
}

@Test func theBoardReadsWholeDaysAndTheirLocks() async throws {
    let server = Server { r in
        guard isFirstPage(r) else { return (200, "[]") }
        switch path(r) {
        case "programs": return (200, #"[{"id":"p"}]"#)
        case "v_plan_workouts":
            return (200, #"[{"id":"d1","program_id":"p","day_index":0,"label":"Lower A","scheduled_date":"2026-12-28","notes":"Squat first.","plan_note":null,"skipped_at":null},{"id":"d2","program_id":"p","day_index":1,"label":null,"scheduled_date":"2026-12-30","notes":null,"plan_note":"Mine","skipped_at":null}]"#)
        case "v_resolved_prescriptions":
            return (200, #"[{"id":"r1","planned_workout_id":"d1","exercise_id":"Squat","exercise_name":"Squat","position":0,"sets":3,"reps_min":5,"reps_max":5,"rest_seconds":null,"notes":null,"load_kg":"102.06","load_pct_tm":null,"resolved_load_kg":102.06,"superset_group":null,"load_entry":"total","set_type":"working","section":null,"tracking":"reps","entered_load":225,"entered_unit":"lb","role":null,"target_rpe":7.5}]"#)
        // One discarded session still locks its day, and is not a finished one.
        case "sessions": return (200, #"[{"planned_workout_id":"d1","ended_at":"2026-12-28T18:00:00+00:00","discarded_at":"2026-12-28T19:00:00+00:00"}]"#)
        case "training_plans": return (200, #"[{"id":"t","confirmed_at":null}]"#)
        default: return (200, "[]")
        }
    }
    let answer = try #require(await server.reads.planBoard(from: "2026-12-01", to: "2026-12-31"))
    #expect(answer.stale == nil && answer.value.days.map(\.id) == ["d1", "d2"])
    let first = answer.value.days[0]
    #expect(first.isLocked && !first.isDone && first.notes == "Squat first." && first.rows[0].loadKg == 102.06 && first.rows[0].targetRpe == 7.5)
    #expect(!answer.value.days[1].isLocked && answer.value.days[1].planNote == "Mine")
    // A season nobody confirmed has no phases to draw.
    #expect(!server.requests.contains { path($0) == "plan_phases" })
    #expect(!query(server.requests.first { path($0) == "sessions" }!).contains("discarded_at=is.null"))
}

@Test func anEditIsOneNamedMutation() async throws {
    let server = Server { _ in (200, #"{"status":"accepted","mutation_id":"M1","data":{}}"#) }
    try await server.reads.send(edit)
    let r = try #require(server.requests.first)
    #expect(server.requests.count == 1 && path(r) == "rpc/apply_mutation" && r.httpMethod == "POST")
    let body = try #require(try JSONSerialization.jsonObject(with: r.httpBody!) as? [String: Any])
    let envelope = try #require(body["p_envelope"] as? [String: Any])
    #expect(envelope["mutation_id"] as? String == "m1" && envelope["name"] as? String == "apply_plan_edit" && envelope["version"] as? Int == 1)
    #expect(envelope["issued_at"] as? String == "2026-12-29T10:00:00.250Z")
    #expect(Set((envelope["args"] as! [String: Any]).keys) == ["planned_workout_id", "ordered_ids", "target_id", "patch"])
}

@Test func addedRowsAreOneInsertThatCanBeSentTwice() async throws {
    let server = Server { _ in (201, "") }
    let row = PrescriptionInsert.copy(PlanBoardRow(id: "a", plannedWorkoutId: "d", exerciseId: "Squat", exerciseName: "Squat", position: 0, sets: 3, repsMin: 5, repsMax: 5),
                                      id: "b", plannedWorkoutId: "d")
    try await server.reads.send(PlanRequest(write: .add([row])))
    let r = try #require(server.requests.first)
    #expect(path(r) == "prescriptions" && r.httpMethod == "POST" && r.value(forHTTPHeaderField: "Prefer") == "resolution=ignore-duplicates,return=minimal")
}

@Test func theServersNoIsSaidInWords() async {
    let lock = await failure(200, #"{"status":"rejected","code":"23001","message":"x"}"#)
    #expect(lock == .refused("You've already logged sets for this workout, so its exercise plan is locked. Keep the training history intact and edit a future day instead."))
    if case .refused(let why)? = await failure(400, #"{"code":"55000","message":"a session refers to it"}"#) { #expect(why.contains("locked because a session")) } else { Issue.record("not a refusal") }
    let moved = PlanWriteError.changed("This day changed somewhere else since you opened it.")
    #expect(await failure(200, #"{"status":"rejected","code":"22023","message":"order must contain every prescription in this day exactly once"}"#) == moved)
    #expect(await failure(200, #"{"status":"rejected","code":"42501","message":"planned workout not found"}"#) == moved)
    // The database's own words never reach the screen.
    #expect(await failure(200, #"{"status":"rejected","code":"23514","message":"violates check constraint prescriptions_sets_check"}"#) == .refused("The plan does not take that value."))
}

@Test func whatIsNotKnownIsNeverCalledANo() async {
    #expect(await failure(502, "<html>") == .noAnswer)
    #expect(await failure(200, "not json") == .noAnswer)
    #expect(await failure(200, #"{"status":"accepted","mutation_id":"another"}"#) == .noAnswer)
    #expect(await failure(401, "{}") == .signedOut)
    #expect(await failure(200, #"{"status":"retry","code":"busy"}"#) == .failed("The server couldn’t take that just now."))
    let gone = Server { _ in throw URLError(.notConnectedToInternet) }
    await #expect(throws: PlanWriteError.noAnswer) { try await gone.reads.send(edit) }
}

@Test func aYesComparesTheRevisionInTheUpdateItself() async throws {
    let server = Server { _ in (200, #"[{"id":"p"}]"#) }
    try await server.reads.send(PlanRequest(write: .confirm(draft: "p", revision: 4)))
    let r = try #require(server.requests.first)
    #expect(server.requests.count == 1 && r.httpMethod == "PATCH" && path(r) == "programs")
    #expect(query(r) == "select=id&id=eq.p&confirmed_at=is.null&discarded_at=is.null&revision=eq.4")
    #expect(Array((try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]).keys) == ["confirmed_at"])
}

@Test func aYesThatChangedNothingSaysWhy() async {
    func ask(_ row: String) async -> PlanWriteError? {
        let server = Server { r in r.httpMethod == "PATCH" ? (200, "[]") : (200, row) }
        do {
            try await server.reads.send(PlanRequest(at: Date(timeIntervalSince1970: 1_798_538_400.25), write: .confirm(draft: "p", revision: 4)))
            return nil
        } catch { return error as? PlanWriteError }
    }
    #expect(await ask(#"[{"confirmed_at":null,"discarded_at":null}]"#) == .changed("The coach changed this draft since you opened it."))
    #expect(await ask(#"[{"confirmed_at":"2026-12-28T10:00:00+00:00","discarded_at":null}]"#) == .changed("That draft is no longer waiting for an answer."))
    #expect(await ask("[]") == .changed("That draft is no longer waiting for an answer."))
    // This very yes, whose answer was lost the first time.
    #expect(await ask(#"[{"confirmed_at":"2026-12-29T10:00:00.25+00:00","discarded_at":null}]"#) == nil)
}

@Test func draftsAreReadWithTheRevisionFirst() async throws {
    let server = Server { r in
        guard isFirstPage(r) else { return (200, "[]") }
        switch path(r) {
        case "programs":
            return (200, #"[{"id":"p","name":"Block 1","created_at":"x","confirmed_at":"y","guardrail_review":null,"revision":9},{"id":"q","name":"block 1 ","created_at":"x","confirmed_at":null,"guardrail_review":{"authored_by":"human_coach","warnings":[{"rule":"r","reason":"Too much","scheduled_date":"2027-01-04"}]},"revision":4}]"#)
        case "v_plan_workouts":
            return (200, #"[{"id":"d1","program_id":"p","day_index":0,"label":"A","scheduled_date":"2027-01-04","notes":null,"plan_note":null,"skipped_at":null},{"id":"old","program_id":"p","day_index":0,"label":"Old","scheduled_date":"2026-12-01","notes":null,"plan_note":null,"skipped_at":null},{"id":"d2","program_id":"q","day_index":0,"label":"B","scheduled_date":"2027-01-04","notes":null,"plan_note":null,"skipped_at":null}]"#)
        case "v_resolved_prescriptions":
            return (200, #"[{"id":"r","planned_workout_id":"d2","exercise_id":"Squat","exercise_name":"Squat","position":0,"sets":3,"reps_min":5,"reps_max":5}]"#)
        default: return (200, "[]")
        }
    }
    let answer = try await server.reads.planDrafts(today: "2026-12-29")
    #expect(path(server.requests[0]) == "programs")
    #expect(answer.live.map(\.id) == ["d1"])
    let draft = try #require(answer.drafts.first)
    #expect(answer.drafts.count == 1 && draft.summary.revision == 4 && draft.summary.sameNameAs == "Block 1" && draft.days.map(\.id) == ["d2"])
    #expect(draft.summary.review?.authoredBy == .humanCoach && draft.summary.review?.warnings.first?.reason == "Too much")
    #expect(draft.summary.overlaps.map(\.reason) == [.sameDate])
}
