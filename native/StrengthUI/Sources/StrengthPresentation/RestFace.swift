// The rest on the Lock Screen and in the Dynamic Island. The clocks run by
// themselves there, so only their ends are decided here. When the rest is over
// it counts up from the last set, as the workout does: that is what is recorded.

import Foundation
import StrengthCore

public struct RestFace: Equatable, Sendable {
    public var isOver: Bool
    /// "Rest", then "Rest over".
    public var label: String
    /// "Barbell Squat, set 3"; the lift just done when nothing is known to follow.
    public var title: String
    /// "3-5 @ 112.5 kg".
    public var detail: String?
    /// The clock on screen: down to the end, then up from the start.
    public var clock: ClosedRange<Date>

    /// `isStale`: the system says the end has passed; its own clock may read a moment early.
    public init(startedAt: Date, endsAt: Date, exerciseName: String, next: String?, plan: String?, now: Date, isStale: Bool) {
        isOver = isStale || endsAt <= now
        label = isOver ? "Rest over" : "Rest"
        title = next ?? exerciseName
        detail = next == nil ? nil : plan
        clock = isOver ? startedAt...startedAt.addingTimeInterval(RestRules.longest) : startedAt...max(startedAt, endsAt)
    }
}
