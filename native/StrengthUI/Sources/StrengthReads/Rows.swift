// What the Mac's analysis and planning screens read. Each type is one server
// row (snake_case keys as PostgREST returns them), or a small bundle of rows
// that one screen needs together. Derived numbers (best e1RM, set counts,
// phase state) come from the server's security_invoker views; nothing here
// computes or stores them (AGENTS.md, Database: derived metrics).

import Foundation

// MARK: History

/// One row of `sessions` (not discarded).
public struct HistorySession: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var plannedWorkoutId: String?
    public var startedAt: String
    public var endedAt: String?
    public var sessionRpe: Double?

    public init(id: String, plannedWorkoutId: String?, startedAt: String, endedAt: String?, sessionRpe: Double?) {
        self.id = id
        self.plannedWorkoutId = plannedWorkoutId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.sessionRpe = sessionRpe
    }

    enum CodingKeys: String, CodingKey {
        case id
        case plannedWorkoutId = "planned_workout_id", startedAt = "started_at", endedAt = "ended_at"
        case sessionRpe = "session_rpe"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        plannedWorkoutId = try c.decodeIfPresent(String.self, forKey: .plannedWorkoutId)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(String.self, forKey: .endedAt)
        sessionRpe = try c.lossyDouble(.sessionRpe)
    }
}

/// One row of `v_session_set_counts`.
public struct SessionSetCount: Codable, Hashable, Sendable {
    public var sessionId: String
    public var totalSets: Int
    public var workingSets: Int

    public init(sessionId: String, totalSets: Int, workingSets: Int) {
        self.sessionId = sessionId
        self.totalSets = totalSets
        self.workingSets = workingSets
    }

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id", totalSets = "total_sets", workingSets = "working_sets"
    }
}

/// The history list: recent sessions, their set counts, and the labels of the
/// planned days they were started from.
public struct HistoryPage: Codable, Sendable, Equatable {
    public var sessions: [HistorySession]
    public var setCounts: [SessionSetCount]
    public var days: [PlannedDay]

    public init(sessions: [HistorySession], setCounts: [SessionSetCount], days: [PlannedDay]) {
        self.sessions = sessions
        self.setCounts = setCounts
        self.days = days
    }
}

// MARK: Lift trends

/// One row of `v_session_best_e1rm`: a session's best estimated 1RM for one
/// exercise, as the server computes it from live working sets.
public struct BestE1rmPoint: Codable, Hashable, Sendable {
    public var exerciseId: String
    public var sessionId: String
    public var performedAt: String
    public var bestE1rmKg: Double

    public init(exerciseId: String, sessionId: String, performedAt: String, bestE1rmKg: Double) {
        self.exerciseId = exerciseId
        self.sessionId = sessionId
        self.performedAt = performedAt
        self.bestE1rmKg = bestE1rmKg
    }

    enum CodingKeys: String, CodingKey {
        case exerciseId = "exercise_id", sessionId = "session_id", performedAt = "performed_at"
        case bestE1rmKg = "best_e1rm_kg"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        sessionId = try c.decode(String.self, forKey: .sessionId)
        performedAt = try c.decode(String.self, forKey: .performedAt)
        guard let kg = try c.lossyDouble(.bestE1rmKg) else {
            throw DecodingError.valueNotFound(Double.self, .init(codingPath: [CodingKeys.bestE1rmKg], debugDescription: "best_e1rm_kg"))
        }
        bestE1rmKg = kg
    }
}

/// `exercises.name` is untrusted cross-user text (AGENTS.md, Exercise
/// library): shown as plain text, never interpreted.
public struct ExerciseName: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct LiftTrendData: Codable, Sendable, Equatable {
    public var points: [BestE1rmPoint]
    public var exercises: [ExerciseName]
    public init(points: [BestE1rmPoint], exercises: [ExerciseName]) {
        self.points = points
        self.exercises = exercises
    }
}

// MARK: Plan and season

/// The live `training_plans` row (superseded_at is null): the season.
public struct TrainingPlan: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var objective: String
    public var startsOn: String
    public var endsOn: String
    public var confirmedAt: String?
    public var lead: String?

    public init(id: String, objective: String, startsOn: String, endsOn: String, confirmedAt: String?, lead: String?) {
        self.id = id
        self.objective = objective
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.confirmedAt = confirmedAt
        self.lead = lead
    }

    enum CodingKeys: String, CodingKey {
        case id, objective, lead
        case startsOn = "starts_on", endsOn = "ends_on", confirmedAt = "confirmed_at"
    }
}

