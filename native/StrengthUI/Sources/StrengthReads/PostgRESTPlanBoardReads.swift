// `PlanBoardReads` and `PlanBoardWrites` over PostgREST, on the same client,
// token, cache and error rules as the other reads.
//
// Three writes go straight to a table because no mutation exists for them, and
// each is the write the iPhone and the PWA make: the bulk prescription insert
// (the day-lock triggers guard it), and the one guarded update that confirms or
// discards a draft. Everything else is a named mutation.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthCore

private struct DayRow: Decodable, Sendable {
    var id: String
    var program_id: String
    var day_index: Int
    var label: String?
    var scheduled_date: String?
    var notes: String?
    var plan_note: String?
    var skipped_at: String?
}

private struct PointingSession: Decodable, Sendable {
    var planned_workout_id: String?
    var ended_at: String?
    var discarded_at: String?
}

extension PostgRESTAnalysisReads: PlanBoardReads {
    static let boardDayColumns = "id,program_id,day_index,label,scheduled_date,notes,plan_note,skipped_at"
    static let boardRowColumns = "id,planned_workout_id,exercise_id,exercise_name,position,sets,reps_min,reps_max,rest_seconds,notes,load_kg,load_pct_tm,"
        + "resolved_load_kg,superset_group,load_entry,set_type,section,tracking,entered_load,entered_unit,role,target_rpe"

    public func planBoard(from: String, to: String) async -> Cached<PlanBoardData>? {
        await cached("plan_board", "mac:plan-board:\(boardEpoch()):\(from):\(to)") {
            struct ProgramId: Decodable, Sendable { var id: String }
            async let runs = plannedRuns(from: from, to: to)
            async let phases = boardPhases()
            let programs = try await get([ProgramId].self, "programs", [
                ("select", "id"), ("confirmed_at", "not.is.null"), ("discarded_at", "is.null"),
            ])
            let rows = try await getByIds(programs.map(\.id)) { ids in
                try await self.pages([DayRow].self, "v_plan_workouts", [
                    ("select", Self.boardDayColumns), ("program_id", ids), ("scheduled_date", "gte.\(from)"), ("scheduled_date", "lte.\(to)"),
                    ("order", "scheduled_date.asc,day_index.asc,id.asc"),
                ])
            }
            let days = try await filled(rows).sorted { ($0.scheduledDate ?? "", $0.dayIndex, $0.id) < ($1.scheduledDate ?? "", $1.dayIndex, $1.id) }
            return try await PlanBoardData(days: days, runs: runs, phases: phases)
        }
    }

    private func boardPhases() async throws -> [PlanPhase] {
        struct Plan: Decodable, Sendable { var id: String; var confirmed_at: String? }
        let plan = try await get([Plan].self, "training_plans", [("select", "id,confirmed_at"), ("superseded_at", "is.null"), ("limit", "1")]).first
        guard let plan, plan.confirmed_at != nil else { return [] }
        return try await get([PlanPhase].self, "plan_phases", [
            ("select", "id,position,name,kind,modality,starts_on,ends_on,focus,sessions_per_week,block_lead,exit_gates"),
            ("plan_id", "eq.\(plan.id)"), ("order", "position.asc"),
        ])
    }

    /// Each day with its rows, and whether any session points at it.
    private func filled(_ days: [DayRow]) async throws -> [PlanBoardDay] {
        let ids = days.map(\.id)
        async let rows = getByIds(ids) { ids in
            try await self.pages([PlanBoardRow].self, "v_resolved_prescriptions", [
                ("select", Self.boardRowColumns), ("planned_workout_id", ids), ("order", "planned_workout_id.asc,position.asc,id.asc"),
            ])
        }
        // Every session, discarded ones too: the lock looks at all of them.
        async let sessions = getByIds(ids) { ids in
            try await self.pages([PointingSession].self, "sessions", [
                ("select", "id,planned_workout_id,ended_at,discarded_at"), ("planned_workout_id", ids), ("order", "id.asc"),
            ])
        }
        let byDay = Dictionary(grouping: try await rows, by: \.plannedWorkoutId)
        let pointing = Dictionary(grouping: try await sessions, by: { $0.planned_workout_id ?? "" })
        return days.map { d in
            let at = pointing[d.id] ?? []
            return PlanBoardDay(id: d.id, programId: d.program_id, dayIndex: d.day_index, label: d.label, scheduledDate: d.scheduled_date,
                                notes: d.notes, planNote: d.plan_note, skippedAt: d.skipped_at, rows: byDay[d.id] ?? [],
                                isLocked: !at.isEmpty, isDone: at.contains { $0.ended_at != nil && $0.discarded_at == nil })
        }
    }

