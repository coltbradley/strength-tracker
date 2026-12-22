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
                sides.append(LoadSide(weekStart: Self.monday(i), modality: "strength", loadAu: lift))
                sides.append(LoadSide(weekStart: Self.monday(i), modality: "running", loadAu: run))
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
        var rows: [PrimaryLiftWeek] = []
        for (id, base, step) in [("Barbell_Squat", 134.0, 0.3), ("Romanian_Deadlift", 108.0, 0.9)] {
            for i in 0..<Self.trainedWeeks - 1 where !(13...15).contains(i) {
                let kg = base + step * Double(i) + Double((i * 5) % 3)
                rows.append(PrimaryLiftWeek(
                    exerciseId: id, weekStart: Self.monday(i), bestE1rmKg: kg, e1rmSets: 5, sessions: 2, repPrs: i % 9 == 8 ? 1 : 0,
                    medianE1rmKg: kg - 0.5, medianPoints: min(i + 1, 3), bandLowKg: (kg - 0.5) * 0.95, bandHighKg: (kg - 0.5) * 1.05,
                    compareWeekStart: i >= 6 ? Self.monday(i - 4) : nil, status: i < 6 ? "not_enough_data" : step > 0.5 ? "up" : "steady"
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
            ],
            weeks: rows.sorted { ($0.weekStart, $0.exerciseId) < ($1.weekStart, $1.exerciseId) },
            fixed: [
                point("Split_Squat", "unilateral", 48, "reps", "2026-10-20", 9), point("Split_Squat", "unilateral", 48, "reps", "2026-11-10", 10),
                point("Split_Squat", "unilateral", 48, "reps", "2026-12-01", 12),
            ],
            benchmarks: [
                point("Plank", "hold_time", 0, "seconds", "2026-10-22", 60), point("Plank", "hold_time", 0, "seconds", "2026-11-26", 75),
            ],
            names: [ExerciseName(id: "Plank", name: "Plank")]
        ))
    }

    public func legsTrend(_ window: TrendWindow) async -> Cached<LegsTrendData>? {
        let weeks = (0..<Self.trainedWeeks).filter { !(13...15).contains($0) }.map { i -> LegsWeek in
            let now = i == 25, unknown = i == 24
            let long = now ? 40.0 : 90 + Double((i * 11) % 60)
            return LegsWeek(
                weekStart: Self.monday(i), inProgress: now, runs: now ? 1 : 4, eventRuns: 0, runMovingMin: now ? 40 : long + 170,
                runKm: now ? 7.1 : 48 + Double(i % 5), runsWithoutDistance: 0, longRunMin: long, longRunMinCap: 150,
                ascentM: now ? nil : 900 + Double((i * 71) % 400), runsWithoutAscent: now ? 1 : 0,
                ascentUsualMin: i < 3 ? nil : 900, ascentUsualMax: i < 3 ? nil : 1_290, ascentUsualWeeks: min(i, 6),
                descentM: now ? nil : 880 + Double((i * 67) % 400), runsWithoutDescent: now || unknown ? 1 : 0,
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
        let efforts = runs.enumerated().flatMap { i, r in
            [(300, 4.1), (600, 3.8), (900, 3.6)].map { s, v in
                RunBestEffort(activityId: r.activityId, startedAt: r.startedAt, sport: r.sport, durationS: s, bestSpeedMps: v - (i % 3 == 0 ? 0 : 0.6))
            }
        }
        return wrap(RunIntensityData(window: Self.window(window), runs: runs, efforts: efforts, anchors: [
            RunAnchor(anchor: "critical_speed", method: "training_bests", confidence: "medium", value: 4.08, powerSource: nil, inUse: true,
                      measuredOn: "2026-11-21", stale: false, staleReason: nil),
            RunAnchor(anchor: "aet_hr", method: "hr_drift", confidence: "medium", value: 146, powerSource: nil, inUse: true,
                      measuredOn: "2026-09-05", stale: true, staleReason: "older_than_12_weeks"),
        ]))
    }

    public func feelSignals(_ window: TrendWindow) async -> Cached<FeelData>? {
        wrap(FeelData(window: Self.window(window), energy: [
            EnergySignal(item: "energy_morning", recentMean: 3.6, recentN: 5, baselineN: 31, lower: false),
            EnergySignal(item: "energy_evening", recentMean: 3, recentN: 1, baselineN: 4, lower: nil),
        ], signals: Self.signals))
    }
}