/// One `plan_phases` row.
public struct PlanPhase: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var position: Int
    public var name: String
    public var kind: String?
    /// strength, running or both.
    public var modality: String
    public var startsOn: String
    public var endsOn: String
    public var focus: String?
    public var sessionsPerWeek: Int?
    /// strength, endurance or balanced; nil takes the season's lead.
    public var blockLead: String?
    /// nil only in an answer saved before this was read.
    public var exitGates: ExitGates?

    public init(
        id: String, position: Int, name: String, kind: String?, modality: String,
        startsOn: String, endsOn: String, focus: String?, sessionsPerWeek: Int?,
        blockLead: String? = nil, exitGates: ExitGates? = nil
    ) {
        self.id = id
        self.position = position
        self.name = name
        self.kind = kind
        self.modality = modality
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.focus = focus
        self.sessionsPerWeek = sessionsPerWeek
        self.blockLead = blockLead
        self.exitGates = exitGates
    }

    enum CodingKeys: String, CodingKey {
        case id, position, name, kind, modality, focus
        case startsOn = "starts_on", endsOn = "ends_on", sessionsPerWeek = "sessions_per_week"
        case blockLead = "block_lead", exitGates = "exit_gates"
    }
}

/// One `v_phase_state` row: the confirmed current phase on one track. The
/// server decides it from confirmed transitions; the app never infers it from
/// dates.
public struct PhaseState: Codable, Hashable, Sendable {
    /// strength or running.
    public var track: String
    public var phaseId: String
    public var phaseName: String
    public var phaseStartedOn: String
    public var currentEndsOn: String?
    public var daysInPhase: Int?

    public init(track: String, phaseId: String, phaseName: String, phaseStartedOn: String, currentEndsOn: String?, daysInPhase: Int?) {
        self.track = track
        self.phaseId = phaseId
        self.phaseName = phaseName
        self.phaseStartedOn = phaseStartedOn
        self.currentEndsOn = currentEndsOn
        self.daysInPhase = daysInPhase
    }

    enum CodingKeys: String, CodingKey {
        case track
        case phaseId = "phase_id", phaseName = "phase_name", phaseStartedOn = "phase_started_on"
        case currentEndsOn = "current_ends_on", daysInPhase = "days_in_phase"
    }
}

public struct SeasonSnapshot: Codable, Sendable, Equatable {
    /// nil when the lifter has no live plan: an answer, not a failure.
    public var plan: TrainingPlan?
    public var phases: [PlanPhase]
    public var state: [PhaseState]
    /// Confirmed moves and waiting proposals, newest first; dismissed ones are
    /// left out. nil only in an answer saved before these were read.
    public var transitions: [PhaseTransition]?
    /// Names of the exercises the phases' conditions are about.
    public var exercises: [ExerciseName]?
    public init(plan: TrainingPlan?, phases: [PlanPhase], state: [PhaseState],
                transitions: [PhaseTransition]? = [], exercises: [ExerciseName]? = []) {
        self.plan = plan
        self.phases = phases
        self.state = state
        self.transitions = transitions
        self.exercises = exercises
    }
}

/// One `v_plan_workouts` row: a dated (non-template) day of a live program.
public struct PlannedDay: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var programId: String
    public var dayIndex: Int?
    public var label: String?
    public var scheduledDate: String?
    public var skippedAt: String?
    public var exerciseCount: Int?

    public init(
        id: String, programId: String, dayIndex: Int?, label: String?,
        scheduledDate: String?, skippedAt: String?, exerciseCount: Int?
    ) {
        self.id = id
        self.programId = programId
        self.dayIndex = dayIndex
        self.label = label
        self.scheduledDate = scheduledDate
        self.skippedAt = skippedAt
        self.exerciseCount = exerciseCount
    }

    enum CodingKeys: String, CodingKey {
        case id, label
        case programId = "program_id", dayIndex = "day_index", scheduledDate = "scheduled_date"
        case skippedAt = "skipped_at", exerciseCount = "exercise_count"
    }
}

/// Planned days in a date range, and which of them are DONE (a session with
/// `ended_at` points at them). Two lists, never a ratio (AGENTS.md, Plans).
public struct PlanCalendar: Codable, Sendable, Equatable {
    public var days: [PlannedDay]
    public var doneDayIds: [String]
    public init(days: [PlannedDay], doneDayIds: [String]) {
        self.days = days
        self.doneDayIds = doneDayIds
    }
}

// MARK: Decoding

extension KeyedDecodingContainer {
    /// Postgres `numeric` can reach JSON as a number or a string.
    func lossyDouble(_ key: Key) throws -> Double? {
        guard contains(key), try !decodeNil(forKey: key) else { return nil }
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let s = try? decode(String.self, forKey: key), let d = Double(s) { return d }
        return nil
    }
}
