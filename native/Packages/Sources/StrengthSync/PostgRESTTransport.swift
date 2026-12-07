// Today's server writes, byte-for-byte the PWA's (pwa/src/lib/sync.ts):
//   sessions, sets      upsert on id,     ignore duplicates
//   set_voids           upsert on set_id, ignore duplicates
//   set_notes           upsert on set_id, MERGE (last-write-wins, updated_at stamped at enqueue)
//   session patch       rpc apply_session_patch(p_session_id, p_patch, p_field_timestamps, p_precondition)
// Raw HTTP so the PostgREST code AND the HTTP status both reach `classify`.

import Foundation
import StrengthStore
import Supabase

public struct SupabaseConfig: Sendable {
    public var url: URL
    public var anonKey: String
    public init(url: URL, anonKey: String) {
        self.url = url
        self.anonKey = anonKey
    }
}

public final class PostgRESTTransport: MutationTransport, @unchecked Sendable {
    let config: SupabaseConfig
    let auth: AuthClient
    let session: URLSession

    public init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared) {
        self.config = config
        self.auth = auth
        self.session = session
    }

    public func send(_ m: Mutation) async -> TransportError? {
        switch m.name {
        case .insertSession:
            return await upsert("sessions", onConflict: "id", merge: false, body: m.args)
        case .logSet:
            return await upsert("sets", onConflict: "id", merge: false, body: m.args)
        case .voidSet:
            return await upsert("set_voids", onConflict: "set_id", merge: false, body: m.args)
        case .setNote:
            return await upsert("set_notes", onConflict: "set_id", merge: true, body: m.args)
        case .patchSession:
            return await patchSession(m)
        }
    }

    public func refreshAuth() async throws -> Bool {
        do {
            _ = try await auth.refreshSession()
            return true
        } catch let e as URLError {
            throw e // never found out
        } catch AuthError.sessionMissing {
            return false
        } catch let e as AuthError {
            if case .api = e { return false }
            throw e
        }
    }

    func accessToken() async throws -> String {
        // Refreshes an expired token when it can; a network failure throws URLError (retryable).
        try await auth.session.accessToken
    }

    func upsert(_ table: String, onConflict: String, merge: Bool, body: Data) async -> TransportError? {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(table)"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "on_conflict", value: onConflict)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(merge ? "resolution=merge-duplicates,return=minimal" : "resolution=ignore-duplicates,return=minimal",
                     forHTTPHeaderField: "Prefer")
        req.httpBody = body
        return await perform(req).error
    }

    func patchSession(_ m: Mutation) async -> TransportError? {
        guard let patch = try? m.decodeArgs(SessionPatch.self) else {
            return TransportError(message: "Unreadable session patch", code: "local_decode", status: 400)
        }
        let fields = patch.patchFields
        var stamps: [String: String] = [:]
        for key in fields.keys { stamps[key] = m.createdAt }
        let params: [String: Any] = [
            "p_session_id": patch.sessionId, "p_patch": fields,
            "p_field_timestamps": stamps, "p_precondition": "none",
        ]
        var req = URLRequest(url: config.url.appendingPathComponent("rest/v1/rpc/apply_session_patch"))
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: params)
        let (data, err) = await perform(req)
        if let err { return err }
        // The RPC answers true when it changed an owned row; false is "matched
        // nothing", which must not leave the queue as synced (A-91).
        let text = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "true" { return nil }
        return TransportError(message: "Session patch matched no owned row or precondition", code: "PGRST116", status: 406)
    }

    func perform(_ request: URLRequest) async -> (data: Data?, error: TransportError?) {
        var req = request
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        do {
            let token = try await accessToken()
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } catch let e as URLError {
            return (nil, TransportError(message: e.localizedDescription, code: nil, status: nil))
        } catch {
            // No usable session: the server would answer 401; let classify try one refresh.
            return (nil, TransportError(message: error.localizedDescription, code: nil, status: 401))
        }
        do {
            let (data, response) = try await session.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(status) { return (data, nil) }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = (body?["code"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let message = body?["message"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status)
            return (data, TransportError(message: message, code: code, status: status))
        } catch {
            return (nil, TransportError(message: error.localizedDescription, code: nil, status: nil))
        }
    }
}
