// The reads behind the Strength page and a block's report. One method a card,
// so each loads and fails by itself. Rows only: every count, estimate and
// measurement is a server view's or a frozen snapshot's (AGENTS.md, Database).

import Foundation

public protocol StrengthPageReads: Sendable {
    /// Working sets a week by movement (`v_weekly_pattern_sets`).
    func patternSets(_ window: TrendWindow) async -> Cached<PatternSetsData>?
    /// The window's working sets with the rest before each, what was planned, and how long sessions took.
    func pacing(_ window: TrendWindow) async -> Cached<PacingData>?
    /// The runs of strength phases, newest first.
    func strengthBlocks() async -> Cached<[BlockRun]>?
    /// What one block, or a window of at most 16 weeks, did.
    func blockReport(_ block: BlockChoice) async -> Cached<BlockReportData>?
    /// The confirmed changes to lifting, newest first, with what was measured after each.
    func strengthChanges() async -> Cached<StrengthChangesData>?
}

// MARK: Balance

/// One `v_weekly_pattern_sets` row. A week without the pattern has none.
public struct PatternWeek: Codable, Hashable, Sendable {
    public var weekStart: String
    /// push, pull, squat, hinge, single_leg, calf, core, carry or other.
    public var pattern: String
    public var workingSets: Int
    public init(weekStart: String, pattern: String, workingSets: Int) {
        self.weekStart = weekStart
        self.pattern = pattern
        self.workingSets = workingSets
    }
    enum CodingKeys: String, CodingKey { case pattern, weekStart = "week_start", workingSets = "working_sets" }
}

public struct PatternSetsData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    public var weeks: [PatternWeek]
    public init(window: TrendWindow, weeks: [PatternWeek]) {
        self.window = window
        self.weeks = weeks
    }
}

// MARK: Rest and pacing

/// A working set of `v_live_sets` with the rest the app timed before it: from
/// the set logged before to this one logged, so doing this one is in it.
public struct PacedSet: Codable, Hashable, Sendable {
    public var id: String
    public var sessionId: String
    public var exerciseId: String
    public var prescriptionId: String?
    @LossyNumber public var loadKg: Double?
    public var reps: Int
    public var performedAt: String
    /// nil is not rated, never easy.
    @LossyNumber public var rpe: Double?
    public var restSeconds: Int?
    public init(id: String, sessionId: String, exerciseId: String, prescriptionId: String?, loadKg: Double?, reps: Int, performedAt: String,
                rpe: Double?, restSeconds: Int?) {
        self.id = id
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.prescriptionId = prescriptionId
        _loadKg = LossyNumber(wrappedValue: loadKg)
        self.reps = reps
        self.performedAt = performedAt
        _rpe = LossyNumber(wrappedValue: rpe)
        self.restSeconds = restSeconds
    }
    enum CodingKeys: String, CodingKey {
        case id, reps, rpe
        case sessionId = "session_id", exerciseId = "exercise_id", prescriptionId = "prescription_id", loadKg = "load_kg"
        case performedAt = "performed_at", restSeconds = "rest_seconds_actual"
    }
}

public struct PlannedRest: Codable, Hashable, Sendable {
    public var id: String
    public var restSeconds: Int?
    /// Rest inside a superset comes after the round, not after a set.
    public var supersetGroup: Int?
    public init(id: String, restSeconds: Int?, supersetGroup: Int? = nil) {
        self.id = id
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
    }
    enum CodingKeys: String, CodingKey { case id, restSeconds = "rest_seconds", supersetGroup = "superset_group" }
}

/// One `v_strength_session_load` row's length.
public struct SessionLength: Codable, Hashable, Sendable {
    public var id: String
    public var localDate: String
    @LossyNumber public var minutes: Double?
    /// Most likely left open.
    public var isOver4h: Bool
    public init(id: String, localDate: String, minutes: Double?, isOver4h: Bool = false) {
        self.id = id
        self.localDate = localDate
        _minutes = LossyNumber(wrappedValue: minutes)
        self.isOver4h = isOver4h
    }
    enum CodingKeys: String, CodingKey { case id = "source_id", localDate = "local_date", minutes = "duration_min", isOver4h = "duration_over_4h" }
}

