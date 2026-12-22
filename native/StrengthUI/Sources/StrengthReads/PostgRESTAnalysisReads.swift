// `AnalysisReads` over PostgREST with the signed-in user's token, so RLS is
// the boundary (the app never sees another user's rows). Raw HTTP, no SDK:
// the token comes from whoever owns sign-in (supabase-swift's AuthClient in
// the iPhone v0) through `accessToken`, so this file builds on Linux and is
// tested with a stubbed transport.
//
// Errors follow AGENTS.md (Offline: cached reads): no response is `.offline`;
// a response that said no, or a body that does not decode, is `.refused`.
// Either way the last good answer is served from the cache, if there is one.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct PostgRESTConfig: Sendable {
    public var url: URL
    public var anonKey: String
    public init(url: URL, anonKey: String) {
        self.url = url
        self.anonKey = anonKey
    }
}

/// Sends one request; answers the body and the HTTP status, or throws when
/// nothing came back.
public typealias HTTPSend = @Sendable (URLRequest) async throws -> (Data, Int)

/// Why there is no access token for a read. Only `signedOut` is an answer
/// about the session; the others leave it alone (docs/rules/offline.md).
public enum TokenUnavailable: Error, Equatable, Sendable {
    /// The refresh got no response: the read is offline.
    case noAnswer
    /// The sign-in server answered something that does not end the session.
    case refused(String)
    /// Nobody is signed in, or somebody else is.
    case signedOut
}

public final class PostgRESTAnalysisReads: AnalysisReads, @unchecked Sendable {
    let config: PostgRESTConfig
    let accessToken: @Sendable () async throws -> String
    let send: HTTPSend
    let cache: ReadCacheStore
    let now: @Sendable () -> Date
    /// Where a refused or unreadable read is reported (ST-159); offline is not.
    let reporter: ErrorReporter
    /// How long to wait before the one retry of a clock-skew 401.
    let skewDelay: Duration

    public init(
        config: PostgRESTConfig,
        accessToken: @escaping @Sendable () async throws -> String,
        cache: ReadCacheStore,
        send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend,
        now: @escaping @Sendable () -> Date = { Date() },
        reporter: ErrorReporter = NoErrorReporter(),
        skewDelay: Duration = .milliseconds(1500)
    ) {
        self.skewDelay = skewDelay
        self.reporter = reporter
        self.config = config
        self.accessToken = accessToken
        self.cache = cache
        self.send = send
        self.now = now
    }

