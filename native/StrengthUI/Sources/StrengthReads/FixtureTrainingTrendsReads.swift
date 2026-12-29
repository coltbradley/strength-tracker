// Made-up trends for the Mac shell, previews and tests, ending Tue 8 Dec 2026.
// They hold the awkward cases on purpose: a gap, an unrated week, a run of
// unknown descent, a week still running. No real person's data.

import Foundation

extension FixtureReads: TrainingTrendsReads {
    static func window(_ asked: TrendWindow) -> TrendWindow {
        TrendWindow(weeks: asked.weeks, since: PostgRESTAnalysisReads.day("2026-12-07", minus: 7 * (asked.weeks - 1)), today: "2026-12-08")
    }

    public func trendsLead() async -> Cached<LeadSnapshot>? {
        wrap(LeadSnapshot(seasonLead: "strength", hasSeason: true, current: [
            PhaseLead(id: "ph-2", name: "Intensification", blockLead: nil), PhaseLead(id: "ph-4", name: "Base", blockLead: nil),
        ]))
    }

    /// Weeks before the current one; index 25 is this week. Weeks 13 to 15 are the gap.
    static let trainedWeeks = 26

    static func monday(_ i: Int) -> String { PostgRESTAnalysisReads.day("2026-12-07", minus: 7 * (trainedWeeks - 1 - i)) }

    public func loadTrend(_ window: TrendWindow) async -> Cached<LoadTrendData>? {
        var weeks: [LoadWeek] = [], sides: [LoadSide] = [], days: [LoadDay] = []
        var six = 0.0, seven = 0.0
        for i in 0..<Self.trainedWeeks {
            let gap = (13...15).contains(i), now = i == 25
            let lift = gap ? 0 : now ? 364.0 : 700 + Double((i * 37) % 160)
            let run = gap ? 0 : now ? 105.0 : 420 + Double((i * 53) % 190)
            // One unrated run every sixth week, with an estimate.
            let est = i % 6 == 4 && !gap ? 210.0 : nil
            let sessions = gap ? 0 : now ? 2 : 7
            let usual = i >= 3
            weeks.append(LoadWeek(
                weekStart: Self.monday(i), inProgress: now, sessions: sessions, ratedSessions: est == nil ? sessions : sessions - 1,
                estimatedSessions: est == nil ? 0 : 1, withheldSessions: 0, loadAu: gap ? nil : lift + run, loadAuEst: est,
                coverageMet: true, usualWeeks: min(i, 6), usualMinAu: usual ? (16...21).contains(i) ? 0 : 1_140 : nil,
                usualMedianAu: usual ? 1_280 : nil, usualMaxAu: usual ? 1_450 : nil
            ))
            if !gap {
                sides.append(LoadSide(weekStart: Self.monday(i), modality: "strength", loadAu: lift, loadAuEst: nil))
                sides.append(LoadSide(weekStart: Self.monday(i), modality: "running", loadAu: run, loadAuEst: est))
            }
            for d in 0..<(now ? 2 : 7) {
                let au = (lift + run + (est ?? 0)) / (now ? 2 : 7)
                six += (au - six) / 42
                seven += (au - seven) / 7
                let empty = gap && (i - 13) * 7 + d >= 6
                days.append(LoadDay(localDate: PostgRESTAnalysisReads.day(Self.monday(i), minus: -d), au42PerDay: six, au7PerDay: seven,
                                    sessions7d: empty ? 0 : 5, withheldSessions7d: 0, coverage42dMet: i > 3, coverage7dMet: true))
            }
        }
        return wrap(LoadTrendData(window: Self.window(window), weeks: weeks, sides: sides, days: days))
    }

