// The exact payloads the native app queues, written to
// native/fixtures/write-payloads.json and replayed against the real migration
// chain by scripts/native-payload-replay.test.mjs (PGlite). This test fails
// when the committed fixture no longer matches what the code produces; set
// UPDATE_NATIVE_FIXTURES=1 to rewrite it.

import CoreBridge
import Foundation
import Testing
@testable import StrengthStore

private let fixtureURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("fixtures/write-payloads.json")

private let session = "00000000-0000-4000-8000-0000000000b1"
private let at = "2026-12-06T10:00:00.000Z"

private func row(_ id: String, ex: String, index: Int, typed: Double, unit: LoadUnit, entry: LoadEntryMode, reps: Int,
                 rx: String? = nil, type: SetType = .working, rest: Int? = nil, rpe: Double? = nil, duration: Int? = nil) throws -> SetRow {
    let b = try buildSetLoad(typedValue: typed, typedUnit: unit, loadEntry: entry)
    return SetRow(id: id, sessionId: session, exerciseId: ex, prescriptionId: rx, setIndex: index, setType: type,
                  loadKg: b.loadKg, reps: reps, performedAt: at, restSecondsActual: rest, loadEntry: b.loadEntry.rawValue,
                  enteredLoad: b.enteredLoad, enteredUnit: b.enteredUnit?.rawValue, rpe: rpe, durationSeconds: duration)
}

