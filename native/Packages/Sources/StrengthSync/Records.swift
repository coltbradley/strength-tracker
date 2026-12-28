// The Record list, one lift's records, and goals (ST-155). Ported from
// pwa/src/lib/record.ts and data.ts. Every number is a row of a SQL view:
// v_session_best_e1rm, v_goal_progress and v_strength_benchmark_points. This
// file orders and picks rows; it never derives an e1RM.

import CoreBridge
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthPresentation
import StrengthStore
import Supabase

// MARK: rows

struct RecordSetRow: Codable, Sendable {
    var id: String
    var exerciseId: String
    var sessionId: String
    var performedAt: String
    enum CodingKeys: String, CodingKey {
        case id, exerciseId = "exercise_id", sessionId = "session_id", performedAt = "performed_at"
    }
}

/// `v_session_best_e1rm`: the best e1RM of one lift in one session.
public struct SessionE1rm: Codable, Equatable, Sendable, Identifiable {
    public var exerciseId: String
    public var sessionId: String
    public var performedAt: String
    public var bestE1rmKg: Double
    public var id: String { "\(sessionId)|\(exerciseId)" }
    enum CodingKeys: String, CodingKey {
        case exerciseId = "exercise_id", sessionId = "session_id", performedAt = "performed_at", bestE1rmKg = "best_e1rm_kg"
    }
    public init(exerciseId: String, sessionId: String, performedAt: String, bestE1rmKg: Double) {
        self.exerciseId = exerciseId
        self.sessionId = sessionId
        self.performedAt = performedAt
        self.bestE1rmKg = bestE1rmKg
    }
}

/// `v_strength_benchmark_points`: the best single set at one load in one session.
public struct RepRecord: Codable, Equatable, Sendable, Identifiable {
    public var kind: String
    public var loadKg: Double
    /// "reps" or "seconds".
    public var measure: String
    public var sessionId: String
    public var performedAt: String
    public var bestValue: Double
    public var id: String { "\(kind)|\(loadKg)|\(sessionId)" }
    enum CodingKeys: String, CodingKey {
        case kind, measure
        case loadKg = "load_kg", sessionId = "session_id", performedAt = "performed_at", bestValue = "best_value"
    }
    public init(kind: String, loadKg: Double, measure: String, sessionId: String, performedAt: String, bestValue: Double) {
        self.kind = kind
        self.loadKg = loadKg
        self.measure = measure
        self.sessionId = sessionId
        self.performedAt = performedAt
        self.bestValue = bestValue
    }
}

/// `v_goal_progress`.
public struct GoalProgress: Codable, Equatable, Sendable, Identifiable {
    /// nil while the pin is on its way to the server.
    public var goalId: String?
    public var exerciseId: String
    public var exerciseName: String?
    public var targetE1rmKg: Double
    public var targetDate: String?
    /// Best of the last 45 days.
    public var recentBestE1rmKg: Double?
    public var alltimeBestE1rmKg: Double?
    public var pctOfTarget: Double?
    public var id: String { exerciseId }
    enum CodingKeys: String, CodingKey {
        case goalId = "goal_id", exerciseId = "exercise_id", exerciseName = "exercise_name"
        case targetE1rmKg = "target_e1rm_kg", targetDate = "target_date", recentBestE1rmKg = "recent_best_e1rm_kg"
        case alltimeBestE1rmKg = "alltime_best_e1rm_kg", pctOfTarget = "pct_of_target"
    }
    public init(goalId: String?, exerciseId: String, exerciseName: String? = nil, targetE1rmKg: Double,
                targetDate: String? = nil, recentBestE1rmKg: Double? = nil, alltimeBestE1rmKg: Double? = nil,
                pctOfTarget: Double? = nil) {
        self.goalId = goalId
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.targetE1rmKg = targetE1rmKg
        self.targetDate = targetDate
        self.recentBestE1rmKg = recentBestE1rmKg
        self.alltimeBestE1rmKg = alltimeBestE1rmKg
        self.pctOfTarget = pctOfTarget
    }
}

