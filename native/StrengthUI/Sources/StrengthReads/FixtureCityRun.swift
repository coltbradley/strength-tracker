// A made-up run through San Francisco, corner to corner along public streets,
// for trying the maps in a city by hand. Only in debug builds started with
// `-demo-city`, which also lets the app fetch the map around it (`MapAreas`).
// No real person's data.

#if DEBUG
import Foundation

extension FixtureReads {
    static var hasCity: Bool { ProcessInfo.processInfo.arguments.contains("-demo-city") }

    static let cityRun = Activity(id: "a-city", sport: "run", name: "City loop", startedAt: "2026-12-06T08:20:00+00:00", elapsedS: 5_000, movingS: 4_900,
                                  distanceM: 16_400, ascentM: 140, descentM: 140, avgHr: 139, maxHr: 158)

    /// Its last stretch goes over its first again, out and back.
    static let cityLine = "{|teFr_`jV{TvV{YzYsSfYwGb[nFvj@~Cnd@sIja@vL~W~Crg@~\\gEcGwcAgJwwAnUkCsDwj@v`@{EnZsD~\\jWjk@zw@on@_{@oi@ct@sN_]{TvV{YzYzY{YzTwV"
    static let cityKm: [[Double]] = [
        [1, 37.80244, -122.40094], [2, 37.80778, -122.40978], [3, 37.80635, -122.4209], [4, 37.80642, -122.43133], [5, 37.80254, -122.43905], [6, 37.80083, -122.4306], [7, 37.80223, -122.41936], [8, 37.79948, -122.41197], [9, 37.79646, -122.40482], [10, 37.78801, -122.40562], [11, 37.78131, -122.41313], [12, 37.78223, -122.41201], [13, 37.78861, -122.40399], [14, 37.79455, -122.39552], [15, 37.80109, -122.39959], [16, 37.79847, -122.39693],
    ]

    static var cityDetail: ActivityDetail {
        ActivityDetail(activity: cityRun, streams: streams(5_000, hilly: false, metres: 16_400),
                       route: ActivityRoute(segments: [cityLine], kmMarkers: cityKm, trimRadiusM: 200))
    }
}
#endif
