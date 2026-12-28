// The exact row shapes the PWA writes today (pwa/src/lib/types.ts SetInsert,
// SessionInsert, SetVoidInsert, set_notes; the session patch goes through
// apply_session_patch). Encoded with EXPLICIT nulls so the bytes match the
// PWA's: an omitted key means "column default", a null means null, and only the
// second is what the PWA sends.

import Foundation
import CoreBridge

/// ISO-8601 with milliseconds and Z, as JavaScript's toISOString prints it.
public enum ISOTime {
    nonisolated(unsafe) private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let postgres =
        try? NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(\.\d+)?(Z|[+-]\d{2}(:?\d{2})?)$"#)
    public static func string(_ date: Date) -> String { formatter.string(from: date) }
    public static func date(_ s: String) -> Date? {
        if let d = formatter.date(from: s) { return d }
        if let d = plain.date(from: s) { return d }
        // Postgres timestamptz text: "2026-12-06 10:00:00.123+00" or with T and microseconds.
        let normalized = s.replacingOccurrences(of: " ", with: "T")
        guard let re = postgres, let m = re.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized))
        else { return nil }
        func g(_ i: Int) -> String {
            guard let r = Range(m.range(at: i), in: normalized) else { return "" }
            return String(normalized[r])
        }
        var frac = g(2)
        if frac.count > 4 { frac = String(frac.prefix(4)) }
        var tz = g(3)
        if tz.count == 3 { tz += ":00" }
        return formatter.date(from: g(1) + (frac.isEmpty ? ".000" : frac) + tz)
    }
}

/// warmup / working / backoff: StrengthCore's type, one definition.
public typealias SetType = StrengthCore.SetType

/// One row of `sets` (pwa SetInsert). `load_kg` is ALWAYS the total system load.
public struct SetRow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var sessionId: String
    public var exerciseId: String
    public var prescriptionId: String?
    public var setIndex: Int
    public var setType: SetType
    public var loadKg: Double
    public var reps: Int
    public var performedAt: String
    public var restSecondsActual: Int?
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var rpe: Double?
    public var durationSeconds: Int?

    public init(
        id: String, sessionId: String, exerciseId: String, prescriptionId: String?, setIndex: Int,
        setType: SetType, loadKg: Double, reps: Int, performedAt: String, restSecondsActual: Int?,
        loadEntry: String?, enteredLoad: Double?, enteredUnit: String?, rpe: Double?, durationSeconds: Int?
    ) {
        self.id = id
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.prescriptionId = prescriptionId
        self.setIndex = setIndex
        self.setType = setType
        self.loadKg = loadKg
        self.reps = reps
        self.performedAt = performedAt
        self.restSecondsActual = restSecondsActual
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.rpe = rpe
        self.durationSeconds = durationSeconds
    }

    enum CodingKeys: String, CodingKey {
        case id
        case sessionId = "session_id"
        case exerciseId = "exercise_id"
        case prescriptionId = "prescription_id"
        case setIndex = "set_index"
        case setType = "set_type"
        case loadKg = "load_kg"
        case reps
        case performedAt = "performed_at"
        case restSecondsActual = "rest_seconds_actual"
        case loadEntry = "load_entry"
        case enteredLoad = "entered_load"
        case enteredUnit = "entered_unit"
        case rpe
        case durationSeconds = "duration_seconds"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(sessionId, forKey: .sessionId)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(prescriptionId, forKey: .prescriptionId)
        try c.encode(setIndex, forKey: .setIndex)
        try c.encode(setType, forKey: .setType)
        try c.encode(loadKg, forKey: .loadKg)
        try c.encode(reps, forKey: .reps)
        try c.encode(performedAt, forKey: .performedAt)
        try c.encode(restSecondsActual, forKey: .restSecondsActual)
        try c.encode(loadEntry, forKey: .loadEntry)
        try c.encode(enteredLoad, forKey: .enteredLoad)
        try c.encode(enteredUnit, forKey: .enteredUnit)
        try c.encode(rpe, forKey: .rpe)
        try c.encode(durationSeconds, forKey: .durationSeconds)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sessionId = try c.decode(String.self, forKey: .sessionId)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        prescriptionId = try c.decodeIfPresent(String.self, forKey: .prescriptionId)
        setIndex = try c.decode(Int.self, forKey: .setIndex)
        setType = (try? c.decode(SetType.self, forKey: .setType)) ?? .working
        loadKg = try c.decodeLossyDouble(forKey: .loadKg) ?? 0
        reps = try c.decode(Int.self, forKey: .reps)
        performedAt = try c.decode(String.self, forKey: .performedAt)
        restSecondsActual = try c.decodeIfPresent(Int.self, forKey: .restSecondsActual)
        loadEntry = try c.decodeIfPresent(String.self, forKey: .loadEntry)
        enteredLoad = try c.decodeLossyDouble(forKey: .enteredLoad)
        enteredUnit = try c.decodeIfPresent(String.self, forKey: .enteredUnit)
        rpe = try c.decodeLossyDouble(forKey: .rpe)
        durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds)
    }

    /// Display order: performed_at, then set_index (AGENTS: newest by performed_at, then set_index).
    public static func chronological(_ a: SetRow, _ b: SetRow) -> Bool {
        let da = ISOTime.date(a.performedAt) ?? .distantPast
        let db = ISOTime.date(b.performedAt) ?? .distantPast
        if da != db { return da < db }
        if a.setIndex != b.setIndex { return a.setIndex < b.setIndex }
        return a.id < b.id
    }
}

