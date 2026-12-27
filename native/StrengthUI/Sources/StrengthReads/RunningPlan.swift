// A running coach's plan on this device (ST-53): what is in force, the draft
// waiting for a yes, and the five things the athlete may do with them. The plan
// belongs to the coach: nothing here edits a run. A correction is a new draft
// that replaces the one it corrects, and the server refuses anything else
// (supabase/migrations/20261225060000_external_plans.sql).
//
// Every write is online and in the athlete's own session: each takes effect
// from "today", so an answer kept and sent next week would mean something else.

import Foundation

public protocol RunningPlanReads: Sendable {
    /// The runs in force in a week, 0 being the account's current one, with the
    /// live plan and any draft waiting for an answer.
    func runningPlan(week offset: Int) async -> Cached<RunningPlanState>?
}

public protocol RunningPlanWrites: Sendable {
    /// Reads workout files (FIT, or a ZIP of them). The server stores nothing.
    func readPlanFiles(name: String, data: Data) async throws -> [PlanFileResult]
    /// Writes a draft from files. Nothing is live until `confirm`.
    func importPlan(_ draft: PlanDraft) async throws
    /// Writes a new draft in place of `draft.supersedes`.
    func correctPlan(_ draft: PlanDraft) async throws
    func confirmPlan(id: String) async throws
    func dismissPlan(id: String) async throws
    func withdrawPlan(id: String) async throws
}

/// Why a write did not happen, in words the athlete can act on.
public enum RunningPlanError: Error, Equatable, Sendable {
    /// No answer from the server. Nothing is known to have changed.
    case offline
    case signedOut
    /// The server said no, and why.
    case refused(String)
}

public struct RunningPlanState: Codable, Sendable, Equatable {
    /// The account's day (YYYY-MM-DD) and the Monday of the week that was read.
    public var today: String
    public var weekStart: String
    /// The newest confirmed plan that was not withdrawn, whatever week it covers.
    public var live: RunningPlan?
    /// Runs in force in the week, by day then position (`v_external_plan_sessions`).
    public var runs: [PlannedRun]
    /// The one draft waiting for an answer, with all its runs.
    public var draft: RunningPlan?
    public var draftRuns: [PlannedRun]
    /// What the rules say about the draft. Questions for the coach, never a refusal.
    public var warnings: [PlanWarning]

    public init(today: String, weekStart: String, live: RunningPlan? = nil, runs: [PlannedRun] = [],
                draft: RunningPlan? = nil, draftRuns: [PlannedRun] = [], warnings: [PlanWarning] = []) {
        self.today = today
        self.weekStart = weekStart
        self.live = live
        self.runs = runs
        self.draft = draft
        self.draftRuns = draftRuns
        self.warnings = warnings
    }
}

/// One `external_plans` row: one imported revision.
public struct RunningPlan: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// coach_screenshot, coach_text or fit_workouts.
    public var sourceKind: String
    /// Another person's words: shown as text, never read as anything else.
    public var sourceLabel: String
    public var coversFrom: String
    public var coversTo: String
    public var revision: Int
    public var unreadable: [Unread]
    /// athlete or coach (Claude).
    public var proposedBy: String
    public var createdAt: String
    public var confirmedAt: String?
    /// The first day a confirmed revision speaks for.
    public var effectiveFrom: String?

    /// What the import could not read. `on` is its day, when that much is known.
    public struct Unread: Codable, Hashable, Sendable {
        public var item: String
        public var on: String?
        public init(item: String, on: String? = nil) {
            self.item = item
            self.on = on
        }
    }

    public init(id: String, sourceKind: String, sourceLabel: String, coversFrom: String, coversTo: String, revision: Int,
                unreadable: [Unread] = [], proposedBy: String = "coach", createdAt: String, confirmedAt: String? = nil, effectiveFrom: String? = nil) {
        self.id = id
        self.sourceKind = sourceKind
        self.sourceLabel = sourceLabel
        self.coversFrom = coversFrom
        self.coversTo = coversTo
        self.revision = revision
        self.unreadable = unreadable
        self.proposedBy = proposedBy
        self.createdAt = createdAt
        self.confirmedAt = confirmedAt
        self.effectiveFrom = effectiveFrom
    }

    enum CodingKeys: String, CodingKey {
        case id, revision, unreadable
        case sourceKind = "source_kind", sourceLabel = "source_label", coversFrom = "covers_from", coversTo = "covers_to"
        case proposedBy = "proposed_by", createdAt = "created_at", confirmedAt = "confirmed_at", effectiveFrom = "effective_from"
    }
}

