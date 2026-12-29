// What a watch or file recorded, for the screens that are about lifting: a word
// under the day in the week strip and a line on Today. Only what is finished;
// it changes nothing about how a lifting day counts as done.

import Foundation
import StrengthReads

public struct DoneActivity: Identifiable, Equatable, Sendable {
    public var id: String
    /// "Long trail run", or the sport when it has no name.
    public var title: String
    /// "40:00 · 7.1 km"; "5:12:00 · ↓3,214 m" for a ski day. nil when neither is known.
    public var facts: String?
    public var symbol: String
    /// "Run", for a day of the strip with no lifting.
    public var word: String
    /// "run done".
    public var spoken: String
}

public enum DoneActivities {
    /// By the account's calendar day, in the order they were done. The watch's
    /// own copy of a lifting session is not one of them.
    public static func byDay(_ page: ActivityPage, timeZone: TimeZone) -> [String: [DoneActivity]] {
        var out: [String: [DoneActivity]] = [:]
        for a in page.activities.sorted(by: { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }) where a.sport != "strength" {
            guard let started = Dates.instant(a.startedAt) else { continue }
            let what = a.sport == "ski" ? SkiDay.short(a) : a.distanceM.map(EnduranceText.distance)
            let facts = [(a.elapsedS ?? a.movingS).map(EnduranceText.duration), what].compactMap { $0 }
            let noun = Sport.noun(a.sport)
            out[Dates.localDate(started, timeZone), default: []].append(DoneActivity(
                id: a.id, title: ActivityListModel.title(a), facts: facts.isEmpty ? nil : facts.joined(separator: " · "),
                symbol: Sport.symbol(a.sport), word: noun.capitalizedFirst, spoken: "\(noun) done"))
        }
        return out
    }

    /// Yesterday's run, where something was found in it: the one row Today keeps for a day more.
    public static func yesterday(_ days: [String: [DoneActivity]], _ status: RunStatus?, today: String) -> DoneActivity? {
        guard let status, RunStatusLine.finding(status) != nil, let n = Dates.dayNumber(today) else { return nil }
        return days[Dates.day(fromNumber: n - 1)]?.first { $0.id == status.activityId }
    }
}