extension KeyedDecodingContainer {
    /// PostgREST serialises numeric as a JSON number, but a cached or
    /// hand-written row may carry it as text.
    func decodeLossyDouble(forKey key: Key) throws -> Double? {
        if try decodeNil(forKey: key) { return nil }
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let s = try? decode(String.self, forKey: key) { return Double(s) }
        return nil
    }
}

/// `sessions` insert (pwa SessionInsert). user_id is the DB default.
public struct SessionInsert: Codable, Equatable, Sendable {
    public var id: String
    public var plannedWorkoutId: String?
    public var startedAt: String
    public init(id: String, plannedWorkoutId: String?, startedAt: String) {
        self.id = id
        self.plannedWorkoutId = plannedWorkoutId
        self.startedAt = startedAt
    }
    enum CodingKeys: String, CodingKey {
        case id
        case plannedWorkoutId = "planned_workout_id"
        case startedAt = "started_at"
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(plannedWorkoutId, forKey: .plannedWorkoutId)
        try c.encode(startedAt, forKey: .startedAt)
    }
}

/// `session_skips` insert (pwa SessionSkipInsert): one row per entry still
/// skipped when Finish is tapped. Every column on every row, explicit nulls.
public struct SessionSkipInsert: Codable, Equatable, Sendable {
    public enum Scope: String, Codable, Sendable { case exercise, warmups }
    public var id: String
    public var sessionId: String
    public var prescriptionId: String?
    public var exerciseId: String
    public var scope: Scope
    public var reason: String?
    public init(id: String = UUID().uuidString.lowercased(), sessionId: String, prescriptionId: String?,
                exerciseId: String, scope: Scope, reason: String?) {
        self.id = id
        self.sessionId = sessionId
        self.prescriptionId = prescriptionId
        self.exerciseId = exerciseId
        self.scope = scope
        self.reason = reason
    }
    enum CodingKeys: String, CodingKey {
        case id, scope, reason
        case sessionId = "session_id", prescriptionId = "prescription_id", exerciseId = "exercise_id"
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(sessionId, forKey: .sessionId)
        try c.encode(prescriptionId, forKey: .prescriptionId)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(scope, forKey: .scope)
        try c.encode(reason, forKey: .reason)
    }
}

/// `checkins` insert (pwa CheckinInsert, buildCheckinOps): a spontaneous
/// check-in. Every column present, explicit nulls; user_id is the owner.
public struct CheckinInsert: Codable, Equatable, Sendable {
    /// The database CHECK decides what is legal; this list is the order and words (checkins.ts).
    public static let tags: [(value: String, label: String)] = [
        ("great", "Great"), ("slept_badly", "Slept badly"), ("unusually_sore", "Unusually sore"),
        ("stressed", "Stressed"), ("sick", "Sick"), ("pain", "Pain"),
    ]
    public var id: String
    public var userId: String
    public var kind: String
    public var recordedAt: String
    public var note: String?
    public var energy: Int?
    public var feeling: Int?
    public var tags: [String]
    public var episodeId: String?
    public var trainingImpact: String?
    public var sessionId: String?
    public var activityId: String?

