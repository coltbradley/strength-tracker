import Foundation
import Testing
import CoreBridge
@testable import StrengthStore

// The per-exercise preference record (ST-153): pwa/src/lib/exercisePrefsSync.ts
// and settings.ts are the reference for every rule here.

private let owner = "00000000-0000-4000-8000-0000000000a1"
private let t0 = ISOTime.date("2026-12-08T10:00:00.000Z")!

private func row(_ id: String, at: String, bar: Double? = nil, entry: String? = nil, style: String? = nil) -> ExercisePrefRow {
    ExercisePrefRow(exerciseId: id, barKg: bar, loadEntry: entry, loadStyle: style, updatedAt: at)
}

@Suite struct ExercisePrefRecordTests {
    @Test func theUpsertCarriesEveryColumnNullsIncluded() throws {
        let u = ExercisePrefUpsert(userId: owner, exerciseId: "Leg_Press", pref: ExercisePref(barKg: 45, loadStyle: "plates"),
                                   updatedAt: "2026-12-08T10:00:00.000Z")
        let json = String(data: try jsonEncoder.encode(u), encoding: .utf8)!
        #expect(json == #"{"bar_kg":45,"exercise_id":"Leg_Press","load_entry":null,"load_step_kg":null,"load_style":"plates","load_unit":null,"rest_seconds":null,"updated_at":"2026-12-08T10:00:00.000Z","user_id":"\#(owner)"}"#)
        // A tombstone is every value null, never a missing key.
        let tomb = ExercisePrefUpsert(userId: owner, exerciseId: "x", pref: nil, updatedAt: "2026-12-08T10:00:00.000Z")
        let obj = try JSONSerialization.jsonObject(with: jsonEncoder.encode(tomb)) as! [String: Any]
        #expect(obj.count == 9)
        for k in ["bar_kg", "rest_seconds", "load_step_kg", "load_unit", "load_entry", "load_style"] {
            #expect(obj[k] is NSNull)
        }
    }

    @Test func valuesOutOfRangeAreDroppedNotClamped() {
        let p = ExercisePref(barKg: 501, restSeconds: 3601, loadStepKg: 0, loadUnit: "st", loadEntry: "both",
                             loadStyle: "pins").validated
        #expect(p.isEmpty)
        let q = ExercisePref(barKg: 0, restSeconds: 0, loadStepKg: 100, loadUnit: "lb", loadEntry: "per_side",
                             loadStyle: "stack").validated
        #expect(q == ExercisePref(barKg: 0, restSeconds: 0, loadStepKg: 100, loadUnit: "lb", loadEntry: "per_side",
                                  loadStyle: "stack"))
    }

    @Test func aServerRowDecodesNumericAndNulls() throws {
        let data = Data(#"[{"exercise_id":"a","bar_kg":20.41,"rest_seconds":90,"load_step_kg":null,"load_unit":null,"load_entry":"per_side","load_style":null,"updated_at":"2026-12-08T10:00:00.123456+00:00"}]"#.utf8)
        let rows = try JSONDecoder().decode([ExercisePrefRow].self, from: data)
        #expect(ExercisePrefs.rowToPref(rows[0]) == ExercisePref(barKg: 20.41, restSeconds: 90, loadEntry: "per_side"))
        // Microseconds compare at the millisecond, as Date.parse does.
        #expect(ExercisePrefs.ms(rows[0].updatedAt) == ExercisePrefs.ms("2026-12-08T10:00:00.123Z"))
        #expect(ExercisePrefs.rowToPref(row("b", at: "2026-12-08T10:00:00.000Z")) == nil)
    }

    @Test func tiesBreakOnValuesLikeTheTrigger() {
        // absent < any value; numbers numerically, then the strings.
        #expect(ExercisePrefs.comparePrefValues(ExercisePref(barKg: 0), nil) > 0)
        #expect(ExercisePrefs.comparePrefValues(ExercisePref(barKg: 20), ExercisePref(barKg: 25)) < 0)
        #expect(ExercisePrefs.comparePrefValues(ExercisePref(barKg: 20, restSeconds: 90), ExercisePref(barKg: 20)) > 0)
        #expect(ExercisePrefs.comparePrefValues(ExercisePref(loadEntry: "total"), ExercisePref(loadEntry: "per_side")) > 0)
        #expect(ExercisePrefs.comparePrefValues(ExercisePref(loadStyle: "stack"), ExercisePref(loadStyle: "stack")) == 0)
    }

    @Test func stampsStayOrderedWithinOneMillisecond() {
        let a = ExercisePrefs.nextStamp(nil, now: t0)
        #expect(a == "2026-12-08T10:00:00.000Z")
        #expect(ExercisePrefs.nextStamp(a, now: t0) == "2026-12-08T10:00:00.001Z")
        // A stamp beyond the server's bound is ignored, never built on.
        let far = ISOTime.string(t0.addingTimeInterval(3 * 86_400))
        #expect(ExercisePrefs.nextStamp(far, now: t0) == "2026-12-08T10:00:00.000Z")
    }
}

