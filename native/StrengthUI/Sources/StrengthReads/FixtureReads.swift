// A fixed, made-up training history for previews, tests and the Mac shell
// before sign-in exists there. Every answer is fresh (`stale == nil`) unless
// `stale` is set, so screens can be shown in each freshness state. No real
// person's data.

import Foundation

public struct FixtureReads: AnalysisReads, AccountReads {
    public var stale: StaleReason?
    public var fetchedAt: Date
    /// The day of the made-up ski day: the demo makes it today's.
    public var skiDay: String

    public init(stale: StaleReason? = nil, fetchedAt: Date = Date(timeIntervalSince1970: 1_796_000_000), skiDay: String = "2026-11-28") {
        self.stale = stale
        self.fetchedAt = fetchedAt
        self.skiDay = skiDay
    }

    func wrap<T: Sendable>(_ value: T) -> Cached<T> { Cached(value: value, fetchedAt: fetchedAt, stale: stale) }

    public func accountTimeZone() async -> Cached<String>? { wrap("UTC") }

    public func history(limit: Int?) async -> Cached<HistoryPage>? {
        wrap(HistoryPage(
            sessions: limit.map { Array(Self.sessions.prefix($0)) } ?? Self.sessions,
            setCounts: Self.sessions.map { SessionSetCount(sessionId: $0.id, totalSets: 18, workingSets: 12) },
            days: Self.days
        ))
    }

    /// The sample points have fixed dates, so every window shows them all.
    public func liftTrends(weeks: Int) async -> Cached<LiftTrendData>? {
        wrap(LiftTrendData(points: Self.points, exercises: Self.exercises))
    }

    public func season() async -> Cached<SeasonSnapshot>? {
        wrap(SeasonSnapshot(plan: Self.plan, phases: Self.phases, state: Self.state,
                            transitions: Self.transitions, exercises: Self.exercises))
    }

    public func phaseGates() async -> Cached<[PhaseGates]>? { wrap(Self.gates) }

    public func calendar(from: String, to: String) async -> Cached<PlanCalendar>? {
        let days = Self.days.filter { d in d.scheduledDate.map { $0 >= from && $0 <= to } ?? false }
        return wrap(PlanCalendar(days: days, doneDayIds: ["pw-1", "pw-2"].filter { id in days.contains { $0.id == id } }))
    }

    // MARK: Data

    public static let exercises = [
        ExerciseName(id: "Barbell_Squat", name: "Barbell Squat"),
        ExerciseName(id: "Barbell_Bench_Press", name: "Barbell Bench Press"),
        ExerciseName(id: "Barbell_Deadlift", name: "Barbell Deadlift"),
    ]

    /// Midday on 2026-12-08, the day the made-up data is seen from.
    public static let now = Date(timeIntervalSince1970: 1_796_731_200)

    public static let days = [
        PlannedDay(id: "pw-1", programId: "prog-1", dayIndex: 0, label: "Lower A", scheduledDate: "2026-12-01", skippedAt: nil, exerciseCount: 5),
        PlannedDay(id: "pw-2", programId: "prog-1", dayIndex: 1, label: "Upper A", scheduledDate: "2026-12-03", skippedAt: nil, exerciseCount: 6),
        PlannedDay(id: "pw-3", programId: "prog-1", dayIndex: 2, label: "Lower B", scheduledDate: "2026-12-05", skippedAt: nil, exerciseCount: 5),
        PlannedDay(id: "pw-4", programId: "prog-1", dayIndex: 3, label: "Upper B", scheduledDate: "2026-12-08", skippedAt: nil, exerciseCount: 6),
        PlannedDay(id: "pw-5", programId: "prog-1", dayIndex: 4, label: "Conditioning", scheduledDate: "2026-12-10", skippedAt: nil, exerciseCount: 0),
    ]

