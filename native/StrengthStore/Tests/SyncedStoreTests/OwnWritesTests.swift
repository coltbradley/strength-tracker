import Foundation
import Testing
@testable import SyncedStore

private func owned(_ fields: String) -> String { #"{"user_id": "\#(alice)", \#(fields)}"# }

@Suite struct OwnWritesTests {
    let folder = Folder()

    @Test func aMarkIsClearedOnlyByAPassThatSawAllOfThem() throws {
        let store = try folder.open()
        try store.markBehind(["plan", "library"])
        let seen = try store.behind()
        try store.markBehind(["plan"])
        try store.finishPass(settled: [], caughtUp: seen)
        #expect(try store.behind() == ["plan": 2])
        try store.finishPass(settled: [], caughtUp: ["plan": 2])
        #expect(try store.behind().isEmpty)
    }

    /// Killed after a write was marked: the next launch still knows. Erased:
    /// nothing is left to know about.
    @Test func bothOutliveAKillAndGoWithTheRows() throws {
        var store = try folder.open()
        try store.markBehind(["plan"])
        try store.finishPass(settled: ["m", "m", "n"], caughtUp: [:])
        store = try folder.open()
        #expect(try store.behind() == ["plan": 1])
        #expect(try store.read { try $0.settled() } == ["m", "n"])
        try store.erase()
        store = try folder.open()
        #expect(try store.behind().isEmpty)
        #expect(try store.read { try $0.settled() }.isEmpty)
    }

    @Test func everyFileButOneAccountsGoes() throws {
        try LocalStore.eraseAll(directory: folder.url, except: nil) // No folder yet.
        let mine = try folder.open(), theirs = try folder.open(bob)
        try theirs.close()
        try Data().write(to: folder.url.appendingPathComponent("log-\(bob).sqlite"))
        try LocalStore.eraseAll(directory: folder.url, except: alice.uppercased())
        #expect(folder.files.filter { $0.contains(bob) } == ["log-\(bob).sqlite"], "only this package's files")
        try mine.markBehind(["plan"]) // Still open and whole.
        try mine.close()
        try LocalStore.eraseAll(directory: folder.url, except: nil)
        #expect(folder.files == ["log-\(bob).sqlite"])
    }
}

@Suite struct RecordReadsTests {
    let folder = Folder()

    @Test func theRowsBesideTheViews() async throws {
        let store = try folder.open()
        func set(_ id: String, _ session: String) -> String {
            change("sets", id, owned(#""id": "\#(id)", "session_id": "\#(session)", "exercise_id": "e", "performed_at": "2026-12-08T10:00:00+00:00", "reps": 5"#))
        }
        try await store.take(page([
            change("sessions", "a", owned(#""id": "a", "planned_workout_id": "w1", "ended_at": "2026-12-08T11:00:00+00:00", "session_rpe": 7.5"#)),
            change("sessions", "b", owned(#""id": "b", "planned_workout_id": "w2", "ended_at": null"#)),
            change("sessions", "c", owned(#""id": "c", "planned_workout_id": "w3", "ended_at": "x", "discarded_at": "x""#)),
            set("s1", "a"), set("s2", "a"), set("s3", "c"), change("set_voids", "s2", owned(#""set_id": "s2""#)),
            change("set_notes", "s1", owned(#""set_id": "s1", "note": "Easy""#)),
            change("session_skips", "k2", owned(#""id": "k2", "session_id": "a", "exercise_id": "e", "scope": "warmups", "reason": null, "created_at": "2""#)),
            change("session_skips", "k1", owned(#""id": "k1", "session_id": "a", "exercise_id": "f", "scope": "exercise", "reason": "Sore", "created_at": "1""#)),
            change("exercises", "e", #"{"id": "e", "name": "Squat", "equipment": "barbell"}"#),
            change("planned_workouts", "w3", owned(#""id": "w3", "label": null, "day_index": 2, "discarded_at": "x""#)),
            change("programs", "p", owned(#""id": "p", "name": "Base", "confirmed_at": "x""#)),
            change("programs", "q", owned(#""id": "q", "name": "Draft", "confirmed_at": null"#)),
        ], cursor: #"{"w":"1"}"#, done: true))
        try store.read { r throws in
            // The two ways to read the live sets agree.
            #expect(try r.liveSetRefs().map(\.id) == ["s1"])
            #expect(try r.liveSets(session: "a").map(\.id) == ["s1"])
            #expect(try r.present("sets", among: ["s2", "s3", "nope"]) == ["s2", "s3"])
            #expect(try r.present("sets", among: []) == [])
            #expect(try r.setNotes(["s1", "s2"]) == ["s1": "Easy"])
            #expect(try r.skips(session: "a").map(\.id) == ["k1", "k2"])
            #expect(try r.exercises(["e", "x"]).map(\.equipment) == ["barbell"])
            #expect(try r.days(["w3"]) == [StoredDay(id: "w3", label: nil, day_index: 2)])
            #expect(try r.doneDays(among: ["w1", "w2", "w3"]) == ["w1"])
            #expect(try r.programNames() == ["p": "Base"])
            #expect(try r.sessions(limit: .max).map(\.session_rpe) == [nil, 7.5])
            #expect(try r.groups()["training"]?.midRound == false)
        }
    }
}
