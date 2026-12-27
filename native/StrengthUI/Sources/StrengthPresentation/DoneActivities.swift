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
    /// "RUN", for a day of the strip with no lifting.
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
            let what = a.sport == "ski" ? a.descentM.map { "↓\(EnduranceText.whole($0)) m" } : a.distanceM.map(EnduranceText.km)
            let facts = [(a.elapsedS ?? a.movingS).map(EnduranceText.duration), what].compactMap { $0 }
            let noun = Sport.noun(a.sport)
            out[Dates.localDate(started, timeZone), default: []].append(DoneActivity(
                id: a.id, title: ActivityListModel.title(a), facts: facts.isEmpty ? nil : facts.joined(separator: " · "),
                symbol: Sport.symbol(a.sport), word: noun.uppercased(), spoken: "\(noun) done"))
        }
        return out
    }
}