public struct PacingData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    /// In the order they were done.
    public var sets: [PacedSet]
    public var planned: [PlannedRest]
    public var lengths: [SessionLength]
    public var names: [ExerciseName]
    public init(window: TrendWindow, sets: [PacedSet], planned: [PlannedRest], lengths: [SessionLength], names: [ExerciseName]) {
        self.window = window
        self.sets = sets
        self.planned = planned
        self.lengths = lengths
        self.names = names
    }
}

// MARK: Blocks

/// One run of a phase: the confirmed move that started it.
public struct BlockRun: Codable, Hashable, Sendable, Identifiable {
    /// The move's.
    public var id: String
    public var phaseId: String
    public var name: String
    public var startedOn: String
    /// The day the next one started; nil while it runs, or when its season was replaced.
    public var nextOn: String?
    public init(id: String, phaseId: String, name: String, startedOn: String, nextOn: String? = nil) {
        self.id = id
        self.phaseId = phaseId
        self.name = name
        self.startedOn = startedOn
        self.nextOn = nextOn
    }
}

public enum BlockChoice: Hashable, Sendable {
    case run(phaseId: String, startedOn: String)
    /// At most 16 weeks, both days in it (YYYY-MM-DD).
    case days(from: String, to: String)

    public var key: String {
        switch self {
        case .run(let phase, let on): "\(phase):\(on)"
        case .days(let from, let to): "\(from):\(to)"
        }
    }
}

/// The lifting parts of `block_review_evidence`, the server's one account of a
/// block (ST-52). The running half is not asked for by this page.
public struct BlockEvidence: Codable, Sendable, Equatable {
    public struct Window: Codable, Sendable, Equatable {
        public var from: String
        public var to: String
        public var days: Int
        public var inProgress: Bool
        public init(from: String, to: String, days: Int, inProgress: Bool) {
            self.from = from
            self.to = to
            self.days = days
            self.inProgress = inProgress
        }
        enum CodingKeys: String, CodingKey { case from, to, days, inProgress = "in_progress" }
    }
    public struct Week: Codable, Sendable, Equatable {
        public var weekStart: String
        /// Two counts, never divided.
        public var planned: Int
        public var sessions: Int
        public init(weekStart: String, planned: Int, sessions: Int) {
            self.weekStart = weekStart
            self.planned = planned
            self.sessions = sessions
        }
        enum CodingKeys: String, CodingKey { case planned, sessions, weekStart = "week_start" }
    }
    public struct Disruption: Codable, Sendable, Equatable {
        public var id: String
        public var kind: String
        public var startsOn: String
        public var endsOn: String?
        public init(id: String, kind: String, startsOn: String, endsOn: String?) {
            self.id = id
            self.kind = kind
            self.startsOn = startsOn
            self.endsOn = endsOn
        }
        enum CodingKeys: String, CodingKey { case id, kind, startsOn = "starts_on", endsOn = "ends_on" }
    }
    public struct Plan: Codable, Sendable, Equatable {
        public var weeks: [Week]?
        public var disruptions: [Disruption]?
        public init(weeks: [Week], disruptions: [Disruption] = []) {
            self.weeks = weeks
            self.disruptions = disruptions
        }
    }
    /// The middle of the first, or last, one to three sessions' best estimates.
    public struct Level: Codable, Sendable, Equatable {
        @LossyNumber public var medianKg: Double?
        public var n: Int
        public init(medianKg: Double?, n: Int) {
            _medianKg = LossyNumber(wrappedValue: medianKg)
            self.n = n
        }
        enum CodingKeys: String, CodingKey { case n, medianKg = "median_kg" }
    }
    public struct Mark: Codable, Sendable, Equatable {
        public var on: String
        @LossyNumber public var value: Double?
        public init(on: String, value: Double?) {
            self.on = on
            _value = LossyNumber(wrappedValue: value)
        }
    }
    public struct Benchmark: Codable, Sendable, Equatable {
        public var kind: String
        @LossyNumber public var loadKg: Double?
        public var measure: String
        public var sessions: Int
        public var baseline: Mark?
        public var latest: Mark?
        public init(kind: String, loadKg: Double?, measure: String, sessions: Int, baseline: Mark?, latest: Mark?) {
            self.kind = kind
            _loadKg = LossyNumber(wrappedValue: loadKg)
            self.measure = measure
            self.sessions = sessions
            self.baseline = baseline
            self.latest = latest
        }
        enum CodingKeys: String, CodingKey { case kind, measure, sessions, baseline, latest, loadKg = "load_kg" }
    }
    public struct Lift: Codable, Sendable, Equatable {
        public var exerciseId: String
        /// Another writer's text, shown plain.
        public var name: String
        /// Sessions that trained it.
        public var exposures: Int
        /// nil: no estimate can be made.
        public var start: Level?
        public var end: Level?
        public var benchmarks: [Benchmark]
        public init(exerciseId: String, name: String, exposures: Int, start: Level?, end: Level?, benchmarks: [Benchmark] = []) {
            self.exerciseId = exerciseId
            self.name = name
            self.exposures = exposures
            self.start = start
            self.end = end
            self.benchmarks = benchmarks
        }
        enum CodingKeys: String, CodingKey {
            case exposures, benchmarks
            case exerciseId = "exercise_id", name = "lift", start = "e1rm_start", end = "e1rm_end"
        }
        /// The server writes "no_data" or "not_enough_data" where there is no level.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            exerciseId = try c.decode(String.self, forKey: .exerciseId)
            name = try c.decode(String.self, forKey: .name)
            exposures = try c.decode(Int.self, forKey: .exposures)
            start = try? c.decode(Level.self, forKey: .start)
            end = try? c.decode(Level.self, forKey: .end)
            benchmarks = try c.decode([Benchmark].self, forKey: .benchmarks)
        }
    }
    public struct Strength: Codable, Sendable, Equatable {
        public var lifts: [Lift]
        public var moreLifts: Int
        public init(lifts: [Lift], moreLifts: Int) {
            self.lifts = lifts
            self.moreLifts = moreLifts
        }
        enum CodingKeys: String, CodingKey { case lifts, moreLifts = "more_lifts" }
    }

    public var window: Window
    public var plan: Plan
    public var strength: Strength
    public init(window: Window, plan: Plan, strength: Strength) {
        self.window = window
        self.plan = plan
        self.strength = strength
    }
}

