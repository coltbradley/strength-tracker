// The durable on-device mutation log (spec §4 "Local model"). Every write the
// device makes lands here FIRST, in one SQLite transaction, before anything is
// shown as logged. A set is safe the moment its `log_set` row commits: that is
// the "On this phone" receipt.
//
//  - One database file per account (spec §7), so a write can only ever be
//    uploaded under the account that made it.
//  - WAL, synchronous=FULL on every connection: a committed row survives power
//    loss, not just an app crash.
//  - File protection completeUntilFirstUserAuthentication, so the log stays
//    writable while the phone is locked (a Lock Screen "Log set" later).
//  - Rows are never deleted. `acked` rows stay as the receipt and the export;
//    `dead` rows stay visible, exportable and retryable when deadKind allows;
//    `held` rows (the server answered `unsupported`) stay visible and
//    exportable and are asked again under the SAME id (docs/rules/offline.md,
//    "unsupported: the PWA falls back, native holds").

import Foundation
import GRDB

public enum MutationName: String, Codable, Sendable, CaseIterable {
    /// `sessions` upsert, ignore duplicates.
    case insertSession = "insert_session"
    /// `sets` upsert, ignore duplicates.
    case logSet = "log_set"
    /// `set_voids` upsert on set_id, ignore duplicates.
    case voidSet = "void_set"
    /// `set_notes` upsert on set_id, merge (last-write-wins).
    case setNote = "set_note"
    /// `apply_session_patch` RPC.
    case patchSession = "patch_session"
    /// `session_skips` upsert on id, ignore duplicates (queued at Finish).
    case insertSessionSkip = "insert_session_skip"
    /// `checkins` upsert on id, ignore duplicates.
    case insertCheckin = "insert_checkin"
    /// `symptom_episodes` upsert on id, ignore duplicates (a pain check-in's new episode).
    case insertEpisode = "insert_symptom_episode"
    /// `symptom_episodes` update closed_on (the athlete's "cleared up").
    case closeEpisode = "close_symptom_episode"
    /// `pain_checks` insert under a client id, ignore duplicates: how much a tracked pain hurts, 0 to 10.
    case recordPainCheck = "record_pain_check"
    /// The online plan edits (PlanEditService). They are sent straight to
    /// `apply_mutation` and reach this log ONLY when the server answered
    /// `unsupported`: then they are held here and asked again, never written
    /// to a table directly. The raw value is the server mutation's name.
    case applyPlanEdit = "apply_plan_edit"
    case swapDayOrder = "swap_day_order"
    case createPlannedWorkout = "create_planned_workout"
    /// `exercise_prefs` merging upsert on (user_id, exercise_id): the
    /// per-exercise presentation record, last-write-wins on its client
    /// `updated_at` (ExercisePrefs.swift). Every column on every row; all
    /// values null is the tombstone that clears it.
    case setExercisePref = "set_exercise_pref"
    /// `bodyweight_log` insert under a client id (a weigh-in on a day with
    /// no session), upsert on id, ignore duplicates (Bodyweight.swift).
    case logBodyweight = "log_bodyweight"
    /// `bodyweight_log` update of weight_kg (a mistyped weigh-in).
    case editBodyweight = "edit_bodyweight"
    /// `bodyweight_log` delete (the one body table with a delete policy).
    case deleteBodyweight = "delete_bodyweight"
    /// `feedback` upsert on id, ignore duplicates (a problem report, BugReport.swift).
    case sendFeedback = "send_feedback"
    /// `log_run_fuel` RPC: what was taken during a run (RunFuelLog.swift).
    case logRunFuel = "log_run_fuel"
    /// `fuel_presets` upsert on id, ignore duplicates.
    case addFuelPreset = "add_fuel_preset"
    /// `fuel_presets` update of retired_at.
    case retireFuelPreset = "retire_fuel_preset"
    /// `report_prompts` upsert on id, ignore duplicates: do not ask about this run's fuel.
    case skipFuelPrompt = "skip_fuel_prompt"
    /// A person's own name for an activity or a workout (Renames.swift).
    case renameActivity = "rename_activity"
    case renameSession = "rename_session"
    /// A planned day's name: an online plan edit, as the three above.
    case renamePlannedWorkout = "rename_planned_workout"

    /// An online plan edit, which has no direct-write path at all.
    public var isPlanEdit: Bool {
        switch self {
        case .applyPlanEdit, .swapDayOrder, .createPlannedWorkout, .renamePlannedWorkout: true
        default: false
        }
    }

    /// Sent as a mutation or not at all, whatever the Settings toggle says.
    public var isMutationOnly: Bool { isPlanEdit || self == .renameActivity || self == .renameSession }
}

