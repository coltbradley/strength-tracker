// What can be asked for from outside the app: by Siri and the Shortcuts app, and by
// the controls (Widgets/AskControls.swift). In the app and in its extension, as
// a control needs; `perform` runs in the app, which it opens.

import AppIntents
import StrengthPresentation
import SwiftUI

/// What was asked for from outside the app, until a screen has taken it.
@MainActor @Observable
final class Asks {
    static let shared = Asks()
    /// Where a widget, the rest's Live Activity or an intent wants to go.
    var place: GlancePlace?
    /// The check-in is asked for by "How does it feel this morning?" (PushAlert), until it has been told so.
    var isMorningPain = false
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

enum AskedPlace: String, AppEnum {
    case workout, checkIn

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
    static let caseDisplayRepresentations: [AskedPlace: DisplayRepresentation] = [.workout: "Today’s workout", .checkIn: "Check in"]
}

/// A control's button. Apple's way for a control to open its app is an
/// `OpenIntent` with a target.
struct OpenPlaceIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open in Strength"
    /// The two intents above are the ones to find in Shortcuts.
    static let isDiscoverable: Bool = false

    @Parameter(title: "Place")
    var target: AskedPlace

    init() {}

    init(_ place: AskedPlace) { target = place }

    @MainActor
    func perform() async throws -> some IntentResult {
        switch target {
        case .workout: Asks.shared.start = Date()
        case .checkIn: Asks.shared.place = .checkIn
        }
        return .result()
    }
}
