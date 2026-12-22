// The account's calendar (audit B-4): the zone from `app_tz`, and the days the
// screens ask for, counted from the account's today. The device's own zone is
// never read here.

import Foundation
import StrengthReads

public struct AccountDay: Equatable, Sendable {
    /// Today ("YYYY-MM-DD") in the account's zone.
    public let today: String

    public init(_ now: Date, _ zone: TimeZone) {
        today = Dates.localDate(now, zone)
    }

    /// The day `days` after today. Counted on the calendar, not in 86,400
    /// second steps, which land on the wrong day near midnight in the week the
    /// clocks change.
    public func adding(_ days: Int) -> String {
        Dates.dayNumber(today).map { Dates.day(fromNumber: $0 + days) } ?? today
    }

    /// The zone a read answered, or nil when there was no answer or this
    /// system does not know the name. nil is "we do not know what day it is
    /// for them"; the caller must not fill in the device's zone.
    public static func zone(_ answer: Cached<String>?) -> TimeZone? {
        answer.flatMap { TimeZone(identifier: $0.value) }
    }
}