// MARK: the list

public struct RecordIndexEntry: Codable, Equatable, Sendable {
    public struct Session: Codable, Equatable, Sendable {
        public var id: String
        /// Live sets of this exercise in the session.
        public var sets: Int
        /// Newest performed_at among them.
        public var at: String
        public init(id: String, sets: Int, at: String) {
            self.id = id
            self.sets = sets
            self.at = at
        }
    }
    public struct SetRef: Codable, Equatable, Sendable { var id: String; var sessionId: String }

    public var exerciseId: String
    public var sessions: [Session]
    /// The newest few set ids, so a pending void finds its session.
    public var setIds: [SetRef]
    /// Newest first.
    public var e1rms: [SessionE1rm]
    /// At least one set is on this phone and not sent yet.
    public var onPhone = false

    public init(exerciseId: String, sessions: [Session] = [], setIds: [SetRef] = [], e1rms: [SessionE1rm] = []) {
        self.exerciseId = exerciseId
        self.sessions = sessions
        self.setIds = setIds
        self.e1rms = e1rms
    }

    /// Empty for a goal on a lift never logged.
    public var lastAt: String { sessions.map(\.at).max() ?? "" }
    public var e1rmKg: Double? { e1rms.first?.bestE1rmKg }
    public func recentSessions(now: Date) -> Int {
        let cutoff = ISOTime.string(now.addingTimeInterval(-Double(Records.recentWindowDays) * 86_400))
        return sessions.count { $0.at >= cutoff }
    }
}

public struct RecordIndex: Codable, Equatable, Sendable {
    public var entries: [RecordIndexEntry]
    /// The scan ran out of pages: the oldest exercises may be missing.
    public var truncated: Bool
    public init(entries: [RecordIndexEntry], truncated: Bool) {
        self.entries = entries
        self.truncated = truncated
    }
}

public struct RecordRow: Equatable, Sendable, Identifiable {
    public var exerciseId: String
    public var name: String
    public var lastAt: String
    public var recentSessions: Int
    public var e1rmKg: Double?
    public var onPhone: Bool
    public var goal: GoalProgress?
    public var id: String { exerciseId }
}

public enum Records {
    public static let recentWindowDays = 90
    /// A lift whose name is not known here. Never its id, which is no name.
    public static let unnamed = "Exercise"
    static let keepSetIds = 25

    static func buildIndex(sets: [RecordSetRow], e1rms: [SessionE1rm]) -> [RecordIndexEntry] {
        var by: [String: RecordIndexEntry] = [:]
        // Where each session stands in its lift's list: a long log has thousands of sets.
        var place: [String: [String: Int]] = [:]
        for s in sets.sorted(by: { $0.performedAt > $1.performedAt }) {
            // Newest first, so a session's first set here is its newest.
            if let i = place[s.exerciseId]?[s.sessionId] {
                by[s.exerciseId]?.sessions[i].sets += 1
            } else {
                place[s.exerciseId, default: [:]][s.sessionId] = by[s.exerciseId]?.sessions.count ?? 0
                by[s.exerciseId, default: RecordIndexEntry(exerciseId: s.exerciseId)].sessions.append(.init(id: s.sessionId, sets: 1, at: s.performedAt))
            }
            if let held = by[s.exerciseId]?.setIds.count, held < keepSetIds {
                by[s.exerciseId]?.setIds.append(.init(id: s.id, sessionId: s.sessionId))
            }
        }
        for r in e1rms.sorted(by: { $0.performedAt > $1.performedAt }) { by[r.exerciseId]?.e1rms.append(r) }
        return by.values.sorted { $0.exerciseId < $1.exerciseId }
    }

