// The rest timer's Live Activity, shared by the app (which starts and ends it)
// and the widget extension (which draws it). The countdown is
// Text(timerInterval:), so it ticks with no updates from the app.

import ActivityKit
import Foundation

struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        /// The exercise whose set started this rest.
        var exerciseName: String
        /// What comes next, when known ("Bench press, set 3").
        var next: String?
    }

    /// The session this rest belongs to.
    var sessionId: String
}
