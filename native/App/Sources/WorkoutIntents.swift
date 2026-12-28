// What Siri, Spotlight and the Shortcuts app can ask for. An intent opens a
// screen or reads the snapshot aloud. It writes nothing itself: a workout is
// started by Today, the way its own button does it (TodayView.startAsked).
// What the controls ask for too is in Shared/AskIntents.swift.

import AppIntents
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct NextWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "What’s my next workout?"
    static let description = IntentDescription("Says what is planned next, as the app last read it.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        var known = GlanceKeeper.file.read()
        known?.fuel = nil // A question, and this is an answer.
        let face = GlanceFace.build(known, on: Dates.localDate(Date(), .current))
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