    private static func add(_ sessions: inout [RecordIndexEntry.Session], _ id: String, _ at: String) {
        if let i = sessions.firstIndex(where: { $0.id == id }) {
            sessions[i].sets += 1
            sessions[i].at = max(sessions[i].at, at)
        } else {
            sessions.append(.init(id: id, sets: 1, at: at))
        }
    }

    /// Lay this phone's log over the server's index: a set voided or a session
    /// discarded here leaves before the server knows, and an unsent set moves
    /// its exercise up. No e1RM is worked out for an unsent set; a discarded
    /// session's e1RM is dropped and the next older row of the view shows.
    /// `readAt`: when the index was read, as in `SessionHistory.merged`.
    public static func overlay(_ index: [RecordIndexEntry], log: [Mutation], readAt: Date?) -> [RecordIndexEntry] {
        var voided = Set<String>(), discarded = Set<String>()
        for m in log {
            if m.name == .voidSet, let id = m.entityId { voided.insert(id) }
            if m.name == .patchSession, let p = try? m.decodeArgs(SessionPatch.self), p.discardedAt != nil {
                discarded.insert(p.sessionId)
            }
        }
        var by = Dictionary(index.map { ($0.exerciseId, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, entry) in by {
            var e = entry
            for v in e.setIds where voided.contains(v.id) {
                if let i = e.sessions.firstIndex(where: { $0.id == v.sessionId }) { e.sessions[i].sets -= 1 }
            }
            e.sessions.removeAll { $0.sets <= 0 || discarded.contains($0.id) }
            e.e1rms.removeAll { discarded.contains($0.sessionId) }
            by[id] = e
        }
        for m in log where m.name == .logSet && m.mayBeMissing(from: readAt) {
            guard let s = try? m.decodeArgs(SetRow.self), !voided.contains(s.id), !discarded.contains(s.sessionId) else { continue }
            var e = by[s.exerciseId] ?? RecordIndexEntry(exerciseId: s.exerciseId)
            // Sent, but its answer was lost: the server already counted it.
            if !e.setIds.contains(where: { $0.id == s.id }) { add(&e.sessions, s.sessionId, s.performedAt) }
            if m.state != .acked { e.onPhone = true }
            by[s.exerciseId] = e
        }
        return by.values.filter { !$0.sessions.isEmpty }.sorted { $0.exerciseId < $1.exerciseId }
    }

    /// One lift's sets with this phone's log laid over them, as `overlay` does.
    public static func overlaySets(_ rows: [SetRow], exerciseId: String, log: [Mutation], readAt: Date?) -> [RecordSet] {
        var voided = Set<String>(), discarded = Set<String>()
        for m in log {
            if m.name == .voidSet, let id = m.entityId { voided.insert(id) }
            if m.name == .patchSession, let p = try? m.decodeArgs(SessionPatch.self), p.discardedAt != nil { discarded.insert(p.sessionId) }
        }
        var all = rows
        var held = Set(rows.map(\.id))
        for m in log where m.name == .logSet && m.mayBeMissing(from: readAt) {
            guard let s = try? m.decodeArgs(SetRow.self), s.exerciseId == exerciseId, held.insert(s.id).inserted else { continue }
            all.append(s)
        }
        return all.filter { !voided.contains($0.id) && !discarded.contains($0.sessionId) }.compactMap { RecordSet($0) }
    }

    /// What each session holds, from the lifts' own lists: its lifts in the
    /// order they were finished, and its sets.
    public static func contents(_ index: [RecordIndexEntry]) -> [String: (lifts: [String], sets: Int)] {
        var by: [String: [(id: String, at: String, sets: Int)]] = [:]
        for e in index {
            for s in e.sessions { by[s.id, default: []].append((id: e.exerciseId, at: s.at, sets: s.sets)) }
        }
        return by.mapValues { lifts in
            let inOrder = lifts.sorted { a, b in a.at != b.at ? a.at < b.at : a.id < b.id }
            return (lifts: inOrder.map { $0.id }, sets: inOrder.reduce(0) { $0 + $1.sets })
        }
    }

    /// Lowercase, without accents or punctuation.
    static func searchKey(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: " ")
    }

    /// Most recent local day first, then most sessions in the window, then
    /// name. A lift with a goal is pinned and is not repeated under `recent`.
    public static func lists(_ index: [RecordIndexEntry], goals: [GoalProgress], names: [String: String], search: String,
                             now: Date = Date(), calendar: Calendar = .current) -> (pinned: [RecordRow], recent: [RecordRow]) {
        let goalBy = Dictionary(goals.map { ($0.exerciseId, $0) }, uniquingKeysWith: { a, _ in a })
        var rows = index.map { e in
            RecordRow(exerciseId: e.exerciseId, name: names[e.exerciseId] ?? goalBy[e.exerciseId]?.exerciseName ?? unnamed,
                      lastAt: e.lastAt, recentSessions: e.recentSessions(now: now), e1rmKg: e.e1rmKg, onPhone: e.onPhone,
                      goal: goalBy[e.exerciseId])
        }
        let logged = Set(index.map(\.exerciseId))
        for g in goals where !logged.contains(g.exerciseId) {
            rows.append(RecordRow(exerciseId: g.exerciseId, name: names[g.exerciseId] ?? g.exerciseName ?? unnamed,
                                  lastAt: "", recentSessions: 0, e1rmKg: g.alltimeBestE1rmKg, onPhone: false, goal: g))
        }
        let words = searchKey(search).split(separator: " ")
        let sorted = rows.filter { r in
            let key = searchKey(r.name)
            return words.allSatisfy { key.contains($0) }
        }
        .map { ($0, ISOTime.date($0.lastAt).map(calendar.startOfDay) ?? .distantPast) }
        .sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if a.0.recentSessions != b.0.recentSessions { return a.0.recentSessions > b.0.recentSessions }
            let byName = a.0.name.localizedCompare(b.0.name)
            return byName == .orderedSame ? a.0.exerciseId < b.0.exerciseId : byName == .orderedAscending
        }.map(\.0)
        return (sorted.filter { $0.goal != nil }, sorted.filter { $0.goal == nil })
    }