public enum MutationState: String, Codable, Sendable {
    /// `held`: the server will not run this mutation's name or version now
    /// (`unsupported`: too old, too new, unknown, switched off; or no
    /// `apply_mutation` at all). Nothing about the row is wrong and nothing
    /// was ledgered, so it is never dead: it waits, visible and exported, and
    /// is asked again under the same id (on launch, which is how an app update
    /// arrives, on foreground, and on a capped backoff).
    case pending, sending, acked, dead, held
}

public struct MutationError: Codable, Equatable, Sendable {
    public var message: String
    public var code: String?
    public var status: Int?
    public init(message: String, code: String?, status: Int?) {
        self.message = message
        self.code = code
        self.status = status
    }
}

public struct Mutation: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "mutation_log"

    /// Enqueue order, which is the replay order.
    public var seq: Int64?
    public var mutationId: String
    public var name: MutationName
    public var version: Int
    public var args: Data
    public var createdAt: String
    public var state: MutationState
    public var attempts: Int
    public var lastErrorMessage: String?
    public var lastErrorCode: String?
    public var lastErrorStatus: Int?
    /// JSON array of mutation ids this one must wait behind.
    public var dependsOn: String
    public var ownerId: String
    public var ackedAt: String?
    /// The session this write belongs to, for local views and receipts.
    public var sessionId: String?
    /// The row it creates or targets (set id, session id).
    public var entityId: String?
    /// The id this write is SENT under (the mutation envelope's
    /// `mutation_id`). Nil = `mutationId`. Rotated when the server ledgered a
    /// refusal under the old one and we ask again (retryDead, the
    /// prescription repair), as the PWA rotates `mutation_id`. `mutationId`
    /// itself never changes: other rows' `depends_on` name it.
    public var wireId: String?
    /// A held row's `min_version` / `max_version`, when the server sent them
    /// (`version_too_old` / `version_too_new`): what an update must reach.
    public var minVersion: Int? = nil
    public var maxVersion: Int? = nil

    /// The envelope's mutation id.
    public var envelopeId: String { wireId ?? mutationId }

    enum CodingKeys: String, CodingKey, ColumnExpression {
        case seq, mutationId = "mutation_id", name, version, args, createdAt = "created_at", state, attempts
        case lastErrorMessage = "last_error_message", lastErrorCode = "last_error_code"
        case lastErrorStatus = "last_error_status", dependsOn = "depends_on", ownerId = "owner_id"
        case ackedAt = "acked_at", sessionId = "session_id", entityId = "entity_id", wireId = "wire_id"
        case minVersion = "min_version", maxVersion = "max_version"
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        seq = inserted.rowID
    }

    public var dependencies: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(dependsOn.utf8))) ?? []
    }

    public var lastError: MutationError? {
        guard let lastErrorMessage else { return nil }
        return MutationError(message: lastErrorMessage, code: lastErrorCode, status: lastErrorStatus)
    }

    public func decodeArgs<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: args)
    }
}

/// A write about to be appended. `id` is the mutation id (a client UUID).
public struct NewMutation: Sendable {
    public var id: String
    public var name: MutationName
    public var args: Data
    public var dependsOn: [String]
    public var sessionId: String?
    public var entityId: String?

    public init<T: Encodable>(id: String = UUID().uuidString.lowercased(), name: MutationName, payload: T,
                              dependsOn: [String] = [], sessionId: String?, entityId: String?) throws {
        self.id = id
        self.name = name
        self.args = try jsonEncoder.encode(payload)
        self.dependsOn = dependsOn
        self.sessionId = sessionId
        self.entityId = entityId
    }
}

public final class MutationLog: @unchecked Sendable {
    public let ownerId: String
    public let db: DatabaseQueue
    private var listeners: [UUID: @Sendable () -> Void] = [:]
    private let lock = NSLock()

