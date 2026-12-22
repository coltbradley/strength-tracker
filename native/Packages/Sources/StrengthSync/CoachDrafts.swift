// "Draft from your coach" (ST-65), ported from pwa/src/lib/coachDrafts.ts: the
// one place the lifter confirms or discards a program the coach wrote. The
// coach cannot confirm its own work; this is the person's yes or no, shown
// with what the draft contains BEFORE they act.
//
// Reads: live unconfirmed programs with their days, rows and what each day
// would double up on (same date, or Jaccard >= 0.6 with an upcoming day).
// Writes: the PWA's own direct PostgREST update on `programs`, online only
// (never the outbox: a queued "yes" replayed later could confirm content
// nobody looked at), guarded to still-pending rows, and refused when the days
// changed since the card was shown (draftRevision).

import Foundation
import StrengthStore
import Supabase

public struct DraftExercise: Codable, Equatable, Sendable {
    public var exerciseId: String
    public var name: String
    public init(exerciseId: String, name: String) {
        self.exerciseId = exerciseId
        self.name = name
    }
}

public struct DraftDay: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var dayIndex: Int
    public var label: String?
    public var scheduledDate: String?
    public var exerciseCount: Int
    /// "rxId:exerciseId" per prescription row, in position order (the revision's input).
    public var rows: [String]
    public var exercises: [DraftExercise]
    public init(id: String, dayIndex: Int, label: String?, scheduledDate: String?, exerciseCount: Int, rows: [String],
                exercises: [DraftExercise]) {
        self.id = id
        self.dayIndex = dayIndex
        self.label = label
        self.scheduledDate = scheduledDate
        self.exerciseCount = exerciseCount
        self.rows = rows
        self.exercises = exercises
    }
}

public struct DraftOverlap: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case sameDate = "same_date", similarDay = "similar_day" }
    public var draftDayId: String
    public var programName: String
    public var dayLabel: String?
    public var scheduledDate: String?
    public var reason: Reason
}

/// One guardrail warning stored with a coach-written program (#65,
/// `programs.guardrail_review`, written by the MCP server).
public struct GuardrailNote: Codable, Equatable, Sendable {
    public var rule: String
    public var reason: String
    public var scheduledDate: String?
    /// "block" when the program was Claude's claim of a human coach's and the
    /// rule would otherwise have refused it.
    public var downgradedFrom: String?
}

/// What the guardrails said, and whose program Claude CLAIMED it was. The
/// server cannot check `authoredBy`, so the card has the lifter attest.
public struct GuardrailReview: Codable, Equatable, Sendable {
    public enum Author: String, Codable, Sendable { case claude, humanCoach = "human_coach" }
    public var authoredBy: Author
    public var warnings: [GuardrailNote]

    /// `parseGuardrailReview`: defensive, since it is jsonb another process
    /// wrote. Malformed reads as "nothing recorded" for the warnings but never
    /// hides a claim of human authorship. Null (column absent or null) is
    /// "not reviewed", never "clean".
    public static func parse(_ raw: Any?) -> GuardrailReview? {
        guard let r = raw as? [String: Any] else { return nil }
        let author: Author = (r["authored_by"] as? String) == "human_coach" ? .humanCoach : .claude
        var warnings: [GuardrailNote] = []
        for w in (r["warnings"] as? [Any]) ?? [] {
            guard let v = w as? [String: Any], let reason = v["reason"] as? String else { continue }
            warnings.append(GuardrailNote(rule: v["rule"] as? String ?? "", reason: reason,
                                          scheduledDate: v["scheduled_date"] as? String,
                                          downgradedFrom: v["downgraded_from"] as? String))
        }
        if author == .claude && warnings.isEmpty { return nil }
        return GuardrailReview(authoredBy: author, warnings: warnings)
    }
}

public struct CoachDraft: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var createdAt: String
    public var days: [DraftDay]
    public var sameNameAs: String?
    public var overlaps: [DraftOverlap]
    /// Null when nothing was recorded (or before #65's column exists).
    public var review: GuardrailReview?

    public init(id: String, name: String, createdAt: String, days: [DraftDay], sameNameAs: String?, overlaps: [DraftOverlap],
                review: GuardrailReview? = nil) {
        self.review = review
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.days = days
        self.sameNameAs = sameNameAs
        self.overlaps = overlaps
    }

    /// What was reviewed: confirming is refused if this no longer matches.
    public var revision: String { CoachDrafts.revision(days) }
}

public enum CoachDraftError: Error, LocalizedError, Equatable {
    /// Decided elsewhere, or changed by the coach since the card was shown.
    case notAsReviewed(String)
    /// The server could not be reached or refused; nothing changed.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notAsReviewed(let m), .failed(let m): m
        }
    }
}

public enum CoachDrafts {
    public static let similarityThreshold = 0.6