    /// The record at each load, heaviest first: the view's row with the most
    /// reps (or seconds), the earliest one when it was only equalled since.
    public static func best(_ points: [RepRecord]) -> [RepRecord] {
        var by: [String: RepRecord] = [:]
        for p in points {
            let key = "\(p.kind)|\(p.loadKg)"
            if let held = by[key], held.bestValue > p.bestValue
                || (held.bestValue == p.bestValue && held.performedAt <= p.performedAt) { continue }
            by[key] = p
        }
        return by.values.sorted { $0.loadKg != $1.loadKg ? $0.loadKg > $1.loadKg : $0.kind < $1.kind }
    }

    // MARK: goal targets

    /// One - or + tap: 2.5 kg or 5 lb.
    public static func goalStep(_ unit: LoadUnit) -> Double { unit == .kg ? 2.5 : 5 }

    static func storedKg(_ value: Double, _ unit: LoadUnit) -> Double {
        ((unit == .kg ? value : Units.lbToKg(value)) * 100).rounded() / 100
    }

    /// Stored in kg, stepped in the unit the lifter reads.
    public static func stepGoalKg(_ kg: Double, up: Bool, unit: LoadUnit) -> Double {
        let step = goalStep(unit)
        return storedKg(max(step, Units.toDisplay(kg, unit) + (up ? step : -step)), unit)
    }

    /// The first target: about 5% over the current e1RM, rounded up to a step
    /// and always at least one step above it.
    public static func defaultGoalKg(e1rmKg: Double, unit: LoadUnit) -> Double {
        let step = goalStep(unit)
        let up = (Units.toDisplay(e1rmKg * 1.05, unit) / step).rounded(.up) * step
        return storedKg(max(up, Units.toDisplay(e1rmKg, unit) + step), unit)
    }

