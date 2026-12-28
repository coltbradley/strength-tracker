import CoreBridge
import Foundation
import StrengthStore
import Testing
@testable import StrengthSync

// ST-156. data.ts getExercises, getExerciseDemo and addCustomExercise are the reference.

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")
private let made = "Belt_Squat-3f9a1c2b4d5e6f70"

private func reads(_ s: Script, _ cache: ReadCache? = nil) throws -> SupabaseReads {
    SupabaseReads(config: config, cache: try cache ?? ReadCache.inMemory(), token: { "t" }, load: { try await s.load($0) }, wait: { _ in })
}

private func complete(_ name: String = "  Belt Squat ", equipment: String = "machine") -> NewExercise {
    NewExercise(name: name, equipment: equipment, muscle: "quadriceps", compound: true)
}

@Suite struct ExerciseLibraryTests {
    @Test func whatAReadSavedIsThereWithoutAskingAgain() async throws {
        let s = Script([(200, "[]")]), cache = try ReadCache.inMemory()
        let r = try reads(s, cache)
        #expect(r.savedPrescriptions(plannedWorkoutId: "d") == nil, "nothing saved is not an empty day")
        _ = await r.prescriptions(plannedWorkoutId: "d")
        let saved = try #require(r.savedPrescriptions(plannedWorkoutId: "d"))
        #expect(saved.value.isEmpty && saved.stale == nil && s.requests.count == 1)
    }

