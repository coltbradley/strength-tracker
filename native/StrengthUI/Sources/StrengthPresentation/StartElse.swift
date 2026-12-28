// What "Start something else" on Today offers besides a session without a plan:
// this week's other days. Starting one never moves its date. A day with a
// finished session is done, and an empty draft has nothing to start.

import Foundation

public struct StartElse: Identifiable, Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        public var id: String
        public var title: String
        public var date: String?
        public var isDone: Bool
        public var isSkipped: Bool
        public var isDraft: Bool

        public init(id: String, title: String, date: String?, isDone: Bool, isSkipped: Bool, isDraft: Bool) {
            self.id = id
            self.title = title
            self.date = date
            self.isDone = isDone
            self.isSkipped = isSkipped
            self.isDraft = isDraft
        }
    }

    public var id: String
    /// "Upper B, Sat 26 Dec, missed".
    public var label: String

    /// By date. Today's own workout is left out while its Start is on screen.
    public static func days(_ days: [Day], today: String) -> [StartElse] {
        days.filter { d in
            guard let date = d.date, !d.isDone, !d.isDraft else { return false }
            return date != today || d.isSkipped
        }
        .sorted { ($0.date ?? "", $0.id) < ($1.date ?? "", $1.id) }
        .map { d in
            let date = d.date ?? today
            let state = d.isSkipped ? "skipped" : date < today ? "missed" : nil
            let when = date == today ? "today" : Dates.day(date, today: today)
            return StartElse(id: d.id, label: [d.title, when, state].compactMap { $0 }.joined(separator: ", "))
        }
    }
}