/// What a run is made of, in a draft and in force alike.
public struct RunContent: Codable, Hashable, Sendable {
    /// YYYY-MM-DD.
    public var plannedOn: String
    public var title: String
    public var description: String?
    public var distanceKm: Double?
    public var durationMin: Double?
    /// As the coach wrote it, never converted.
    public var target: String?
    public var steps: [PlanStep]?
    /// Only what the coach's own words call it: key, long, easy, recovery, race.
    public var sourceLabels: [String]

    public init(plannedOn: String, title: String, description: String? = nil, distanceKm: Double? = nil, durationMin: Double? = nil,
                target: String? = nil, steps: [PlanStep]? = nil, sourceLabels: [String] = []) {
        self.plannedOn = plannedOn
        self.title = title
        self.description = description
        self.distanceKm = distanceKm
        self.durationMin = durationMin
        self.target = target
        self.steps = steps
        self.sourceLabels = sourceLabels
    }

    enum CodingKeys: String, CodingKey {
        case title, description, target, steps
        case plannedOn = "planned_on", distanceKm = "distance_km", durationMin = "duration_min", sourceLabels = "source_labels"
    }
}

public struct PlanStep: Codable, Hashable, Sendable {
    /// warm_up, work, recovery, cool_down, strides or other.
    public var kind: String
    public var repeats: Double?
    public var distanceM: Double?
    public var durationS: Double?
    public var target: String?

    public init(kind: String, repeats: Double? = nil, distanceM: Double? = nil, durationS: Double? = nil, target: String? = nil) {
        self.kind = kind
        self.repeats = repeats
        self.distanceM = distanceM
        self.durationS = durationS
        self.target = target
    }

    enum CodingKeys: String, CodingKey { case kind, repeats, target, distanceM = "distance_m", durationS = "duration_s" }
}

public struct PlannedRun: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Whose plan it is: the coach's name as the athlete gave it.
    public var sourceLabel: String
    public var position: Int
    public var content: RunContent
    /// The revision it is in force from. nil in a draft, and in an answer saved
    /// before these were read.
    public var plan: Origin?

    public struct Origin: Codable, Hashable, Sendable {
        public var revision: Int
        /// coach_screenshot, coach_text or fit_workouts.
        public var sourceKind: String
        public var confirmedAt: String

        public init(revision: Int, sourceKind: String, confirmedAt: String) {
            self.revision = revision
            self.sourceKind = sourceKind
            self.confirmedAt = confirmedAt
        }
    }

    public init(id: String, sourceLabel: String, position: Int = 0, content: RunContent, plan: Origin? = nil) {
        self.id = id
        self.sourceLabel = sourceLabel
        self.position = position
        self.content = content
        self.plan = plan
    }
}

/// One of `external_plan_warnings`. `reason` is the sentence to show.
public struct PlanWarning: Codable, Hashable, Sendable {
    public var reason: String
    /// The run it is about, when it is about one.
    public var plannedOn: String?
    public var title: String?

    public init(reason: String, plannedOn: String? = nil, title: String? = nil) {
        self.reason = reason
        self.plannedOn = plannedOn
        self.title = title
    }

    enum CodingKeys: String, CodingKey { case reason, title, plannedOn = "planned_on" }
}

/// A draft to write. `id` is made once on the device, so a retry writes it once.
public struct PlanDraft: Hashable, Sendable {
    public var id: String
    /// The waiting draft this replaces, when there is one.
    public var supersedes: String?
    public var sourceLabel: String
    public var coversFrom: String
    public var coversTo: String
    public var runs: [RunContent]
    public var unreadable: [RunningPlan.Unread]

    public init(id: String = UUID().uuidString.lowercased(), supersedes: String? = nil, sourceLabel: String, coversFrom: String,
                coversTo: String, runs: [RunContent], unreadable: [RunningPlan.Unread] = []) {
        self.id = id
        self.supersedes = supersedes
        self.sourceLabel = sourceLabel
        self.coversFrom = coversFrom
        self.coversTo = coversTo
        self.runs = runs
        self.unreadable = unreadable
    }
}

/// One file the server looked at. A workout file has no calendar day, so
/// `run.plannedOn` is the date in its name, or empty until the athlete picks.
public enum PlanFileResult: Hashable, Sendable {
    case read(name: String, run: RunContent, unreadable: [String])
    /// In plain words, why not.
    case rejected(name: String, why: String)
}
