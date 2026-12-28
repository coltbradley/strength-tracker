// The rows of the local views, with the server's column names, without
// `user_id` (it is always the store's owner). nil is "not known" or "not said",
// as null is on the server: never zero, never false.

/// JSON the app shows or passes on without a type for it (a proposal's
/// `change`, a snapshot).
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

/// `v_session_set_counts`. Working sets are the ones with reps; a timed hold
/// counts in the total only.
public struct SessionSetCounts: Codable, Equatable, Sendable {
    public var session_id: String
    public var total_sets: Int
    public var working_sets: Int
}

/// `v_bodyweight`: the scale and the weight typed into a session, one read.
public struct BodyweightReading: Codable, Equatable, Sendable {
    public var measured_at: String?
    public var weight_kg: Double?
    /// `log` or `session`; `source_id` is that row's id.
    public var source: String
    public var source_id: String
    public var origin: String?
    public var source_device: String?
}

/// `v_plan_workouts`.
public struct PlanWorkout: Codable, Equatable, Sendable {
    public var id: String
    public var program_id: String?
    public var day_index: Int?
    public var label: String?
    /// The coach's; `plan_note` is the lifter's own.
    public var notes: String?
    public var scheduled_date: String?
    public var plan_note: String?
    public var skipped_at: String?
    /// 0 is a draft, never a missed day.
    public var exercise_count: Int
}

/// `v_resolved_prescriptions`. Loads are total system kilograms.
public struct ResolvedPrescription: Codable, Equatable, Sendable {
    public var id: String
    public var planned_workout_id: String?
    public var exercise_id: String?
    public var exercise_name: String?
    public var position: Int?
    public var sets: Int?
    public var reps_min: Int?
    public var reps_max: Int?
    public var rest_seconds: Int?
    public var notes: String?
    public var load_kg: Double?
    public var load_pct_tm: Double?
    /// The training max in force on the account's day.
    public var tm_kg: Double?
    /// nil when it is a percentage of a max nobody set, or no load was given.
    public var resolved_load_kg: Double?
    public var plate_load_kg: Double?
    public var superset_group: Int?
    public var load_entry: String?
    public var set_type: String?
    public var section: String?
    public var tracking: String?
    public var entered_load: Double?
    public var entered_unit: String?
    public var role: String?
    public var target_rpe: Double?
}

/// `v_live_activities`. A nil ascent or descent is unknown, never flat.
public struct LiveActivity: Codable, Equatable, Sendable {
    public var id: String
    public var source: String?
    public var external_id: String?
    public var sport: String?
    public var started_at: String?
    public var elapsed_s: Int?
    public var moving_s: Int?
    public var distance_m: Double?
    public var ascent_m: Double?
    public var descent_m: Double?
    public var avg_hr: Int?
    public var max_hr: Int?
    public var avg_power_w: Double?
    public var avg_cadence: Double?
    public var perceived_rpe: Int?
    public var rpe_recorded_at: String?
    public var name: String?
    public var planned_workout_id: String?
    public var discarded_at: String?
    public var duplicate_of: String?
    public var created_at: String?
    public var sport_raw: String?
    public var origin: String?
    public var source_device: String?
    public var power_source: String?
    public var fit_file_id: String?
    public var fidelity: Int?
    public var raw_file_path: String?
    public var raw_sha256: String?
    public var details_written_at: String?
    public var measurement_conflicts: JSONValue?
    /// What the watch or file called it. `name` differs once the owner renamed it.
    public var source_name: String?
}

/// `v_activity_annotations`: what the athlete confirmed about a run.
/// `activity_id` is the run that counts, not always the copy it was said on. A
/// nil amount or symptom was not reported, which is not zero.
public struct ActivityAnnotation: Codable, Equatable, Sendable {
    public var annotation_id: String
    public var activity_id: String
    public var started_at: String?
    public var sport: String?
    public var carbs_g: Int?
    public var sodium_mg: Int?
    public var fluid_ml: Int?
    public var carbs_g_per_h: Double?
    public var sodium_mg_per_h: Int?
    public var fluid_ml_per_h: Int?
    public var gear_id: String?
    public var gear_name: String?
    public var hr_source: String?
    public var note: String?
    public var proposed_by: String?
    public var confirmed_at: String?
    public var gi_symptoms: Int?
}

/// `v_activity_annotation_proposals`: the coach's, waiting for the athlete.
/// `canonical_activity_id` is the run it would count for.
public struct ActivityAnnotationProposal: Codable, Equatable, Sendable {
    public var annotation_id: String
    public var activity_id: String?
    public var canonical_activity_id: String?
    public var carbs_g: Int?
    public var sodium_mg: Int?
    public var fluid_ml: Int?
    public var gear_id: String?
    public var hr_source: String?
    public var note: String?
    public var proposed_by: String?
    public var proposed_at: String?
    public var gi_symptoms: Int?
}

