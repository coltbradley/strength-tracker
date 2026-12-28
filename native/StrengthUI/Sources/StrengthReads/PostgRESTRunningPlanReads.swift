// `RunningPlanReads` and `RunningPlanWrites` over PostgREST. The read uses the
// same client, token, cache and error rules as the other reads: one part that
// fails serves the whole saved answer, never half of a new one.
//
// The writes are the plan's named mutations through `apply_mutation`
// (supabase/migrations/20261225060000_external_plans.sql and 20261225110000).
// They are online only and never kept to send later. The server refuses a key
// it does not know, so what is encoded here is exactly what it takes.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: Reads

extension PostgRESTAnalysisReads: RunningPlanReads {
    static let planColumns = "id,source_kind,source_label,covers_from,covers_to,revision,unreadable,proposed_by,created_at,confirmed_at,effective_from,dismissed_at,withdrawn_at"

    public func runningPlan(week offset: Int) async -> Cached<RunningPlanState>? {
        await cached("running_plan", "mac:running-plan:\(planEpoch()):\(offset)") {
            let user = try await userId()
            // A new draft must replace the one that waits (guard_external_plan),
            // so a draft with nothing after it is always the newest row.
            async let newest = get([PlanRow].self, "external_plans", [
                ("select", Self.planColumns), ("modality", "eq.running"), ("order", "revision.desc"), ("limit", "1"),
            ])
            async let confirmed = get([PlanRow].self, "external_plans", [
                ("select", Self.planColumns), ("modality", "eq.running"), ("confirmed_at", "not.is.null"),
                ("order", "revision.desc"), ("limit", "1"),
            ])
            // The account's own day, from the server: never this device's clock.
            let today = try await get(String.self, "rpc/guardrail_today", [("p_user", user)])
            guard let thisWeek = Self.weekStart(of: today), let monday = Self.day(thisWeek, plus: 7 * offset),
                  let sunday = Self.day(monday, plus: 6)
            else { throw ReadError.refused("unreadable day") }
            var state = RunningPlanState(today: today, weekStart: monday)
            state.runs = try await plannedRuns(from: monday, to: sunday)
            if let row = try await confirmed.first, row.withdrawnAt == nil { state.live = row.plan }
            if let row = try await newest.first, row.plan.confirmedAt == nil, row.dismissedAt == nil {
                // Every run, in pages: a correction sends them all back.
                async let runs = pages([EffortRow].self, "planned_efforts", [
                    ("select", "id,position,planned_on,title,description,distance_km,duration_min,target,steps,source_labels"),
                    ("external_plan_id", "eq.\(row.plan.id)"), ("order", "planned_on.asc,position.asc"),
                ])
                async let warnings = get([PlanWarning].self, "rpc/external_plan_warnings", [("p_plan_id", row.plan.id)])
                state.draft = row.plan
                state.draftRuns = try await runs.map { $0.run(sourceLabel: row.plan.sourceLabel) }
                state.warnings = try await warnings
            }
            return state
        }
    }

    /// The runs in force between two days, by day.
    func plannedRuns(from: String, to: String) async throws -> [PlannedRun] {
        try await get([EffortRow].self, "v_external_plan_sessions", [
            ("select", "planned_effort_id,source_label,revision,source_kind,confirmed_at,position,planned_on,title,description,distance_km,duration_min,target,steps,source_labels"),
            ("modality", "eq.running"), ("planned_on", "gte.\(from)"), ("planned_on", "lte.\(to)"),
            ("order", "planned_on.asc,position.asc"),
        ]).map { $0.run(sourceLabel: nil) }
    }

    /// The Monday on or before a calendar day.
    static func weekStart(of day: String) -> String? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        guard let date = f.date(from: day) else { return nil }
        // 1970-01-01 was a Thursday, three days after a Monday.
        let number = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        return Self.day(day, plus: -(((number + 3) % 7 + 7) % 7))
    }

    static let planEpochKey = "mac:running-plan:epoch"

    /// Part of every saved plan's key. A write that landed changes it, so an
    /// answer from before the write is never served again, whichever week it was.
    func planEpoch() -> String {
        guard let (data, _) = try? cache.get(Self.planEpochKey) else { return "0" }
        return String(decoding: data, as: UTF8.self)
    }

    func forgetSavedPlan() {
        try? cache.put(Self.planEpochKey, Data(UUID().uuidString.utf8), at: now())
    }
}

