// The per-exercise preference record and its last-write-wins merge, ported
// from pwa/src/lib/settings.ts (ExercisePref, parseExercisePrefs, nextStamp)
// and pwa/src/lib/exercisePrefsSync.ts (rowToPref, prefToUpsert,
// comparePrefValues, mergeExercisePrefs). Server: `exercise_prefs`
// (20261001000000) and `set_exercise_pref` v1 (20261207070100).
//
// WHAT IT IS: presentation only. Base weight (a bar, or a plate-loaded
// machine's sled), plates vs stack, one vs two dumbbells, rest, and the coarse
// load step. Nothing here ever changes `load_kg`, which stays the total system
// load (docs/rules/loads.md). `loadUnit` is RESERVED: parsed and round-tripped
// so a value written elsewhere is never clobbered, never set or read.
//
// WHERE IT LIVES: the account's own mutation log (its kv table), so another
// account signing in on this phone opens a different log and never sees,
// merges or uploads these. A local change and its queued `set_exercise_pref`
// land in one transaction (MutationLog.append(_:setting:for:)).

import Foundation

/// One exercise's overrides. Every field optional; absent = the global or the guess.
public struct ExercisePref: Codable, Equatable, Sendable {
    /// kg the base weighs: a bar, or a plate-loaded machine's sled. 0 = none.
    public var barKg: Double?
    /// Rest between sets of this movement, seconds.
    public var restSeconds: Int?
    /// The coarse stepper increment in kg.
    public var loadStepKg: Double?
    /// RESERVED (AGENTS.md): round-tripped, never set or read.
    public var loadUnit: String?
    /// "total" | "per_side": how this movement's load is typed.
    public var loadEntry: String?
    /// "plates" | "stack": what the plate calculator draws.
    public var loadStyle: String?

    public init(barKg: Double? = nil, restSeconds: Int? = nil, loadStepKg: Double? = nil, loadUnit: String? = nil,
                loadEntry: String? = nil, loadStyle: String? = nil) {
        self.barKg = barKg
        self.restSeconds = restSeconds
        self.loadStepKg = loadStepKg
        self.loadUnit = loadUnit
        self.loadEntry = loadEntry
        self.loadStyle = loadStyle
    }

    public var isEmpty: Bool { self == ExercisePref() }

    /// The PWA's `parseExercisePrefs` per field: an out-of-range or unknown
    /// value is dropped, never clamped (`MAX_BAR_KG` 500, `MAX_REST_SECONDS`
    /// 3600, `MAX_PLATE_KG` 100 for the step).
    public var validated: ExercisePref {
        var p = ExercisePref()
        if let v = barKg, v.isFinite, v >= 0, v <= ExercisePrefs.maxBarKg { p.barKg = v }
        if let v = restSeconds, v >= 0, v <= ExercisePrefs.maxRestSeconds { p.restSeconds = v }
        if let v = loadStepKg, v.isFinite, v >= 1e-6, v <= ExercisePrefs.maxPlateKg { p.loadStepKg = v }
        if let v = loadUnit, v == "kg" || v == "lb" { p.loadUnit = v }
        if let v = loadEntry, v == "total" || v == "per_side" { p.loadEntry = v }
        if let v = loadStyle, v == "plates" || v == "stack" { p.loadStyle = v }
        return p
    }
}