/// Every write kind the app makes, in queue order.
func fixtureLog() throws -> MutationLog {
    let log = try MutationLog.inMemory(ownerId: "00000000-0000-4000-8000-0000000000a1")
    try SessionWrites.startSession(log, SessionInsert(id: session, plannedWorkoutId: "00000000-0000-4000-8000-0000000000c1", startedAt: at))
    let kg = try row("00000000-0000-4000-8000-000000000101", ex: "Barbell_Squat", index: 0, typed: 60, unit: .kg, entry: .total,
                     reps: 15, rx: "00000000-0000-4000-8000-0000000000e1", type: .warmup)
    try SessionWrites.logSet(log, kg)
    try SessionWrites.logSet(log, try row("00000000-0000-4000-8000-000000000102", ex: "Barbell_Squat", index: 1, typed: 225, unit: .lb,
                                          entry: .total, reps: 5, rest: 180, rpe: 8.5))
    try SessionWrites.logSet(log, try row("00000000-0000-4000-8000-000000000103", ex: "Dumbbell_Row", index: 0, typed: 65, unit: .lb,
                                          entry: .perSide, reps: 12))
    try SessionWrites.logSet(log, try row("00000000-0000-4000-8000-000000000104", ex: "Pullups", index: 0, typed: 0, unit: .kg,
                                          entry: .total, reps: 8))
    try SessionWrites.logSet(log, try row("00000000-0000-4000-8000-000000000105", ex: "Dumbbell_Row", index: 1, typed: 24, unit: .kg,
                                          entry: .total, reps: 0, duration: 45))
    try SessionWrites.setNote(log, sessionId: session, setId: kg.id, note: "Felt fast", now: ISOTime.date("2026-12-06T10:05:00.000Z")!)
    let fixed = try buildSetLoad(typedValue: 62.5, typedUnit: .kg, loadEntry: .total)
    try SessionWrites.correct(log, original: kg, built: fixed, reps: 15, setType: .warmup, rpe: nil, note: "Fixed load",
                              now: ISOTime.date("2026-12-06T10:06:00.000Z")!)
    try SessionWrites.finish(log, sessionId: session, endedAt: ISOTime.date("2026-12-06T11:00:00.000Z")!, sessionRpe: 7,
                             bodyweightKg: 81.65, skips: [
        SessionSkipInsert(sessionId: session, prescriptionId: nil, exerciseId: "Face_Pull", scope: .exercise, reason: "Shoulder tight"),
        SessionSkipInsert(sessionId: session, prescriptionId: "00000000-0000-4000-8000-0000000000e1", exerciseId: "Barbell_Squat",
                          scope: .warmups, reason: nil),
    ])
    try SessionWrites.checkIn(log, CheckinInsert(id: "00000000-0000-4000-8000-000000000201",
                                                 userId: "00000000-0000-4000-8000-0000000000a1",
                                                 recordedAt: "2026-12-06T08:00:00.000Z", note: "  Legs heavy  ",
                                                 energy: 3, tags: ["slept_badly", "unusually_sore"]))
    // Pain: a new left-knee episode, then a second report that threads onto it
    // (found through the still-queued insert) and says how much it hurts, then "cleared up".
    var ids = ["00000000-0000-4000-8000-000000000301", "00000000-0000-4000-8000-000000000302",
               "00000000-0000-4000-8000-000000000303", "00000000-0000-4000-8000-000000000304"].makeIterator()
    let owner = "00000000-0000-4000-8000-0000000000a1"
    let first = Injuries.checkinWrites(ownerId: owner, now: "2026-12-06T08:30:00.000Z", today: "2026-12-06", note: nil,
                                       tags: ["pain"], energy: nil, pain: PainAnswer(region: "Knee", side: .left, impact: .modified),
                                       injuries: [], newId: { ids.next()! })
    try SessionWrites.checkIn(log, episode: first.episode, checkin: first.checkin)
    let second = Injuries.checkinWrites(ownerId: owner, now: "2026-12-06T09:30:00.000Z", today: "2026-12-06", note: "Sharp on stairs",
                                        tags: ["pain", "slept_badly"], energy: 2,
                                        pain: PainAnswer(region: "Knee", side: .left, impact: .stopped, number: 4),
                                        injuries: Injuries.withPending([], log: log), newId: { ids.next()! })
    try SessionWrites.checkIn(log, episode: second.episode, checkin: second.checkin, painCheck: second.painCheck)
    try SessionWrites.closeEpisode(log, id: "00000000-0000-4000-8000-000000000301", on: "2026-12-06")
    // Exercise prefs (ST-153): a base weight, a convention and a rest, then
    // the base weight cleared again (a tombstone: every value null).
    let prefs = ExercisePrefStore(log: log)
    try prefs.update("Barbell_Squat", now: ISOTime.date("2026-12-06T09:00:00.000Z")!) { $0.barKg = 15 }
    try prefs.update("Dumbbell_Row", now: ISOTime.date("2026-12-06T09:01:00.000Z")!) {
        $0.loadEntry = "total"
        $0.restSeconds = 90
    }
    try prefs.clear("Barbell_Squat", now: ISOTime.date("2026-12-06T09:02:00.000Z")!)
    // Bodyweight (ST-154): a weigh-in on a rest day, corrected while still
    // queued (its edit waits behind it), and a second one removed.
    try Bodyweight.record(log, weightKg: 82, measuredAt: ISOTime.date("2026-12-05T07:00:00.000Z")!,
                          id: "00000000-0000-4000-8000-000000000501")
    try Bodyweight.edit(log, id: "00000000-0000-4000-8000-000000000501", weightKg: 81.8)
    try Bodyweight.record(log, weightKg: 80, measuredAt: ISOTime.date("2026-12-04T07:00:00.000Z")!,
                          id: "00000000-0000-4000-8000-000000000502")
    try Bodyweight.remove(log, id: "00000000-0000-4000-8000-000000000502")
    // Names: the workout's own, and a run's, given and then taken back.
    try SessionWrites.renameSession(log, Rename(id: session, name: "Heavy day", shows: "Heavy day", was: "A"))
    let run = "00000000-0000-4000-8000-000000000601"
    try SessionWrites.renameActivity(log, Rename(id: run, name: "Canyon loop", shows: "Canyon loop", was: "Morning Run"))
    try SessionWrites.renameActivity(log, Rename(id: run, name: nil, shows: "Morning Run", was: "Canyon loop"))
    return log
}