/// An `external_plans` row: the plan, and what became of it.
private struct PlanRow: Decodable, Sendable {
    var plan: RunningPlan
    var dismissedAt: String?
    var withdrawnAt: String?

    enum CodingKeys: String, CodingKey { case dismissedAt = "dismissed_at", withdrawnAt = "withdrawn_at" }

    init(from decoder: Decoder) throws {
        plan = try RunningPlan(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dismissedAt = try c.decodeIfPresent(String.self, forKey: .dismissedAt)
        withdrawnAt = try c.decodeIfPresent(String.self, forKey: .withdrawnAt)
    }
}

/// A run, from the draft's own rows or from the view of what is in force.
private struct EffortRow: Decodable, Sendable {
    var id: String
    var sourceLabel: String?
    var position: Int
    var content: RunContent
    var plan: PlannedRun.Origin?

    enum CodingKeys: String, CodingKey {
        case id, position, revision
        case plannedEffortId = "planned_effort_id", sourceLabel = "source_label", sourceKind = "source_kind", confirmedAt = "confirmed_at"
    }

    init(from decoder: Decoder) throws {
        content = try RunContent(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let effort = try c.decodeIfPresent(String.self, forKey: .plannedEffortId) {
            id = effort
        } else {
            id = try c.decode(String.self, forKey: .id)
        }
        sourceLabel = try c.decodeIfPresent(String.self, forKey: .sourceLabel)
        position = try c.decode(Int.self, forKey: .position)
        if let revision = try c.decodeIfPresent(Int.self, forKey: .revision), let kind = try c.decodeIfPresent(String.self, forKey: .sourceKind),
           let confirmed = try c.decodeIfPresent(String.self, forKey: .confirmedAt) {
            plan = PlannedRun.Origin(revision: revision, sourceKind: kind, confirmedAt: confirmed)
        }
    }

    func run(sourceLabel label: String?) -> PlannedRun {
        PlannedRun(id: id, sourceLabel: label ?? sourceLabel ?? "", position: position, content: content, plan: plan)
    }
}

// MARK: Writes

extension PostgRESTAnalysisReads: RunningPlanWrites {
    public func importPlan(_ draft: PlanDraft) async throws {
        try await planMutation("import_external_plan", DraftArgs(draft))
    }

    public func correctPlan(_ draft: PlanDraft) async throws {
        guard draft.supersedes != nil else { throw RunningPlanError.refused("There is no draft to correct.") }
        try await planMutation("correct_external_plan", DraftArgs(draft))
    }

    public func confirmPlan(id: String) async throws { try await planMutation("confirm_external_plan", PlanIdArgs(id: id)) }
    public func dismissPlan(id: String) async throws { try await planMutation("dismiss_external_plan", PlanIdArgs(id: id)) }
    public func withdrawPlan(id: String) async throws { try await planMutation("withdraw_external_plan", PlanIdArgs(id: id)) }

    private func planMutation<Args: Encodable & Sendable>(_ name: String, _ args: Args) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode(args) else {
            throw RunningPlanError.refused("This plan could not be read back to send.")
        }
        // The server answers an id it knows from its ledger, a refusal included,
        // without looking again. What it refused may be fine now (the draft in
        // the way was dismissed), so a remembered refusal is asked again under
        // the act's next id. The plan's own id keeps it to one plan either way.
        var attempt = 0
        var answer: PlanMutationAnswer
        repeat {
            let envelope = PlanEnvelope(mutationId: Self.planMutationId(name, bytes, attempt: attempt), name: name, args: args)
            guard let body = try? encoder.encode(["p_envelope": envelope]) else {
                throw RunningPlanError.refused("This plan could not be read back to send.")
            }
            answer = try await applyPlanMutation(name, body)
            attempt += 1
        } while answer.status == "rejected" && answer.replayed == true && attempt < 8

        switch answer.status {
        case "accepted":
            forgetSavedPlan()
            // The plan id was there already, under another content: an earlier
            // try landed unseen, and what was changed since did not.
            if answer.data?.created == false, answer.replayed != true {
                throw RunningPlanError.refused("An earlier version of this draft was already saved. Check it, then make your change again.")
            }
        case "rejected" where answer.code == "external_plan_refused":
            throw RunningPlanError.refused(Self.planRefusal(answer.message))
        case "retry" where answer.code == "parent_missing":
            throw RunningPlanError.refused("That plan is no longer there.")
        case "unsupported":
            reporter.report(ErrorEvents.deadMutation(name: name, code: answer.code, status: nil))
            throw RunningPlanError.refused("This version of the app cannot do that. Check for an update.")
        default:
            reporter.report(ErrorEvents.deadMutation(name: name, code: answer.code, status: nil))
            throw RunningPlanError.refused(Self.planServerFault)
        }
    }