    /// Opens (or creates) the log for one account. `directory` holds one file per owner.
    public convenience init(directory: URL, ownerId: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.protect(directory)
        Self.excludeFromBackup(directory)
        let url = directory.appendingPathComponent("log-\(ownerId).sqlite")
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA synchronous = FULL")
        }
        let queue = try DatabaseQueue(path: url.path, configuration: config)
        try queue.writeWithoutTransaction { db in
            _ = try String.fetchOne(db, sql: "PRAGMA journal_mode = WAL")
        }
        for suffix in ["", "-wal", "-shm"] {
            Self.protect(URL(fileURLWithPath: url.path + suffix))
        }
        try self.init(queue: queue, ownerId: ownerId)
    }

    /// In-memory log for tests.
    public static func inMemory(ownerId: String) throws -> MutationLog {
        try MutationLog(queue: DatabaseQueue(), ownerId: ownerId)
    }

    init(queue: DatabaseQueue, ownerId: String) throws {
        self.db = queue
        self.ownerId = ownerId
        try Self.migrator.migrate(queue)
    }

    /// Spec section 10: no health data in iCloud. The data directory holds the
    /// mutation log (check-ins with pain, injury episodes), the read cache and
    /// the coach thread, and Application Support is backed up by default, so
    /// the whole directory is excluded (audit A-16). A failure leaves backup on
    /// and must not stop the log opening: a set that cannot be written is worse.
    public static func excludeFromBackup(_ directory: URL) {
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    /// Migrations are ADDITIVE only, like the PWA's IndexedDB versions.
    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.create(table: "mutation_log") { t in
                t.autoIncrementedPrimaryKey("seq")
                t.column("mutation_id", .text).notNull().unique()
                t.column("name", .text).notNull()
                t.column("version", .integer).notNull()
                t.column("args", .blob).notNull()
                t.column("created_at", .text).notNull()
                t.column("state", .text).notNull()
                t.column("attempts", .integer).notNull().defaults(to: 0)
                t.column("last_error_message", .text)
                t.column("last_error_code", .text)
                t.column("last_error_status", .integer)
                t.column("depends_on", .text).notNull().defaults(to: "[]")
                t.column("owner_id", .text).notNull()
                t.column("acked_at", .text)
                t.column("session_id", .text).indexed()
                t.column("entity_id", .text).indexed()
            }
            try db.create(table: "kv") { t in
                t.primaryKey("key", .text)
                t.column("value", .blob).notNull()
            }
        }
        // The mutation contract (PR #66): the id a write is sent under.
        m.registerMigration("v2-wire-id") { db in
            try db.alter(table: "mutation_log") { t in t.add(column: "wire_id", .text) }
        }
        // `held` (unsupported): the versions the server will run, when it says.
        m.registerMigration("v3-held-versions") { db in
            try db.alter(table: "mutation_log") { t in
                t.add(column: "min_version", .integer)
                t.add(column: "max_version", .integer)
            }
        }
        // Counting what is unsent reads the index, not every write ever made.
        m.registerMigration("v4-state-index") { db in
            try db.create(index: "mutation_log_state", on: "mutation_log", columns: ["state"])
        }
        return m
    }

    // MARK: writing

    /// Append writes in ONE transaction: all land or none do (a correction is
    /// its replacement, its void and its note together).
    @discardableResult
    public func append(_ mutations: [NewMutation], now: Date = Date()) throws -> [Mutation] {
        let rows = try db.write { db in try insert(mutations, now: now, db) }
        notify()
        return rows
    }

    /// Append writes AND set one device-local value in ONE transaction: a
    /// local state change and the queued upload that carries it never part.
    @discardableResult
    public func append<T: Encodable>(_ mutations: [NewMutation], setting value: T, for key: String,
                                     now: Date = Date()) throws -> [Mutation] {
        let rows = try db.write { db -> [Mutation] in
            try db.execute(sql: "INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)",
                           arguments: [key, try jsonEncoder.encode(value)])
            return try insert(mutations, now: now, db)
        }
        notify()
        return rows
    }

    private func insert(_ mutations: [NewMutation], now: Date, _ db: Database) throws -> [Mutation] {
        let created = ISOTime.string(now)
        return try mutations.map { new in
            var m = Mutation(
                seq: nil, mutationId: new.id, name: new.name, version: 1, args: new.args, createdAt: created,
                state: .pending, attempts: 0, lastErrorMessage: nil, lastErrorCode: nil, lastErrorStatus: nil,
                dependsOn: String(data: try jsonEncoder.encode(new.dependsOn), encoding: .utf8)!,
                ownerId: ownerId, ackedAt: nil, sessionId: new.sessionId, entityId: new.entityId, wireId: nil)
            try m.insert(db)
            return m
        }
    }

    public func markSending(_ id: String) throws {
        try update(id) { $0.state = .sending }
    }

    public func markAcked(_ id: String, now: Date = Date()) throws {
        try update(id) {
            $0.state = .acked
            $0.ackedAt = ISOTime.string(now)
            $0.attempts += 1
        }
    }

    /// A retryable failure: back to pending, the error kept for the queue sheet.
    public func markRetry(_ id: String, error: MutationError) throws {
        try update(id) {
            $0.state = .pending
            $0.attempts += 1
            $0.lastErrorMessage = error.message
            $0.lastErrorCode = error.code
            $0.lastErrorStatus = error.status
        }
    }

    public func markDead(_ id: String, error: MutationError) throws {
        try update(id) {
            $0.state = .dead
            $0.attempts += 1
            $0.lastErrorMessage = error.message
            $0.lastErrorCode = error.code
            $0.lastErrorStatus = error.status
        }
    }

    /// The server answered `unsupported`: held, under the SAME wire id (it
    /// ledgered nothing), with what it said. Never dead, never rotated.
    public func markHeld(_ id: String, error: MutationError, minVersion: Int?, maxVersion: Int?) throws {
        try update(id) {
            $0.state = .held
            $0.attempts += 1
            $0.lastErrorMessage = error.message
            $0.lastErrorCode = error.code
            $0.lastErrorStatus = error.status
            $0.minVersion = minVersion
            $0.maxVersion = maxVersion
        }
    }

    /// An online write the server answered `unsupported` (a plan edit): kept
    /// here as held under its own mutation id, so it is visible, exported and
    /// asked again. Asking again with an id already here re-holds that row.
    @discardableResult
    public func appendHeld(_ new: NewMutation, error: MutationError, minVersion: Int?, maxVersion: Int?,
                           now: Date = Date()) throws -> Mutation {
        if try mutation(new.id) == nil {
            var m = Mutation(
                seq: nil, mutationId: new.id, name: new.name, version: 1, args: new.args, createdAt: ISOTime.string(now),
                state: .held, attempts: 0, lastErrorMessage: nil, lastErrorCode: nil, lastErrorStatus: nil,
                dependsOn: String(data: try jsonEncoder.encode(new.dependsOn), encoding: .utf8)!,
                ownerId: ownerId, ackedAt: nil, sessionId: new.sessionId, entityId: new.entityId, wireId: nil)
            try db.write { try m.insert($0) }
        }
        try markHeld(new.id, error: error, minVersion: minVersion, maxVersion: maxVersion)
        return try mutation(new.id)!
    }

    /// Ask the server again: every held row back to pending, wire id kept.
    @discardableResult
    public func releaseHeld() throws -> Int {
        let n = try db.write { db -> Int in
            try db.execute(sql: "UPDATE mutation_log SET state = 'pending' WHERE state = 'held'")
            return db.changesCount
        }
        if n > 0 { notify() }
        return n
    }

    /// Rewrite a pending write's payload (the 23503-on-prescription repair:
    /// the set must survive its deleted prescription).
    /// New bytes are a new mutation: the old id is ledgered with the refusal.
    public func replaceArgs(_ id: String, args: Data) throws {
        try update(id) {
            $0.args = args
            $0.wireId = UUID().uuidString.lowercased()
        }
    }

    /// The server accepted this write but changed it (a dropped prescription):
    /// keep the local copy true to what landed. Not a resend: no new wire id.
    public func replaceLandedArgs(_ id: String, args: Data) throws {
        try update(id) { $0.args = args }
    }

    /// Re-queue dead writes (only those the caller decided a retry can help).
    public func requeue(_ ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try db.write { db in
            for id in ids {
                if var m = try Mutation.filter(Mutation.CodingKeys.mutationId == id).fetchOne(db), m.state == .dead {
                    m.state = .pending
                    // The server ledgered the refusal under the old id; asking
                    // again is a new mutation. The row's own client UUID still
                    // makes a write that did land a no-op.
                    m.wireId = UUID().uuidString.lowercased()
                    try m.update(db)
                }
            }
        }
        notify()
    }

    /// A crash mid-send leaves rows in `sending`; they were never confirmed.
    public func resetSending() throws {
        try db.write { db in
            try db.execute(sql: "UPDATE mutation_log SET state = 'pending' WHERE state = 'sending'")
        }
        notify()
    }

    private func update(_ id: String, _ change: (inout Mutation) -> Void) throws {
        try db.write { db in
            guard var m = try Mutation.filter(Mutation.CodingKeys.mutationId == id).fetchOne(db) else { return }
            change(&m)
            try m.update(db)
        }
        notify()
    }

    // MARK: reading

    public func all() throws -> [Mutation] {
        try db.read { try Mutation.order(Mutation.CodingKeys.seq).fetchAll($0) }
    }

    /// The writes with these names, in the order made: the sets are most of the log.
    public func named(_ names: [MutationName]) throws -> [Mutation] {
        try db.read {
            try Mutation.filter(names.map(\.rawValue).contains(Mutation.CodingKeys.name))
                .order(Mutation.CodingKeys.seq).fetchAll($0)
        }
    }

    /// The mutations the server has acknowledged.
    public func ackedIds() throws -> [String] {
        try db.read {
            try String.fetchAll($0, sql: "SELECT mutation_id FROM mutation_log WHERE state = ? ORDER BY seq",
                                arguments: [MutationState.acked.rawValue])
        }
    }

    public func mutation(_ id: String) throws -> Mutation? {
        try db.read { try Mutation.filter(Mutation.CodingKeys.mutationId == id).fetchOne($0) }
    }

    /// Everything still to send, in replay order.
    public func unsent() throws -> [Mutation] {
        try db.read {
            try Mutation.filter([MutationState.pending.rawValue, MutationState.sending.rawValue]
                .contains(Mutation.CodingKeys.state))
                .order(Mutation.CodingKeys.seq).fetchAll($0)
        }
    }

    /// The state of each listed mutation id (missing ids are absent).
    public func states(of ids: [String]) throws -> [String: MutationState] {
        guard !ids.isEmpty else { return [:] }
        return try db.read { db in
            let rows = try Mutation.filter(ids.contains(Mutation.CodingKeys.mutationId)).fetchAll(db)
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.mutationId, $0.state) })
        }
    }

    public func forSession(_ sessionId: String) throws -> [Mutation] {
        try db.read {
            try Mutation.filter(Mutation.CodingKeys.sessionId == sessionId).order(Mutation.CodingKeys.seq).fetchAll($0)
        }
    }

    public struct Counts: Equatable, Sendable {
        public var pending: Int
        public var dead: Int
        public var acked: Int
        /// Waiting on the server or an app update (`unsupported`): not sent, not refused.
        public var held: Int
        public init(pending: Int, dead: Int, acked: Int, held: Int = 0) {
            self.pending = pending
            self.dead = dead
            self.acked = acked
            self.held = held
        }
    }

    public func counts() throws -> Counts {
        try db.read { db in
            var by: [String: Int] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT state, COUNT(*) AS n FROM mutation_log GROUP BY state") {
                by[row["state"]] = row["n"]
            }
            func n(_ s: MutationState) -> Int { by[s.rawValue] ?? 0 }
            return Counts(pending: n(.pending) + n(.sending), dead: n(.dead), acked: n(.acked), held: n(.held))
        }
    }

    // MARK: device-local state (kv)

    public func setValue<T: Encodable>(_ value: T?, for key: String) throws {
        try db.write { db in
            if let value {
                try db.execute(sql: "INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)",
                               arguments: [key, try jsonEncoder.encode(value)])
            } else {
                try db.execute(sql: "DELETE FROM kv WHERE key = ?", arguments: [key])
            }
        }
        notify()
    }

    public func value<T: Decodable>(_ type: T.Type, for key: String) throws -> T? {
        let data = try db.read { try Data.fetchOne($0, sql: "SELECT value FROM kv WHERE key = ?", arguments: [key]) }
        guard let data else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    // MARK: change notification

    @discardableResult
    public func onChange(_ fn: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        lock.withLock { listeners[id] = fn }
        return id
    }

    public func removeListener(_ id: UUID) {
        lock.withLock { _ = listeners.removeValue(forKey: id) }
    }

    private func notify() {
        let fns = lock.withLock { Array(listeners.values) }
        fns.forEach { $0() }
    }

    // MARK: export

    /// Every row, payload included, as JSON: the export the queue sheet offers.
    public func exportJSON() throws -> Data {
        let rows = try all().map { m -> [String: Any] in
            var o: [String: Any] = [
                "mutation_id": m.mutationId, "name": m.name.rawValue, "version": m.version,
                "created_at": m.createdAt, "state": m.state.rawValue, "attempts": m.attempts,
                "depends_on": m.dependencies, "owner_id": m.ownerId, "wire_id": m.envelopeId,
            ]
            o["args"] = (try? JSONSerialization.jsonObject(with: m.args)) ?? NSNull()
            o["last_error"] = m.lastError.map { ["message": $0.message, "code": $0.code as Any, "status": $0.status as Any] } ?? NSNull()
            o["acked_at"] = m.ackedAt ?? NSNull()
            if m.state == .held || m.minVersion != nil || m.maxVersion != nil {
                o["min_version"] = m.minVersion ?? NSNull()
                o["max_version"] = m.maxVersion ?? NSNull()
            }
            return o
        }
        return try JSONSerialization.data(withJSONObject: ["format": 1, "owner_id": ownerId, "mutations": rows],
                                          options: [.prettyPrinted, .sortedKeys])
    }
}
