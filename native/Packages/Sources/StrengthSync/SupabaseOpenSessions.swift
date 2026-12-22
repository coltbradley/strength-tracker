// The sweep's port on the real server (pwa/src/lib/data.ts
// `supabaseOpenSessions`). Reads are PostgREST with the user's token (RLS
// scopes them). The two writes are conditional, because the listing can be
// stale and another device may have closed the session since:
//   complete -> finish_session,  precondition 'ended_at_null' (never move a
//               Finish another device already made)
//   discard  -> discard_session, precondition 'open' (false when it closed
//               elsewhere; Postgres still refuses a session with sets, 23514)
// Both go through `apply_mutation`. `unsupported`, or no `apply_mutation` at
// all, throws and is never sent to `apply_session_patch` instead
// (docs/rules/offline.md, "unsupported: the PWA falls back, native holds").
// Nothing goes in the log: the lifter made no write, and one decided from
// today's listing must not land days later. The session stays open and the
// next run decides again from what the server says then. Only this phone's
// Settings toggle sends the direct patch, with the same precondition, as it
// does for the queued writes. `queuedSetCount` is this device's log.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
import Supabase

public struct OpenSessionError: Error, LocalizedError, Equatable {
    public let message: String
    public let code: String?
    public init(_ message: String, code: String? = nil) {
        self.message = message
        self.code = code
    }
    public var errorDescription: String? { message }
}

public final class SupabaseOpenSessions: OpenSessionPort, @unchecked Sendable {
    let config: SupabaseConfig
    let http: HTTPClient
    let log: MutationLog
    let useContract: @Sendable () -> Bool
    let client: [String: String]
    let newId: @Sendable () -> String

    public convenience init(config: SupabaseConfig, auth: AuthClient, log: MutationLog, build: String,
                            useContract: @escaping @Sendable () -> Bool, session: URLSession = .shared) {
        self.init(config: config, log: log, build: build, useContract: useContract,
                  token: { try await auth.session.accessToken }, load: { try await session.data(for: $0) })
    }

    init(config: SupabaseConfig, log: MutationLog, build: String, useContract: @escaping @Sendable () -> Bool,
         token: @escaping HTTPClient.Token, load: @escaping HTTPClient.Load,
         newId: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }) {
        self.config = config
        self.http = HTTPClient(anonKey: config.anonKey, token: token, load: load)
        self.log = log
        self.useContract = useContract
        self.client = ["platform": "ios", "build": build]
        self.newId = newId
    }

    // MARK: reads

    public func listOpen() async throws -> [OpenSessionRow] {
        try JSONDecoder().decode([OpenSessionRow].self, from: try await get("sessions", [
            ("select", "id,planned_workout_id,started_at"), ("ended_at", "is.null"), ("discarded_at", "is.null"),
            ("order", "started_at"),
        ]))
    }

    public func lastSetAt(_ sessionId: String) async throws -> String? {
        struct Row: Decodable { var performed_at: String }
        return try JSONDecoder().decode([Row].self, from: try await get("v_live_sets", [
            ("select", "performed_at"), ("session_id", "eq.\(sessionId)"), ("order", "performed_at.desc"),
            ("limit", "1"),
        ])).first?.performed_at
    }

    public func lastAnySetAt(_ sessionId: String) async throws -> String? {
        struct Row: Decodable { var performed_at: String }
        // `sets` itself (owner RLS), voided rows included: the discard guard's view of the session.
        return try JSONDecoder().decode([Row].self, from: try await get("sets", [
            ("select", "performed_at"), ("session_id", "eq.\(sessionId)"), ("order", "performed_at.desc"),
            ("limit", "1"),
        ])).first?.performed_at
    }

    public func closedState(_ sessionId: String) async throws -> SessionClosedState? {
        try JSONDecoder().decode([SessionClosedState].self, from: try await get("sessions", [
            ("select", "ended_at,discarded_at"), ("id", "eq.\(sessionId)"),
        ])).first
    }

    public func queuedSetCount(_ sessionId: String) async throws -> Int {
        try SessionWrites.queuedSetCount(log, sessionId: sessionId)
    }

    // MARK: conditional writes

    public func complete(_ sessionId: String, endedAt: String) async throws {
        _ = try await lifecycle("finish_session", sessionId: sessionId, field: "ended_at", value: endedAt,
                                precondition: "ended_at_null")
    }

    public func discard(_ sessionId: String, discardedAt: String) async throws -> Bool {
        try await lifecycle("discard_session", sessionId: sessionId, field: "discarded_at", value: discardedAt,
                            precondition: "open")
    }

    /// One session patch with a precondition; true when it changed the row.
    func lifecycle(_ name: String, sessionId: String, field: String, value: String,
                   precondition: String) async throws -> Bool {
        let stamp = ISOTime.string(Date())
        let patch = [field: value]
        let stamps = [field: stamp]
        if useContract() {
            let envelope: [String: Any] = [
                "mutation_id": newId(), "name": name, "version": MutationEnvelopes.versions[name] ?? 1,
                "client": client, "issued_at": stamp,
                "args": ["session_id": sessionId, "patch": patch, "field_timestamps": stamps,
                         "precondition": precondition] as [String: Any],
            ]
            let (data, status) = try await post("rpc/apply_mutation", ["p_envelope": envelope])
            if (200..<300).contains(status) {
                guard let r = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let outcome = r["status"] as? String
                else { throw OpenSessionError("The server gave an answer this build can’t read") }
                switch outcome {
                case "accepted", "replayed":
                    return ((r["data"] as? [String: Any])?["applied"] as? Bool) ?? true
                default:
                    throw OpenSessionError(r["message"] as? String ?? "\(name) was \(outcome)", code: r["code"] as? String)
                }
            }
            let err = postgrestError(data, status: status)
            throw OpenSessionError(err.message, code: err.code)
        }
        let (data, status) = try await post("rpc/apply_session_patch", [
            "p_session_id": sessionId, "p_patch": patch, "p_field_timestamps": stamps, "p_precondition": precondition,
        ])
        guard (200..<300).contains(status) else {
            let err = postgrestError(data, status: status)
            throw OpenSessionError(err.message, code: err.code)
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    // MARK: HTTP

    func get(_ path: String, _ query: [(String, String)]) async throws -> Data {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
        }
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 12
        let (data, status) = try await send(req)
        guard (200..<300).contains(status) else { throw OpenSessionError(postgrestError(data, status: status).message) }
        return data
    }

    func post(_ path: String, _ body: [String: Any]) async throws -> (Data, Int) {
        var req = URLRequest(url: config.url.appendingPathComponent("rest/v1/\(path)"))
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return try await send(req)
    }

    /// Any failure to get an answer throws: the sweep is online only, and the
    /// caller treats a throw as "try on the next run".
    func send(_ req: URLRequest) async throws -> (Data, Int) {
        switch await http.send(req) {
        case .response(let data, let status): return (data, status)
        case .network(let m): throw OpenSessionError(m)
        case .token(.signedOut(let m)), .token(.noAnswer(let m)): throw OpenSessionError(m)
        case .otherAccount(let m): throw OpenSessionError("token belongs to \(m)")
        }
    }
}