/// A row of `exercise_prefs` as the server returns it (no user_id: the read
/// is the caller's own rows).
public struct ExercisePrefRow: Codable, Equatable, Sendable {
    public var exerciseId: String
    public var barKg: Double?
    public var restSeconds: Int?
    public var loadStepKg: Double?
    public var loadUnit: String?
    public var loadEntry: String?
    public var loadStyle: String?
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case exerciseId = "exercise_id", barKg = "bar_kg", restSeconds = "rest_seconds", loadStepKg = "load_step_kg"
        case loadUnit = "load_unit", loadEntry = "load_entry", loadStyle = "load_style", updatedAt = "updated_at"
    }

    public init(exerciseId: String, barKg: Double? = nil, restSeconds: Int? = nil, loadStepKg: Double? = nil,
                loadUnit: String? = nil, loadEntry: String? = nil, loadStyle: String? = nil, updatedAt: String) {
        self.exerciseId = exerciseId
        self.barKg = barKg
        self.restSeconds = restSeconds
        self.loadStepKg = loadStepKg
        self.loadUnit = loadUnit
        self.loadEntry = loadEntry
        self.loadStyle = loadStyle
        self.updatedAt = updatedAt
    }

    /// `numeric` columns arrive as JSON numbers; `rest_seconds` is an int.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        barKg = try c.decodeIfPresent(Double.self, forKey: .barKg)
        restSeconds = try c.decodeIfPresent(Double.self, forKey: .restSeconds).map { Int($0.rounded()) }
        loadStepKg = try c.decodeIfPresent(Double.self, forKey: .loadStepKg)
        loadUnit = try c.decodeIfPresent(String.self, forKey: .loadUnit)
        loadEntry = try c.decodeIfPresent(String.self, forKey: .loadEntry)
        loadStyle = try c.decodeIfPresent(String.self, forKey: .loadStyle)
        updatedAt = try c.decode(String.self, forKey: .updatedAt)
    }
}

/// The queued upsert, byte-for-byte the PWA's `prefToUpsert`: EVERY column
/// on every row, null included. A merge that omitted a cleared field would
/// leave the old value standing on the server.
public struct ExercisePrefUpsert: Encodable, Equatable, Sendable {
    public var userId: String
    public var exerciseId: String
    public var pref: ExercisePref?
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", exerciseId = "exercise_id", barKg = "bar_kg", restSeconds = "rest_seconds"
        case loadStepKg = "load_step_kg", loadUnit = "load_unit", loadEntry = "load_entry", loadStyle = "load_style"
        case updatedAt = "updated_at"
    }

    public init(userId: String, exerciseId: String, pref: ExercisePref?, updatedAt: String) {
        self.userId = userId
        self.exerciseId = exerciseId
        self.pref = pref
        self.updatedAt = updatedAt
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userId, forKey: .userId)
        try c.encode(exerciseId, forKey: .exerciseId)
        func put<T: Encodable>(_ v: T?, _ k: CodingKeys) throws {
            if let v { try c.encode(v, forKey: k) } else { try c.encodeNil(forKey: k) }
        }
        try put(pref?.barKg, .barKg)
        try put(pref?.restSeconds, .restSeconds)
        try put(pref?.loadStepKg, .loadStepKg)
        try put(pref?.loadUnit, .loadUnit)
        try put(pref?.loadEntry, .loadEntry)
        try put(pref?.loadStyle, .loadStyle)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

/// The device's prefs and their last-write-wins clock. A stamp with no pref
/// is a tombstone (the pref was cleared), which stops a stale server row
/// resurrecting it.
public struct ExercisePrefsState: Codable, Equatable, Sendable {
    public var prefs: [String: ExercisePref]
    public var stamps: [String: String]

    public init(prefs: [String: ExercisePref] = [:], stamps: [String: String] = [:]) {
        self.prefs = prefs
        self.stamps = stamps
    }
}

/// Something the server is behind on.
public struct PrefUpload: Equatable, Sendable {
    public var exerciseId: String
    public var pref: ExercisePref?
    public var updatedAt: String
}

public enum ExercisePrefs {
    public static let maxBarKg: Double = 500
    public static let maxRestSeconds = 3600
    public static let maxPlateKg: Double = 100
    /// How far ahead of the server's clock a stamp may be: the bound in
    /// 20261001000000_exercise_prefs.sql (`interval '1 day'`).
    public static let maxStampSkewMs: Double = 24 * 60 * 60 * 1000

    static func ms(_ iso: String?) -> Double {
        guard let iso, let d = ISOTime.date(iso) else { return .nan }
        return (d.timeIntervalSince1970 * 1000).rounded()
    }

    /// A server row as a device record; nil for a tombstone.
    public static func rowToPref(_ row: ExercisePrefRow) -> ExercisePref? {
        let pref = ExercisePref(barKg: row.barKg, restSeconds: row.restSeconds, loadStepKg: row.loadStepKg,
                                loadUnit: row.loadUnit, loadEntry: row.loadEntry, loadStyle: row.loadStyle).validated
        return pref.isEmpty ? nil : pref
    }

