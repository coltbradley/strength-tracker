// Made-up lifting for the Strength page and a block's report in the demo,
// previews and tests, ending Tue 8 Dec 2026: short rests on one lift, a few
// weeks that lean to push, a deload that was measured. No real person's data.

import Foundation

extension FixtureReads: StrengthPageReads {
    private static func back(_ days: Int) -> String { PostgRESTAnalysisReads.day("2026-12-08", minus: days) }

    public func patternSets(_ window: TrendWindow) async -> Cached<PatternSetsData>? {
        var rows: [PatternWeek] = []
        for i in 0..<Self.trainedWeeks where !(13...15).contains(i) {
            let late = i >= 21, now = i == 25
            let sets = ["push": now ? 4 : (late ? 15 : 10) + i % 3, "pull": now ? 3 : (late ? 7 : 10) + i % 2, "squat": now ? 4 : 8 + i % 3, "hinge": now ? 3 : 6 + (i * 2) % 3,
                        "single_leg": now ? 0 : 3, "core": 2]
            rows += sets.filter { $0.value > 0 }.map { PatternWeek(weekStart: Self.monday(i), pattern: $0.key, workingSets: $0.value) }
        }
        return wrap(PatternSetsData(window: Self.window(window), weeks: rows.sorted { ($0.weekStart, $0.pattern) < ($1.weekStart, $1.pattern) }))
    }

    /// (lift, sets, reps, the last set's loss, kg, planned rest, rest taken, superset)
    private static let paced: [(id: String, sets: Int, reps: Int, lost: Int, kg: Double, plan: Int, rest: Int, group: Int?)] = [
        ("Barbell_Squat", 4, 6, 2, 122.5, 180, 128, nil), ("Barbell_Bench_Press", 4, 6, 1, 85, 150, 152, nil),
        ("Romanian_Deadlift", 3, 8, 0, 100, 120, 131, nil), ("Barbell_Deadlift", 3, 5, 0, 155, 180, 190, nil), ("Split_Squat", 3, 10, 1, 48, 90, 60, 1),
        ("Barbell_Row", 3, 8, 1, 70, 90, 96, nil),
    ]

    public func pacing(_ window: TrendWindow) async -> Cached<PacingData>? {
        var sets: [PacedSet] = [], lengths: [SessionLength] = []
        for (n, days) in stride(from: 88, through: 1, by: -3).enumerated() {
            let session = "pace-\(n)", day = Self.back(days)
            for (k, lift) in Self.paced.enumerated() where (n + k) % 2 == 0 {
                for i in 0..<lift.sets {
                    let isLast = i == lift.sets - 1
                    sets.append(PacedSet(
                        id: "\(session)-\(k)-\(i)", sessionId: session, exerciseId: lift.id, prescriptionId: "pace-rx-\(k)", loadKg: lift.kg,
                        reps: lift.reps - (isLast ? lift.lost : 0), performedAt: String(format: "%@T17:%02d:%02d+00:00", day, k * 9 + i * 3, 0),
                        rpe: n % 3 == 0 ? nil : 7 + (isLast ? 2 : Double(i) * 0.5), restSeconds: i == 0 ? 240 : lift.rest + (n * 13 + i * 17) % 41 - 20))
                }
            }
            lengths.append(SessionLength(id: session, localDate: day, minutes: 58 + Double((n * 7) % 19)))
        }
        return wrap(PacingData(
            window: Self.window(window), sets: sets,
            planned: Self.paced.enumerated().map { PlannedRest(id: "pace-rx-\($0.offset)", restSeconds: $0.element.plan, supersetGroup: $0.element.group) }, lengths: lengths,
            names: Self.exercises + [ExerciseName(id: "Romanian_Deadlift", name: "Romanian Deadlift"), ExerciseName(id: "Split_Squat", name: "Dumbbell Split Squat"),
                                     ExerciseName(id: "Barbell_Row", name: "Barbell Row")]))
    }

    public func strengthBlocks() async -> Cached<[BlockRun]>? {
        wrap([BlockRun(id: "br-3", phaseId: "ph-2", name: "Intensification", startedOn: "2026-11-30"),
              BlockRun(id: "br-2", phaseId: "ph-1", name: "Accumulation", startedOn: "2026-10-12", nextOn: "2026-11-30"),
              BlockRun(id: "br-1", phaseId: "ph-0", name: "Return to lifting", startedOn: "2026-09-07", nextOn: "2026-10-12")])
    }

