// A change to training that the coach proposed and that waits for a yes or a no
// (`v_adaptation_proposals`, ST-100). A yes is only recorded: the plan changes
// when somebody edits it, with the athlete's word.

import Foundation

public protocol AdaptationReads: Sendable {
    /// What waits for an answer and is not over, the first to start first.
    func adaptations() async -> Cached<[Adaptation]>?
    /// The athlete's answer, given online while looking at it, never kept to send later.
    func decideAdaptation(id: String, accept: Bool) async throws
}

public struct Adaptation: Codable, Sendable, Equatable, Identifiable {
    /// deload, load_adjustment, volume_adjustment, detraining_replan, illness_swap or stress_swap.
    public var kind: String
    /// strength, running or both.
    public var modality: String
    public var id: String
    public var exerciseId: String?
    public var startsOn: String
    public var endsOn: String
    public var change: Change
    /// The coach's words: another writer's text, shown plain.
    public var explanation: String
    /// What it rested on when it was written, never a current figure.
    public var evidence: Evidence?
    public var guardrail: Guardrail?

    public struct Change: Codable, Sendable, Equatable {
        public var volumePct: Double?
        public var loadPct: Double?
        public var dropBackWeeks: Double?
        public var firstSessionPct: Double?
        public var easyDays: Double?
        /// held, reduced or increased.
        public var intensity: String?
        public var repeatLastWeek: Bool?
        public var restartPhase: Bool?
        public var swap: String?
        public var note: String?

        public init(volumePct: Double? = nil, loadPct: Double? = nil, dropBackWeeks: Double? = nil, firstSessionPct: Double? = nil,
                    easyDays: Double? = nil, intensity: String? = nil, repeatLastWeek: Bool? = nil, restartPhase: Bool? = nil,
                    swap: String? = nil, note: String? = nil) {
            self.volumePct = volumePct
            self.loadPct = loadPct
            self.dropBackWeeks = dropBackWeeks
            self.firstSessionPct = firstSessionPct
            self.easyDays = easyDays
            self.intensity = intensity
            self.repeatLastWeek = repeatLastWeek
            self.restartPhase = restartPhase
            self.swap = swap
            self.note = note
        }

        enum CodingKeys: String, CodingKey {
            case intensity, swap, note
            case volumePct = "volume_pct", loadPct = "load_pct", dropBackWeeks = "drop_back_weeks", firstSessionPct = "first_session_pct"
            case easyDays = "easy_days", repeatLastWeek = "repeat_last_week", restartPhase = "restart_phase"
        }
    }

    public struct Evidence: Codable, Sendable, Equatable {
        public var asOf: String
        public var count: Int

        public init(asOf: String, count: Int) {
            self.asOf = asOf
            self.count = count
        }

        private struct Item: Codable {}
        enum CodingKeys: String, CodingKey { case items, asOf = "as_of" }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            asOf = try c.decode(String.self, forKey: .asOf)
            count = try c.decode([Item].self, forKey: .items).count
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(asOf, forKey: .asOf)
            try c.encode(Array(repeating: Item(), count: count), forKey: .items)
        }
    }

    public struct Guardrail: Codable, Sendable, Equatable {
        /// not_evaluated, passed or warned. A refused one is never written.
        public var status: String
        public init(status: String) { self.status = status }
    }

    public init(id: String, kind: String, modality: String, exerciseId: String? = nil, startsOn: String, endsOn: String,
                change: Change, explanation: String, evidence: Evidence? = nil, guardrail: Guardrail? = nil) {
        self.id = id
        self.kind = kind
        self.modality = modality
        self.exerciseId = exerciseId
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.change = change
        self.explanation = explanation
        self.evidence = evidence
        self.guardrail = guardrail
    }

    enum CodingKeys: String, CodingKey {
        case kind, modality, change, explanation, evidence, guardrail
        case id = "proposal_id", exerciseId = "exercise_id", startsOn = "starts_on", endsOn = "ends_on"
    }
}