@Suite struct ExercisePrefMergeTests {
    let now = t0

    @Test func aNewerServerRowWinsTombstonesIncluded() {
        let local = ExercisePrefsState(prefs: ["a": ExercisePref(barKg: 20), "b": ExercisePref(barKg: 15)],
                                       stamps: ["a": "2026-12-08T09:00:00.000Z", "b": "2026-12-08T09:00:00.000Z"])
        let r = ExercisePrefs.merge(local, remote: [row("a", at: "2026-12-08T09:30:00.000Z", bar: 25),
                                                    row("b", at: "2026-12-08T09:30:00.000Z")], now: now)
        #expect(r.state.prefs == ["a": ExercisePref(barKg: 25)])
        #expect(r.state.stamps["b"] == "2026-12-08T09:30:00.000Z")
        #expect(r.uploads.isEmpty)
    }

    @Test func aNewerDeviceStampIsKeptAndUploaded() {
        let local = ExercisePrefsState(prefs: ["a": ExercisePref(loadEntry: "per_side")],
                                       stamps: ["a": "2026-12-08T09:45:00.000Z"])
        let r = ExercisePrefs.merge(local, remote: [row("a", at: "2026-12-08T09:30:00.000Z", entry: "total")], now: now)
        #expect(r.state.prefs["a"] == ExercisePref(loadEntry: "per_side"))
        #expect(r.uploads == [PrefUpload(exerciseId: "a", pref: ExercisePref(loadEntry: "per_side"),
                                         updatedAt: "2026-12-08T09:45:00.000Z")])
    }

    @Test func aLocalTombstoneNewerThanTheServerUploadsTheClear() {
        let local = ExercisePrefsState(prefs: [:], stamps: ["a": "2026-12-08T09:45:00.000Z"])
        let r = ExercisePrefs.merge(local, remote: [row("a", at: "2026-12-08T09:30:00.000Z", bar: 20)], now: now)
        #expect(r.state.prefs["a"] == nil)
        #expect(r.uploads == [PrefUpload(exerciseId: "a", pref: nil, updatedAt: "2026-12-08T09:45:00.000Z")])
    }

    @Test func equalStampsConvergeOnTheSameWinner() {
        let at = "2026-12-08T09:30:00.000Z"
        let mineLoses = ExercisePrefs.merge(ExercisePrefsState(prefs: ["a": ExercisePref(barKg: 15)], stamps: ["a": at]),
                                            remote: [row("a", at: at, bar: 20)], now: now)
        #expect(mineLoses.state.prefs["a"] == ExercisePref(barKg: 20))
        #expect(mineLoses.uploads.isEmpty)
        let mineWins = ExercisePrefs.merge(ExercisePrefsState(prefs: ["a": ExercisePref(barKg: 25)], stamps: ["a": at]),
                                           remote: [row("a", at: at, bar: 20)], now: now)
        #expect(mineWins.state.prefs["a"] == ExercisePref(barKg: 25))
        #expect(mineWins.uploads.count == 1)
        let same = ExercisePrefs.merge(ExercisePrefsState(prefs: ["a": ExercisePref(barKg: 20)], stamps: ["a": at]),
                                       remote: [row("a", at: at, bar: 20)], now: now)
        #expect(same.uploads.isEmpty)
    }

    @Test func aPrefTheServerNeverSawIsUploadedAndStampedIfUnstamped() {
        let local = ExercisePrefsState(prefs: ["a": ExercisePref(barKg: 20), "b": ExercisePref(barKg: 0)],
                                       stamps: ["a": "2026-12-08T09:00:00.000Z"])
        let r = ExercisePrefs.merge(local, remote: [], now: now)
        #expect(r.uploads == [PrefUpload(exerciseId: "a", pref: ExercisePref(barKg: 20), updatedAt: "2026-12-08T09:00:00.000Z"),
                              PrefUpload(exerciseId: "b", pref: ExercisePref(barKg: 0), updatedAt: "2026-12-08T10:00:00.000Z")])
        #expect(r.state.stamps["b"] == "2026-12-08T10:00:00.000Z")
    }

    @Test func anUnstampedOrFutureDevicePrefLosesToAnyServerRow() {
        let future = ISOTime.string(now.addingTimeInterval(2 * 86_400))
        let local = ExercisePrefsState(prefs: ["a": ExercisePref(barKg: 15), "b": ExercisePref(barKg: 15)],
                                       stamps: ["b": future])
        let r = ExercisePrefs.merge(local, remote: [row("a", at: "2026-01-01T00:00:00.000Z", bar: 20),
                                                    row("b", at: "2026-01-01T00:00:00.000Z", bar: 20)], now: now)
        #expect(r.state.prefs == ["a": ExercisePref(barKg: 20), "b": ExercisePref(barKg: 20)])
        #expect(r.uploads.isEmpty)
    }

    @Test func aDeviceTombstoneTheServerNeverSawNeedsNothing() {
        let r = ExercisePrefs.merge(ExercisePrefsState(prefs: [:], stamps: ["a": "2026-12-08T09:00:00.000Z"]),
                                    remote: [], now: now)
        #expect(r.uploads.isEmpty)
    }
}