    private func applyPlanMutation(_ name: String, _ body: Data) async throws -> PlanMutationAnswer {
        var req = URLRequest(url: config.url.appendingPathComponent("rest/v1/rpc/apply_mutation"))
        req.httpBody = body
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, status) = try await planPost(req)
        guard (200..<300).contains(status) else {
            let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            reporter.report(ErrorEvents.deadMutation(name: name, code: said?["code"] as? String, status: status))
            throw RunningPlanError.refused(Self.planServerFault)
        }
        guard let answer = try? JSONDecoder().decode(PlanMutationAnswer.self, from: data) else {
            reporter.report(ErrorEvents.failedRead(read: name, status: status, code: nil, undecodable: true))
            throw RunningPlanError.refused("The server gave an answer this version cannot read. Check the plan before you try again.")
        }
        return answer
    }

    /// One POST in the athlete's session. No answer is `.offline`; a 401 is `.signedOut`.
    func planPost(_ request: URLRequest, method: String = "POST") async throws -> (Data, Int) {
        Unsettled.mark()
        defer { Unsettled.mark() }
        var (data, status) = try await planPostOnce(request, method)
        if status == 401, Self.isClockSkew(data) {
            // As `get` does: waiting fixes it, a new token would not.
            try? await Task.sleep(for: skewDelay)
            (data, status) = try await planPostOnce(request, method)
        }
        guard status != 401 else { throw RunningPlanError.signedOut }
        return (data, status)
    }

    private func planPostOnce(_ request: URLRequest, _ method: String) async throws -> (Data, Int) {
        var req = request
        req.httpMethod = method
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let token: String
        do {
            token = try await accessToken()
        } catch is URLError {
            throw RunningPlanError.offline
        } catch TokenUnavailable.noAnswer {
            throw RunningPlanError.offline
        } catch TokenUnavailable.refused(let message) {
            throw RunningPlanError.refused(message)
        } catch {
            throw RunningPlanError.signedOut
        }
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            return try await send(req)
        } catch {
            throw RunningPlanError.offline
        }
    }

    static let planServerFault = "The server could not do that just now. Try again in a moment."

    /// The server's reason as a sentence. A broken table rule names the rule
    /// and not the problem, so that one is said in other words.
    static func planRefusal(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return planServerFault }
        let internals = ["violates", "invalid input", "overflow", "out of range", "unknown field", "YYYY-MM-DD"]
        if internals.contains(where: { message.contains($0) }) {
            return "The server did not take one of the names, days or distances. Check them and try again."
        }
        return planSentence(message)
    }

    static func planSentence(_ text: String) -> String {
        let said = text.prefix(1).uppercased() + text.dropFirst()
        return said.hasSuffix(".") ? said : said + "."
    }

    /// The same act with the same content always has the same id, so a retry
    /// after no answer reads the first try's result. A version 8 UUID made of
    /// two 64-bit FNV-1a hashes; it only has to differ between one athlete's acts.
    static func planMutationId(_ name: String, _ args: Data, attempt: Int = 0) -> String {
        let bytes = Array("\(name):\(attempt):".utf8) + Array(args)
        func hash<S: Sequence>(_ bytes: S) -> UInt64 where S.Element == UInt8 {
            var h: UInt64 = 0xcbf2_9ce4_8422_2325
            for b in bytes { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
            return h
        }
        let high: UInt64 = (hash(bytes) & 0xffff_ffff_ffff_0fff) | 0x8000
        let low: UInt64 = (hash(bytes.reversed()) & 0x3fff_ffff_ffff_ffff) | 0x8000_0000_0000_0000
        let hex = Array(String(format: "%016llx%016llx", high, low))
        return [hex[0..<8], hex[8..<12], hex[12..<16], hex[16..<20], hex[20..<32]].map { String($0) }.joined(separator: "-")
    }
}

/// args of import_external_plan and correct_external_plan. A nil is left out.
private struct DraftArgs: Encodable, Sendable {
    var id: String
    var supersedes: String?
    var sourceLabel: String
    var coversFrom: String
    var coversTo: String
    var sessions: [RunContent]
    var unreadable: [RunningPlan.Unread]?

