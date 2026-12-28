// The plan editor's network half. What each edit sends is built by
// StrengthCore's PlanEditing.swift, the one place every native app takes its
// payloads from; the rules are there.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CoreBridge
import StrengthStore
import Supabase

extension ResolvedPrescription: PlanRowFields {}

/// A day the server created (or replayed) for an operation id.
public struct CreatedDay: Equatable, Sendable {
    public var plannedWorkoutId: String
    public var programId: String
    public var dayIndex: Int
    public var replayed: Bool

    public init(plannedWorkoutId: String, programId: String, dayIndex: Int, replayed: Bool) {
        self.plannedWorkoutId = plannedWorkoutId
        self.programId = programId
        self.dayIndex = dayIndex
        self.replayed = replayed
    }
}

public struct TemplateSummary: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String?
    public var exerciseCount: Int

    public init(id: String, label: String?, exerciseCount: Int) {
        self.id = id
        self.label = label
        self.exerciseCount = exerciseCount
    }
}

/// The network half. Online only; each call is one atomic server write.
///
/// Since PR #66 the plan edits go through the mutation contract, as the PWA's
/// queued writes do: one envelope to `apply_mutation` (`apply_plan_edit`,
/// `swap_day_order`, `create_planned_workout`, all v1 and `online`), identity
/// from `auth.uid()`. `accepted` is done; `rejected` is final and carries the
/// SQLSTATE (a lock is 23001 or 55000, said in the PWA's words); `retry` is
/// "try again" and never a no; `mutation_id_reused` is never sent twice.
/// `unsupported`, or no `apply_mutation` at all (PGRST202), is HELD, never sent
/// to the locking RPC directly (docs/rules/offline.md, "unsupported: the PWA
/// falls back, native holds"): the edit goes into the mutation log as `held`
/// under its own mutation id, where the queue sheet shows it and the export
/// carries it, and the upload worker asks again on launch, on foreground and
/// on a capped backoff. The caller gets `PlanEditError.held`.
///
/// The bulk prescription insert and the template delete have no mutation yet
/// (native-write-inventory.json, "Online, no mutation yet"); they stay direct,
/// exactly as the PWA's are.
public final class PlanEditService: @unchecked Sendable {
    let config: SupabaseConfig
    let http: HTTPClient
    let client: [String: String]
    /// Where an edit the server answered `unsupported` is held (the account's log).
    let log: MutationLog?