    public func strengthPanel(_ window: TrendWindow) async -> Cached<StrengthPanelData>? {
        let charted = ["Barbell_Squat", "Romanian_Deadlift", "Barbell_Bench_Press"]
        var rows: [PrimaryLiftWeek] = []
        for id in charted {
            var weeks: [(i: Int, kg: Double, sessions: Int)] = []
            for i in 0..<Self.trainedWeeks {
                let from = Self.monday(i), to = Self.monday(i + 1), inside = Self.lifted.filter { $0.exerciseId == id && $0.performedAt >= from && $0.performedAt < to }
                if let best = inside.map(\.bestE1rmKg).max() { weeks.append((i, best, inside.count)) }
            }
            // As the server counts: the middle of three weeks' bests, beside the same four weeks before.
            func middle(_ i: Int) -> (kg: Double, n: Int)? {
                let bests = weeks.filter { $0.i > i - 3 && $0.i <= i }.map(\.kg).sorted()
                return bests.isEmpty ? nil : (bests.count == 2 ? (bests[0] + bests[1]) / 2 : bests[bests.count / 2], bests.count)
            }
            for w in weeks {
                guard let now = middle(w.i) else { continue }
                let then = weeks.contains { $0.i == w.i - 4 } ? middle(w.i - 4) : nil
                let status = then.map { $0.n < 3 || now.n < 3 ? "not_enough_data" : now.kg > $0.kg * 1.05 ? "up" : now.kg < $0.kg * 0.95 ? "down" : "steady" }
                rows.append(PrimaryLiftWeek(
                    exerciseId: id, weekStart: Self.monday(w.i), bestE1rmKg: w.kg, e1rmSets: 5 * w.sessions, sessions: w.sessions, repPrs: w.i % 9 == 8 ? 1 : 0,
                    medianE1rmKg: now.kg, medianPoints: now.n, bandLowKg: now.kg * 0.95, bandHighKg: now.kg * 1.05,
                    compareWeekStart: then == nil ? nil : Self.monday(w.i - 4), status: status ?? "not_enough_data"
                ))
            }
        }
        func point(_ id: String, _ kind: String, _ kg: Double, _ measure: String, _ day: String, _ value: Double) -> BenchmarkPoint {
            BenchmarkPoint(exerciseId: id, kind: kind, loadKg: kg, measure: measure, sessionId: "\(id)-\(day)", localDate: day, bestValue: value)
        }
        return wrap(StrengthPanelData(
            window: Self.window(window),
            lifts: [
                PrimaryLift(exerciseId: "Barbell_Squat", exerciseName: "Barbell Squat", slot: 1, pinned: true, chart: "e1rm", fixedKind: nil, fixedLoadKg: nil),
                PrimaryLift(exerciseId: "Romanian_Deadlift", exerciseName: "Romanian Deadlift", slot: 2, pinned: false, chart: "e1rm", fixedKind: nil, fixedLoadKg: nil),
                PrimaryLift(exerciseId: "Split_Squat", exerciseName: "Dumbbell Split Squat", slot: 3, pinned: false, chart: "fixed_load", fixedKind: "unilateral", fixedLoadKg: 48),
                PrimaryLift(exerciseId: "Barbell_Bench_Press", exerciseName: "Barbell Bench Press", slot: 4, pinned: false, chart: "e1rm", fixedKind: nil, fixedLoadKg: nil),
            ],
            weeks: rows.sorted { ($0.weekStart, $0.exerciseId) < ($1.weekStart, $1.exerciseId) },
            fixed: [
                point("Split_Squat", "unilateral", 48, "reps", "2026-10-20", 9), point("Split_Squat", "unilateral", 48, "reps", "2026-11-10", 10),
                point("Split_Squat", "unilateral", 48, "reps", "2026-12-01", 12),
            ],
            benchmarks: [
                point("Plank", "hold_time", 0, "seconds", "2026-10-22", 60), point("Plank", "hold_time", 0, "seconds", "2026-11-26", 75),
            ],
            names: [ExerciseName(id: "Plank", name: "Plank")],
            newest: charted.compactMap { id in Self.lifted.last { $0.exerciseId == id } }
        ))
    }

    public func legsTrend(_ window: TrendWindow) async -> Cached<LegsTrendData>? {
        let weeks = (0..<Self.trainedWeeks).filter { !(13...15).contains($0) }.map { i -> LegsWeek in
            let now = i == 25, unknown = i == 24
            let long = now ? 38.0 : 90 + Double((i * 11) % 60)
            return LegsWeek(
                weekStart: Self.monday(i), inProgress: now, runs: now ? 2 : 4, eventRuns: 0, runMovingMin: now ? 72 : long + 170,
                runKm: now ? 12.3 : 48 + Double(i % 5), runsWithoutDistance: 0, longRunMin: long, longRunMinCap: 150,
                ascentM: now ? 24 : 900 + Double((i * 71) % 400), runsWithoutAscent: now ? 1 : 0,
                ascentUsualMin: i < 3 ? nil : 900, ascentUsualMax: i < 3 ? nil : 1_290, ascentUsualWeeks: min(i, 6),
                descentM: now ? 22 : 880 + Double((i * 67) % 400), runsWithoutDescent: now || unknown ? 1 : 0,
                descentUsualMin: i < 3 ? nil : 880, descentUsualMax: i < 3 ? nil : 1_270, descentUsualWeeks: min(i, 6),
                quadricepsSets: now ? 0 : 8, glutesSets: now ? 0 : 7.5, hamstringsSets: now ? 0 : 5, calvesSets: now ? 0 : 3, adductorsSets: now ? 0 : 2.5,
                minDoseSets: 4
            )
        }
        return wrap(LegsTrendData(window: Self.window(window), weeks: weeks))
    }

