// The app's four taps, one meaning each. The system's own, so the phone's
// Vibration and System Haptics settings decide whether they are felt.

import SwiftUI
import UIKit

@MainActor
enum Haptics {
    /// A set is written on this phone.
    static func setLogged() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    /// The countdown ran out while the app was open.
    static func restOver() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    /// The workout is ended.
    static func finished() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

extension SensoryFeedback {
    /// The playhead passes from one part of the day into the next.
    static var detent: SensoryFeedback { .selection }
}