    /// The stamp for a local change: now, or one millisecond past the
    /// previous stamp when that is not behind now (so two quick taps stay
    /// ordered). A previous stamp past the server's bound is ignored.
    public static func nextStamp(_ previous: String?, now: Date) -> String {
        let nowMs = (now.timeIntervalSince1970 * 1000).rounded(.down)
        var prev = ms(previous)
        if prev > nowMs + maxStampSkewMs { prev = .nan }
        let at = prev.isFinite && prev >= nowMs ? prev + 1 : nowMs
        return ISOTime.string(Date(timeIntervalSince1970: at / 1000))
    }

    /// Total order on the VALUES of two records stamped the same instant,
    /// mirroring `exercise_prefs_lww` column for column: absent sorts below
    /// any value, numbers numerically, then the three strings. >0 when `a`
    /// wins, <0 when `b` wins, 0 when identical.
    public static func comparePrefValues(_ a: ExercisePref?, _ b: ExercisePref?) -> Int {
        let nums: [(ExercisePref?) -> Double] = [
            { $0?.barKg ?? -1 }, { $0?.restSeconds.map(Double.init) ?? -1 }, { $0?.loadStepKg ?? -1 },
        ]
        for f in nums {
            let x = f(a), y = f(b)
            if x != y { return x > y ? 1 : -1 }
        }
        let strs: [(ExercisePref?) -> String] = [{ $0?.loadUnit ?? "" }, { $0?.loadEntry ?? "" }, { $0?.loadStyle ?? "" }]
        for f in strs {
            let x = f(a), y = f(b)
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    /// Last-write-wins, per exercise, by `updated_at` (mergeExercisePrefs):
    ///  - server newer than this device's stamp (or no stamp): take the
    ///    server's value, tombstones included, and adopt its stamp;
    ///  - device stamp newer: keep ours and upload it;
    ///  - equal stamps: equal values are converged; otherwise
    ///    `comparePrefValues`, whose winner is the server trigger's too;
    ///  - a device pref the server has never seen: upload it, stamping it now
    ///    if it has no stamp. A device tombstone the server never saw needs nothing.
    public static func merge(_ local: ExercisePrefsState, remote: [ExercisePrefRow], now: Date)
        -> (state: ExercisePrefsState, uploads: [PrefUpload]) {
        var prefs = local.prefs
        var st = local.stamps
        var uploads: [PrefUpload] = []
        var seen = Set<String>()
        let nowIso = ISOTime.string(now)
        let ceiling = ms(nowIso) + maxStampSkewMs
        // A stamp past what the server accepts could never be uploaded and
        // would beat every server row forever: treat it as no stamp at all.
        for (id, stamp) in st where ms(stamp) > ceiling { st.removeValue(forKey: id) }

        for row in remote {
            let rMs = ms(row.updatedAt)
            guard rMs.isFinite else { continue }
            let id = row.exerciseId
            seen.insert(id)
            let lMs = ms(st[id])
            if !lMs.isFinite || rMs > lMs {
                prefs[id] = rowToPref(row)
                st[id] = row.updatedAt
            } else if lMs > rMs {
                uploads.append(PrefUpload(exerciseId: id, pref: prefs[id], updatedAt: st[id]!))
            } else {
                let order = comparePrefValues(prefs[id], rowToPref(row))
                if order < 0 {
                    prefs[id] = rowToPref(row)
                } else if order > 0 {
                    uploads.append(PrefUpload(exerciseId: id, pref: prefs[id], updatedAt: st[id]!))
                }
            }
        }

        for (id, pref) in prefs.sorted(by: { $0.key < $1.key }) where !seen.contains(id) {
            var stamp = st[id]
            if !ms(stamp).isFinite {
                stamp = nowIso
                st[id] = nowIso
            }
            uploads.append(PrefUpload(exerciseId: id, pref: pref, updatedAt: stamp!))
        }
        return (ExercisePrefsState(prefs: prefs, stamps: st), uploads)
    }

    public static func pendingKey(_ exerciseId: String, _ updatedAt: String) -> String {
        "\(exerciseId)@\(ms(updatedAt))"
    }
}

/// The account's prefs, read and written through its mutation log.
public final class ExercisePrefStore: @unchecked Sendable {
    public let log: MutationLog
    static let key = "exercise_prefs"

    public init(log: MutationLog) {
        self.log = log
    }

    public var ownerId: String { log.ownerId }

    public func state() -> ExercisePrefsState {
        let raw = (try? log.value(ExercisePrefsState.self, for: Self.key)) ?? ExercisePrefsState()
        // Stored values pass the same validator a server row does.
        var prefs: [String: ExercisePref] = [:]
        for (id, p) in raw.prefs {
            let v = p.validated
            if !v.isEmpty { prefs[id] = v }
        }
        return ExercisePrefsState(prefs: prefs, stamps: raw.stamps)
    }

    public func pref(_ exerciseId: String) -> ExercisePref {
        state().prefs[exerciseId] ?? ExercisePref()
    }

    /// Change one exercise's record and queue the upload, in one transaction.
    /// Re-choosing what is already chosen is not a change: no stamp, no
    /// write. Returns whether anything changed.
    @discardableResult
    public func update(_ exerciseId: String, now: Date = Date(), _ change: (inout ExercisePref) -> Void) throws -> Bool {
        var s = state()
        let before = s.prefs[exerciseId] ?? ExercisePref()
        var next = before
        change(&next)
        next = next.validated
        guard next != before else { return false }
        let stamp = ExercisePrefs.nextStamp(s.stamps[exerciseId], now: now)
        s.prefs[exerciseId] = next.isEmpty ? nil : next
        s.stamps[exerciseId] = stamp
        let upsert = ExercisePrefUpsert(userId: ownerId, exerciseId: exerciseId, pref: next.isEmpty ? nil : next,
                                        updatedAt: stamp)
        try log.append([try NewMutation(name: .setExercisePref, payload: upsert, sessionId: nil, entityId: exerciseId)],
                       setting: s, for: Self.key, now: now)
        return true
    }

    /// Clear every override for one exercise (a tombstone, never a delete).
    @discardableResult
    public func clear(_ exerciseId: String, now: Date = Date()) throws -> Bool {
        try update(exerciseId, now: now) { $0 = ExercisePref() }
    }

    /// `exercise_id@ms(updated_at)` of every queued, not-dead pref upload, so
    /// a reconcile does not queue a second copy of one already waiting.
    public func pendingKeys() throws -> Set<String> {
        let waiting: Set<MutationState> = [.pending, .sending, .held]
        return Set(try log.all().compactMap { m -> String? in
            guard m.name == .setExercisePref, waiting.contains(m.state),
                  let a = try? m.decodeArgs(PrefKey.self) else { return nil }
            return ExercisePrefs.pendingKey(a.exerciseId, a.updatedAt)
        })
    }

    /// The server refused a pref for good (the exercise is gone, or not this
    /// person's to see): forget it locally if it is still the one refused,
    /// or every reconcile would send it again (`dropRefusedExercisePref`).
    public func dropRefused() throws {
        var s = state()
        var changed = false
        for m in try log.all() where m.name == .setExercisePref && m.state == .dead {
            guard let a = try? m.decodeArgs(PrefKey.self), let held = s.stamps[a.exerciseId],
                  ExercisePrefs.ms(held) == ExercisePrefs.ms(a.updatedAt) else { continue }
            s.prefs.removeValue(forKey: a.exerciseId)
            s.stamps.removeValue(forKey: a.exerciseId)
            changed = true
        }
        if changed { try log.setValue(s, for: Self.key) }
    }

    /// Store a merge's result and queue its uploads, in one transaction.
    public func commitMerge(_ state: ExercisePrefsState, uploads: [PrefUpload], now: Date = Date()) throws {
        let news = try uploads.map {
            try NewMutation(name: .setExercisePref,
                            payload: ExercisePrefUpsert(userId: ownerId, exerciseId: $0.exerciseId, pref: $0.pref,
                                                        updatedAt: $0.updatedAt),
                            sessionId: nil, entityId: $0.exerciseId)
        }
        try log.append(news, setting: state, for: Self.key, now: now)
    }

    struct PrefKey: Decodable {
        var exerciseId: String
        var updatedAt: String
        enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", updatedAt = "updated_at" }
    }
}