/// `v_race_debriefs`: a race that was run, and what the athlete confirmed about
/// it. `activity_id` is the run that counts; nil when none is linked.
public struct RaceDebrief: Codable, Equatable, Sendable {
    public var debrief_id: String
    public var event_id: String?
    public var event_name: String?
    public var event_on: String?
    public var priority: String?
    public var distance_km: Double?
    public var ascent_m: Double?
    public var descent_m: Double?
    public var terrain: String?
    public var activity_id: String?
    public var outcome: String?
    public var finish_s: Int?
    public var place_overall: Int?
    public var place_category: Int?
    public var category: String?
    public var stopped_at_km: Double?
    public var splits: JSONValue?
    public var conditions: String?
    public var temperature_c: Double?
    public var carbs_g: Int?
    public var sodium_mg: Int?
    public var fluid_ml: Int?
    public var carbs_g_per_h: Double?
    public var sodium_mg_per_h: Int?
    public var fluid_ml_per_h: Int?
    public var fuelling_notes: String?
    public var problems: String?
    public var lessons: String?
    public var proposed_by: String?
    public var confirmed_at: String?
}

/// `v_race_debrief_proposals`: the coach's, waiting for the athlete.
public struct RaceDebriefProposal: Codable, Equatable, Sendable {
    public var debrief_id: String
    public var event_id: String?
    public var event_on: String?
    public var outcome: String?
    public var finish_s: Int?
    public var place_overall: Int?
    public var place_category: Int?
    public var category: String?
    public var stopped_at_km: Double?
    public var splits: JSONValue?
    public var conditions: String?
    public var temperature_c: Double?
    public var carbs_g: Int?
    public var sodium_mg: Int?
    public var fluid_ml: Int?
    public var fuelling_notes: String?
    public var problems: String?
    public var lessons: String?
    public var proposed_by: String?
    public var proposed_at: String?
}

/// `v_phase_state`: the phase in effect on one side, `strength` or `running`.
public struct PhaseInEffect: Codable, Equatable, Sendable {
    public var plan_id: String
    public var track: String
    public var phase_id: String
    public var phase_name: String?
    public var phase_kind: String?
    public var modality: String?
    public var transition_id: String
    public var transition_kind: String?
    public var transition_on: String?
    public var phase_started_on: String?
    public var planned_starts_on: String?
    public var planned_ends_on: String?
    public var current_ends_on: String?
    public var days_in_phase: Int?
}

/// `v_phase_transition_proposals`.
public struct PhaseTransitionProposal: Codable, Equatable, Sendable {
    public var transition_id: String
    public var plan_id: String?
    public var from_phase_id: String?
    public var to_phase_id: String?
    public var kind: String?
    public var effective_on: String?
    public var revised_ends_on: String?
    public var reason: String?
    public var snapshot: JSONValue?
    public var proposed_by: String?
    public var proposed_at: String?
}

/// `v_disruptions`: confirmed ones only.
public struct Disruption: Codable, Equatable, Sendable {
    public var disruption_id: String
    public var kind: String?
    public var starts_on: String?
    public var ends_on: String?
    public var ongoing: Bool
    /// Both ends counted; an ongoing one counts to the account's day.
    public var days: Int?
    public var fever_days: Int?
    public var episode_id: String?
    public var note: String?
    public var proposed_by: String?
    public var confirmed_at: String?
}

/// `v_disruption_proposals`.
public struct DisruptionProposal: Codable, Equatable, Sendable {
    public var disruption_id: String
    public var kind: String?
    public var starts_on: String?
    public var ends_on: String?
    public var fever_days: Int?
    public var episode_id: String?
    public var note: String?
    public var proposed_by: String?
    public var proposed_at: String?
}

/// `v_injury_proposals`.
public struct InjuryProposal: Codable, Equatable, Sendable {
    public var episode_id: String
    public var body_region: String?
    public var side: String?
    public var opened_on: String?
    public var closed_on: String?
    public var status: String
    public var note: String?
    public var proposed_by: String?
    public var proposed_at: String?
}

/// `v_adaptation_proposals`. A stale one can only be dismissed: its last day
/// has passed.
public struct AdaptationProposal: Codable, Equatable, Sendable {
    public var proposal_id: String
    public var kind: String?
    public var modality: String?
    public var exercise_id: String?
    public var phase_id: String?
    public var disruption_id: String?
    public var starts_on: String?
    public var ends_on: String?
    public var change: JSONValue?
    public var explanation: String?
    public var evidence: JSONValue?
    public var guardrail: JSONValue?
    public var proposed_by: String?
    public var proposed_at: String?
    public var stale: Bool
}

/// `v_active_adaptations`: confirmed, not over, starting within two weeks.
public struct ActiveAdaptation: Codable, Equatable, Sendable {
    public var adaptation_id: String
    public var kind: String?
    public var modality: String?
    public var exercise_id: String?
    public var phase_id: String?
    public var disruption_id: String?
    public var starts_on: String?
    public var ends_on: String?
    public var change: JSONValue?
    public var explanation: String?
    public var proposed_by: String?
    public var confirmed_at: String?
    public var in_effect: Bool
}

/// `v_active_guardrail_overrides`: not revoked.
public struct GuardrailOverride: Codable, Equatable, Sendable {
    public var override_id: String
    public var rule_key: String?
    public var phase_id: String?
    public var value: JSONValue?
    public var reason: String?
    public var created_at: String?
    public var basis: String?
}

/// `v_cycle_screen`: nil when the athlete does not track.
public struct CycleScreen: Codable, Equatable, Sendable {
    public var status: String
    public var typical_length_days: Int?
    public var last_period_start: String?
    public var days_since_period: Int?
    public var refer_for_amenorrhoea: Bool
}
