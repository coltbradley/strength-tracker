// Made-up days of lifting and running for the demo, previews and tests, ending
// Tue 8 Dec 2026. Easy runs after a leg day have a higher heart rate, so the
// page has something to say; most of the rest is alike, as it would be. No
// real person's data.

import Foundation

extension FixtureReads: BothSidesReads {
    public func bothSides(_ window: TrendWindow) async -> Cached<BothSidesData>? {
        wrap(Self.bothSides(TrendWindow(weeks: window.weeks, since: PostgRESTAnalysisReads.day("2026-12-07", minus: 7 * (window.weeks - 1)), today: "2026-12-08")))
    }

    public static func bothSides(_ window: TrendWindow) -> BothSidesData {
        var out = BothSidesData(window: window)
        out.muscles = [LiftMuscles(id: "Barbell_Squat", primary: ["quadriceps"]), LiftMuscles(id: "Romanian_Deadlift", primary: ["hamstrings"]),
                       LiftMuscles(id: "Barbell_Bench_Press", primary: ["chest"])]
        out.anchors = [RunAnchor(anchor: "aet_hr", method: "hr_drift", confidence: "medium", value: 146, powerSource: nil, inUse: true,
                                 measuredOn: "2026-09-05", stale: true, staleReason: nil)]
        // The same made-up days every time.
        var state: UInt64 = 88_172_645_463_325_252
        func chance() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state % 100_000) / 100_000
        }
        func about(_ middle: Double, _ spread: Double) -> Double { middle + spread * (chance() + chance() + chance() + chance() - 2) * 1.7 }
        func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> String { String(format: "%@T%02d:%02d:00+00:00", day, hour, minute) }

        let days = 7 * window.weeks + 28 - 5
        var squat = 128.0
        for back in stride(from: days - 1, through: 0, by: -1) {
            let day = PostgRESTAnalysisReads.day(window.today, minus: back)
            out.nights.append(WellnessNight(day: day, origin: "garmin_api", restingHr: about(52, 2).rounded(), hrvOvernightMs: about(61, 6).rounded(), sleepS: about(25_900, 2_600).rounded()))
            guard day >= window.since else { continue }
            let i = days - back, week = i / 7, turn = (i + (week % 3)) % 7
            // Legs twice a week and the bench once, on days that move a little from week to week.
            if turn == 1 || turn == 4 || turn == 6, chance() > 0.12 {
                let id = "both-\(i)", isLegs = turn != 6
                out.sessions.append(HistorySession(id: id, plannedWorkoutId: nil, startedAt: at(day, 11), endedAt: at(day, 12, 10), sessionRpe: nil))
                squat += 0.12
                for lift in isLegs ? ["Barbell_Squat", "Romanian_Deadlift"] : ["Barbell_Bench_Press"] {
                    out.sets.append(LiftedSets(sessionId: id, exerciseId: lift, sets: 4))
                    let base = lift == "Barbell_Squat" ? squat : lift == "Romanian_Deadlift" ? squat - 22 : squat - 34
                    out.bests.append(BestE1rmPoint(exerciseId: lift, sessionId: id, performedAt: at(day, 11, 30), bestE1rmKg: (about(base, 3) * 10).rounded() / 10))
                }
                if chance() > 0.5 { out.energy.append(EnergyAnswer(recordedAt: at(day, 8), bucket: "morning", energy: min(5, max(1, about(3.4, 0.8).rounded())))) }
            }
            let legs = out.sessions.filter { s in out.sets.contains { $0.sessionId == s.id && $0.exerciseId == "Barbell_Squat" } }.map { String($0.startedAt.prefix(10)) }
            let isAfter = legs.contains(day) || legs.contains(PostgRESTAnalysisReads.day(day, minus: 1))
            if turn == 3 {
                // The week's long one, or a hard one.
                let isLong = week % 2 == 0
                out.activities.append(Activity(id: "both-run-\(i)", sport: isLong ? "trail_run" : "run", startedAt: at(day, isLong ? 7 : 17), elapsedS: isLong ? 7_900 : 3_100,
                                               movingS: isLong ? 7_600 : 3_000, distanceM: isLong ? 18_500 : 9_200, ascentM: isLong ? 620 : 40, descentM: isLong ? 610 : 40,
                                               avgHr: about(isLong ? 145 : 160, 3).rounded(), perceivedRpe: isLong ? 6 : 8, origin: "garmin_api"))
            } else if [0, 2, 4, 5].contains(turn), chance() > 0.25 {
                let heart = about(isAfter ? 143 : 137.5, 3), seconds = about(2_700, 400), speed = about(2.95, 0.05) * (heart - 52) / 88 * (isAfter ? 0.96 : 1)
                // One in twelve without a heart rate, one in four not rated.
                out.activities.append(Activity(id: "both-run-\(i)", sport: "run", startedAt: at(day, 17), elapsedS: seconds + 60, movingS: seconds.rounded(),
                                               distanceM: (speed * seconds).rounded(), ascentM: about(35, 12).rounded(), descentM: 35,
                                               avgHr: chance() < 0.08 ? nil : heart.rounded(), perceivedRpe: chance() < 0.25 ? nil : Int(about(isAfter ? 3.7 : 3.3, 0.7).rounded()),
                                               origin: "garmin_api"))
            }
        }
        return out
    }
}
