// Two made-up years, seen from the made-up 8 December 2026: a winter with ski
// days, a spring of lifting, a summer of hills and two weeks away. Some of it
// has gaps on purpose. No real person's data.

import Foundation

extension FixtureReads {
    public func trainingYear(_ year: Int, finished: Bool, again: Bool) async -> Cached<TrainingYearRecord>? {
        var record = Self.years.first { $0.year == year } ?? TrainingYearRecord(year: year)
        record.earliest = Self.years.first?.activities.first?.startedAt
        return wrap(record)
    }

    /// Those with no page of their own elsewhere in the sample.
    static let yearEfforts: [Activity] = years.flatMap(\.activities)

    static let years = [madeUpYear(2025), madeUpYear(2026)]
    static var madeUpBests: [YearLift] { years.flatMap(\.lifts) }

    private static func madeUpYear(_ year: Int) -> TrainingYearRecord {
        let new = year == 2026
        var record = TrainingYearRecord(year: year, exercises: exercises, mainLifts: ["Barbell_Squat", "Barbell_Bench_Press", "Barbell_Deadlift"])
        func start(_ day: String, _ hour: Int) -> String { "\(day)T\(hour < 10 ? "0" : "")\(hour):10:00+00:00" }
        // The sample's own days come after 22 November 2026.
        for n in 0..<(new ? 326 : 365) {
            let day = PostgRESTAnalysisReads.day("\(year)-01-01", minus: -n), month = Int(day.dropFirst(5).prefix(2)) ?? 1
            let weekday = (n + (new ? 3 : 2)) % 7 // 0 is Monday
            // Away for two weeks, and now and then a day that did not happen.
            if (195..<209).contains(n) || (n * 7 + year) % 11 == 0 { continue }
            let wave = Double((n * 13) % 7) - 3, isWinter = month <= 3
            if weekday == 0 || weekday == 2 || (weekday == 4 && (new || month > 5)) {
                let id = "y\(year)-s\(n)", weeks = Double(n / 7), up = new ? 9.0 : 0
                let ended: String? = n == 91 ? nil : "\(day)T18:\(10 + (n * 5) % 45):00+00:00"
                record.sessions.append(YearSession(id: id, label: weekday == 0 ? "Lower A" : weekday == 2 ? "Upper A" : "Lower B", startedAt: start(day, 17),
                                                   endedAt: ended, workingSets: 12 + n % 5, tonnageKg: 5_200 + weeks * 40 + wave * 210 + up * 60))
                for (lift, base, step) in [("Barbell_Squat", 90.0, 0.6), ("Barbell_Bench_Press", 64, 0.3), ("Barbell_Deadlift", 118, 0.7)]
                where lift == "Barbell_Bench_Press" ? weekday == 2 : weekday != 2 {
                    let top = ((base + step * weeks + up + wave) / 2.5).rounded() * 2.5, reps = 3 + n % 3
                    record.lifts.append(YearLift(sessionId: id, exerciseId: lift, e1rmKg: ((top * (1 + Double(reps) / 30)) * 10).rounded() / 10, topKg: top, topReps: reps))
                }
            }
            if weekday == 1 || weekday == 3 || weekday == 5, !(isWinter && weekday == 5) {
                let long = weekday == 5, metres = (long ? 14_000 + Double(month) * 900 : 7_200) + wave * 600 + (new ? 800 : 0)
                let bare = n % 97 == 5, indoor = weekday == 1 && isWinter
                record.activities.append(Activity(
                    id: "y\(year)-r\(n)", sport: indoor ? "treadmill_run" : long ? "trail_run" : "run", name: long ? "Long run in the hills" : nil, startedAt: start(day, 7),
                    elapsedS: metres / 2.6, movingS: metres / 2.7, distanceM: bare ? nil : metres, ascentM: indoor || bare ? nil : long ? 420 + Double(month) * 55 + wave * 40 : 45,
                    perceivedRpe: 4, origin: "garmin_api"))
            }
            if weekday >= 5, isWinter || n > 345 {
                let id = "y\(year)-k\(n)", down = 2_600 + wave * 330
                record.activities.append(Activity(
                    id: id, sport: "ski", name: weekday == 5 ? "Ski day" : nil, startedAt: start(day, 9), elapsedS: 17_000 + wave * 1_500, movingS: 14_000 + wave * 1_500,
                    origin: "garmin_api", ski: SkiTotals(activityId: id, descentM: n == 31 ? nil : down, descentSource: "watch", runs: 14, lifts: 13, climbs: 0, maxSpeedMps: 17)))
            }
            if weekday == 6, (6...9).contains(month) {
                record.activities.append(Activity(id: "y\(year)-h\(n)", sport: "hike", startedAt: start(day, 10), elapsedS: n % 3 == 0 ? nil : 11_000 + wave * 900,
                                                  distanceM: 9_500, ascentM: 650 + wave * 60, origin: "garmin_api"))
            }
        }
        if new {
            record.sessions += [("s-0", "2026-11-27", 45), ("s-1", "2026-12-01", 75), ("s-2", "2026-12-03", 69), ("ts-1", "2026-12-07", 52)].map { id, day, minutes in
                YearSession(id: id, label: id == "s-1" ? "Lower A" : id == "s-2" ? "Upper A" : nil, startedAt: "\(day)T17:00:00+00:00",
                            endedAt: "\(day)T1\(7 + minutes / 60):\(minutes % 60 < 10 ? "0" : "")\(minutes % 60):00+00:00", workingSets: 14, tonnageKg: 7_100)
            }
            record.activities += madeUp.sorted { $0.startedAt < $1.startedAt }
        }
        return record
    }
}
