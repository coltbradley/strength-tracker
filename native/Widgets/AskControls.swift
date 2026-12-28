// Two buttons for Control Center, the Lock Screen and the Action button. Each
// opens the app at its place and does nothing itself: a workout that is open is
// picked up, never started twice (GlanceStart).

import AppIntents
import SwiftUI
import WidgetKit

struct WorkoutControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "start-workout") {
            ControlWidgetButton(action: OpenPlaceIntent(.workout)) {
                Label("Workout", systemImage: "dumbbell.fill")
            }
        }
        .displayName("Workout")
        .description("Starts today’s workout, or goes back to the one that is open.")
    }
}

struct CheckInControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "check-in") {
            ControlWidgetButton(action: OpenPlaceIntent(.checkIn)) {
                Label("Check in", systemImage: "square.and.pencil")
            }
        }
        .displayName("Check in")
        .description("Opens the check in: how you feel today.")
    }
}