public struct BlockReportData: Codable, Sendable, Equatable {
    public var evidence: BlockEvidence
    /// Working sets of each lift in each of its sessions, holds and ticks too.
    public var sets: [LiftedSets]
    /// The lifts' session bests from 12 weeks before it: how much each swings by itself.
    public var bests: [BestE1rmPoint]
    /// `v_bodyweight` over its days.
    public var weighIns: [WeighIn]
    public init(evidence: BlockEvidence, sets: [LiftedSets], bests: [BestE1rmPoint], weighIns: [WeighIn]) {
        self.evidence = evidence
        self.sets = sets
        self.bests = bests
        self.weighIns = weighIns
    }
}

// MARK: Did it help?

/// A confirmed `adaptation_proposals` row.
public struct ConfirmedChange: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: String
    public var modality: String
    public var exerciseId: String?
    public var startsOn: String
    public var endsOn: String
    public var change: Adaptation.Change
    /// nil on one from before anything was measured: it never will be.
    public var checkBackOn: String?
    public init(id: String, kind: String, modality: String, exerciseId: String? = nil, startsOn: String, endsOn: String,
                change: Adaptation.Change, checkBackOn: String?) {
        self.id = id
        self.kind = kind
        self.modality = modality
        self.exerciseId = exerciseId
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.change = change
        self.checkBackOn = checkBackOn
    }
    enum CodingKeys: String, CodingKey {
        case id, kind, modality, change
        case exerciseId = "exercise_id", startsOn = "starts_on", endsOn = "ends_on", checkBackOn = "check_back_on"
    }
}

