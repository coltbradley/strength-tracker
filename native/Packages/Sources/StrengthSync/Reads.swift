// Reads for the first build: simple fetch-and-cache behind `StrengthSync`, so
// the real sync engine replaces it without touching a screen. A read that got
// no response serves the cache as "offline"; a read the server ANSWERED with
// an error serves the cache as "couldn't refresh" (never as offline).

import CoreBridge
import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
import Supabase

public struct PlannedWorkout: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var programId: String
    public var dayIndex: Int?
    public var label: String?
    public var notes: String?
    public var scheduledDate: String?
    public var planNote: String?
    public var skippedAt: String?
    public var exerciseCount: Int?
    enum CodingKeys: String, CodingKey {
        case id, label, notes
        case programId = "program_id", dayIndex = "day_index", scheduledDate = "scheduled_date"
        case planNote = "plan_note", skippedAt = "skipped_at", exerciseCount = "exercise_count"
    }
}

public struct ResolvedPrescription: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var plannedWorkoutId: String
    public var exerciseId: String
    public var exerciseName: String
    public var position: Int
    public var sets: Int
    public var repsMin: Int
    public var repsMax: Int
    public var restSeconds: Int?
    public var notes: String?
    public var loadKg: Double?
    public var loadPctTm: Double?
    public var resolvedLoadKg: Double?
    public var supersetGroup: Int?
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var setType: SetType?
    public var section: String?
    public var tracking: String?
    /// primary / accessory / prehab / optional; nil = unspecified. Carried so a copy keeps it.
    public var role: String?
    /// The coach's target RPE, for the same reason.
    public var targetRpe: Double?

    enum CodingKeys: String, CodingKey {
        case id, position, sets, notes, section, tracking, role, targetRpe = "target_rpe"
        case plannedWorkoutId = "planned_workout_id", exerciseId = "exercise_id", exerciseName = "exercise_name"
        case repsMin = "reps_min", repsMax = "reps_max", restSeconds = "rest_seconds", loadKg = "load_kg"
        case loadPctTm = "load_pct_tm", resolvedLoadKg = "resolved_load_kg", supersetGroup = "superset_group"
        case loadEntry = "load_entry", enteredLoad = "entered_load", enteredUnit = "entered_unit", setType = "set_type"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        plannedWorkoutId = try c.decode(String.self, forKey: .plannedWorkoutId)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        exerciseName = try c.decodeIfPresent(String.self, forKey: .exerciseName) ?? "Exercise"
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        sets = try c.decodeIfPresent(Int.self, forKey: .sets) ?? 1
        repsMin = try c.decodeIfPresent(Int.self, forKey: .repsMin) ?? 0
        repsMax = try c.decodeIfPresent(Int.self, forKey: .repsMax) ?? repsMin
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .restSeconds)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        loadKg = Self.lossy(c, .loadKg)
        loadPctTm = Self.lossy(c, .loadPctTm)
        resolvedLoadKg = Self.lossy(c, .resolvedLoadKg)
        supersetGroup = try c.decodeIfPresent(Int.self, forKey: .supersetGroup)
        loadEntry = try c.decodeIfPresent(String.self, forKey: .loadEntry)
        enteredLoad = Self.lossy(c, .enteredLoad)
        enteredUnit = try c.decodeIfPresent(String.self, forKey: .enteredUnit)
        setType = try? c.decodeIfPresent(SetType.self, forKey: .setType)
        section = try c.decodeIfPresent(String.self, forKey: .section)
        tracking = try c.decodeIfPresent(String.self, forKey: .tracking)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        targetRpe = Self.lossy(c, .targetRpe)
    }

    static func lossy(_ c: KeyedDecodingContainer<CodingKeys>, _ k: CodingKeys) -> Double? {
        if let d = try? c.decodeIfPresent(Double.self, forKey: k) { return d }
        if let s = try? c.decodeIfPresent(String.self, forKey: k) { return Double(s) }
        return nil
    }
}

