import Foundation
import GRDB
import Testing
@testable import SyncedStore

@Suite struct ApplyTests {
    let folder = Folder()

    @Test func rowsAndCursorAreKeptAsTheServerSentThem() async throws {
        let store = try folder.open()
        let cursor = #"{"e": "3f2a", "v": 8, "w": "1234567", "later": [1.50, "\u00e9"]}"#
        let after = try await store.take(page([
            change("sets", "s1", #"{"id": "s1", "load_kg": 100.250, "big": 12345678901234567890, "note": "caf\u00e9 \"x\"", "new_column": {"a": [null, 1.0]}}"#),
        ], cursor: cursor, done: true))
        #expect(try store.row("sets", "s1") == #"{"id":"s1","load_kg":100.250,"big":12345678901234567890,"note":"caf\u00e9 \"x\"","new_column":{"a":[null,1.0]}}"#)
        #expect(after.cursor == #"{"e":"3f2a","v":8,"w":"1234567","later":[1.50,"\u00e9"]}"#)
        // and from disk
        try store.close()
        #expect(try folder.open().position(of: training) == after)
    }

    @Test func aCompositeKeyIsStoredAsGiven() async throws {
        let store = try folder.open()
        let key = #"["\#(alice)", "2026-12-07", "garmin"]"#
        let escaped = key.replacingOccurrences(of: "\"", with: "\\\"")
        try await store.take(page([change("wellness_daily", escaped, "{}")], cursor: #"{"w":"1"}"#, done: true), body)
        #expect(try store.keys("wellness_daily") == [key])
    }

    @Test func tombstonesDeleteAndOneForAnUnknownRowIsHarmless() async throws {
        let store = try folder.open()
        try await store.take(page([change("sets", "a", "{}"), change("sets", "b", "{}")], cursor: #"{"w":"1"}"#, done: true))
        try await store.take(page([change("sets", "a", nil), change("sets", "never", nil), change("nothing", "a", nil)],
                                  cursor: #"{"w":"2"}"#, done: true))
        #expect(try store.keys("sets") == ["b"])
    }

    @Test func theSameRowTwiceInAPageEndsAsTheLastOne() async throws {
        let store = try folder.open()
        try await store.take(page([
            change("sets", "a", #"{"v": 1}"#), change("sets", "a", nil), change("sets", "a", #"{"v": 2}"#),
            change("sets", "b", #"{"v": 1}"#), change("sets", "b", nil),
        ], cursor: #"{"w":"1"}"#, done: true))
        #expect(try store.row("sets", "a") == #"{"v":2}"#)
        #expect(try store.keys("sets") == ["a"])
    }

    @Test func applyingAPageAgainChangesNothing() async throws {
        let store = try folder.open()
        let one = try page([change("sets", "a", #"{"v": 1}"#), change("sets", "b", nil)], cursor: #"{"w":"1"}"#, done: true)
        try await store.take(one)
        let rows = try store.keys("sets")
        try await store.take(one)
        #expect(try store.keys("sets") == rows)
        #expect(try store.position(of: training).cursor == #"{"w":"1"}"#)
    }

    /// Two requests from one position: whichever is saved second may hold older
    /// rows, so it is not saved.
    @Test func anAnswerThatComesLateIsNotApplied() async throws {
        let store = try folder.open()
        let start = try store.position(of: training)
        _ = try await store.apply(page([change("sets", "a", #"{"v": 2}"#)], cursor: #"{"w":"9"}"#, done: true), to: training, from: start)
        let before = try store.everything()
        await #expect(throws: LocalStoreError.superseded) {
            try await store.apply(page([change("sets", "a", #"{"v": 1}"#)], cursor: #"{"w":"9"}"#, done: true), to: training, from: start)
        }
        await #expect(throws: LocalStoreError.superseded) { try await store.startOver(training, from: start) }
        #expect(try store.everything() == before)
    }

    /// A page fails at each write it makes, in turn: rows, tombstones, the
    /// cursor, the sweep, the finished round. Nothing of it is left, and the
    /// same page then goes in whole.
    @Test(arguments: [
        "BEFORE INSERT ON synced_rows WHEN NEW.k = 'n1'",
        "BEFORE UPDATE ON synced_rows WHEN NEW.k = 'n2'",
        "BEFORE DELETE ON synced_rows WHEN OLD.k = 'n3'",
        "BEFORE INSERT ON synced_rows WHEN NEW.k = 'n4'",
        "BEFORE UPDATE OF cursor ON stream_groups",
        "BEFORE DELETE ON synced_rows WHEN OLD.k = 'old'",
        "BEFORE UPDATE OF synced_at ON stream_groups",
    ])
    func aPageThatFailsAnywhereLeavesNothing(_ event: String) async throws {
        let store = try folder.open()
        try await store.take(page([change("sets", "old", "{}"), change("sets", "n2", #"{"v": 1}"#), change("sets", "n3", "{}")],
                                  cursor: #"{"w":"1"}"#, done: true))
        try await store.take(resetPage())
        let next = try page([change("sets", "n1", "{}"), change("sets", "n2", #"{"v": 2}"#), change("sets", "n3", nil), change("sets", "n4", "{}")],
                            cursor: #"{"w":"2"}"#, done: true)
        let before = try store.everything()

        try await store.db.write { try $0.execute(sql: "CREATE TRIGGER boom \(event) BEGIN SELECT RAISE(ABORT, 'disk full'); END") }
        await #expect(throws: DatabaseError.self) { try await store.take(next) }
        #expect(try store.everything() == before)
        try store.close()

        let again = try folder.open()
        #expect(try again.everything() == before)
        try await again.db.write { try $0.execute(sql: "DROP TRIGGER boom") }
        try await again.take(next)
        #expect(try again.keys("sets") == ["n1", "n2", "n4"])
    }

    @Test func aCancelledSaveLeavesNothing() async throws {
        let store = try folder.open()
        let start = try store.position(of: training)
        let one = try page([change("sets", "a", "{}")], cursor: #"{"w":"1"}"#, done: true)
        let save = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await store.apply(one, to: training, from: start)
        }
        save.cancel()
        await #expect(throws: (any Error).self) { try await save.value }
        #expect(try store.keys("sets") == [] && store.position(of: training) == start)
    }
}

@Suite struct RereadTests {
    let folder = Folder()

    /// Contract section 2, the equivalent form: the old rows stay readable, as
    /// of their own time, until the round from {} is done; then what it did not
    /// deliver goes. Restarts in between change nothing.
    @Test func aResetKeepsTheOldRowsUntilTheNewRoundIsDone() async throws {
        var store = try folder.open()
        try await store.take(page([change("sets", "kept", #"{"v": 1}"#), change("sets", "gone", "{}")], cursor: #"{"w":"1"}"#, done: true, at: "T1"))
        try await store.take(page([change("bodyweight_log", "bw", "{}")], cursor: #"{"w":"1"}"#, done: true, at: "T1"), body)

        let restarted = try await store.take(resetPage())
        #expect(restarted.isStart && !restarted.midRound)
        #expect(try store.keys("sets") == ["gone", "kept"])
        #expect(try store.state(of: training) == GroupState(syncedAt: "T1", rereading: true))

        try await store.take(page([change("sets", "kept", #"{"v": 2}"#)], cursor: #"{"w":"0","t":"5"}"#, done: false))
        try store.close()
        store = try folder.open()
        #expect(try store.position(of: training).midRound)
        #expect(try store.keys("sets") == ["gone", "kept"])
        try await store.take(page([change("sets", "new", "{}")], cursor: #"{"w":"7"}"#, done: true, at: "T2"))
        #expect(try store.keys("sets") == ["kept", "new"])
        #expect(try store.row("sets", "kept") == #"{"v":2}"#)
        #expect(try store.state(of: training) == GroupState(syncedAt: "T2", rereading: false))
        #expect(try store.keys("bodyweight_log") == ["bw"], "another group's rows are not this reset's")
    }

    @Test func aSecondResetInsideTheReReadStillSweeps() async throws {
        let store = try folder.open()
        try await store.take(page([change("sets", "old", "{}")], cursor: #"{"w":"1"}"#, done: true))
        try await store.take(resetPage("epoch"))
        try await store.take(page([change("sets", "half", "{}")], cursor: #"{"w":"0","t":"5"}"#, done: false))
        try await store.take(resetPage("retention"))
        try await store.take(page([change("sets", "whole", "{}")], cursor: #"{"w":"3"}"#, done: true))
        #expect(try store.keys("sets") == ["whole"])
    }

    @Test func anIncrementalRoundSweepsNothing() async throws {
        let store = try folder.open()
        try await store.take(page([change("sets", "a", "{}")], cursor: #"{"w":"1"}"#, done: true))
        try await store.take(page([], cursor: #"{"w":"2"}"#, done: true))
        #expect(try store.keys("sets") == ["a"])
    }

    /// The first round is not finished: the rows are real, but "empty" is not.
    @Test func aFirstRoundClaimsNothingUntilItIsDone() async throws {
        let store = try folder.open()
        #expect(try store.state(of: training) == nil)
        try await store.take(page([change("sets", "a", "{}")], cursor: #"{"w":"0","t":"5"}"#, done: false))
        #expect(try store.state(of: training) == GroupState(syncedAt: nil, rereading: true, midRound: true))
        #expect(try store.keys("sets") == ["a"])
    }

    @Test func droppingTheCursorReReadsAndSweepsToo() async throws {
        let store = try folder.open()
        let after = try await store.take(page([change("sets", "old", "{}")], cursor: #"{"w":"1"}"#, done: true))
        let start = try await store.startOver(training, from: after)
        #expect(start.isStart)
        #expect(try store.keys("sets") == ["old"])
        try await store.take(page([change("sets", "new", "{}")], cursor: #"{"w":"2"}"#, done: true))
        #expect(try store.keys("sets") == ["new"])
    }

    /// An app update regroups the streams. A cursor covers only the list it was
    /// issued for, so both groups start again, and no row is missing after.
    @Test func aChangedStreamListStartsAgain() async throws {
        let store = try folder.open()
        let old = StreamGroup("training", ["my_training", "my_prefs"])
        try await store.take(page([change("sets", "s", "{}"), change("exercise_prefs", "p", "{}")], cursor: #"{"w":"1"}"#, done: true), old)
        let prefs = StreamGroup("prefs", ["my_prefs"])
        #expect(try store.position(of: training).isStart)
        #expect(try store.keys("sets") == ["s"], "still readable")
        // prefs first: its row is now prefs', so training's sweep leaves it
        try await store.take(page([change("exercise_prefs", "p", "{}")], cursor: #"{"w":"2"}"#, done: true), prefs)
        try await store.take(page([change("sets", "s", "{}")], cursor: #"{"w":"2"}"#, done: true))
        #expect(try store.keys("sets") == ["s"] && store.keys("exercise_prefs") == ["p"])
        #expect(try !store.position(of: training).isStart)
        // A page asked for with the old list does not go in under the new one.
        let now = try store.position(of: training)
        await #expect(throws: LocalStoreError.superseded) {
            try await store.apply(page([], cursor: #"{"w":"3"}"#, done: true), to: old, from: now)
        }
    }

    @Test func aGroupNoLongerPulledIsForgottenOnRequestOnly() async throws {
        let store = try folder.open()
        try await store.take(page([change("sets", "s", "{}")], cursor: #"{"w":"1"}"#, done: true))
        try await store.take(page([change("bodyweight_log", "b", "{}")], cursor: #"{"w":"1"}"#, done: true), body)
        try await store.forgetGroups(except: [training, body])
        #expect(try store.keys("bodyweight_log") == ["b"])
        try await store.forgetGroups(except: [training])
        #expect(try store.keys("bodyweight_log") == [] && store.keys("sets") == ["s"])
        #expect(try store.state(of: body) == nil)
    }
}
