// A made-up Tuesday for the Mac shell, previews and tests: a strength-led
// week with a double day, a session nobody planned and a run with no heart
// rate. No real person's data.

import Foundation

extension FixtureReads: TrainingWeekReads {
    public func picture() async -> Cached<TrainingPicture>? { wrap(Self.picture) }

    public func today() async -> Cached<TrainingWeek>? { wrap(Self.trainingWeek) }

    public func week(offset: Int) async -> Cached<TrainingWeek>? {
        guard offset == 0 else {
            let monday = PostgRESTAnalysisReads.day("2026-12-07", plus: 7 * offset) ?? "2026-12-07"
            return wrap(TrainingWeek(picture: Self.picture, seasonConfirmed: true, weekStart: monday, totals: WeekTotals()))
        }
        var w = Self.trainingWeek
        w.lifts = []
        w.exercises = []
        w.totals = WeekTotals(
            load: WeekLoad(weekStart: "2026-12-07", loadAu: 469, sessions: 3, ratedSessions: 2, coverageMet: false, usualWeeks: 6),
            legs: WeekLegs(runs: 2, runMovingMin: 72, runKm: 12.3, ascentM: 24, descentM: 22, runsWithoutDescent: 1, quadricepsSets: 6, glutesSets: 4.5),
            plan: WeekPlan(plannedDays: 4, plannedDaysDone: 1, sessions: 1, workingSets: 14, tonnageKg: 4_120)
        )
        return wrap(w)
    }

    public static let picture = TrainingPicture(
        asOf: "2026-12-08", tz: "UTC", verdict: Verdict(row: 9, sentence: "On plan. Nothing flagged."),
        season: PictureSeason(planId: "plan-1", lead: "strength", phases: [
            PicturePhase(phase: "Intensification", track: "strength", week: 4, ofWeeks: 8),
            PicturePhase(phase: "Base", track: "running", week: 10, ofWeeks: 13),
        ], goal: PictureGoal(name: "Spring 5 km", eventOn: "2027-03-28", daysToGo: 110)),
        lines: PictureLines(
            load: LoadLine(weekStart: "2026-12-07", loadAu: 469, sessions: 3, ratedSessions: 2, usualMissing: "vs usual: not enough rated sessions"),
            legs: LegsLine(runs: 2, descentM: 22, runsWithoutDescent: 1, baselineRuns: 9, baselineMaxMin: 48, nextAllowedMin: 58, attribution: ["Garmin"]),
            strength: StrengthLine(lift: "Barbell Squat", medianE1rmKg: 153.75, medianPoints: 3, status: "steady"),
            feel: FeelLine(bucket: "morning", energy: EnergyMean(mean: 3.6, n: 5))
        ),
        unknown: ["planned_runs", "deliveries"], runningHold: .clear
    )

    static let trainingWeek = TrainingWeek(
        picture: picture, seasonConfirmed: true, weekStart: "2026-12-07",
        days: [
            PlannedDay(id: "tw-1", programId: "prog-1", dayIndex: 0, label: "Upper A", scheduledDate: "2026-12-07", skippedAt: nil, exerciseCount: 6),
            PlannedDay(id: "tw-2", programId: "prog-1", dayIndex: 1, label: "Lower A", scheduledDate: "2026-12-08", skippedAt: nil, exerciseCount: 5),
            PlannedDay(id: "tw-3", programId: "prog-1", dayIndex: 2, label: "Upper B", scheduledDate: "2026-12-10", skippedAt: nil, exerciseCount: 6),
            PlannedDay(id: "tw-4", programId: "prog-1", dayIndex: 3, label: "Lower B", scheduledDate: "2026-12-12", skippedAt: nil, exerciseCount: 5),
        ],
        sessions: [HistorySession(id: "ts-1", plannedWorkoutId: "tw-1", startedAt: "2026-12-07T17:00:00+00:00", endedAt: "2026-12-07T17:52:00+00:00", sessionRpe: 7)],
        setCounts: [SessionSetCount(sessionId: "ts-1", totalSets: 18, workingSets: 14)],
        activities: [
            Activity(id: "tr-1", sport: "run", startedAt: "2026-12-07T06:40:00+00:00", elapsedS: 2_140, movingS: 2_100, distanceM: 5_800,
                     ascentM: 24, descentM: 22, avgHr: 138, maxHr: 151, perceivedRpe: 3, origin: "garmin_api"),
            Activity(id: "tr-2", sport: "run", startedAt: "2026-12-08T06:52:00+00:00", elapsedS: 2_240, movingS: 2_220, distanceM: 6_500,
                     source: "fit_upload", origin: "athlete_file"),
        ],
        loads: [
            SessionLoad(sourceId: "ts-1", durationMin: 52, loadAu: 364), SessionLoad(sourceId: "tr-1", durationMin: 35, loadAu: 105),
            SessionLoad(sourceId: "tr-2", durationMin: 37, loadAu: nil),
        ],
        lifts: [
            PlannedLift(plannedWorkoutId: "tw-2", exerciseId: "Barbell_Squat", position: 0),
            PlannedLift(plannedWorkoutId: "tw-2", exerciseId: "Barbell_Squat", position: 1),
            PlannedLift(plannedWorkoutId: "tw-2", exerciseId: "Barbell_Deadlift", position: 2),
        ],
        exercises: exercises, counts: WeekCounts(lifts: 1, runs: 2, minLifts: 3, minRuns: 2)
    )
}