    public func planDay(_ id: String) async throws -> PlanBoardDay? {
        try await fresh("plan_day") {
            let days = try await get([DayRow].self, "v_plan_workouts", [("select", Self.boardDayColumns), ("id", "eq.\(id)")])
            return try await filled(days).first
        }
    }

    public func planTemplates() async throws -> [PlanBoardDay] {
        try await fresh("plan_templates") {
            try await filled(try await pages([DayRow].self, "planned_workouts", [
                ("select", Self.boardDayColumns), ("is_template", "eq.true"), ("discarded_at", "is.null"), ("order", "day_index.desc,id.asc"),
            ]))
        }
    }

    public func planExercises() async throws -> [PlanExercise] {
        try await fresh("plan_exercises") {
            try await pages([PlanExercise].self, "exercises", [("select", "id,name,equipment"), ("order", "name.asc,id.asc")])
        }
    }

    public func planDrafts(today: String) async throws -> PlanDrafts {
        try await fresh("plan_drafts") {
            // The revision is read FIRST. A change landing after it shows new
            // days under an old revision, whose confirm is refused; never old
            // days under a new one (#111).
            let programs = try await pages([DraftProgram].self, "programs", [
                ("select", "id,name,created_at,confirmed_at,guardrail_review,revision"), ("discarded_at", "is.null"), ("order", "created_at.desc,id.asc"),
            ])
            let waiting = programs.filter { $0.confirmed_at == nil }
            guard !waiting.isEmpty else { return PlanDrafts(drafts: [], live: []) }
            let names = Dictionary(programs.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let draftIds = Set(waiting.map(\.id))
            let rows = try await getByIds(programs.map(\.id)) { ids in
                try await self.pages([DayRow].self, "v_plan_workouts", [("select", Self.boardDayColumns), ("program_id", ids), ("order", "day_index.asc,id.asc")])
            }
            let dates = Set(rows.filter { draftIds.contains($0.program_id) }.compactMap(\.scheduled_date))
            let days = try await filled(rows.filter { d in
                guard !draftIds.contains(d.program_id), let on = d.scheduled_date else { return true }
                return on >= today || dates.contains(on)
            })
            let live = days.filter { !draftIds.contains($0.programId) }
            let summaries = live.map { (day: $0.draftDay, programName: names[$0.programId] ?? "") }
            return PlanDrafts(drafts: waiting.map { p in
                let mine = days.filter { $0.programId == p.id }.sorted { CoachDrafts.order($0.draftDay, $1.draftDay) }
                let same = programs.first { $0.confirmed_at != nil && Self.sameName($0.name, p.name) }?.name
                return PlanDraftContent(summary: CoachDraft(
                    id: p.id, name: p.name, createdAt: p.created_at, days: mine.map(\.draftDay), sameNameAs: same,
                    overlaps: CoachDrafts.overlaps(mine.map(\.draftDay), live: summaries, today: today), review: p.review, revision: p.revision), days: mine)
            }, live: live)
        }
    }

    private static func sameName(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).lowercased() == b.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// A read with no saved answer to fall back on: what is about to be changed
    /// is never taken from a cache.
    private func fresh<T>(_ read: String, _ fetch: () async throws -> T) async throws -> T {
        do {
            return try await fetch()
        } catch let error as ReadError {
            guard case .refused(let why, let status, let code, let undecodable) = error else { throw PlanWriteError.noAnswer }
            reporter.report(ErrorEvents.failedRead(read: read, status: status, code: code, undecodable: undecodable))
            throw PlanWriteError.failed(why)
        }
    }

    static let boardEpochKey = "mac:plan-board:epoch"

    /// Part of every saved board's key: a write that landed changes it, so a
    /// board from before the write is never served again.
    func boardEpoch() -> String {
        guard let (data, _) = try? cache.get(Self.boardEpochKey) else { return "0" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension PlanBoardDay {
    /// The day as `CoachDrafts` compares it: each exercise once.
    public var draftDay: DraftDay {
        var seen = Set<String>()
        let exercises = rows.filter { seen.insert($0.exerciseId).inserted }.map { DraftExercise(exerciseId: $0.exerciseId, name: $0.exerciseName) }
        return DraftDay(id: id, dayIndex: dayIndex, label: label, scheduledDate: scheduledDate, exerciseCount: rows.count, exercises: exercises)
    }
}

/// A `programs` row; the guardrails' answer goes through the one parser.
private struct DraftProgram: Decodable, Sendable {
    var id: String
    var name: String
    var created_at: String
    var confirmed_at: String?
    var revision: Int
    var review: GuardrailReview?

    enum CodingKeys: String, CodingKey { case id, name, created_at, confirmed_at, revision, guardrail_review }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        created_at = try c.decode(String.self, forKey: .created_at)
        confirmed_at = try c.decodeIfPresent(String.self, forKey: .confirmed_at)
        revision = try c.decode(Int.self, forKey: .revision)
        if let raw = try? c.decodeIfPresent(AnyJSON.self, forKey: .guardrail_review) { review = GuardrailReview.parse(raw.value) }
    }
}

/// jsonb another process wrote, as Foundation's own values.
private struct AnyJSON: Decodable {
    var value: Any?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let v = try? c.decode(Bool.self) { value = v }
        else if let v = try? c.decode(Double.self) { value = v }
        else if let v = try? c.decode(String.self) { value = v }
        else if let v = try? c.decode([AnyJSON].self) { value = v.map { $0.value ?? NSNull() } }
        else { value = try c.decode([String: AnyJSON].self).mapValues { $0.value ?? NSNull() } }
    }
}

// MARK: Writes

extension PostgRESTAnalysisReads: PlanBoardWrites {
    public func send(_ request: PlanRequest) async throws {
        switch request.write {
        case .edit, .swap, .create: try await mutate(request)
        case .add(let rows):
            guard !rows.isEmpty else { return }
            // The ids are the rows' own, so sent twice it is still one of each.
            _ = try await write("prescriptions", method: "POST", body: try PlanRequest.json(rows), prefer: "resolution=ignore-duplicates,return=minimal")
        case .confirm(let draft, let revision): try await decide(request, draft, column: "confirmed_at", revision: revision)
        case .discard(let draft): try await decide(request, draft, column: "discarded_at", revision: nil)
        }
        try? cache.put(Self.boardEpochKey, Data(UUID().uuidString.utf8), at: now())
    }

    private struct Answer: Decodable { var status: String; var code: String?; var message: String?; var mutation_id: String? }

    private func mutate(_ request: PlanRequest) async throws {
        guard let name = request.mutation?.name, let body = try request.envelopeBody(client: PlanClient.thisApp) else { return }
        let data = try await write("rpc/apply_mutation", method: "POST", body: body, prefer: nil, name: name)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            reporter.report(ErrorEvents.failedRead(read: name, status: 200, code: nil, undecodable: true))
            // It may have been done, so only this same request is safe to send again.
            throw PlanWriteError.noAnswer
        }
        if let id = answer.mutation_id, id.lowercased() != request.id.lowercased() { throw PlanWriteError.noAnswer }
        switch answer.status {
        case "accepted": return
        case "retry": throw PlanWriteError.failed("The server couldn’t take that just now.")
        case "unsupported":
            reporter.report(ErrorEvents.deadMutation(name: name, code: answer.code, status: nil))
            throw PlanWriteError.refused("The server does not take this change from this version of the app. Check for an update.")
        default:
            let error = Self.planRefused(code: answer.code, message: answer.message ?? answer.code ?? "Refused")
            if case .failed = error { reporter.report(ErrorEvents.deadMutation(name: name, code: answer.code, status: nil)) }
            throw error
        }
    }

    /// The server's no, in words. The two lock answers are the PWA's.
    static func planRefused(code: String?, message: String) -> PlanWriteError {
        if case .refused(let why) = PlanEditError.from(code: code, message: message) { return .refused(why) }
        switch code {
        case "22023" where message.lowercased().contains("order"), "P0002", "42501":
            return .changed("This day changed somewhere else since you opened it.")
        case "mutation_id_reused": return .refused("That change was already sent as something else. Make it again.")
        case "23514", "22P02", "22003", "22023": return .refused("The plan does not take that value.")
        default: return .refused("The server refused this change.")
        }
    }

    /// ONE update of a draft that still waits, and given a revision, only at
    /// that revision. Zero rows back is the no.
    private func decide(_ request: PlanRequest, _ draft: String, column: String, revision: Int?) async throws {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = f.string(from: request.at)
        let filters = CoachDrafts.decisionFilters(programId: draft, revision: revision) + [("select", "id")]
        let data = try await write("programs", filters, method: "PATCH", body: try PlanRequest.json([column: stamp]), prefer: "return=representation")
        if let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any], !rows.isEmpty { return }
        // Refused, or done by an earlier send nobody heard the answer to. Reading
        // it back only tells those apart; the decision was the update's.
        struct Row: Decodable { var confirmed_at: String?; var discarded_at: String? }
        let row = try await fresh("plan_draft") {
            try await get([Row].self, "programs", [("select", "confirmed_at,discarded_at"), ("id", "eq.\(draft)")]).first
        }
        let was = column == "confirmed_at" ? row?.confirmed_at : row?.discarded_at
        if let was, let at = Self.instant(was), abs(at.timeIntervalSince(request.at)) < 0.002 { return }
        let isWaiting = row.map { $0.confirmed_at == nil && $0.discarded_at == nil } ?? false
        throw PlanWriteError.changed(isWaiting ? "The coach changed this draft since you opened it." : "That draft is no longer waiting for an answer.")
    }