public struct ExerciseInfo: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var equipment: String?
    /// What it trains and how, only on rows from the whole-library read: what
    /// stands in for a lift is chosen by them.
    public var primaryMuscles: [String]?
    public var mechanic: String?
    public var force: String?
    public var category: String?
    public var level: String?

    enum CodingKeys: String, CodingKey {
        case id, name, equipment, mechanic, force, category, level
        case primaryMuscles = "primary_muscles"
    }

    public init(id: String, name: String, equipment: String?, primaryMuscles: [String]? = nil, mechanic: String? = nil,
                force: String? = nil, category: String? = nil, level: String? = nil) {
        self.id = id
        self.name = name
        self.equipment = equipment
        self.primaryMuscles = primaryMuscles
        self.mechanic = mechanic
        self.force = force
        self.category = category
        self.level = level
    }

    public var libraryLift: LibraryLift {
        LibraryLift(id: id, name: name, equipment: equipment, muscles: primaryMuscles ?? [], mechanic: mechanic, force: force,
                    category: category, level: level)
    }
}

public struct SessionSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var plannedWorkoutId: String?
    public var startedAt: String
    public var endedAt: String?
    public var sessionRpe: Double?
    /// The lifter's own words about the session.
    public var notes: String?
    public init(id: String, plannedWorkoutId: String?, startedAt: String, endedAt: String?, sessionRpe: Double?, notes: String? = nil) {
        self.id = id
        self.plannedWorkoutId = plannedWorkoutId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sessionRpe = sessionRpe
        self.notes = notes
    }
    enum CodingKeys: String, CodingKey {
        case id, notes
        case plannedWorkoutId = "planned_workout_id", startedAt = "started_at", endedAt = "ended_at"
        case sessionRpe = "session_rpe"
    }
}

public struct TodayPlan: Codable, Equatable, Sendable {
    /// Days scheduled in the asked date range, across live confirmed programs.
    public var workouts: [PlannedWorkout]
    /// Planned days that are DONE (their session has ended_at).
    public var doneWorkoutIds: [String]
    /// Program id -> name, for the "TODAY · PROGRAM" eyebrow.
    public var programNames: [String: String]
    public init(workouts: [PlannedWorkout], doneWorkoutIds: [String], programNames: [String: String] = [:]) {
        self.workouts = workouts
        self.doneWorkoutIds = doneWorkoutIds
        self.programNames = programNames
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workouts = try c.decode([PlannedWorkout].self, forKey: .workouts)
        doneWorkoutIds = try c.decode([String].self, forKey: .doneWorkoutIds)
        programNames = (try? c.decode([String: String].self, forKey: .programNames)) ?? [:]
    }
}

/// The read surface the screens use. Swapped for the sync engine later.
public protocol StrengthSync: Sendable {
    /// Planned days from `from` to `to` (local dates, inclusive): the week strip and today.
    func week(from: String, to: String) async -> Cached<TodayPlan>?
    func prescriptions(plannedWorkoutId: String) async -> Cached<[ResolvedPrescription]>?
    /// What the last of these reads saved on this phone: shown first, while the read itself is made.
    func savedWeek(from: String, to: String) -> Cached<TodayPlan>?
    func savedPrescriptions(plannedWorkoutId: String) -> Cached<[ResolvedPrescription]>?
    func exercises(ids: [String]) async -> Cached<[ExerciseInfo]>?
    /// Every exercise this account can see, for search (ExerciseLibrary.swift).
    func exerciseLibrary() async -> Cached<[ExerciseInfo]>?
    /// The library as this phone last read it, at once and without asking.
    func heldLibrary() -> [ExerciseInfo]?
    func exerciseDemo(id: String) async -> Cached<ExerciseDemo>?
    /// Add a private exercise. Online only: the server makes its id.
    func addExercise(_ new: NewExercise, ownerId: String) async throws -> ExerciseInfo
    func sessionSets(sessionId: String) async -> Cached<[SetRow]>?
    func recentSessions() async -> Cached<[SessionSummary]>?
    /// Every session of one planned day, however old, newest first.
    func sessions(plannedWorkoutId: String) async -> Cached<[SessionSummary]>?
    func plannedWorkouts(ids: [String]) async -> Cached<[PlannedWorkout]>?
    /// "Last time" for these exercises, from sessions other than `excludingSession`.
    func lastActuals(exerciseIds: [String], excludingSession: String?) async -> Cached<[String: LastActual]>?
    /// Confirmed injury episodes (v_injury_state), cached like every read.
    func injuries(ownerId: String) async -> Cached<[InjuryState]>?
    /// The recent bodyweight series, BOTH homes (v_bodyweight), newest first.
    func bodyweight(ownerId: String) async -> Cached<[BodyweightPoint]>?
}