    public static func jaccard(_ a: [String], _ b: [String]) -> Double {
        let sa = Set(a), sb = Set(b)
        if sa.isEmpty && sb.isEmpty { return 0 }
        let inter = sa.intersection(sb).count
        return Double(inter) / Double(sa.count + sb.count - inter)
    }

    public static func revision(_ days: [DraftDay]) -> String {
        days.map { "\($0.id)|\($0.scheduledDate ?? "")|\($0.label ?? "")|\($0.rows.joined(separator: ";"))" }
            .sorted().joined(separator: "\n")
    }

    /// A draft day overlaps a live day on the same date, or when their
    /// exercises are at least 60% the same and the live day is still ahead.
    /// Past days are history, not a second copy. Empty draft days match nothing.
    public static func overlaps(_ draftDays: [DraftDay], live: [(day: DraftDay, programName: String)],
                                today: String) -> [DraftOverlap] {
        var out: [DraftOverlap] = []
        for d in draftDays where !d.exercises.isEmpty {
            let mine = d.exercises.map(\.exerciseId)
            for l in live {
                let sameDate = d.scheduledDate != nil && d.scheduledDate == l.day.scheduledDate
                let ahead = l.day.scheduledDate == nil || l.day.scheduledDate! >= today
                let similar = ahead && jaccard(mine, l.day.exercises.map(\.exerciseId)) >= similarityThreshold
                guard sameDate || similar else { continue }
                out.append(DraftOverlap(draftDayId: d.id, programName: l.programName, dayLabel: l.day.label,
                                        scheduledDate: l.day.scheduledDate, reason: sameDate ? .sameDate : .similarDay))
            }
        }
        return out
    }

    static func order(_ a: DraftDay, _ b: DraftDay) -> Bool {
        switch (a.scheduledDate, b.scheduledDate) {
        case let (x?, y?): return x != y ? x < y : a.dayIndex < b.dayIndex
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.dayIndex < b.dayIndex
        }
    }
}

/// Reads and decides coach drafts, online.
public final class CoachDraftService: @unchecked Sendable {
    let config: SupabaseConfig
    let http: HTTPClient