/// One `adaptation_outcomes` row: measured once and frozen. A memory of a
/// number, never today's.
public struct ChangeOutcome: Codable, Sendable, Equatable {
    public struct Counts: Codable, Sendable, Equatable {
        public var before: Int?
        public var during: Int?
        public var after: Int?
        public init(before: Int?, during: Int?, after: Int?) {
            self.before = before
            self.during = during
            self.after = after
        }
    }
    public struct Lift: Codable, Sendable, Equatable {
        public var exerciseId: String
        @LossyNumber public var beforeKg: Double?
        @LossyNumber public var afterKg: Double?
        /// below, inside, above or not_evaluable.
        public var vsBand: String
        public init(exerciseId: String, beforeKg: Double?, afterKg: Double?, vsBand: String) {
            self.exerciseId = exerciseId
            _beforeKg = LossyNumber(wrappedValue: beforeKg)
            _afterKg = LossyNumber(wrappedValue: afterKg)
            self.vsBand = vsBand
        }
        enum CodingKeys: String, CodingKey {
            case exerciseId = "exercise_id", beforeKg = "before_best_kg", afterKg = "after_best_kg", vsBand = "vs_band"
        }
    }
    public struct Rated: Codable, Sendable, Equatable {
        @LossyNumber public var hardest: Double?
        public init(hardest: Double?) { _hardest = LossyNumber(wrappedValue: hardest) }
        enum CodingKeys: String, CodingKey { case hardest = "rpe_hardest" }
    }
    public struct Effort: Codable, Sendable, Equatable {
        public var exerciseId: String
        /// nil: no weight had a rated set both before and since.
        public var loadKg: Double?
        public var before: Rated?
        public var since: Rated?
        public init(exerciseId: String, loadKg: Double?, before: Rated?, since: Rated?) {
            self.exerciseId = exerciseId
            self.loadKg = loadKg
            self.before = before
            self.since = since
        }
        enum CodingKeys: String, CodingKey { case before, since, exerciseId = "exercise_id", loadKg = "load_kg" }
    }
    public struct Reached: Codable, Sendable, Equatable {
        public var reached: Int
        public var sets: Int
        public init(reached: Int, sets: Int) {
            self.reached = reached
            self.sets = sets
        }
    }
    public struct RepFloor: Codable, Sendable, Equatable {
        public var during: Reached?
        public var after: Reached?
        public init(during: Reached?, after: Reached?) {
            self.during = during
            self.after = after
        }
    }
    public struct Measures: Codable, Sendable, Equatable {
        public var liftingSessions: Counts?
        public var e1rm: [Lift]?
        public var rpeAtLoad: [Effort]?
        public var repFloor: RepFloor?
        public var workingSets: Counts?
        public init(liftingSessions: Counts? = nil, e1rm: [Lift]? = nil, rpeAtLoad: [Effort]? = nil, repFloor: RepFloor? = nil, workingSets: Counts? = nil) {
            self.liftingSessions = liftingSessions
            self.e1rm = e1rm
            self.rpeAtLoad = rpeAtLoad
            self.repFloor = repFloor
            self.workingSets = workingSets
        }
        enum CodingKeys: String, CodingKey {
            case e1rm, liftingSessions = "lifting_sessions", rpeAtLoad = "rpe_at_load", repFloor = "rep_floor", workingSets = "working_sets"
        }
    }
    public struct Days: Codable, Sendable, Equatable {
        public var days: Int
        public init(days: Int) { self.days = days }
    }
    public struct Windows: Codable, Sendable, Equatable {
        public var before: Days
        public var during: Days
        public var after: Days
        public init(before: Days, during: Days, after: Days) {
            self.before = before
            self.during = during
            self.after = after
        }
    }
    public struct Outcome: Codable, Sendable, Equatable {
        public var windows: Windows
        public var measures: Measures
        public init(windows: Windows, measures: Measures) {
            self.windows = windows
            self.measures = measures
        }
    }

    public var proposalId: String
    public var evaluatedOn: String
    public var outcome: Outcome
    public init(proposalId: String, evaluatedOn: String, outcome: Outcome) {
        self.proposalId = proposalId
        self.evaluatedOn = evaluatedOn
        self.outcome = outcome
    }
    enum CodingKeys: String, CodingKey { case outcome, proposalId = "proposal_id", evaluatedOn = "evaluated_on" }
}

public struct StrengthChangesData: Codable, Sendable, Equatable {
    public var changes: [ConfirmedChange]
    public var outcomes: [ChangeOutcome]
    public var names: [ExerciseName]
    public init(changes: [ConfirmedChange], outcomes: [ChangeOutcome], names: [ExerciseName]) {
        self.changes = changes
        self.outcomes = outcomes
        self.names = names
    }
}