public extension StrengthSync {
    /// A read source with no bodyweight series (fixtures) answers nothing.
    func bodyweight(ownerId: String) async -> Cached<[BodyweightPoint]>? { nil }
    func heldLibrary() -> [ExerciseInfo]? { nil }
    /// One whose recent sessions are all it has.
    func sessions(plannedWorkoutId: String) async -> Cached<[SessionSummary]>? { nil }
}

/// Reads made up for a demo or a test have saved nothing.
public extension StrengthSync {
    func savedWeek(from: String, to: String) -> Cached<TodayPlan>? { nil }
    func savedPrescriptions(plannedWorkoutId: String) -> Cached<[ResolvedPrescription]>? { nil }
}

public final class SupabaseReads: StrengthSync, @unchecked Sendable {
    let config: SupabaseConfig
    let cache: ReadCache
    let http: HTTPClient
    /// Where a read the server refused is reported (ST-159); offline is not.
    let reporter: ErrorReporter

    public convenience init(config: SupabaseConfig, auth: AuthClient, cache: ReadCache, session: URLSession = .shared,
                            reporter: ErrorReporter = NoErrorReporter()) {
        self.init(config: config, cache: cache, token: { try await auth.session.accessToken },
                  load: { try await session.data(for: $0) }, reporter: reporter)
    }

    init(config: SupabaseConfig, cache: ReadCache, token: @escaping HTTPClient.Token, load: @escaping HTTPClient.Load,
         wait: @escaping HTTPClient.Wait = { try? await Task.sleep(for: $0) }, reporter: ErrorReporter = NoErrorReporter()) {
        self.reporter = reporter
        self.config = config
        self.cache = cache
        self.http = HTTPClient(anonKey: config.anonKey, token: token, load: load, wait: wait)
    }

    enum ReadError: Error {
        case offline(String)
        /// `status` and `code` are what a report may carry; the message is not.
        case refused(String, status: Int? = nil, code: String? = nil)
    }