    public func runIntensity(_ window: TrendWindow) async -> Cached<RunIntensityData>? {
        let runs = (0..<12).map { i in
            RunDomains(activityId: "r-\(i)", startedAt: "\(PostgRESTAnalysisReads.day("2026-12-07", minus: (11 - i) * 4))T07:00:00+00:00",
                       sport: i % 4 == 3 ? "trail_run" : "run", moderateS: 2_400 + 300 * (i % 4), heavyS: i % 3 == 0 ? 900 : 120,
                       severeS: i % 3 == 0 ? 360 : 0, notEvaluableS: i == 5 ? 900 : 0, lowerBasis: "aet_hr", upperBasis: "speed")
        }
        return wrap(RunIntensityData(window: Self.window(window), runs: runs, anchors: [
            RunAnchor(anchor: "critical_speed", method: "training_bests", confidence: "medium", value: 4.08, powerSource: nil, inUse: true,
                      measuredOn: "2026-11-21", stale: false, staleReason: nil),
            RunAnchor(anchor: "aet_hr", method: "hr_drift", confidence: "medium", value: 146, powerSource: nil, inUse: true,
                      measuredOn: "2026-09-05", stale: true, staleReason: "older_than_12_weeks"),
        ], inTodays: runs.enumerated().map { i, r in
            // Before the zones moved, in November, some of what counted as heavy would be moderate today.
            guard i < 4 else { return r }
            var r = r
            (r.moderateS, r.heavyS) = (r.moderateS + r.heavyS / 2, r.heavyS - r.heavyS / 2)
            return r
        }))
    }

    public func noticing(_ window: TrendWindow) async -> Cached<NoticingData>? {
        wrap(NoticingData(window: Self.window(window), flags: [
            FatigueFlag(exerciseId: "Barbell_Bench_Press", flag: "e1rm_down", latestPerformedAt: "2026-12-07T17:40:00+00:00"),
            FatigueFlag(exerciseId: "Barbell_Squat", flag: "rpe_up_at_load", latestPerformedAt: "2026-11-28T17:20:00+00:00"),
        ], records: [RepRecords(exerciseId: "Romanian_Deadlift", weekStart: "2026-12-07", repPrs: 1)], names: [
            ExerciseName(id: "Barbell_Bench_Press", name: "Barbell Bench Press"), ExerciseName(id: "Barbell_Squat", name: "Barbell Squat"),
            ExerciseName(id: "Romanian_Deadlift", name: "Romanian Deadlift"),
        ]))
    }

    public func muscleSets(_ window: TrendWindow) async -> Cached<MuscleData>? {
        let usual: [(String, Double)] = [
            ("quadriceps", 8), ("hamstrings", 5), ("glutes", 7.5), ("calves", 3), ("chest", 13), ("lats", 11), ("middle back", 9),
            ("shoulders", 12), ("triceps", 9), ("biceps", 7), ("abdominals", 4), ("lower back", 4.5), ("traps", 3), ("forearms", 5),
        ]
        let weeks = (18..<Self.trainedWeeks).flatMap { i in
            usual.enumerated().compactMap { m, row -> MuscleWeek? in
                let now = i == 25
                if (now && m > 11) || (row.0 == "calves" && i % 4 == 2) { return nil }
                let sets = now ? (row.1 / 3 * 2).rounded() / 2 : max(0.5, row.1 + Double((i * 5 + m * 3) % 5) - 2)
                return MuscleWeek(weekStart: Self.monday(i), muscle: row.0, sets: sets, belowMinimum: sets < 4)
            }
        }
        return wrap(MuscleData(window: Self.window(window), weeks: weeks))
    }

    public func lifting(_ window: TrendWindow) async -> Cached<LiftingData>? {
        wrap(LiftingData(window: Self.window(window), weeks: [
            LiftingWeek(weekStart: "2026-11-30", workingSets: 54, tonnageKg: 18_400), LiftingWeek(weekStart: "2026-12-07", workingSets: 14, tonnageKg: 4_120),
        ]))
    }

    public func body(_ window: TrendWindow) async -> Cached<BodyData>? {
        let mornings = (0..<16).map { i in
            EnergyCheckIn(localDate: PostgRESTAnalysisReads.day("2026-12-08", minus: 27 - i * 27 / 15), bucket: "morning", energy: Double(3 + (i * 3) % 4 / 2))
        }
        return wrap(BodyData(window: Self.window(window), energy: [
            EnergySignal(item: "energy_morning", recentMean: 3.6, recentN: 5, baselineN: 31, lower: false),
        ], checkIns: mornings, signals: Self.signals, nights: Self.nights, weighIns: Self.weighIns))
    }
}