/// Random client ids become stable placeholders, in order of appearance.
func normalised(_ log: MutationLog) throws -> Data {
    var map: [String: String] = [:]
    let uuid = try NSRegularExpression(pattern: "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    func norm(_ s: String) -> String {
        var out = s
        for m in uuid.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            let r = Range(m.range, in: s)!
            let id = String(s[r])
            if id.hasPrefix("00000000-0000-4000-8000-") { continue }
            let p = map[id] ?? String(format: "00000000-0000-4000-9000-%012d", map.count + 1)
            map[id] = p
            out.replaceSubrange(Range(m.range, in: out)!, with: p)
        }
        return out
    }
    let rows: [[String: Any]] = try log.all().map { m in
        let args = norm(String(data: m.args, encoding: .utf8)!)
        var o: [String: Any] = ["name": m.name.rawValue, "args": try JSONSerialization.jsonObject(with: Data(args.utf8))]
        // Only the session patch sends its queue time (the per-field LWW stamp).
        if m.name == .patchSession { o["created_at"] = m.createdAt }
        return o
    }
    return try JSONSerialization.data(withJSONObject: ["format": 1, "mutations": rows], options: [.prettyPrinted, .sortedKeys])
}

@Test func writePayloadFixtureIsCurrent() throws {
    let produced = try normalised(try fixtureLog())
    if ProcessInfo.processInfo.environment["UPDATE_NATIVE_FIXTURES"] == "1" {
        try produced.write(to: fixtureURL)
    }
    let committed = try Data(contentsOf: fixtureURL)
    let a = try JSONSerialization.jsonObject(with: produced) as! NSDictionary
    let b = try JSONSerialization.jsonObject(with: committed) as! NSDictionary
    #expect(a == b, "native/fixtures/write-payloads.json is stale: UPDATE_NATIVE_FIXTURES=1 swift test")
}

// The same queue as apply_mutation envelopes (native/fixtures/write-mutations.json),
// replayed through the dispatcher by scripts/native-payload-replay.test.mjs,
// including a run with every public table's write grants revoked (M5).
private let mutationFixtureURL = fixtureURL.deletingLastPathComponent().appendingPathComponent("write-mutations.json")

func mutationFixture() throws -> Data {
    let log = try fixtureLog()
    let rows: [[String: Any]] = try log.all().map { m in
        if var env = MutationEnvelopes.envelope(for: m, replacementSetId: MutationEnvelopes.replacementSetId(for: m, in: log),
                                                client: ["platform": "ios", "build": "fixture"]) {
            // issued_at is informational (not hashed); fixed so the file is stable.
            if m.name != .patchSession { env["issued_at"] = "2026-12-06T10:00:00.000Z" }
            return ["kind": "mutation", "body": env]
        }
        return ["kind": "direct", "name": m.name.rawValue, "args": try JSONSerialization.jsonObject(with: m.args)]
    }
    let text = String(data: try JSONSerialization.data(withJSONObject: ["format": 1, "steps": rows], options: [.sortedKeys]),
                      encoding: .utf8)!
    let uuid = try NSRegularExpression(pattern: "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    var out = text
    // Number placeholders in order of first appearance, then substitute.
    var order: [String] = []
    for match in uuid.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        let id = String(text[Range(match.range, in: text)!])
        if !id.hasPrefix("00000000-0000-4000-8000-"), !order.contains(id) { order.append(id) }
    }
    for (i, id) in order.enumerated() { out = out.replacingOccurrences(of: id, with: String(format: "00000000-0000-4000-9100-%012d", i + 1)) }
    let obj = try JSONSerialization.jsonObject(with: Data(out.utf8))
    return try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
}

@Test func writeMutationFixtureIsCurrent() throws {
    let produced = try mutationFixture()
    if ProcessInfo.processInfo.environment["UPDATE_NATIVE_FIXTURES"] == "1" {
        try produced.write(to: mutationFixtureURL)
    }
    let a = try JSONSerialization.jsonObject(with: produced) as! NSDictionary
    let b = try JSONSerialization.jsonObject(with: Data(contentsOf: mutationFixtureURL)) as! NSDictionary
    #expect(a == b, "native/fixtures/write-mutations.json is stale: UPDATE_NATIVE_FIXTURES=1 swift test")
}
