// "Draft from your coach": what a waiting draft holds, what it would double up
// on, and the one update that decides it. Ported from pwa/src/lib/coachDrafts.ts
// (ST-65, #65, #111) and shared by the iPhone and the Mac.

import Foundation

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
    public var exercises: [DraftExercise]
    public init(id: String, dayIndex: Int, label: String?, scheduledDate: String?, exerciseCount: Int,
                exercises: [DraftExercise]) {
        self.id = id
        self.dayIndex = dayIndex
        self.label = label
        self.scheduledDate = scheduledDate
        self.exerciseCount = exerciseCount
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
    public init(draftDayId: String, programName: String, dayLabel: String?, scheduledDate: String?, reason: Reason) {
        self.draftDayId = draftDayId
        self.programName = programName
        self.dayLabel = dayLabel
        self.scheduledDate = scheduledDate
        self.reason = reason
    }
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

    public init(authoredBy: Author, warnings: [GuardrailNote]) {
        self.authoredBy = authoredBy
        self.warnings = warnings
    }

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
    /// Null when nothing was recorded.
    public var review: GuardrailReview?
    /// `programs.revision` when the card loaded: what a confirm compares
    /// (#111), and what the lifter's attestation belongs to.
    public var revision: Int

    public init(id: String, name: String, createdAt: String, days: [DraftDay], sameNameAs: String?, overlaps: [DraftOverlap],
                review: GuardrailReview? = nil, revision: Int) {
        self.review = review
        self.revision = revision
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.days = days
        self.sameNameAs = sameNameAs
        self.overlaps = overlaps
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

    public static func order(_ a: DraftDay, _ b: DraftDay) -> Bool {
        switch (a.scheduledDate, b.scheduledDate) {
        case let (x?, y?): return x != y ? x < y : a.dayIndex < b.dayIndex
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.dayIndex < b.dayIndex
        }
    }

    /// The filters of the ONE update that decides a draft: still pending, and
    /// given a revision, only at that revision (#111). Zero rows back is "not
    /// yours, already decided, or changed since". Never a check before a write.
    public static func decisionFilters(programId: String, revision: Int?) -> [(String, String)] {
        [("id", "eq.\(programId)"), ("confirmed_at", "is.null"), ("discarded_at", "is.null")]
            + (revision.map { [("revision", "eq.\($0)")] } ?? [])
    }
}