    public static let sessions = [
        HistorySession(id: "s-2", plannedWorkoutId: "pw-2", startedAt: "2026-12-03T17:02:00+00:00", endedAt: "2026-12-03T18:11:00+00:00", sessionRpe: 8),
        HistorySession(id: "s-1", plannedWorkoutId: "pw-1", startedAt: "2026-12-01T17:05:00+00:00", endedAt: "2026-12-01T18:20:00+00:00", sessionRpe: nil),
        HistorySession(id: "s-0", plannedWorkoutId: nil, startedAt: "2026-11-27T07:30:00+00:00", endedAt: "2026-11-27T08:15:00+00:00", sessionRpe: 7),
    ]

    public static let points: [BestE1rmPoint] = {
        var out: [BestE1rmPoint] = []
        let base: [(String, Double, Double)] = [
            ("Barbell_Squat", 132.85, 1.9), ("Barbell_Bench_Press", 100, 0.6), ("Barbell_Deadlift", 180, 1.5),
        ]
        let dates = [
            "2026-09-15", "2026-09-22", "2026-09-29", "2026-10-06", "2026-10-13", "2026-10-20",
            "2026-10-27", "2026-11-03", "2026-11-10", "2026-11-17", "2026-11-24", "2026-12-01",
        ]
        for (week, day) in dates.enumerated() {
            for (id, start, step) in base {
                out.append(BestE1rmPoint(
                    exerciseId: id, sessionId: "fx-\(week)", performedAt: "\(day)T17:00:00+00:00",
                    bestE1rmKg: start + step * Double(week)
                ))
            }
        }
        return out
    }()

    public static let plan = TrainingPlan(
        id: "plan-1", objective: "Squat 180 kg and run a sub-25 5 km by spring",
        startsOn: "2026-10-05", endsOn: "2027-03-28", confirmedAt: "2026-10-04T12:00:00+00:00", lead: "strength"
    )

    static let accumulationGates = ExitGates(all: [GateDefinition(gate: "sessions_done", count: 16, windowWeeks: 6)])

    public static let phases = [
        PlanPhase(id: "ph-1", position: 0, name: "Accumulation", kind: "accumulation", modality: "strength",
                  startsOn: "2026-10-05", endsOn: "2026-11-15", focus: "Volume on the squat pattern", sessionsPerWeek: 4, exitGates: accumulationGates),
        PlanPhase(id: "ph-2", position: 1, name: "Intensification", kind: "intensification", modality: "strength",
                  startsOn: "2026-11-16", endsOn: "2027-01-10", focus: "Heavier triples", sessionsPerWeek: 4,
                  exitGates: ExitGates(
                      all: [GateDefinition(gate: "working_sets_done"), GateDefinition(gate: "time_in_phase", minWeeks: 6, maxWeeks: 8)],
                      any: [GateDefinition(gate: "e1rm_gain", exerciseId: "Barbell_Squat", minGainPct: 5),
                            GateDefinition(gate: "rpe_drop_at_load", exerciseId: "Barbell_Squat", loadKg: 140, reps: 3)])),
        PlanPhase(id: "ph-3", position: 2, name: "Realization", kind: "realization", modality: "strength",
                  startsOn: "2027-01-11", endsOn: "2027-02-07", focus: nil, sessionsPerWeek: 3, exitGates: ExitGates()),
        PlanPhase(id: "ph-4", position: 3, name: "Base", kind: "base", modality: "running",
                  startsOn: "2026-10-05", endsOn: "2027-01-03", focus: "Easy aerobic volume", sessionsPerWeek: 3,
                  exitGates: ExitGates(all: [
                      GateDefinition(gate: "sessions_done", count: 12, windowWeeks: 4), GateDefinition(gate: "long_run_reached", distanceKm: 16),
                      GateDefinition(gate: "retest_not_regressed", test: "critical_speed"), GateDefinition(gate: "no_red_flags"),
                  ])),
        PlanPhase(id: "ph-5", position: 4, name: "Build", kind: "build", modality: "running",
                  startsOn: "2027-01-04", endsOn: "2027-03-28", focus: nil, sessionsPerWeek: 3,
                  exitGates: ExitGates(all: [GateDefinition(gate: "sessions_done", count: 20)])),
    ]

