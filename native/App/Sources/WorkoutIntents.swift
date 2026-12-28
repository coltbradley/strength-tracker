// What Siri, Spotlight and the Shortcuts app can ask for. An intent opens a
// screen or reads the snapshot aloud. It writes nothing itself: a workout is
// started by Today, the way its own button does it (TodayView.startAsked).

import AppIntents
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// What was asked for from outside the app, until a screen has taken it.
@MainActor @Observable
final class Asks {
    static let shared = Asks()
    /// Where a widget, the rest's Live Activity or an intent wants to go.
    var place: GlancePlace?
    /// When "Start today's workout" was asked.
    var start: Date?
}

struct StartWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start today’s workout"
    static let description = IntentDescription("Opens today’s workout. One that is already open is picked up, not started again.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Asks.shared.start = Date()
        return .result()
    }
}

struct CheckInIntent: AppIntent {
    static let title: LocalizedStringResource = "Check in"
    static let description = IntentDescription("Opens the check in: how you feel today.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Asks.shared.place = .checkIn
        return .result()
    }
}

struct NextWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "What’s my next workout?"
    static let description = IntentDescription("Says what is planned next, as the app last read it.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let face = GlanceFace.build(GlanceKeeper.file.read(), on: Dates.localDate(Date(), .current))
        return .result(dialog: "\(face.spoken)", view: NextWorkoutAnswer(face: face))
    }
}

struct WorkoutShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartWorkoutIntent(),
                    phrases: ["Start today’s workout in \(.applicationName)", "Start my workout in \(.applicationName)", "Start \(.applicationName)"],
                    shortTitle: "Start workout", systemImageName: "dumbbell.fill")
        AppShortcut(intent: NextWorkoutIntent(),
                    phrases: ["What’s my next workout in \(.applicationName)", "What’s next in \(.applicationName)"],
                    shortTitle: "Next workout", systemImageName: "calendar")
        AppShortcut(intent: CheckInIntent(),
                    phrases: ["Check in with \(.applicationName)", "Check in to \(.applicationName)"],
                    shortTitle: "Check in", systemImageName: "square.and.pencil")
    }
}

struct NextWorkoutAnswer: View {
    let face: GlanceFace

    var body: some View {
        GlanceWords(face: face, most: 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Tokens.s8)
    }
}

/// The check in, asked for from outside: over the tabs, or over the workout.
struct AskedCheckIn: ViewModifier {
    var isOnTop = true

    func body(content: Content) -> some View {
        let show = isOnTop && Asks.shared.place == .checkIn
        content.sheet(isPresented: Binding(get: { show }, set: { if !$0 { Asks.shared.place = nil } })) { CheckInSheet(isAsked: true) }
    }
}