    /// v_goal_progress's own ratio, shown after a tap until the view answers. Never stored or sent.
    public static func optimisticPct(recentBestKg: Double?, targetKg: Double) -> Double? {
        guard let recentBestKg, targetKg > 0 else { return nil }
        return (recentBestKg / targetKg * 1000).rounded() / 10
    }
}

/// The words of the Record screens that carry a load, so one sweep covers them.
public enum RecordText {
    public static func load(_ kg: Double, _ unit: LoadUnit) -> String { formatLoadWithUnit(kg, unit) }

    public static func e1rm(_ kg: Double?, _ unit: LoadUnit) -> String { kg.map { load($0, unit) } ?? "—" }

    public static func goal(_ g: GoalProgress, _ unit: LoadUnit) -> String {
        guard let best = g.recentBestE1rmKg else { return "Goal \(load(g.targetE1rmKg, unit)) · no estimate in the last 45 days" }
        let pct = g.pctOfTarget.map { " · \(jsNumberText($0))%" } ?? ""
        return "\(load(best, unit)) of \(load(g.targetE1rmKg, unit))\(pct)"
    }

    /// "Tue 22 Dec · 1 session in 90 days".
    public static func lift(_ r: RecordRow, today: String, timeZone: TimeZone) -> String {
        guard let at = ISOTime.date(r.lastAt) else { return "Not logged yet" }
        let day = Dates.day(Dates.localDate(at, timeZone), today: today)
        let count = r.recentSessions == 0 ? "no sessions" : r.recentSessions == 1 ? "1 session" : "\(r.recentSessions) sessions"
        return "\(day) · \(count) in \(Records.recentWindowDays) days" + (r.onPhone ? " · on phone, not sent yet" : "")
    }
}

// MARK: the server

/// One lift's records, straight from the views.
public struct LiftRecords: Codable, Equatable, Sendable {
    /// The highest session e1RM ever, and when.
    public var bestE1rm: SessionE1rm?
    /// The newest sessions' e1RMs, newest first: 26 weeks of them and more.
    public var recentE1rms: [SessionE1rm]
    /// The best at each load.
    public var reps: [RepRecord]
    /// Every session's best at every load, over the 26 weeks the page charts.
    public var points: [RepRecord]
    /// More rows than one read allows: a record may be missing.
    public var truncated: Bool
    public init(bestE1rm: SessionE1rm?, recentE1rms: [SessionE1rm], reps: [RepRecord], points: [RepRecord] = [], truncated: Bool = false) {
        self.bestE1rm = bestE1rm
        self.recentE1rms = recentE1rms
        self.reps = reps
        self.points = points
        self.truncated = truncated
    }

    /// A copy saved before there were `points` still opens.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bestE1rm = try c.decodeIfPresent(SessionE1rm.self, forKey: .bestE1rm)
        recentE1rms = try c.decode([SessionE1rm].self, forKey: .recentE1rms)
        reps = try c.decode([RepRecord].self, forKey: .reps)
        points = try c.decodeIfPresent([RepRecord].self, forKey: .points) ?? []
        truncated = try c.decode(Bool.self, forKey: .truncated)
    }
}

/// One lift's newest sets, warm-ups included, newest first.
public struct LiftSets: Codable, Equatable, Sendable {
    public var rows: [SetRow]
    public var hasOlder: Bool
    public init(rows: [SetRow], hasOlder: Bool) {
        self.rows = rows
        self.hasOlder = hasOlder
    }
}

public extension LiftFacts {
    init(records: LiftRecords?, sets: Cached<LiftSets>?, weeks: [String: Int]?, goalKg: Double?, exerciseId: String, log: [Mutation]) {
        self.init()
        estimates = (records?.recentE1rms ?? []).compactMap(Self.estimate)
        best = records?.bestE1rm.flatMap(Self.estimate)
        points = (records?.points ?? []).compactMap(Self.best)
        self.records = (records?.reps ?? []).compactMap(Self.best)
        // With no answer, what this phone holds is only a part: nothing is shown as the lift's sets.
        self.sets = sets.map { Records.overlaySets($0.value.rows, exerciseId: exerciseId, log: log, readAt: $0.fetchedAt) }
        hasOlderSets = sets?.value.hasOlder ?? false
        self.weeks = weeks
        self.goalKg = goalKg
    }