    public init(id: String = UUID().uuidString.lowercased(), userId: String, recordedAt: String, note: String?,
                energy: Int?, tags: [String]) {
        self.id = id
        self.userId = userId
        kind = "spontaneous"
        self.recordedAt = recordedAt
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.energy = energy
        feeling = nil
        // CHECKIN_TAGS order, as toggleTag keeps it, so rows compare cleanly.
        let order = Self.tags.map(\.value)
        self.tags = tags.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
        episodeId = nil
        trainingImpact = nil
        sessionId = nil
        activityId = nil
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, note, energy, feeling, tags
        case userId = "user_id", recordedAt = "recorded_at", episodeId = "episode_id"
        case trainingImpact = "training_impact", sessionId = "session_id", activityId = "activity_id"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(userId, forKey: .userId)
        try c.encode(kind, forKey: .kind)
        try c.encode(recordedAt, forKey: .recordedAt)
        try c.encode(note, forKey: .note)
        try c.encode(energy, forKey: .energy)
        try c.encode(feeling, forKey: .feeling)
        try c.encode(tags, forKey: .tags)
        try c.encode(episodeId, forKey: .episodeId)
        try c.encode(trainingImpact, forKey: .trainingImpact)
        try c.encode(sessionId, forKey: .sessionId)
        try c.encode(activityId, forKey: .activityId)
    }

    /// Anything to say at all: text, a tag or an energy.
    public var isEmpty: Bool { note == nil && tags.isEmpty && energy == nil }
}

/// `set_voids` insert: hides one set from every view. Append-only.
public struct SetVoidInsert: Codable, Equatable, Sendable {
    public var setId: String
    public init(setId: String) { self.setId = setId }
    enum CodingKeys: String, CodingKey { case setId = "set_id" }
}

/// `set_notes` upsert (merge on set_id, last-write-wins on updated_at).
public struct SetNoteUpsert: Codable, Equatable, Sendable {
    public var setId: String
    public var note: String
    public var updatedAt: String
    public init(setId: String, note: String, updatedAt: String) {
        self.setId = setId
        self.note = note
        self.updatedAt = updatedAt
    }
    enum CodingKeys: String, CodingKey {
        case setId = "set_id"
        case note
        case updatedAt = "updated_at"
    }
}

/// A session patch through `apply_session_patch` (per-field LWW stamps).
/// Only the fields present are sent; an absent field is left alone.
public struct SessionPatch: Codable, Equatable, Sendable {
    public var sessionId: String
    public var endedAt: String?
    public var sessionRpe: Double?
    public var notes: String?
    public var discardedAt: String?
    /// The weigh-in on this session (`sessions.bodyweight_kg`), kg, two decimals.
    public var bodyweightKg: Double?
    public init(sessionId: String, endedAt: String? = nil, sessionRpe: Double? = nil, notes: String? = nil,
                discardedAt: String? = nil, bodyweightKg: Double? = nil) {
        self.sessionId = sessionId
        self.bodyweightKg = bodyweightKg
        self.endedAt = endedAt
        self.sessionRpe = sessionRpe
        self.notes = notes
        self.discardedAt = discardedAt
    }

    /// The `p_patch` object: only the fields this patch changes.
    public var patchFields: [String: Any] {
        var out: [String: Any] = [:]
        if let endedAt { out["ended_at"] = endedAt }
        if let sessionRpe { out["session_rpe"] = sessionRpe }
        if let notes { out["notes"] = notes }
        if let discardedAt { out["discarded_at"] = discardedAt }
        if let bodyweightKg { out["bodyweight_kg"] = bodyweightKg }
        return out
    }
}

public let jsonEncoder: JSONEncoder = {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys]
    return e
}()