    public static let state = [
        PhaseState(track: "strength", phaseId: "ph-2", phaseName: "Intensification", phaseStartedOn: "2026-11-16", currentEndsOn: "2027-01-10", daysInPhase: 22),
        PhaseState(track: "running", phaseId: "ph-4", phaseName: "Base", phaseStartedOn: "2026-10-05", currentEndsOn: "2027-01-03", daysInPhase: 64),
    ]

    public static let gates = [
        PhaseGates(phaseId: "ph-2", evaluatedOn: "2026-12-08", all: [
            GateResult(gate: "working_sets_done", status: "not_met", shown: "61 of 96 working sets"),
            GateResult(gate: "time_in_phase", status: "not_met", shown: "22 of at least 42 days in phase"),
        ], any: [
            GateResult(gate: "e1rm_gain", status: "not_met", shown: "best-of-3 e1RM 151.25 to 155 kg (2.5%; needs 5%)"),
            GateResult(gate: "rpe_drop_at_load", status: "not_evaluable", shown: "RPE missing at this load and reps: not evaluable, never failed"),
        ], proposal: "continue"),
        PhaseGates(phaseId: "ph-4", evaluatedOn: "2026-12-08", all: [
            GateResult(gate: "sessions_done", status: "pass", shown: "12 of 12 sessions"),
            GateResult(gate: "long_run_reached", status: "pass", shown: "longest 16.2 km of 16, within the spike cap"),
            GateResult(gate: "retest_not_regressed", status: "not_evaluable", shown: "athlete confirms in app"),
            GateResult(gate: "no_red_flags", status: "pass", shown: "no open red flag (not reported counts as not blocking)"),
        ], any: [], proposal: "advance"),
    ]

    /// Newest first, as the server orders them.
    public static let transitions = [
        PhaseTransition(id: "tr-4", kind: "advance", fromPhaseId: "ph-4", toPhaseId: "ph-5", effectiveOn: "2026-12-14",
                        reason: "Twelve runs in four weeks and a 16 km long run without pain.", proposedBy: "coach",
                        createdAt: "2026-12-07T19:00:00+00:00", confirmedAt: nil, snapshot: TransitionSnapshot(gates: gates[1])),
        PhaseTransition(id: "tr-3", kind: "advance", fromPhaseId: "ph-1", toPhaseId: "ph-2", effectiveOn: "2026-11-16",
                        reason: "The volume block is done and the squat has stopped climbing at this load.", proposedBy: "coach",
                        createdAt: "2026-11-15T19:00:00+00:00", confirmedAt: "2026-11-15T20:12:00+00:00",
                        snapshot: TransitionSnapshot(gates: PhaseGates(phaseId: "ph-1", evaluatedOn: "2026-11-15", all: [
                            GateResult(gate: "sessions_done", status: "pass", shown: "17 of 16 sessions"),
                        ], any: [], proposal: "advance"))),
        PhaseTransition(id: "tr-2", kind: "start", fromPhaseId: nil, toPhaseId: "ph-4", effectiveOn: "2026-10-05",
                        reason: nil, proposedBy: "athlete", createdAt: "2026-10-05T07:01:00+00:00", confirmedAt: "2026-10-05T07:01:00+00:00"),
        PhaseTransition(id: "tr-1", kind: "start", fromPhaseId: nil, toPhaseId: "ph-1", effectiveOn: "2026-10-05",
                        reason: "First day of the season.", proposedBy: "athlete", createdAt: "2026-10-05T07:00:00+00:00", confirmedAt: "2026-10-05T07:00:00+00:00"),
    ]
}
