// The app's four taps, one meaning each. The system's own, so the phone's
// Vibration and System Haptics settings decide whether they are felt.

import SwiftUI
import UIKit

@MainActor
enum Haptics {
    /// A set is written on this phone.
    static func setLogged() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    /// The countdown ran out, or a hold reached its target, while the app was open.
    static func timeIsUp() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    /// The workout is ended.
    static func finished() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

extension SensoryFeedback {
    /// Something passes from one place to the next: the playhead between two
    /// parts of the day, a lift in today's order.
    static var detent: SensoryFeedback { .selection }
}