    func get(_ path: String, _ query: [(String, String)]) async throws -> Data {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
        }
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 12
        switch await http.send(req) {
        case .network(let m):
            throw ReadError.offline(m)
        case .token(.signedOut):
            throw ReadError.refused("signed out")
        case .otherAccount(let m):
            // Reads never pass an owner; unreachable, but never a silent answer.
            throw ReadError.refused("token belongs to \(m)")
        case .token(.noAnswer(let m)):
            // Auth answered with an error (5xx, 429): not offline, "couldn't refresh".
            throw ReadError.refused(m)
        case .response(let data, let status):
            guard (200..<300).contains(status) else {
                let err = postgrestError(data, status: status)
                throw ReadError.refused(err.message, status: status, code: err.code)
            }
            return data
        }
    }

    /// Fetch fresh; on failure serve the cache, saying why. `read` is the
    /// read's fixed name, the only thing a failure report says about it; the
    /// key (with its ids and dates) never leaves the device.
    func cached<T: Codable & Sendable>(_ read: String, _ key: String, _ fetch: () async throws -> T) async -> Cached<T>? {
        if SavedCopy.isOn { return saved(key) }
        do {
            let value = try await fetch()
            let now = Date()
            if let data = try? JSONEncoder().encode(value) { try? cache.put(key, data, at: now) }
            return Cached(value: value, fetchedAt: now, stale: nil)
        } catch {
            Unsettled.mark()
            let reason: StaleReason
            switch error {
            case let ReadError.refused(m, status, code):
                reason = .refused(m)
                // Only a server's answer is a failure to report; signed out is a state.
                if status != nil { reporter.report(ErrorEvents.failedRead(read: read, status: status, code: code)) }
            case DecodingError.dataCorrupted, DecodingError.keyNotFound, DecodingError.typeMismatch, DecodingError.valueNotFound:
                reason = .refused("unreadable response")
                reporter.report(ErrorEvents.failedRead(read: read, status: nil, code: nil, undecodable: true))
            default: reason = .offline
            }
            guard let (data, at) = try? cache.get(key), let value = try? JSONDecoder().decode(T.self, from: data) else {
                return nil
            }
            return Cached(value: value, fetchedAt: at, stale: reason)
        }
    }

    /// The copy an earlier read saved, without asking the server. It says how
    /// old it is, and no more: a real read follows and says why, if it fails.
    func saved<T: Codable & Sendable>(_ key: String) -> Cached<T>? {
        guard let (data, at) = try? cache.get(key), let value = try? JSONDecoder().decode(T.self, from: data) else { return nil }
        return Cached(value: value, fetchedAt: at, stale: nil)
    }

    public func savedWeek(from: String, to: String) -> Cached<TodayPlan>? { saved(Self.weekKey(from, to)) }
    public func savedPrescriptions(plannedWorkoutId: String) -> Cached<[ResolvedPrescription]>? {
        saved(Self.prescriptionsKey(plannedWorkoutId))
    }

    func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T { try JSONDecoder().decode(t, from: data) }

    static func weekKey(_ from: String, _ to: String) -> String { "week:\(from):\(to)" }
    static func prescriptionsKey(_ day: String) -> String { "rx:\(day)" }
    static func exercisesKey(_ ids: [String]) -> String { "ex:\(ids.sorted().joined(separator: ","))" }

    static func inList(_ ids: [String]) -> String { "in.(\(ids.joined(separator: ",")))" }

    public func week(from: String, to: String) async -> Cached<TodayPlan>? {
        await cached("week", Self.weekKey(from, to)) {
            struct P: Codable { var id: String; var name: String? }
            let programs = try decode([P].self, try await get("programs", [
                ("select", "id,name"), ("confirmed_at", "not.is.null"), ("discarded_at", "is.null"),
            ]))
            guard !programs.isEmpty else { return TodayPlan(workouts: [], doneWorkoutIds: []) }
            let workouts = try decode([PlannedWorkout].self, try await get("v_plan_workouts", [
                ("select", "id,program_id,day_index,label,notes,scheduled_date,plan_note,skipped_at,exercise_count"),
                ("program_id", Self.inList(programs.map(\.id))), ("scheduled_date", "gte.\(from)"),
                ("scheduled_date", "lte.\(to)"), ("order", "scheduled_date,day_index"),
            ]))
            var done: [String] = []
            if !workouts.isEmpty {
                struct S: Codable { var planned_workout_id: String? }
                let ended = try decode([S].self, try await get("sessions", [
                    ("select", "planned_workout_id"), ("planned_workout_id", Self.inList(workouts.map(\.id))),
                    ("ended_at", "not.is.null"), ("discarded_at", "is.null"),
                ]))
                done = ended.compactMap(\.planned_workout_id)
            }
            var names: [String: String] = [:]
            for p in programs { names[p.id] = p.name }
            return TodayPlan(workouts: workouts, doneWorkoutIds: done, programNames: names)
        }
    }

    public func prescriptions(plannedWorkoutId: String) async -> Cached<[ResolvedPrescription]>? {
        await cached("prescriptions", Self.prescriptionsKey(plannedWorkoutId)) {
            try decode([ResolvedPrescription].self, try await get("v_resolved_prescriptions", [
                ("select", "*"), ("planned_workout_id", "eq.\(plannedWorkoutId)"), ("order", "position"),
            ]))
        }
    }

    public func exercises(ids: [String]) async -> Cached<[ExerciseInfo]>? {
        guard !ids.isEmpty else { return Cached(value: [], fetchedAt: Date(), stale: nil) }
        return await cached("exercises", Self.exercisesKey(ids)) {
            try decode([ExerciseInfo].self, try await get("exercises", [
                ("select", "id,name,equipment"), ("id", Self.inList(ids)),
            ]))
        }
    }

    /// The caller's `exercise_prefs` rows, FRESH, never cached: the device
    /// copy already lives in the account's log, so a cached server read could
    /// only be older than what this phone holds. Paged by primary key until a
    /// short page; a read past the ceiling throws rather than merge a partial
    /// list (the merge would upload rows it was merely not shown).
    public func exercisePrefRows() async throws -> [ExercisePrefRow] {
        let page = 1000
        var rows: [ExercisePrefRow] = []
        for n in 0..<10 {
            let got = try decode([ExercisePrefRow].self, try await get("exercise_prefs", [
                ("select", "exercise_id,bar_kg,rest_seconds,load_step_kg,load_unit,load_entry,load_style,updated_at"),
                ("order", "exercise_id.asc"), ("limit", "\(page)"), ("offset", "\(n * page)"),
            ]))
            rows += got
            if got.count < page { return rows }
        }
        throw ReadError.refused("exercise_prefs: more rows than one sync will read")
    }

    /// `v_bodyweight` only, never one table (docs/rules/record.md): a read of
    /// the standalone log alone goes blank for a lifter who only ever weighs
    /// in before training. The owner filter is the PWA's (data.ts getBodyweight).
    public func bodyweight(ownerId: String) async -> Cached<[BodyweightPoint]>? {
        await cached("bodyweight", "bodyweight:\(ownerId)") {
            try decode([BodyweightPoint].self, try await get("v_bodyweight", [
                ("select", "measured_at,weight_kg,source,source_id,user_id"), ("user_id", "eq.\(ownerId)"),
                ("order", "measured_at.desc"), ("limit", "\(Bodyweight.window)"),
            ]))
        }
    }

    public func sessionSets(sessionId: String) async -> Cached<[SetRow]>? {
        await cached("session_sets", "sets:\(sessionId)") {
            try decode([SetRow].self, try await get("v_live_sets", [
                ("select", "id,session_id,exercise_id,prescription_id,set_index,set_type,load_kg,reps,performed_at,rest_seconds_actual,load_entry,rpe,entered_load,entered_unit,duration_seconds"),
                ("session_id", "eq.\(sessionId)"), ("order", "performed_at.asc,id.asc"), ("limit", "500"),
            ]))
        }
    }

    public func recentSessions() async -> Cached<[SessionSummary]>? {
        await cached("recent_sessions", "recent-sessions") {
            try decode([SessionSummary].self, try await get("sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe,notes"), ("discarded_at", "is.null"),
                ("order", "started_at.desc,id.desc"), ("limit", "\(SessionHistory.pageSize)"),
            ]))
        }
    }

    public func sessions(plannedWorkoutId: String) async -> Cached<[SessionSummary]>? {
        await cached("day_sessions", "day-sessions:\(plannedWorkoutId)") {
            try decode([SessionSummary].self, try await get("sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe,notes"), ("planned_workout_id", "eq.\(plannedWorkoutId)"),
                ("discarded_at", "is.null"), ("order", "started_at.desc,id.desc"),
            ]))
        }
    }

    public func lastActuals(exerciseIds: [String], excludingSession: String?) async -> Cached<[String: LastActual]>? {
        guard !exerciseIds.isEmpty else { return Cached(value: [:], fetchedAt: Date(), stale: nil) }
        return await cached("last_actuals", "last:\(exerciseIds.sorted().joined(separator: ",")):\(excludingSession ?? "")") {
            var query: [(String, String)] = [
                ("select", "id,session_id,exercise_id,prescription_id,set_index,set_type,load_kg,reps,performed_at,rest_seconds_actual,load_entry,rpe,entered_load,entered_unit,duration_seconds"),
                ("exercise_id", Self.inList(exerciseIds)), ("order", "performed_at.desc,id.desc"), ("limit", "1000"),
            ]
            if let excludingSession { query.append(("session_id", "neq.\(excludingSession)")) }
            let rows = try decode([SetRow].self, try await get("v_live_sets", query))
            return LastActuals.build(rows, excludingSession: excludingSession)
        }
    }

    public func injuries(ownerId: String) async -> Cached<[InjuryState]>? {
        await cached("injuries", "injuries:\(ownerId)") {
            try decode([InjuryState].self, try await get("v_injury_state", [
                ("select", "episode_id,body_region,side,opened_on,closed_on,last_reported_at,last_reported_on,reports,state"),
                ("user_id", "eq.\(ownerId)"), ("order", "opened_on.desc"),
            ]))
        }
    }

    public func plannedWorkouts(ids: [String]) async -> Cached<[PlannedWorkout]>? {
        guard !ids.isEmpty else { return Cached(value: [], fetchedAt: Date(), stale: nil) }
        return await cached("planned_workouts", "pw:\(ids.sorted().joined(separator: ","))") {
            try decode([PlannedWorkout].self, try await get("planned_workouts", [
                ("select", "id,program_id,day_index,label,notes,scheduled_date,plan_note,skipped_at"),
                ("id", Self.inList(ids)),
            ]))
        }
    }
}

extension CharacterSet {
    /// Unreserved characters plus the PostgREST operator punctuation.
    static let urlQueryValueAllowed: CharacterSet = {
        var s = CharacterSet.alphanumerics
        s.insert(charactersIn: "-._~,()*:")
        return s
    }()
}