    public func blockReport(_ block: BlockChoice) async -> Cached<BlockReportData>? {
        let runs: [String: (String, String, Bool)] = ["ph-2": ("2026-11-30", "2026-12-08", true), "ph-1": ("2026-10-12", "2026-11-29", false), "ph-0": ("2026-09-07", "2026-10-11", false)]
        let (from, to, isNow): (String, String, Bool) = switch block {
        case .run(let phase, _): runs[phase] ?? ("2026-10-12", "2026-11-29", false)
        case .days(let from, let to): (from, to, false)
        }
        let days = (0..<200).map { PostgRESTAnalysisReads.day(from, minus: -$0) }.prefix { $0 <= to }.count
        let lifts: [(id: String, name: String, sets: Int)] = [
            ("Barbell_Squat", "Barbell Squat", 4), ("Barbell_Deadlift", "Barbell Deadlift", 3), ("Romanian_Deadlift", "Romanian Deadlift", 3), ("Barbell_Bench_Press", "Barbell Bench Press", 4),
        ]
        let early = PostgRESTAnalysisReads.day(from, minus: 56)
        var bests: [BestE1rmPoint] = [], sets: [LiftedSets] = [], levels: [BlockEvidence.Lift] = []
        for lift in lifts {
            let all = Self.lifted.filter { $0.exerciseId == lift.id && $0.performedAt >= early && $0.performedAt.prefix(10) <= to }, during = all.filter { $0.performedAt >= from }
            let inside = during.map(\.bestE1rmKg)
            bests += all
            sets += during.map { LiftedSets(sessionId: $0.sessionId, exerciseId: lift.id, sets: lift.sets) }
            let few = min(3, inside.count / 2)
            func level(_ v: ArraySlice<Double>) -> BlockEvidence.Level { .init(medianKg: v.sorted()[v.count / 2], n: v.count) }
            levels.append(.init(exerciseId: lift.id, name: lift.name, exposures: inside.count, start: inside.isEmpty ? nil : level(inside.prefix(max(1, few))), end: few == 0 ? nil : level(inside.suffix(few))))
        }
        levels.append(.init(exerciseId: "Split_Squat", name: "Dumbbell Split Squat", exposures: 5, start: nil, end: nil, benchmarks: [
            .init(kind: "unilateral", loadKg: 48, measure: "reps", sessions: 5, baseline: .init(on: from, value: 9), latest: .init(on: to, value: 12))]))
        sets.append(LiftedSets(sessionId: "block-split", exerciseId: "Split_Squat", sets: 15))
        let weeks = stride(from: 0, to: days, by: 7).map { BlockEvidence.Week(weekStart: PostgRESTAnalysisReads.day(from, minus: -$0), planned: 4, sessions: $0 == 21 ? 1 : 4) }
        return wrap(BlockReportData(
            evidence: BlockEvidence(window: .init(from: from, to: to, days: days, inProgress: isNow),
                                    plan: .init(weeks: weeks, disruptions: from == "2026-10-12" ? [.init(id: "d-1", kind: "travel", startsOn: "2026-11-03", endsOn: "2026-11-07")] : []),
                                    strength: .init(lifts: levels, moreLifts: 3)),
            sets: sets, bests: bests,
            weighIns: stride(from: 0, to: days, by: 3).map { WeighIn(measuredAt: "\(PostgRESTAnalysisReads.day(from, minus: -$0))T07:00:00+00:00", weightKg: 78 + Double($0) * 0.025 + Double($0 % 2) * 0.3, origin: "manual") }))
    }

    /// The best of the 28 days before the deload of 9 November and of the 7 after it, as the server measures one.
    private static func deloaded(_ id: String) -> ChangeOutcome.Lift {
        func best(_ from: String, _ to: String) -> Double? {
            lifted.filter { $0.exerciseId == id && $0.performedAt >= from && $0.performedAt < to }.map(\.bestE1rmKg).max().map { ($0 * 10).rounded() / 10 }
        }
        let before = best("2026-10-12", "2026-11-09") ?? 0, after = best("2026-11-16", "2026-11-23") ?? 0
        return .init(exerciseId: id, beforeKg: before, afterKg: after, vsBand: after > before * 1.05 ? "above" : after < before * 0.95 ? "below" : "inside")
    }

    public func strengthChanges() async -> Cached<StrengthChangesData>? {
        let windows = ChangeOutcome.Windows(before: .init(days: 28), during: .init(days: 7), after: .init(days: 7))
        return wrap(StrengthChangesData(
            changes: [
                ConfirmedChange(id: "ch-3", kind: "volume_adjustment", modality: "strength", startsOn: "2026-11-30", endsOn: "2026-12-13", change: .init(volumePct: 10), checkBackOn: "2026-12-20"),
                ConfirmedChange(id: "ch-2", kind: "deload", modality: "strength", startsOn: "2026-11-09", endsOn: "2026-11-15", change: .init(volumePct: -40, intensity: "held"), checkBackOn: "2026-11-22"),
                ConfirmedChange(id: "ch-1", kind: "load_adjustment", modality: "strength", exerciseId: "Barbell_Bench_Press", startsOn: "2026-10-05", endsOn: "2026-10-18",
                                change: .init(loadPct: -5), checkBackOn: "2026-10-25"),
            ],
            outcomes: [
                ChangeOutcome(proposalId: "ch-2", evaluatedOn: "2026-11-22", outcome: .init(windows: windows, measures: .init(
                    liftingSessions: .init(before: 15, during: 3, after: 4),
                    e1rm: ["Barbell_Squat", "Barbell_Bench_Press"].map(Self.deloaded),
                    rpeAtLoad: [.init(exerciseId: "Barbell_Squat", loadKg: 122.5, before: .init(hardest: 9), since: .init(hardest: 8))]))),
                ChangeOutcome(proposalId: "ch-1", evaluatedOn: "2026-10-25", outcome: .init(windows: windows, measures: .init(
                    liftingSessions: .init(before: 14, during: 7, after: 4), repFloor: .init(during: .init(reached: 14, sets: 16), after: .init(reached: 11, sets: 12))))),
            ],
            names: Self.exercises))
    }
}