    init(_ draft: PlanDraft) {
        id = draft.id
        supersedes = draft.supersedes
        sourceLabel = draft.sourceLabel
        coversFrom = draft.coversFrom
        coversTo = draft.coversTo
        sessions = draft.runs.map { run in
            var run = run
            // The server takes one step or more, or none said.
            if run.steps?.isEmpty == true { run.steps = nil }
            return run
        }
        unreadable = draft.unreadable.isEmpty ? nil : draft.unreadable
    }

    enum CodingKeys: String, CodingKey {
        case id, supersedes, sessions, unreadable
        case sourceLabel = "source_label", coversFrom = "covers_from", coversTo = "covers_to"
    }
}

private struct PlanIdArgs: Encodable, Sendable { var id: String }

/// As MutationEnvelopes.swift builds it (this package cannot import that one).
private struct PlanEnvelope<Args: Encodable & Sendable>: Encodable, Sendable {
    var mutationId: String
    var name: String
    var version = 1
    var client = Self.thisApp
    var args: Args

    init(mutationId: String, name: String, args: Args) {
        self.mutationId = mutationId
        self.name = name
        self.args = args
    }

    static var thisApp: [String: String] { PlanClient.thisApp }

    enum CodingKeys: String, CodingKey { case name, version, client, args, mutationId = "mutation_id" }
}

/// Which app a mutation is from.
enum PlanClient {
    static var thisApp: [String: String] {
        #if os(macOS)
        let platform = "mac"
        #else
        let platform = "ios"
        #endif
        return ["platform": platform, "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "native"]
    }
}

private struct PlanMutationAnswer: Decodable, Sendable {
    struct Written: Decodable, Sendable { var created: Bool? }
    var status: String
    var code: String?
    var message: String?
    var replayed: Bool?
    var data: Written?
}

// MARK: Workout files

extension PostgRESTAnalysisReads {
    /// The server's own limit (UPLOAD_MAX_BYTES, endurance-sync/ingest.ts).
    static let planFileMaxBytes = 25 * 1024 * 1024

    public func readPlanFiles(name: String, data: Data) async throws -> [PlanFileResult] {
        guard !data.isEmpty else { throw RunningPlanError.refused("That file is empty.") }
        guard data.count <= Self.planFileMaxBytes else { throw RunningPlanError.refused("That file is too big. The most is 25 MB.") }
        var comps = URLComponents(url: config.url.appendingPathComponent("functions/v1/endurance-sync/plan-files"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = [
            URLQueryItem(name: "name", value: name.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed)),
        ]
        var req = URLRequest(url: comps.url!)
        req.httpBody = data
        req.timeoutInterval = 60
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (body, status) = try await planPost(req)
        let answer = try? JSONDecoder().decode(PlanFilesAnswer.self, from: body)
        // 422 with results: every file was looked at and none could be read.
        if status == 200 || status == 422, let results = answer?.results { return results.map(\.result) }
        // Too big, nothing to read, or over the day's limit: the server says it in words.
        if [413, 422, 429].contains(status), let error = answer?.error { throw RunningPlanError.refused(Self.planSentence(error)) }
        reporter.report(ErrorEvents.failedRead(read: "plan_files", status: status, code: nil, undecodable: status == 200))
        throw RunningPlanError.refused(Self.planServerFault)
    }
}

/// POST /plan-files' answer (supabase/functions/endurance-sync/plan_file.ts).
private struct PlanFilesAnswer: Decodable, Sendable {
    var results: [File]?
    var error: String?

    struct File: Decodable, Sendable {
        var name: String
        var status: String
        var session: Session?
        var dateInName: String?
        var unreadable: [String]?
        var error: String?

        enum CodingKeys: String, CodingKey { case name, status, session, unreadable, error, dateInName = "date_in_name" }

        var result: PlanFileResult {
            guard status == "read", let session else {
                let why = error ?? "it could not be read"
                // "FIT file failed its integrity check", "FIT decode: ...".
                return .rejected(name: name, why: why.hasPrefix("FIT") ? "the file is damaged or incomplete" : why)
            }
            let run = RunContent(plannedOn: dateInName ?? "", title: session.title, description: session.description,
                                 distanceKm: session.distanceKm, durationMin: session.durationMin, steps: session.steps)
            return .read(name: name, run: run, unreadable: unreadable ?? [])
        }
    }

    struct Session: Decodable, Sendable {
        var title: String
        var description: String?
        var distanceKm: Double?
        var durationMin: Double?
        var steps: [PlanStep]?

        enum CodingKeys: String, CodingKey { case title, description, steps, distanceKm = "distance_km", durationMin = "duration_min" }
    }
}