    /// Postgres writes microseconds, or no fraction at all.
    static func instant(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        guard let dot = text.firstIndex(of: ".") else { return f.date(from: text) }
        let end = text[text.index(after: dot)...].firstIndex { !$0.isNumber } ?? text.endIndex
        guard let whole = f.date(from: String(text[..<dot] + text[end...])), let part = Double("0" + text[dot..<end]) else { return nil }
        return whole.addingTimeInterval(part)
    }

    private func write(_ path: String, _ query: [(String, String)] = [], method: String, body: Data, prefer: String?, name: String? = nil) async throws -> Data {
        var req = request(path, query)
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        let data: Data, status: Int
        do {
            (data, status) = try await planPost(req, method: method)
        } catch RunningPlanError.signedOut {
            throw PlanWriteError.signedOut
        } catch RunningPlanError.refused(let why) {
            throw PlanWriteError.failed(why)
        } catch {
            throw PlanWriteError.noAnswer
        }
        guard !(200..<300).contains(status) else { return data }
        struct Said: Decodable { var code: String?; var message: String? }
        let said = try? JSONDecoder().decode(Said.self, from: data)
        reporter.report(ErrorEvents.deadMutation(name: name ?? path, code: said?.code, status: status))
        // A gateway's answer says nothing about whether the write was done.
        guard status < 500 || said?.code != nil else { throw PlanWriteError.noAnswer }
        guard status < 500 else { throw PlanWriteError.failed("The server couldn’t do that just now.") }
        throw Self.planRefused(code: said?.code, message: said?.message ?? "")
    }
}