    /// No URL cache, cookies or stored credentials: `URLSession.shared` may
    /// keep responses (routes, heart rate) on disk, outside `AccountCache` and
    /// belonging to no account.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    public static let urlSessionSend: HTTPSend = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    enum ReadError: Error {
        case offline
        /// The server answered no (or the answer would not decode). `status`
        /// and `code` are what an error report may carry; the message is not.
        case refused(String, status: Int? = nil, code: String? = nil, undecodable: Bool = false)
    }

    // MARK: Reads

    public func history(limit: Int?) async -> Cached<HistoryPage>? {
        await cached("history", "mac:history:\(limit.map(String.init) ?? "all")") {
            // All of it, or nothing: a page that fails throws, so part of a
            // history is never saved or shown as the whole.
            var sessions: [HistorySession] = []
            var seen = Set<String>()
            var offset = 0
            while true {
                let page = try await get([HistorySession].self, "sessions", [
                    ("select", "id,planned_workout_id,started_at,ended_at,session_rpe"),
                    ("discarded_at", "is.null"), ("order", "started_at.desc,id.desc"),
                    ("limit", String(min(limit ?? Self.pageSize, Self.pageSize))), ("offset", String(offset)),
                ])
                offset += page.count
                // A session started while paging moves every row down one, so
                // the next page repeats a row.
                sessions += page.filter { seen.insert($0.id).inserted }
                // A limit is one page. Everything ends only on an empty page,
                // as in liftTrends: the server may cap a page below pageSize.
                if page.isEmpty || limit != nil { break }
            }
            guard !sessions.isEmpty else { return HistoryPage(sessions: [], setCounts: [], days: []) }
            let counts = try await getByIds(sessions.map(\.id)) { ids in
                try await self.get([SessionSetCount].self, "v_session_set_counts", [
                    ("select", "session_id,total_sets,working_sets"), ("session_id", ids),
                ])
            }
            let days = try await getByIds(Array(Set(sessions.compactMap(\.plannedWorkoutId))).sorted()) { ids in
                try await self.get([PlannedDay].self, "v_plan_workouts", [("select", Self.dayColumns), ("id", ids)])
            }
            return HistoryPage(sessions: sessions, setCounts: counts, days: days)
        }
    }

    public func liftTrends(weeks: Int) async -> Cached<LiftTrendData>? {
        await cached("lift_trends", "mac:trends:\(weeks)w") {
            let since = Self.iso(now().addingTimeInterval(-Double(weeks) * 7 * 86_400))
            // Every page of the window, in a stable order, or nothing: a page
            // that fails throws, so a partial window is never cached as fresh.
            var points: [BestE1rmPoint] = []
            while true {
                let page = try await get([BestE1rmPoint].self, "v_session_best_e1rm", [
                    ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"),
                    ("performed_at", "gte.\(since)"),
                    ("order", "performed_at.asc,session_id.asc,exercise_id.asc"),
                    ("limit", String(Self.pageSize)), ("offset", String(points.count)),
                ])
                // Stop only on an empty page: a server whose max-rows is
                // below pageSize returns short pages before the end.
                if page.isEmpty { break }
                points += page
            }
            let ids = Array(Set(points.map(\.exerciseId))).sorted()
            let names = try await getByIds(ids) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            return LiftTrendData(points: points, exercises: names)
        }
    }

    public func season() async -> Cached<SeasonSnapshot>? {
        await cached("season", "mac:season") {
            let plans = try await get([TrainingPlan].self, "training_plans", [
                ("select", "id,objective,starts_on,ends_on,confirmed_at,lead"),
                ("superseded_at", "is.null"), ("limit", "1"),
            ])
            guard let plan = plans.first else { return SeasonSnapshot(plan: nil, phases: [], state: []) }
            let phases = try await get([PlanPhase].self, "plan_phases", [
                ("select", "id,position,name,kind,modality,starts_on,ends_on,focus,sessions_per_week,block_lead,exit_gates"),
                ("plan_id", "eq.\(plan.id)"), ("order", "position.asc"),
            ])
            let state = try await get([PhaseState].self, "v_phase_state", [
                ("select", "track,phase_id,phase_name,phase_started_on,current_ends_on,days_in_phase"),
                ("plan_id", "eq.\(plan.id)"),
            ])
            let transitions = try await pages([PhaseTransition].self, "phase_transitions", [
                ("select", "id,kind,from_phase_id,to_phase_id,effective_on,revised_ends_on,reason,proposed_by,created_at,confirmed_at,snapshot"),
                ("plan_id", "eq.\(plan.id)"), ("dismissed_at", "is.null"),
                // v_phase_state's own order: the later confirmation wins a day.
                ("order", "effective_on.desc,confirmed_at.desc,created_at.desc,id.desc"),
            ])
            let gates = phases.flatMap { ($0.exitGates?.all ?? []) + ($0.exitGates?.any ?? []) }
            let names = try await getByIds(Set(gates.compactMap(\.exerciseId)).sorted()) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            return SeasonSnapshot(plan: plan, phases: phases, state: state, transitions: transitions, exercises: names)
        }
    }

    public func phaseGates() async -> Cached<[PhaseGates]>? {
        await cached("phase_gates", "mac:phase-gates") {
            struct Current: Decodable { var phase_id: String }
            // The live season only: the view reads no other.
            let current = try await get([Current].self, "v_phase_state", [("select", "phase_id")])
            var out: [PhaseGates] = []
            // At most one phase a side.
            for id in Set(current.map(\.phase_id)).sorted() {
                out.append(try await get(PhaseGates.self, "rpc/evaluate_phase_gates", [("p_user", try await userId()), ("p_phase_id", id)]))
            }
            return out
        }
    }

    public func calendar(from: String, to: String) async -> Cached<PlanCalendar>? {
        await cached("calendar", "mac:calendar:\(from):\(to)") {
            struct ProgramId: Decodable { var id: String }
            let programs = try await get([ProgramId].self, "programs", [
                ("select", "id"), ("confirmed_at", "not.is.null"), ("discarded_at", "is.null"),
            ])
            guard !programs.isEmpty else { return PlanCalendar(days: [], doneDayIds: []) }
            let days = try await get([PlannedDay].self, "v_plan_workouts", [
                ("select", Self.dayColumns), ("program_id", Self.inList(programs.map(\.id))),
                ("scheduled_date", "gte.\(from)"), ("scheduled_date", "lte.\(to)"),
                ("order", "scheduled_date.asc,day_index.asc"),
            ])
            guard !days.isEmpty else { return PlanCalendar(days: [], doneDayIds: []) }
            struct Ended: Decodable, Sendable { var planned_workout_id: String? }
            let ended = try await getByIds(days.map(\.id)) { ids in
                try await self.get([Ended].self, "sessions", [
                    ("select", "planned_workout_id"), ("planned_workout_id", ids),
                    ("ended_at", "not.is.null"), ("discarded_at", "is.null"),
                ])
            }
            return PlanCalendar(days: days, doneDayIds: Array(Set(ended.compactMap(\.planned_workout_id))).sorted())
        }
    }

    // MARK: Plumbing

    /// Rows asked for per page. The server may return fewer (its max-rows).
    static let pageSize = 1000

    static let dayColumns = "id,program_id,day_index,label,scheduled_date,skipped_at,exercise_count"

    /// Ids named in one request. A uuid takes about 43 characters of URL once
    /// quoted and encoded, so 50 is about 2 KB; 200 made 8.6 KB (audit B-5).
    static let idsPerRequest = 50
    static let requestsAtOnce = 4

    /// Reads the rows for `ids` a chunk at a time, `idsPerRequest` in each
    /// URL, and answers them in the order of `ids`' chunks. `fetch` gets the
    /// `in.(...)` filter. One chunk failing fails the read.
    func getByIds<T: Sendable>(_ ids: [String], _ fetch: @escaping @Sendable (String) async throws -> [T]) async throws -> [T] {
        let lists = stride(from: 0, to: ids.count, by: Self.idsPerRequest).map {
            Self.inList(Array(ids[$0..<min($0 + Self.idsPerRequest, ids.count)]))
        }
        return try await withThrowingTaskGroup(of: (Int, [T]).self) { group in
            var parts = [[T]](repeating: [], count: lists.count)
            var next = 0
            while next < min(Self.requestsAtOnce, lists.count) {
                let i = next
                group.addTask { (i, try await fetch(lists[i])) }
                next += 1
            }
            while let (done, rows) = try await group.next() {
                parts[done] = rows
                if next < lists.count {
                    let i = next
                    group.addTask { (i, try await fetch(lists[i])) }
                    next += 1
                }
            }
            return parts.flatMap { $0 }
        }
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// PostgREST `in.(...)` with every value double-quoted, so ids holding
    /// commas, parentheses or quotes stay one value.
    static func inList(_ values: [String]) -> String {
        let quoted = values.map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "in.(\(quoted.joined(separator: ",")))"
    }

    func request(_ path: String, _ query: [(String, String)]) -> URLRequest {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed))
        } }
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 15
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [(String, String)]) async throws -> T {
        var (data, status) = try await answer(to: request(path, query))
        if status == 401, Self.isClockSkew(data) {
            // Auth and PostgREST disagree about the clock, usually just after a
            // token was issued (ST-114). Waiting fixes it; a new token would not.
            try? await Task.sleep(for: skewDelay)
            (data, status) = try await answer(to: request(path, query))
        }
        guard (200..<300).contains(status) else {
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw ReadError.refused(body?["message"] as? String ?? "HTTP \(status)", status: status,
                                    code: body?["code"] as? String)
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ReadError.refused("unreadable response from \(path)", status: status, undecodable: true)
        }
    }

    /// The current token, or why there is none in the reads' own words.
    func currentToken() async throws -> String {
        do {
            return try await accessToken()
        } catch is URLError {
            throw ReadError.offline
        } catch TokenUnavailable.noAnswer {
            throw ReadError.offline
        } catch TokenUnavailable.refused(let message) {
            throw ReadError.refused(message)
        } catch {
            throw ReadError.refused("not signed in")
        }
    }

    /// One request with the current token.
    private func answer(to request: URLRequest) async throws -> (Data, Int) {
        var req = request
        req.setValue("Bearer \(try await currentToken())", forHTTPHeaderField: "Authorization")
        do {
            return try await send(req)
        } catch {
            throw ReadError.offline
        }
    }

    /// PostgREST's "JWT issued at future", as pwa/src/lib/clockSkew.ts reads it.
    public static func isClockSkew(_ body: Data) -> Bool {
        String(decoding: body, as: UTF8.self)
            .range(of: "issued at future|used before issued|iat.*future", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Fetch fresh; on failure serve the cache, saying why.
    /// `read` is the read's fixed name, the only thing a failure report says
    /// about it; `key` (with its ids and dates) never leaves the device.
    func cached<T: Codable & Sendable>(_ read: String, _ key: String, _ fetch: () async throws -> T) async -> Cached<T>? {
        do {
            let value = try await fetch()
            let at = now()
            if let data = try? JSONEncoder().encode(value) { try? cache.put(key, data, at: at) }
            return Cached(value: value, fetchedAt: at, stale: nil)
        } catch {
            let reason: StaleReason
            if case let ReadError.refused(message, status, code, undecodable) = error {
                reason = .refused(message)
                // Only a server's answer is a failure to report; "not signed in" is a state.
                if status != nil {
                    reporter.report(ErrorEvents.failedRead(read: read, status: status, code: code, undecodable: undecodable))
                }
            } else {
                reason = .offline
            }
            guard let (data, at) = try? cache.get(key), let value = try? JSONDecoder().decode(T.self, from: data) else {
                return nil
            }
            return Cached(value: value, fetchedAt: at, stale: reason)
        }
    }

    /// Unreserved characters plus the PostgREST operator punctuation.
    static let queryValueAllowed: CharacterSet = {
        var s = CharacterSet.alphanumerics
        s.insert(charactersIn: "-._~,()*:")
        return s
    }()
}