    public convenience init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared, build: String = "native",
                            log: MutationLog? = nil) {
        self.init(config: config, token: { try await auth.session.accessToken }, load: { try await session.data(for: $0) },
                  build: build, log: log)
    }

    init(config: SupabaseConfig, token: @escaping HTTPClient.Token, load: @escaping HTTPClient.Load, build: String = "native",
         log: MutationLog? = nil) {
        self.config = config
        http = HTTPClient(anonKey: config.anonKey, token: token, load: load)
        client = ["platform": "ios", "build": build]
        self.log = log
    }

    func request(_ path: String, _ query: [(String, String)] = [], method: String = "GET", body: Data? = nil,
                 prefer: String? = nil) async throws -> Data {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.percentEncodedQueryItems = query.map {
                URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
            }
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.httpBody = body
        req.timeoutInterval = 20
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        switch await http.send(req) {
        case .network(let m), .token(.noAnswer(let m)): throw PlanEditError.failed("Couldn’t reach the server: \(m)")
        case .token(.signedOut), .otherAccount: throw PlanEditError.failed("You’re signed out.")
        case .response(let data, let status):
            guard (200..<300).contains(status) else {
                let e = postgrestError(data, status: status)
                if path.hasPrefix("rpc/apply_mutation"), e.code == "PGRST202" || (status == 404 && e.code == nil) {
                    throw MutationHold(answer: HeldAnswer(code: "no_contract"))
                }
                throw PlanEditError.from(code: e.code, message: e.message)
            }
            return data
        }
    }

    /// apply_mutation will not run this edit now (unsupported, or no contract).
    struct MutationHold: Error { var answer: HeldAnswer }

    static func json<T: Encodable>(_ v: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(v)
    }

    public static func envelope(name: String, mutationId: String, issuedAt: String, client: [String: String],
                                args: [String: AnyEncodable]) -> [String: AnyEncodable] {
        PlanMutations.envelope(name: name, mutationId: mutationId, issuedAt: issuedAt, client: client, args: args)
    }

    static func now() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    /// One mutation, its answer turned into data, a PlanEditError, or a hold.
    func mutate(_ name: String, _ args: [String: AnyEncodable], mutationId: String) async throws -> [String: Any] {
        let env = Self.envelope(name: name, mutationId: mutationId, issuedAt: Self.now(), client: client, args: args)
        let data = try await request("rpc/apply_mutation", method: "POST", body: try Self.json(["p_envelope": AnyEncodable(env)]))
        guard let r = try JSONSerialization.jsonObject(with: data) as? [String: Any], let status = r["status"] as? String else {
            throw PlanEditError.failed("The server gave an answer this build can’t read.")
        }
        if let id = r["mutation_id"] as? String, id.lowercased() != mutationId.lowercased() {
            throw PlanEditError.failed("The server answered about a different write.")
        }
        let code = r["code"] as? String
        let message = r["message"] as? String
        switch status {
        case "accepted": return r["data"] as? [String: Any] ?? [:]
        case "unsupported":
            throw MutationHold(answer: HeldAnswer(code: code ?? "unsupported", minVersion: (r["min_version"] as? NSNumber)?.intValue,
                                                  maxVersion: (r["max_version"] as? NSNumber)?.intValue))
        case "retry": throw PlanEditError.failed("The server couldn’t take that just now. Try again. (\(code ?? "retry"))")
        default:
            if code == "mutation_id_reused" { throw PlanEditError.failed("That change was already sent as something else. Try again.") }
            throw PlanEditError.from(code: code, message: message ?? code ?? "Refused")
        }
    }

    /// The mutation; when the server will not run it now, held (never direct).
    func viaMutation<T>(_ name: MutationName, _ args: [String: AnyEncodable], mutationId: String,
                        decode: ([String: Any]) throws -> T) async throws -> T {
        do {
            return try decode(try await mutate(name.rawValue, args, mutationId: mutationId))
        } catch let hold as MutationHold {
            try self.hold(name, args, mutationId: mutationId, hold.answer)
        }
    }

    /// Keeps the edit in the log as held, under the SAME mutation id (the
    /// server ledgered nothing), and tells the caller it is waiting.
    func hold(_ name: MutationName, _ args: [String: AnyEncodable], mutationId: String, _ answer: HeldAnswer) throws -> Never {
        guard let log else {
            throw PlanEditError.held("The server is not taking this change right now. Try again later.")
        }
        let copy = heldCopy(code: answer.code)
        try log.appendHeld(NewMutation(id: mutationId, name: name, payload: args, sessionId: nil, entityId: nil),
                           error: MutationError(message: copy, code: answer.code, status: nil),
                           minVersion: answer.minVersion, maxVersion: answer.maxVersion)
        throw PlanEditError.held(copy)
    }

    /// isPlannedDayLocked: does any session point at this day? nil = couldn't tell.
    public func isDayLocked(_ plannedWorkoutId: String) async -> Bool? {
        guard let data = try? await request("sessions", [("select", "id"), ("planned_workout_id", "eq.\(plannedWorkoutId)"), ("limit", "1")]),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return nil }
        return !rows.isEmpty
    }

    public func apply(_ edit: PlanEdit, to plannedWorkoutId: String) async throws {
        try await apply(edit, to: plannedWorkoutId, mutationId: UUID().uuidString.lowercased())
    }

    func apply(_ edit: PlanEdit, to plannedWorkoutId: String, mutationId: String) async throws {
        try await viaMutation(.applyPlanEdit, edit.mutationArgs(plannedWorkoutId: plannedWorkoutId), mutationId: mutationId,
                              decode: { _ in () })
    }

    /// The bulk add: every row in one INSERT, so a superset is never half-stored.
    /// No mutation exists for it yet; the PWA writes it this way too.
    public func insert(_ rows: [PrescriptionInsert]) async throws {
        guard !rows.isEmpty else { return }
        _ = try await request("prescriptions", method: "POST", body: try Self.json(rows), prefer: "return=minimal")
    }

    public func swapOrder(_ first: String, _ second: String) async throws {
        try await viaMutation(.swapDayOrder, PlanMutations.swapArgs(first, second),
                              mutationId: UUID().uuidString.lowercased(), decode: { _ in () })
    }

    /// nil or blank: it goes by its place in the program again.
    public func rename(_ plannedWorkoutId: String, to name: String?) async throws {
        try await viaMutation(.renamePlannedWorkout, ["planned_workout_id": AnyEncodable(plannedWorkoutId), "name": AnyEncodable(name)],
                              mutationId: UUID().uuidString.lowercased(), decode: { _ in () })
    }

    public static func createArgs(operationId: String, programId: String?, label: String?, scheduledDate: String?,
                                  isTemplate: Bool, prescriptions: [PrescriptionInsert]) -> [String: AnyEncodable] {
        PlanMutations.createArgs(operationId: operationId, programId: programId, label: label, scheduledDate: scheduledDate,
                                 isTemplate: isTemplate, prescriptions: prescriptions)
    }

    static func created(_ r: [String: Any]) throws -> CreatedDay {
        guard let id = r["planned_workout_id"] as? String, let pid = r["program_id"] as? String,
              let idx = (r["day_index"] as? Int) ?? (r["day_index"] as? NSNumber)?.intValue
        else { throw PlanEditError.failed("The server did not confirm the new day.") }
        return CreatedDay(plannedWorkoutId: id, programId: pid, dayIndex: idx, replayed: r["replayed"] as? Bool ?? false)
    }

    /// A new day or template. The caller keeps `operationId` until this
    /// returns; it is also the mutation id, so a retry of an ambiguous create
    /// replays (the ledger, then the plan receipt) rather than duplicates.
    public func createDay(ownerId: String, operationId: String, programId: String?, label: String?,
                          scheduledDate: String?, isTemplate: Bool, prescriptions: [PrescriptionInsert]) async throws -> CreatedDay {
        try await viaMutation(.createPlannedWorkout,
                              Self.createArgs(operationId: operationId, programId: programId, label: label,
                                              scheduledDate: scheduledDate, isTemplate: isTemplate, prescriptions: prescriptions),
                              mutationId: operationId, decode: Self.created)
    }

    /// The saved workouts, newest first (getTemplates).
    public func templates() async throws -> [TemplateSummary] {
        struct Row: Decodable { var id: String; var label: String? }
        let rows = try JSONDecoder().decode([Row].self, from: try await request("planned_workouts", [
            ("select", "id,label"), ("is_template", "eq.true"), ("order", "day_index.desc"),
        ]))
        guard !rows.isEmpty else { return [] }
        struct Rx: Decodable { var planned_workout_id: String }
        let rx = try JSONDecoder().decode([Rx].self, from: try await request("prescriptions", [
            ("select", "planned_workout_id"), ("planned_workout_id", "in.(\(rows.map(\.id).joined(separator: ",")))"),
        ]))
        var counts: [String: Int] = [:]
        for r in rx { counts[r.planned_workout_id, default: 0] += 1 }
        return rows.map { TemplateSummary(id: $0.id, label: $0.label, exerciseCount: counts[$0.id] ?? 0) }
    }

    /// A template's rows, through the same resolved view every plan read uses.
    public func rows(of plannedWorkoutId: String) async throws -> [ResolvedPrescription] {
        try JSONDecoder().decode([ResolvedPrescription].self, from: try await request("v_resolved_prescriptions", [
            ("select", "*"), ("planned_workout_id", "eq.\(plannedWorkoutId)"), ("order", "position"),
        ]))
    }

    /// deleteTemplate: a template only (pw_delete_template); days applied from it are copies.
    public func deleteTemplate(_ id: String) async throws {
        _ = try await request("planned_workouts", [("id", "eq.\(id)"), ("is_template", "eq.true")], method: "DELETE")
    }
}