@Suite struct ExercisePrefStoreTests {
    @Test func aChangeAndItsUploadLandTogether() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        #expect(try store.update("Leg_Press", now: t0) { $0.barKg = 45; $0.loadStyle = "plates" })
        #expect(store.pref("Leg_Press") == ExercisePref(barKg: 45, loadStyle: "plates"))
        #expect(store.state().stamps["Leg_Press"] == "2026-12-08T10:00:00.000Z")
        let queued = try log.all()
        #expect(queued.count == 1)
        #expect(queued[0].name == .setExercisePref)
        #expect(queued[0].entityId == "Leg_Press")
        #expect(queued[0].sessionId == nil)
        let args = try JSONSerialization.jsonObject(with: queued[0].args) as! [String: Any]
        #expect(args["user_id"] as? String == owner)
        #expect(args["bar_kg"] as? Double == 45)
        #expect(args["load_entry"] is NSNull)
        #expect(args["updated_at"] as? String == "2026-12-08T10:00:00.000Z")
    }

    @Test func rechoosingWhatIsChosenIsNotAChange() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("a", now: t0) { $0.loadEntry = "per_side" }
        #expect(try store.update("a", now: t0) { $0.loadEntry = "per_side" } == false)
        #expect(try log.all().count == 1)
    }

    @Test func clearingWritesATombstoneAndKeepsTheStamp() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("a", now: t0) { $0.restSeconds = 180 }
        try store.clear("a", now: t0)
        #expect(store.state().prefs["a"] == nil)
        #expect(store.state().stamps["a"] == "2026-12-08T10:00:00.001Z")
        let last = try JSONSerialization.jsonObject(with: try log.all().last!.args) as! [String: Any]
        #expect(last["rest_seconds"] is NSNull)
        #expect(last["updated_at"] as? String == "2026-12-08T10:00:00.001Z")
    }

    @Test func theEnvelopeIsSetExercisePrefV1WithTheRowAsArgs() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("a", now: t0) { $0.loadStyle = "stack" }
        let m = try log.all()[0]
        let env = try #require(MutationEnvelopes.envelope(for: m, replacementSetId: nil, client: ["platform": "ios"]))
        #expect(env["name"] as? String == "set_exercise_pref")
        #expect(env["version"] as? Int == 1)
        let args = env["args"] as! [String: Any]
        #expect(Set(args.keys) == ["user_id", "exercise_id", "bar_kg", "rest_seconds", "load_step_kg", "load_unit",
                                   "load_entry", "load_style", "updated_at"])
        #expect(args["load_style"] as? String == "stack")
    }

    @Test func pendingKeysNameWaitingUploadsOnly() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("a", now: t0) { $0.barKg = 20 }
        try store.update("b", now: t0) { $0.barKg = 15 }
        let b = try log.all().first { $0.entityId == "b" }!
        try log.markAcked(b.mutationId)
        #expect(try store.pendingKeys() == [ExercisePrefs.pendingKey("a", "2026-12-08T10:00:00.000Z")])
    }

    @Test func aRefusedPrefIsForgottenOnlyIfItIsStillTheOneRefused() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("gone", now: t0) { $0.barKg = 20 }
        try store.update("changed", now: t0) { $0.barKg = 20 }
        for m in try log.all() {
            try log.markDead(m.mutationId, error: MutationError(message: "fk", code: "23503", status: 409))
        }
        // "changed" was chosen again after its refused upload.
        try store.update("changed", now: t0.addingTimeInterval(1)) { $0.barKg = 25 }
        try store.dropRefused()
        #expect(store.state().prefs["gone"] == nil)
        #expect(store.state().stamps["gone"] == nil)
        #expect(store.pref("changed") == ExercisePref(barKg: 25))
    }

    @Test func anotherAccountOnThisPhoneNeverSeesThem() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try ExercisePrefStore(log: MutationLog(directory: dir, ownerId: owner)).update("a", now: t0) { $0.barKg = 15 }
        let other = ExercisePrefStore(log: try MutationLog(directory: dir, ownerId: "00000000-0000-4000-8000-0000000000a2"))
        #expect(other.state() == ExercisePrefsState())
        #expect(try other.log.all().isEmpty)
    }
}
