import Foundation
import GRDB
import Testing
@testable import SyncedStore

private let plan = StreamGroup("plan", ["my_config", "my_plan"])
private let user = #""user_id": "\#(alice)""#

private func zone(_ name: String) -> String { change("user_config", alice, #"{\#(user), "tz": "\#(name)"}"#) }
private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

/// The day of one lift, and the program it is in.
private func planned(_ id: String, _ day: String, program: String = "p", index: Int = 0) -> String {
    change("planned_workouts", id, #"{"id": "\#(id)", \#(user), "program_id": "\#(program)", "day_index": \#(index), "scheduled_date": "\#(day)", "is_template": false}"#)
}

/// What the recording cannot show: the parts of a read that are not the view.
@Suite struct LocalReadsTests {
    let folder = Folder()

    @Test func theDayIsTheAccounts() async throws {
        let store = try folder.open()
        let noon = date("2026-12-08T12:00:00Z")
        func today() throws -> String { try store.read(now: noon) { try $0.today() } }
        #expect(try today() == "2026-12-08")
        try await store.take(page([change("app_config", "tz", #"{"key": "tz", "value": "Pacific/Kiritimati"}"#)], cursor: #"{"w":"1"}"#, done: true), plan)
        #expect(try today() == "2026-12-09")
        try await store.take(page([zone("Pacific/Pago_Pago")], cursor: #"{"w":"2"}"#, done: true), plan)
        #expect(try today() == "2026-12-08")
        #expect(try store.read(now: date("2026-12-08T10:59:59Z")) { try $0.today() } == "2026-12-07")
    }

    /// Another zone could be the wrong day, so there is no answer, and what does
    /// not depend on the day still has one.
    @Test func aZoneThisDeviceDoesNotKnowIsNotGuessed() async throws {
        let store = try folder.open()
        try await store.take(page([zone("Mars/Olympus_Mons")], cursor: #"{"w":"1"}"#, done: true), plan)
        #expect(throws: LocalStoreError.unknownTimeZone("Mars/Olympus_Mons")) { try store.read { try $0.disruptions() } }
        #expect(try store.read { try $0.disruptionProposals() } == [])
    }

    @Test func aMomentIsPrintedAsPostgresPrintsIt() {
        #expect(LocalReads.stamp(date("2026-12-08T10:15:02Z")) == "2026-12-08T10:15:02+00:00")
        #expect(LocalReads.stamp(date("2026-12-08T10:15:02Z") + 0.25) == "2026-12-08T10:15:02.25+00:00")
        #expect(LocalReads.stamp(date("2026-12-08T10:15:02Z") + 0.012_345) == "2026-12-08T10:15:02.012345+00:00")
        #expect(LocalReads.stamp(date("1969-12-31T23:59:59Z") + 0.5) == "1969-12-31T23:59:59.5+00:00")
    }

    @Test func aWeekLeavesOutAProgramNobodyApproved() async throws {
        let store = try folder.open()
        try await store.take(page([
            change("programs", "p", #"{"id": "p", \#(user), "confirmed_at": "2026-12-01T00:00:00+00:00"}"#),
            change("programs", "q", #"{"id": "q", \#(user), "confirmed_at": null}"#),
            planned("late", "2026-12-09"), planned("second", "2026-12-08", index: 1), planned("first", "2026-12-08"),
            planned("proposed", "2026-12-08", program: "q"), planned("next week", "2026-12-14"),
        ], cursor: #"{"w":"1"}"#, done: true), plan)
        try store.read { r throws in
            #expect(try r.planWorkouts(from: "2026-12-07", to: "2026-12-13").map(\.id) == ["first", "second", "late"])
            #expect(try r.planWorkouts(from: "2026-12-07", to: "2026-12-13", unconfirmed: true).map(\.id) == ["first", "proposed", "second", "late"])
        }
    }

    @Test func orderAndRange() async throws {
        let store = try folder.open()
        func act(_ id: String, _ at: String) -> String { change("activities", id, #"{"id": "\#(id)", \#(user), "started_at": "\#(at)"}"#) }
        func scale(_ id: String, _ at: String) -> String { change("bodyweight_log", id, #"{"id": "\#(id)", \#(user), "measured_at": "\#(at)", "weight_kg": 80}"#) }
        try await store.take(page([
            act("a", "2026-12-08T07:00:00+00:00"), act("b", "2026-12-08T07:00:00.5+00:00"), act("c", "2026-12-09T07:00:00+00:00"),
            scale("x", "2026-12-08T07:00:00.5+00:00"), scale("y", "2026-12-08T07:00:00+00:00"), scale("z", "2026-12-08T06:59:59.9+00:00"),
        ], cursor: #"{"w":"1"}"#, done: true), plan)
        try store.read { r throws in
            #expect(try r.activities(limit: 2).map(\.id) == ["c", "b"])
            #expect(try r.activities(from: date("2026-12-08T07:00:00Z"), to: date("2026-12-09T07:00:00Z")).map(\.id) == ["a", "b"])
            #expect(try r.bodyweights(since: date("2026-12-08T07:00:00Z")).map(\.source_id) == ["y", "x"])
            #expect(try r.activity("b")?.started_at == "2026-12-08T07:00:00.5+00:00" && r.activity("d") == nil)
        }
    }
}

@Suite struct UpdatesTests {
    let folder = Folder()

    private func set(_ id: String, _ reps: Int) -> String {
        change("sets", id, #"{"id": "\#(id)", \#(user), "session_id": "s", "set_index": 0, "reps": \#(reps)}"#)
    }

    @Test func aPageThatChangesTheAnswerIsFollowed() async throws {
        let store = try folder.open()
        var answers = store.updates { try $0.liveSets(session: "s").map(\.reps) }.makeAsyncIterator()
        #expect(try await answers.next() == [])
        try await store.take(page([change("sessions", "s", #"{"id": "s", \#(user)}"#), set("a", 5)], cursor: #"{"w":"1"}"#, done: true))
        #expect(try await answers.next() == [5])
        // Another table, the same row again, then a void: only the last is news.
        try await store.take(page([set("a", 5), change("set_notes", "a", #"{"set_id": "a", \#(user)}"#)], cursor: #"{"w":"2"}"#, done: true))
        try await store.take(page([change("set_voids", "a", #"{"set_id": "a", \#(user)}"#)], cursor: #"{"w":"3"}"#, done: true))
        #expect(try await answers.next() == [])
    }

    @Test func aReadThatFailsEndsIt() async throws {
        let store = try folder.open()
        try await store.take(page([zone("Mars/Olympus_Mons")], cursor: #"{"w":"1"}"#, done: true), plan)
        await #expect(throws: LocalStoreError.unknownTimeZone("Mars/Olympus_Mons")) {
            for try await _ in store.updates({ try $0.activeAdaptations() }) {}
        }
    }

    /// Signing out: the screen's task is cancelled, then the file goes.
    @Test func aStoreThatWasFollowedCanBeErased() async throws {
        let store = try folder.open()
        let screen = Task { for try await _ in store.updates({ try $0.sessions(limit: 5) }) {} }
        try await store.take(page([change("sessions", "s", #"{"id": "s", \#(user)}"#)], cursor: #"{"w":"1"}"#, done: true))
        screen.cancel()
        try await screen.value
        try store.erase()
        #expect(folder.files == [])
    }
}