    @Test func creatingAsksTheServerForTheIdAndNeverNamesAnOwner() async throws {
        let s = Script([(200, "\"\(made)\"")])
        let x = try await reads(s).addExercise(complete(), ownerId: "me")
        #expect(x == ExerciseInfo(id: made, name: "Belt Squat", equipment: "machine", primaryMuscles: ["quadriceps"],
                                  mechanic: "compound", category: "strength", level: "intermediate"))
        let req = try #require(s.requests.first)
        #expect(req.httpMethod == "POST" && req.url?.path == "/rest/v1/rpc/add_custom_exercise")
        let body = try #require(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
        // Exactly the function's parameters: a missing or extra one is "function not found".
        #expect(Set(body.keys) == ["p_owner_id", "p_name", "p_primary_muscles", "p_secondary_muscles", "p_equipment", "p_mechanic",
                                   "p_force", "p_category", "p_level", "p_instructions"])
        #expect(body["p_owner_id"] is NSNull)
        #expect(body["p_name"] as? String == "Belt Squat")
        #expect(body["p_primary_muscles"] as? [String] == ["quadriceps"])
        #expect(body["p_mechanic"] as? String == "compound")
    }

    @Test func otherIsStoredAsUnknownEquipment() async throws {
        let s = Script([(200, "\"\(made)\"")])
        #expect(try await reads(s).addExercise(complete(equipment: "other"), ownerId: "me").equipment == nil)
        let body = try JSONSerialization.jsonObject(with: s.requests[0].httpBody!) as! [String: Any]
        #expect(body["p_equipment"] is NSNull)
    }

    @Test func noAnswerIsNotAFailureThatInvitesASecondCopy() async throws {
        for answer in [(-1, ""), (502, "<html>"), (200, "")] {
            let s = Script([answer])
            await #expect(throws: NewExerciseError.noAnswer) { try await reads(s).addExercise(complete(), ownerId: "me") }
            #expect(s.requests.count == 1, "never sent twice")
        }
    }

    @Test func aRefusalSaysWhy() async throws {
        let s = Script([(400, #"{"code":"23514","message":"violates check constraint"}"#)])
        await #expect(throws: NewExerciseError.refused("violates check constraint")) {
            try await reads(s).addExercise(complete(), ownerId: "me")
        }
    }

    @Test func anotherAccountsTokenSendsNothing() async throws {
        let claims = Data(#"{"sub":"someone-else"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let s = Script([])
        let r = SupabaseReads(config: config, cache: try .inMemory(), token: { "h.\(claims).s" }, load: { try await s.load($0) })
        await #expect(throws: NewExerciseError.self) { try await r.addExercise(complete(), ownerId: "me") }
        #expect(s.requests.isEmpty)
    }

    /// `exercises_name_plain`, before the server is asked.
    @Test func namesTheDatabaseWouldRefuseAreNeverSent() async throws {
        for bad in ["", "   ", String(repeating: "a", count: 81), "Belt\nSquat", "Belt\u{200B}Squat", "Belt\u{202E}Squat", "Belt\u{7}Squat"] {
            let s = Script([])
            #expect(complete(bad).nameProblem != nil)
            await #expect(throws: NewExerciseError.self) { try await reads(s).addExercise(complete(bad), ownerId: "me") }
            #expect(s.requests.isEmpty)
        }
        for good in ["深蹲", "Farmer’s Walk", String(repeating: "a", count: 80)] { #expect(complete(good).nameProblem == nil) }
        #expect(!NewExercise(name: "Belt Squat").isComplete, "equipment and muscle are chosen, never guessed")
    }

    @Test func theNewExerciseIsFoundOfflineStraightAway() async throws {
        let cache = try ReadCache.inMemory()
        let s = Script([(200, #"[{"id":"row","name":"Barbell Row","equipment":"barbell"}]"#), (200, "\"\(made)\""), (-1, "")])
        let r = try reads(s, cache)
        _ = await r.exerciseLibrary()
        _ = try await r.addExercise(complete(), ownerId: "me")
        let offline = try #require(await r.exerciseLibrary())
        #expect(offline.stale == .offline)
        #expect(ExerciseLibrary.search(offline.value, "belt sqat").map(\.id) == [made])
    }

    @Test func theLibraryIsReadPastOnePage() async throws {
        let page = (0..<1000).map { #"{"id":"e\#($0)","name":"E","equipment":null}"# }.joined(separator: ",")
        let s = Script([(200, "[\(page)]"), (200, #"[{"id":"last","name":"Zercher Squat","equipment":null}]"#)])
        #expect(try await reads(s).exerciseLibrary()?.value.count == 1001)
        #expect(s.requests.last?.url?.query?.contains("offset=1000") == true)
    }

    @Test func stepsSurviveOfflineAndPhotosAreOnlyEverOurHost() async throws {
        let s = Script([(200, #"[{"images":["Barbell_Squat/0.jpg","https://evil.example/a.jpg","../x/0.jpg","a/0.jpg\n"],"instructions":["Stand up."],"secondary_muscles":["glutes"]}]"#),
                        (-1, ""), (200, #"[{"images":null,"instructions":null}]"#)])
        let r = try reads(s)
        let first = try #require(await r.exerciseDemo(id: "squat"))
        #expect(first.value.photos.map(\.absoluteString) == [ExerciseDemo.imageBase + "Barbell_Squat/0.jpg"])
        #expect(first.value.secondaryMuscles == ["glutes"])
        #expect(await r.exerciseDemo(id: "squat")?.value == first.value)
        #expect(await r.exerciseDemo(id: "custom")?.value == ExerciseDemo(images: [], instructions: []))
    }

    @Test func aReportGoesToFeedbackOnceWithoutNamingTheSender() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try BugReport.send(log, message: "It broke", rows: [], id: "r1")
        let s = Script([(201, "")])
        let t = PostgRESTTransport(config: config, token: { "t" }, refresh: {}, load: { try await s.load($0) })
        #expect(await t.send(try log.all()[0]) == nil)
        #expect(s.requests[0].url?.path == "/rest/v1/feedback" && s.requests[0].url?.query == "on_conflict=id")
        #expect(s.requests[0].value(forHTTPHeaderField: "Prefer")?.contains("ignore-duplicates") == true)
        #expect(MutationEnvelopes.mutation(for: try log.all()[0], replacementSetId: nil) == nil)
    }
}