    private static func estimate(_ e: SessionE1rm) -> LiftEstimate? {
        ISOTime.date(e.performedAt).map { LiftEstimate(sessionId: e.sessionId, at: $0, kg: e.bestE1rmKg) }
    }

    private static func best(_ p: RepRecord) -> LiftBest? {
        ISOTime.date(p.performedAt).map {
            LiftBest(kind: p.kind, kg: p.loadKg, isSeconds: p.measure == "seconds", sessionId: p.sessionId, at: $0, value: Int(p.bestValue))
        }
    }
}

public enum GoalError: Error, Equatable, Sendable {
    case offline
    case failed(String)
    public var message: String {
        switch self {
        case .offline: "Needs a connection to pin or change goals."
        case .failed(let m): "Couldn’t save the goal: \(m)"
        }
    }
}

/// What the Record screens read, and the goal writes (online only, as the PWA's are).
public protocol RecordSource: Sendable {
    func sessions(before last: SessionSummary) async -> Cached<[SessionSummary]>?
    func skips(sessionId: String) async -> Cached<[SessionSkipInsert]>?
    func setNotes(sessionId: String, setIds: [String]) async -> Cached<[SetNote]>?
    func recordIndex() async -> Cached<RecordIndex>?
    /// Every session's e1RMs, for an index whose sets come from the local store.
    func sessionE1rms() async -> Cached<[SessionE1rm]>?
    func lift(exerciseId: String) async -> Cached<LiftRecords>?
    func liftSets(exerciseId: String) async -> Cached<LiftSets>?
    /// Working sets by week from the Monday `from`; a week with none is absent.
    func liftWeeks(exerciseId: String, from: String) async -> Cached<[String: Int]>?
    /// A session by its id: one row, or none when it is gone.
    func session(id: String) async -> Cached<[SessionSummary]>?
    func planned(sessionId: String) async -> Cached<[AskedLift]>?
    func goals() async -> Cached<[GoalProgress]>?
    /// Pin, or move the target. A date the coach set is left alone.
    func setGoal(exerciseId: String, targetKg: Double) async throws
    /// Undo of an unpin: the exact row, its date included.
    func restoreGoal(_ goal: GoalProgress) async throws
    func removeGoal(exerciseId: String) async throws
}

public extension RecordSource {
    /// A source with no local store beside it (fixtures) is never asked.
    func sessionE1rms() async -> Cached<[SessionE1rm]>? { nil }
}

public final class RecordService: RecordSource {
    let reads: SupabaseReads
    let ownerId: String

    public init(reads: SupabaseReads, ownerId: String) {
        self.reads = reads
        self.ownerId = ownerId
    }

    public func sessions(before last: SessionSummary) async -> Cached<[SessionSummary]>? { await reads.sessions(before: last) }
    public func skips(sessionId: String) async -> Cached<[SessionSkipInsert]>? { await reads.skips(sessionId: sessionId) }
    public func setNotes(sessionId: String, setIds: [String]) async -> Cached<[SetNote]>? {
        await reads.setNotes(sessionId: sessionId, setIds: setIds)
    }
    public func session(id: String) async -> Cached<[SessionSummary]>? { await reads.session(id: id) }
    public func planned(sessionId: String) async -> Cached<[AskedLift]>? { await reads.planned(sessionId: sessionId) }

    static let page = 1000
    static let maxPages = 20

