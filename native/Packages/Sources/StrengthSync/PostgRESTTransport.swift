// Today's server writes, byte-for-byte the PWA's (pwa/src/lib/sync.ts):
//   sessions, sets      upsert on id,     ignore duplicates
//   set_voids           upsert on set_id, ignore duplicates
//   set_notes           upsert on set_id, MERGE (last-write-wins, updated_at stamped at enqueue)
//   exercise_prefs      upsert on (user_id, exercise_id), MERGE (last-write-wins on updated_at)
//   bodyweight_log      upsert on id, ignore duplicates; PATCH and DELETE by id, row asked back
//   fuel_presets        upsert on id, ignore duplicates; PATCH retired_at by id, row asked back
//   report_prompts      upsert on id, ignore duplicates (a fuel question put away)
//   run fuel            rpc log_run_fuel(p_id, p_activity_id, p_said)
//   session patch       rpc apply_session_patch(p_session_id, p_patch, p_field_timestamps, p_precondition)
// Raw HTTP so the PostgREST code AND the HTTP status both reach `classify`.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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
    let http: HTTPClient
    let refresh: @Sendable () async throws -> Void

    public convenience init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared) {
        self.init(
            config: config,
            // Refreshes an expired token when it can.
            token: { try await auth.session.accessToken },
            refresh: { _ = try await auth.refreshSession() },
            load: { try await session.data(for: $0) })
    }

    init(config: SupabaseConfig, token: @escaping HTTPClient.Token, refresh: @escaping @Sendable () async throws -> Void,
         load: @escaping HTTPClient.Load, wait: @escaping HTTPClient.Wait = { try? await Task.sleep(for: $0) }) {
        self.config = config
        self.http = HTTPClient(anonKey: config.anonKey, token: token, load: load, wait: wait)
        self.refresh = refresh
    }

    public func send(_ m: Mutation) async -> TransportError? {
        switch m.name {
        case .insertSession:
            return await upsert("sessions", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .logSet:
            return await upsert("sets", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .voidSet:
            return await upsert("set_voids", onConflict: "set_id", merge: false, body: m.args, owner: m.ownerId)
        case .setNote:
            return await upsert("set_notes", onConflict: "set_id", merge: true, body: m.args, owner: m.ownerId)
        case .patchSession:
            return await patchSession(m)
        case .insertEpisode:
            return await upsert("symptom_episodes", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .closeEpisode:
            return await closeEpisode(m)
        case .insertCheckin:
            return await upsert("checkins", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .recordPainCheck:
            return await upsert("pain_checks", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .sendFeedback:
            return await upsert("feedback", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .insertSessionSkip:
            return await upsert("session_skips", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .setExercisePref:
            // Merges on replay: the `exercise_prefs_lww` trigger keeps the
            // newer stamp, so a late replay cannot clobber a newer choice.
            return await upsert("exercise_prefs", onConflict: "user_id,exercise_id", merge: true, body: m.args,
                                owner: m.ownerId)
        case .logBodyweight:
            return await upsert("bodyweight_log", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .editBodyweight:
            return await editBodyweight(m)
        case .deleteBodyweight:
            return await deleteBodyweight(m)
        case .logRunFuel:
            return await logRunFuel(m)
        case .addFuelPreset:
            return Self.heldForServer(await upsert("fuel_presets", onConflict: "id", merge: false, body: m.args, owner: m.ownerId))
        case .retireFuelPreset:
            return await retireFuelPreset(m)
        case .skipFuelPrompt:
            return await upsert("report_prompts", onConflict: "id", merge: false, body: m.args, owner: m.ownerId)
        case .applyPlanEdit, .swapDayOrder, .createPlannedWorkout, .renamePlannedWorkout, .renameActivity, .renameSession:
            // A plan edit or a rename has no direct write: it goes through apply_mutation
            // or it waits (docs/rules/offline.md, "native holds").
            return .held(HeldAnswer(code: "no_contract"))
        }
    }

    /// false ONLY when there is no session to refresh. Anything else (network,
    /// a 5xx or 429 from Auth) THROWS: we never found out, so the write stays
    /// retryable ("a 401 whose refresh threw is not a 401 whose refresh returned false").
    public func refreshAuth() async throws -> Bool {
        do {
            try await refresh()
            return true
        } catch AuthError.sessionMissing {
            return false
        }
    }

    func upsert(_ table: String, onConflict: String, merge: Bool, body: Data, owner: String) async -> TransportError? {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(table)"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "on_conflict", value: onConflict)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(merge ? "resolution=merge-duplicates,return=minimal" : "resolution=ignore-duplicates,return=minimal",
                     forHTTPHeaderField: "Prefer")
        req.httpBody = body
        return await perform(req, owner: owner).error
    }

    /// PATCH symptom_episodes?id=eq.X {closed_on}, asking for the row back: a
    /// zero-row update must not leave the queue as synced (A-91), as the
    /// PWA's update transport does with .single().
    func closeEpisode(_ m: Mutation) async -> TransportError? {
        guard let c = try? m.decodeArgs(EpisodeClose.self) else {
            return TransportError(message: "Unreadable episode close", code: "local_decode", status: 400)
        }
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/symptom_episodes"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: "eq.\(c.id)"), URLQueryItem(name: "select", value: "id")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "PATCH"
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["closed_on": c.closedOn])
        let (data, err) = await perform(req, owner: m.ownerId)
        if let err { return err }
        let rows = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [Any] } ?? []
        return rows.isEmpty ? TransportError(message: "Episode update matched no owned row", code: "PGRST116", status: 406) : nil
    }

    /// PATCH bodyweight_log?id=eq.X {weight_kg}, asking for the row back: a
    /// zero-row update is not "synced" (data.ts correctBodyweight).
    func editBodyweight(_ m: Mutation) async -> TransportError? {
        guard let e = try? m.decodeArgs(BodyweightEdit.self) else {
            return TransportError(message: "Unreadable weigh-in correction", code: "local_decode", status: 400)
        }
        var req = URLRequest(url: bodyweightURL(e.id))
        req.httpMethod = "PATCH"
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["weight_kg": e.weightKg])
        let (data, err) = await perform(req, owner: m.ownerId)
        if let err { return err }
        let rows = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [Any] } ?? []
        return rows.isEmpty ? TransportError(message: "Weigh-in update matched no owned row", code: "PGRST116", status: 406) : nil
    }

    /// DELETE bodyweight_log?id=eq.X, asking for the row back. Zero rows is
    /// refused like an edit's: the weigh-in was not this account's, or gone.
    func deleteBodyweight(_ m: Mutation) async -> TransportError? {
        guard let d = try? m.decodeArgs(BodyweightDelete.self) else {
            return TransportError(message: "Unreadable weigh-in removal", code: "local_decode", status: 400)
        }
        var req = URLRequest(url: bodyweightURL(d.id))
        req.httpMethod = "DELETE"
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let (data, err) = await perform(req, owner: m.ownerId)
        if let err { return err }
        let rows = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [Any] } ?? []
        return rows.isEmpty ? TransportError(message: "Weigh-in removal matched no owned row", code: "PGRST116", status: 406) : nil
    }

    /// POST rpc/log_run_fuel. The counts per product stay in the log.
    func logRunFuel(_ m: Mutation) async -> TransportError? {
        guard let body = try? m.decodeArgs(RunFuelWrite.self).call() else {
            return TransportError(message: "Unreadable fuel answer", code: "local_decode", status: 400)
        }
        var req = URLRequest(url: config.url.appendingPathComponent("rest/v1/rpc/log_run_fuel"))
        req.httpMethod = "POST"
        req.httpBody = body
        return Self.heldForServer(await perform(req, owner: m.ownerId).error)
    }

    /// A server without this function or column yet: nothing is wrong with the
    /// row, so it waits for the server instead of failing.
    static func heldForServer(_ error: TransportError?) -> TransportError? {
        guard let code = error?.code, ["PGRST202", "PGRST204"].contains(code) else { return error }
        return .held(HeldAnswer(code: "no_contract"))
    }

    /// PATCH fuel_presets?id=eq.X {retired_at}, asking for the row back. The
    /// server stamps its own time, and a second one changes nothing.
    func retireFuelPreset(_ m: Mutation) async -> TransportError? {
        guard let r = try? m.decodeArgs(FuelProductRetire.self) else {
            return TransportError(message: "Unreadable product removal", code: "local_decode", status: 400)
        }
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/fuel_presets"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: "eq.\(r.id)"), URLQueryItem(name: "select", value: "id")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "PATCH"
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["retired_at": m.createdAt])
        let (data, err) = await perform(req, owner: m.ownerId)
        if let err { return err }
        let rows = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [Any] } ?? []
        return rows.isEmpty ? TransportError(message: "Product removal matched no owned row", code: "PGRST116", status: 406) : nil
    }

    func bodyweightURL(_ id: String) -> URL {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/bodyweight_log"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "id", value: "eq.\(id)"), URLQueryItem(name: "select", value: "id")]
        return comps.url!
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
        let (data, err) = await perform(req, owner: m.ownerId)
        if let err { return err }
        // The RPC answers true when it changed an owned row; false is "matched
        // nothing", which must not leave the queue as synced (A-91).
        let text = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "true" { return nil }
        return TransportError(message: "Session patch matched no owned row or precondition", code: "PGRST116", status: 406)
    }

    /// `owner`: the queued write's account; the token must be theirs (A-7).
    func perform(_ request: URLRequest, owner: String) async -> (data: Data?, error: TransportError?) {
        var req = request
        req.timeoutInterval = 20
        switch await http.send(req, owner: owner) {
        case .otherAccount(let sub):
            return (nil, TransportError(
                message: "The signed-in account (\(sub)) is not this write's owner, so it was not sent. It waits for its owner.",
                code: otherAccountCode, status: nil))
        case .token(.signedOut(let m)):
            // No session at all: what the server would answer. classify tries one refresh.
            return (nil, TransportError(message: m, code: nil, status: 401))
        case .token(.noAnswer(let m)), .network(let m):
            return (nil, TransportError(message: m, code: nil, status: nil))
        case .response(let data, let status):
            if (200..<300).contains(status) { return (data, nil) }
            let (code, message) = postgrestError(data, status: status)
            return (data, TransportError(message: message, code: code, status: status))
        }
    }
}
