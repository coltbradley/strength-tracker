// Two made-up track sessions, for the demo and the tests: strides, two 800s and
// four 400s without a press of the lap button, and one like it nine days before.

import Foundation

extension FixtureReads {
    static let trackDays = [
        Activity(id: "a-track", sport: "track", startedAt: "2026-12-03T14:10:00+00:00", elapsedS: 2_914, movingS: 2_700,
                 distanceM: 8_300, avgHr: 151, maxHr: 178, perceivedRpe: 7, origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar"),
        Activity(id: "a-track-before", sport: "track", startedAt: "2026-11-24T14:05:00+00:00", elapsedS: 2_800, movingS: 2_600,
                 distanceM: 7_900, avgHr: 150, maxHr: 176, origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar"),
    ]

    static func trackDetail(_ a: Activity) -> ActivityDetail {
        let slower = a.id == "a-track" ? 1.0 : 0.965
        var speed: [Double] = [], heart: [Double] = [], beat = 105.0
        /// Metres at a speed; `fade` is how much of it is gone by the end.
        func run(_ metres: Double, _ pace: Double, fade: Double = 0, to: Double) {
            var done = 0.0
            while done < metres {
                let v = pace * (1 - fade * done / metres) + 0.06 * sin(Double(speed.count) / 7)
                speed.append(v)
                done += v
                beat += (to - beat) * 0.02
                heart.append(beat)
            }
        }
        run(2_000, 2.9, to: 138)
        for _ in 0..<3 {
            run(90, 5.6, to: 150)
            run(110, 1.9, to: 130)
        }
        run(200, 2.4, to: 130)
        for k in 0..<2 {
            run(800, (4.55 + 0.04 * Double(k)) * slower, fade: 0.05, to: 182)
            run(300, 2.0, to: 118)
        }
        for k in 0..<4 {
            run(400, (4.9 + 0.05 * Double(k)) * slower, fade: 0.08 - 0.02 * Double(k), to: 184)
            run(200, 1.8, to: 116)
        }
        run(1_400, 2.7, to: 130)
        let time = speed.indices.map(Double.init)
        return ActivityDetail(activity: a, streams: [
            ActivityStream(channel: "time", samples: time), ActivityStream(channel: "speed", samples: speed),
            ActivityStream(channel: "heart_rate", samples: heart),
        ])
    }
}