    /// Newest first by `performed_at`, each page starting AT the last one's
    /// final instant and deduped by key, so rows tied there are not lost. A
    /// whole page at one instant is stepped past, and reported as truncated.
    static func scan<T: Sendable>(page: Int = page, maxPages: Int = maxPages, at: (T) -> String, key: (T) -> String,
                                  _ fetch: (_ cursor: String?, _ strict: Bool) async throws -> [T]) async throws -> (rows: [T], truncated: Bool) {
        var out: [T] = [], seen = Set<String>(), cursor: String?, strict = false, lossy = false
        for _ in 0..<maxPages {
            let rows = try await fetch(cursor, strict)
            strict = false
            for r in rows where seen.insert(key(r)).inserted { out.append(r) }
            guard rows.count >= page, let last = rows.last else { return (out, lossy) }
            if at(last) == cursor { strict = true; lossy = true }
            cursor = at(last)
        }
        return (out, true)
    }

    private func newestFirst<T: Decodable & Sendable>(_ view: String, _ select: String, at: (T) -> String,
                                                      key: (T) -> String) async throws -> (rows: [T], truncated: Bool) {
        try await Self.scan(at: at, key: key) { cursor, strict in
            var q = [("select", select), ("order", "performed_at.desc"), ("limit", "\(Self.page)")]
            if let cursor { q.append(("performed_at", "\(strict ? "lt" : "lte").\(cursor)")) }
            return try reads.decode([T].self, try await reads.get(view, q))
        }
    }

    public func recordIndex() async -> Cached<RecordIndex>? {
        await reads.cached("record_index", "record-index") {
            let sets: (rows: [RecordSetRow], truncated: Bool) = try await newestFirst(
                "v_live_sets", "id,exercise_id,session_id,performed_at", at: \.performedAt, key: \.id)
            let e1rms: (rows: [SessionE1rm], truncated: Bool) = try await newestFirst(
                "v_session_best_e1rm", "exercise_id,session_id,performed_at,best_e1rm_kg", at: \.performedAt, key: \.id)
            return RecordIndex(entries: Records.buildIndex(sets: sets.rows, e1rms: e1rms.rows),
                               truncated: sets.truncated || e1rms.truncated)
        }
    }

    public func sessionE1rms() async -> Cached<[SessionE1rm]>? {
        await reads.cached("session_e1rms", "session-e1rms") {
            let e1rms: (rows: [SessionE1rm], truncated: Bool) = try await newestFirst(
                "v_session_best_e1rm", "exercise_id,session_id,performed_at,best_e1rm_kg", at: \.performedAt, key: \.id)
            return e1rms.rows
        }
    }

