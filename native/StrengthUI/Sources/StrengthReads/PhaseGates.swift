// The conditions for leaving a phase: as the plan sets them
// (`plan_phases.exit_gates`), and as the server last checked them
// (`evaluate_phase_gates`). The server decides every state here; nothing in
// the app evaluates a condition.
//
// scripts/check-selects.mjs checks every coding key in this file against
// those functions and the gate catalogue, so a key renamed there fails here
// and not on a screen.

import Foundation

/// One condition as the plan sets it. Only the parameters its gate has are
/// present; a missing one means the server's default applies.
public struct GateDefinition: Codable, Hashable, Sendable {
    public var gate: String
    public var count: Int?
    public var windowWeeks: Int?
    public var maxSessionRpe: Double?
    public var distanceKm: Double?
    public var durationMin: Int?
    public var maxPain: Int?
    public var days: Int?
    public var test: String?
    public var exerciseId: String?
    public var minGainPct: Double?
    public var loadKg: Double?
    public var reps: Int?
    public var minDrop: Double?
    public var minSets: Int?
    public var label: String?
    public var minWeeks: Int?
    public var maxWeeks: Int?

    public init(
        gate: String, count: Int? = nil, windowWeeks: Int? = nil, maxSessionRpe: Double? = nil,
        distanceKm: Double? = nil, durationMin: Int? = nil, maxPain: Int? = nil, days: Int? = nil,
        test: String? = nil, exerciseId: String? = nil, minGainPct: Double? = nil, loadKg: Double? = nil,
        reps: Int? = nil, minDrop: Double? = nil, minSets: Int? = nil, label: String? = nil,
        minWeeks: Int? = nil, maxWeeks: Int? = nil
    ) {
        self.gate = gate
        self.count = count
        self.windowWeeks = windowWeeks
        self.maxSessionRpe = maxSessionRpe
        self.distanceKm = distanceKm
        self.durationMin = durationMin
        self.maxPain = maxPain
        self.days = days
        self.test = test
        self.exerciseId = exerciseId
        self.minGainPct = minGainPct
        self.loadKg = loadKg
        self.reps = reps
        self.minDrop = minDrop
        self.minSets = minSets
        self.label = label
        self.minWeeks = minWeeks
        self.maxWeeks = maxWeeks
    }

    enum CodingKeys: String, CodingKey {
        case gate, count, days, test, reps, label
        case windowWeeks = "window_weeks", maxSessionRpe = "max_session_rpe", distanceKm = "distance_km"
        case durationMin = "duration_min", maxPain = "max_pain", exerciseId = "exercise_id", minGainPct = "min_gain_pct"
        case loadKg = "load_kg", minDrop = "min_drop", minSets = "min_sets", minWeeks = "min_weeks", maxWeeks = "max_weeks"
    }
}

/// Every condition in `all`, and at least one in `any` when it has some.
public struct ExitGates: Codable, Hashable, Sendable {
    public var all: [GateDefinition]
    public var any: [GateDefinition]

    public init(all: [GateDefinition] = [], any: [GateDefinition] = []) {
        self.all = all
        self.any = any
    }

    enum CodingKeys: String, CodingKey { case all, any }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        all = try c.decodeIfPresent([GateDefinition].self, forKey: .all) ?? []
        any = try c.decodeIfPresent([GateDefinition].self, forKey: .any) ?? []
    }
}

/// One condition as the server checked it.
public struct GateResult: Codable, Hashable, Sendable {
    public var gate: String
    /// pass, not_met, waiting, blocked or not_evaluable.
    public var status: String
    /// What the server counted, in its words; loads in it are kg.
    public var shown: String?

    public init(gate: String, status: String, shown: String?) {
        self.gate = gate
        self.status = status
        self.shown = shown
    }

    enum CodingKeys: String, CodingKey { case gate, status, shown }
}

/// `evaluate_phase_gates` for one phase. Its results are in the order of the
/// plan's own lists.
public struct PhaseGates: Codable, Hashable, Sendable {
    public var phaseId: String
    /// false: the server does not know this phase. Nothing else is then set.
    public var found: Bool
    public var evaluatedOn: String?
    public var all: [GateResult]
    public var any: [GateResult]
    /// advance, extend_repeat_or_drop_back or continue.
    public var proposal: String?

    public init(phaseId: String, found: Bool = true, evaluatedOn: String?, all: [GateResult], any: [GateResult], proposal: String?) {
        self.phaseId = phaseId
        self.found = found
        self.evaluatedOn = evaluatedOn
        self.all = all
        self.any = any
        self.proposal = proposal
    }

    enum CodingKeys: String, CodingKey {
        case found, all, any, proposal
        case phaseId = "phase_id", evaluatedOn = "evaluated_on"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        phaseId = try c.decode(String.self, forKey: .phaseId)
        found = try c.decode(Bool.self, forKey: .found)
        evaluatedOn = try c.decodeIfPresent(String.self, forKey: .evaluatedOn)
        all = try c.decodeIfPresent([GateResult].self, forKey: .all) ?? []
        any = try c.decodeIfPresent([GateResult].self, forKey: .any) ?? []
        proposal = try c.decodeIfPresent(String.self, forKey: .proposal)
    }
}