    public convenience init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared) {
        self.init(config: config, token: { try await auth.session.accessToken }, load: { try await session.data(for: $0) })
    }

    init(config: SupabaseConfig, token: @escaping HTTPClient.Token, load: @escaping HTTPClient.Load) {
        self.config = config
        http = HTTPClient(anonKey: config.anonKey, token: token, load: load)
    }

    func request(_ path: String, _ query: [(String, String)], method: String = "GET", body: Data? = nil,
                 prefer: String? = nil) async throws -> Data {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.httpBody = body
        req.timeoutInterval = 15
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        switch await http.send(req) {
        case .network(let m), .token(.noAnswer(let m)): throw CoachDraftError.failed("Couldn’t reach the server: \(m)")
        case .token(.signedOut), .otherAccount: throw CoachDraftError.failed("You’re signed out.")
        case .response(let data, let status):
            guard (200..<300).contains(status) else { throw CoachDraftError.failed(postgrestError(data, status: status).message) }
            return data
        }
    }

    struct ProgramRow: Codable { var id: String; var name: String; var created_at: String; var confirmed_at: String? }
    struct DayRow: Codable {
        var id: String; var program_id: String; var day_index: Int; var label: String?
        var scheduled_date: String?; var exercise_count: Int?
    }
    struct RxRow: Codable { var id: String; var planned_workout_id: String; var exercise_id: String; var exercise_name: String?; var position: Int }

    func rows(_ dayIds: [String]) async throws -> [RxRow] {
        var out: [RxRow] = []
        for start in stride(from: 0, to: dayIds.count, by: 100) {
            let part = Array(dayIds[start..<min(start + 100, dayIds.count)])
            let data = try await request("v_resolved_prescriptions", [
                ("select", "id,planned_workout_id,exercise_id,exercise_name,position"),
                ("planned_workout_id", "in.(\(part.joined(separator: ",")))"),
                ("order", "planned_workout_id,position,id"), ("limit", "2000"),
            ])
            out += try JSONDecoder().decode([RxRow].self, from: data)
        }
        return out
    }

    static func toDays(_ days: [DayRow], _ rx: [RxRow]) -> [String: DraftDay] {
        var rowsBy: [String: [String]] = [:]
        var exBy: [String: [DraftExercise]] = [:]
        for r in rx {
            rowsBy[r.planned_workout_id, default: []].append("\(r.id):\(r.exercise_id)")
            if !(exBy[r.planned_workout_id] ?? []).contains(where: { $0.exerciseId == r.exercise_id }) {
                exBy[r.planned_workout_id, default: []].append(DraftExercise(exerciseId: r.exercise_id, name: r.exercise_name ?? "Exercise"))
            }
        }
        var out: [String: DraftDay] = [:]
        for d in days {
            out[d.id] = DraftDay(id: d.id, dayIndex: d.day_index, label: d.label, scheduledDate: d.scheduled_date,
                                 exerciseCount: d.exercise_count ?? 0, rows: rowsBy[d.id] ?? [], exercises: exBy[d.id] ?? [])
        }
        return out
    }

    /// Live unconfirmed programs, newest first, each with what it contains and
    /// what it would double up on. RLS scopes every read; user_id is filtered too.
    public func drafts(ownerId: String, today: String) async throws -> [CoachDraft] {
        // `select=*` so guardrail_review is read once #65 adds it, and its
        // absence before then is not an error.
        let programData = try await request("programs", [
            ("select", "*"), ("user_id", "eq.\(ownerId)"), ("discarded_at", "is.null"), ("order", "created_at.desc"),
        ])
        let programs = try JSONDecoder().decode([ProgramRow].self, from: programData)
        let rawPrograms = (try? JSONSerialization.jsonObject(with: programData)) as? [[String: Any]] ?? []
        var reviews: [String: GuardrailReview] = [:]
        for p in rawPrograms {
            if let id = p["id"] as? String, let r = GuardrailReview.parse(p["guardrail_review"]) { reviews[id] = r }
        }
        let drafts = programs.filter { $0.confirmed_at == nil }
        guard !drafts.isEmpty else { return [] }
        let confirmed = programs.filter { $0.confirmed_at != nil }
        var days: [DayRow] = []
        for start in stride(from: 0, to: programs.count, by: 100) {
            let part = programs[start..<min(start + 100, programs.count)].map(\.id)
            days += try JSONDecoder().decode([DayRow].self, from: try await request("v_plan_workouts", [
                ("select", "id,program_id,day_index,label,scheduled_date,exercise_count"), ("user_id", "eq.\(ownerId)"),
                ("program_id", "in.(\(part.joined(separator: ",")))"), ("order", "day_index,id"), ("limit", "2000"),
            ]))
        }
        let draftIds = Set(drafts.map(\.id))
        let draftDates = Set(days.filter { draftIds.contains($0.program_id) }.compactMap(\.scheduled_date))
        let relevant = days.filter {
            draftIds.contains($0.program_id) || $0.scheduled_date == nil || $0.scheduled_date! >= today
                || draftDates.contains($0.scheduled_date!)
        }
        let byId = Self.toDays(relevant, try await rows(relevant.map(\.id)))
        let confirmedName = Dictionary(uniqueKeysWithValues: confirmed.map { ($0.id, $0.name) })
        let live = relevant.compactMap { d in confirmedName[d.program_id].map { (byId[d.id]!, $0) } }
        return drafts.map { p in
            let mine = relevant.filter { $0.program_id == p.id }.compactMap { byId[$0.id] }.sorted(by: CoachDrafts.order)
            let same = confirmed.first { $0.name.trimmingCharacters(in: .whitespaces).lowercased()
                == p.name.trimmingCharacters(in: .whitespaces).lowercased() }?.name
            return CoachDraft(id: p.id, name: p.name, createdAt: p.created_at, days: mine, sameNameAs: same,
                              overlaps: CoachDrafts.overlaps(mine, live: live, today: today), review: reviews[p.id])
        }
    }

    /// Yes: onto the calendar, but only the content that was reviewed.
    public func confirm(_ draft: CoachDraft, now: Date = Date()) async throws {
        let days = try JSONDecoder().decode([DayRow].self, from: try await request("v_plan_workouts", [
            ("select", "id,program_id,day_index,label,scheduled_date,exercise_count"), ("program_id", "eq.\(draft.id)"),
            ("order", "id"), ("limit", "2000"),
        ]))
        let current = Self.toDays(days, try await rows(days.map(\.id)))
        if CoachDrafts.revision(Array(current.values)) != draft.revision {
            throw CoachDraftError.notAsReviewed("The coach changed this draft since you opened it")
        }
        try await decide(draft.id, column: "confirmed_at", now: now)
    }

    /// No: a soft delete, recoverable from SQL, never a DELETE.
    public func discard(_ draft: CoachDraft, now: Date = Date()) async throws {
        try await decide(draft.id, column: "discarded_at", now: now)
    }

    /// Only a still-pending draft: never re-confirm, never revive a discarded one.
    /// RLS and the filters answer "not yours / already decided" with zero rows.
    func decide(_ programId: String, column: String, now: Date) async throws {
        let body = try JSONSerialization.data(withJSONObject: [column: ISOTime.string(now)])
        let data = try await request("programs", [
            ("id", "eq.\(programId)"), ("confirmed_at", "is.null"), ("discarded_at", "is.null"), ("select", "id"),
        ], method: "PATCH", body: body, prefer: "return=representation")
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
        if rows.isEmpty { throw CoachDraftError.notAsReviewed("That draft is no longer waiting for an answer") }
    }
}
