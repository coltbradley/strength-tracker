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

public final class PostgRESTAnalysisReads: AnalysisReads, @unchecked Sendable {
    let config: PostgRESTConfig
    let accessToken: @Sendable () async throws -> String
    let send: HTTPSend
    let cache: ReadCacheStore
    let now: @Sendable () -> Date
    /// Where a refused or unreadable read is reported (ST-159); offline is not.
    let reporter: ErrorReporter

    public init(
        config: PostgRESTConfig,
        accessToken: @escaping @Sendable () async throws -> String,
        cache: ReadCacheStore,
        send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend,
        now: @escaping @Sendable () -> Date = { Date() },
        reporter: ErrorReporter = NoErrorReporter()
    ) {
        self.reporter = reporter
        self.config = config
        self.accessToken = accessToken
        self.cache = cache
        self.send = send
        self.now = now
    }

    public static let urlSessionSend: HTTPSend = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    enum ReadError: Error {
        case offline
        /// The server answered no (or the answer would not decode). `status`
        /// and `code` are what an error report may carry; the message is not.
        case refused(String, status: Int? = nil, code: String? = nil, undecodable: Bool = false)
    }

    // MARK: Reads

    public func history(limit: Int) async -> Cached<HistoryPage>? {
        await cached("history", "mac:history:\(limit)") {
            let sessions = try await get([HistorySession].self, "sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe"),
                ("discarded_at", "is.null"), ("order", "started_at.desc,id.desc"), ("limit", String(limit)),
            ])
            guard !sessions.isEmpty else { return HistoryPage(sessions: [], setCounts: [], days: []) }
            let counts = try await get([SessionSetCount].self, "v_session_set_counts", [
                ("select", "session_id,total_sets,working_sets"), ("session_id", Self.inList(sessions.map(\.id))),
            ])
            let dayIds = Array(Set(sessions.compactMap(\.plannedWorkoutId))).sorted()
            let days = dayIds.isEmpty ? [] : try await get([PlannedDay].self, "v_plan_workouts", [
                ("select", Self.dayColumns), ("id", Self.inList(dayIds)),
            ])
            return HistoryPage(sessions: sessions, setCounts: counts, days: days)
        }
    }

    public func liftTrends(since: String) async -> Cached<LiftTrendData>? {
        await cached("lift_trends", "mac:trends:\(since)") {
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
            let names = ids.isEmpty ? [] : try await get([ExerciseName].self, "exercises", [
                ("select", "id,name"), ("id", Self.inList(ids)),
            ])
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
                ("select", "id,position,name,kind,modality,starts_on,ends_on,focus,sessions_per_week"),
                ("plan_id", "eq.\(plan.id)"), ("order", "position.asc"),
            ])
            let state = try await get([PhaseState].self, "v_phase_state", [
                ("select", "track,phase_id,phase_name,phase_started_on,current_ends_on,days_in_phase"),
                ("plan_id", "eq.\(plan.id)"),
            ])
            return SeasonSnapshot(plan: plan, phases: phases, state: state)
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
            struct Ended: Decodable { var planned_workout_id: String? }
            let ended = try await get([Ended].self, "sessions", [
                ("select", "planned_workout_id"), ("planned_workout_id", Self.inList(days.map(\.id))),
                ("ended_at", "not.is.null"), ("discarded_at", "is.null"),
            ])
            return PlanCalendar(days: days, doneDayIds: Array(Set(ended.compactMap(\.planned_workout_id))).sorted())
        }
    }

    // MARK: Plumbing

    /// Rows asked for per page. The server may return fewer (its max-rows).
    static let pageSize = 1000

    static let dayColumns = "id,program_id,day_index,label,scheduled_date,skipped_at,exercise_count"

    /// PostgREST `in.(...)` with every value double-quoted, so ids holding
    /// commas, parentheses or quotes stay one value.
    static func inList(_ values: [String]) -> String {
        let quoted = values.map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        return "in.(\(quoted.joined(separator: ",")))"
    }

    func request(_ path: String, _ query: [(String, String)]) -> URLRequest {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed))
        }
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 15
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [(String, String)]) async throws -> T {
        var req = request(path, query)
        do {
            req.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        } catch is URLError {
            throw ReadError.offline
        } catch {
            throw ReadError.refused("not signed in")
        }
        let data: Data, status: Int
        do {
            (data, status) = try await send(req)
        } catch {
            throw ReadError.offline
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