    public func lift(exerciseId: String) async -> Cached<LiftRecords>? {
        await reads.cached("lift_records", "lift:\(exerciseId)") {
            let e1rm = [("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("exercise_id", "eq.\(exerciseId)")]
            let best = try reads.decode([SessionE1rm].self, try await reads.get(
                "v_session_best_e1rm", e1rm + [("order", "best_e1rm_kg.desc,performed_at.asc"), ("limit", "1")]))
            // More than one a day for 26 weeks. Counted, not cut by date, so a lift left alone for longer still has its newest.
            let recent = try reads.decode([SessionE1rm].self, try await reads.get(
                "v_session_best_e1rm", e1rm + [("order", "performed_at.desc"), ("limit", "200")]))
            let points: (rows: [RepRecord], truncated: Bool) = try await Self.scan(at: \.performedAt, key: \.id) { cursor, strict in
                var q = [("select", "kind,load_kg,measure,session_id,performed_at,best_value"), ("exercise_id", "eq.\(exerciseId)"),
                         ("order", "performed_at.desc"), ("limit", "\(Self.page)")]
                if let cursor { q.append(("performed_at", "\(strict ? "lt" : "lte").\(cursor)")) }
                return try reads.decode([RepRecord].self, try await reads.get("v_strength_benchmark_points", q))
            }
            let since = LiftPage.since(Date())
            return LiftRecords(bestE1rm: best.first, recentE1rms: recent, reps: Records.best(points.rows),
                               points: points.rows.filter { p in ISOTime.date(p.performedAt).map { $0 >= since } ?? false },
                               truncated: points.truncated)
        }
    }

    static let liftSetsLimit = 400

    public func liftSets(exerciseId: String) async -> Cached<LiftSets>? {
        await reads.cached("lift_sets", "lift-sets:\(exerciseId)") {
            let rows = try reads.decode([SetRow].self, try await reads.get("v_live_sets", [
                ("select", "id,session_id,exercise_id,prescription_id,set_index,set_type,load_kg,reps,performed_at,rest_seconds_actual,load_entry,rpe,entered_load,entered_unit,duration_seconds"),
                ("exercise_id", "eq.\(exerciseId)"), ("order", "performed_at.desc,id.desc"), ("limit", "\(Self.liftSetsLimit)"),
            ]))
            return LiftSets(rows: rows, hasOlder: rows.count >= Self.liftSetsLimit)
        }
    }

    public func liftWeeks(exerciseId: String, from: String) async -> Cached<[String: Int]>? {
        await reads.cached("lift_weeks", "lift-weeks:\(exerciseId)") {
            struct Week: Decodable { var week_start: String; var working_sets: Int }
            let rows = try reads.decode([Week].self, try await reads.get("v_weekly_volume", [
                ("select", "week_start,working_sets"), ("exercise_id", "eq.\(exerciseId)"), ("week_start", "gte.\(from)"), ("order", "week_start"),
            ]))
            return Dictionary(rows.map { ($0.week_start, $0.working_sets) }, uniquingKeysWith: +)
        }
    }

    public func goals() async -> Cached<[GoalProgress]>? {
        await reads.cached("goals", "goals") {
            try reads.decode([GoalProgress].self, try await reads.get("v_goal_progress", [
                ("select", "goal_id,exercise_id,exercise_name,target_e1rm_kg,target_date,recent_best_e1rm_kg,alltime_best_e1rm_kg,pct_of_target"),
                ("order", "exercise_id"),
            ]))
        }
    }

    // MARK: goal writes

    public func setGoal(exerciseId: String, targetKg: Double) async throws {
        // No target_date key: an upsert changes only the columns it is given.
        try await upsert(["exercise_id": exerciseId, "target_e1rm_kg": targetKg])
    }

    public func restoreGoal(_ goal: GoalProgress) async throws {
        var body: [String: Any] = ["exercise_id": goal.exerciseId, "target_e1rm_kg": goal.targetE1rmKg,
                                   "target_date": goal.targetDate.map { $0 as Any } ?? NSNull()]
        if let id = goal.goalId { body["id"] = id }
        try await upsert(body)
    }

    public func removeGoal(exerciseId: String) async throws {
        try await write("DELETE", [URLQueryItem(name: "exercise_id", value: "eq.\(exerciseId)")], prefer: "return=minimal", body: nil)
    }

    private func upsert(_ body: [String: Any]) async throws {
        try await write("POST", [URLQueryItem(name: "on_conflict", value: "user_id,exercise_id")],
                        prefer: "resolution=merge-duplicates,return=minimal", body: body)
    }

    private func write(_ method: String, _ query: [URLQueryItem], prefer: String, body: [String: Any]?) async throws {
        var comps = URLComponents(url: reads.config.url.appendingPathComponent("rest/v1/goals"), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 12
        req.httpMethod = method
        req.setValue(prefer, forHTTPHeaderField: "Prefer")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys) }
        // `owner`: a goal is never written with another account's token.
        switch await reads.http.send(req, owner: ownerId) {
        case .response(let data, let status):
            guard (200..<300).contains(status) else { throw GoalError.failed(postgrestError(data, status: status).message) }
        case .network: throw GoalError.offline
        case .token(.signedOut), .otherAccount: throw GoalError.failed("this account is signed out")
        case .token(.noAnswer(let m)): throw GoalError.failed(m)
        }
    }
}
