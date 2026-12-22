// The Mac's read surface: history, lift trends, the season and the plan
// calendar. Same shape as the iPhone's `StrengthSync` (claude/native-iphone-
// v0-b453d2): async, one method per screen-sized read, each answering
// `Cached<T>?` where nil means "never fetched and nothing cached", and a
// served cache says whether the server never answered or refused. The real
// sync engine replaces the implementation without touching a screen.

import Foundation

public protocol AnalysisReads: Sendable {
    /// Every session when `limit` is nil, otherwise one page of the most recent
    /// `limit` (at most 1,000), newest first, with set counts and the labels of
    /// the planned days they came from.
    func history(limit: Int?) async -> Cached<HistoryPage>?
    /// Every session-best e1RM of the last `weeks` weeks, with the names of the
    /// exercises they belong to. A window, not an instant: an instant in the
    /// cache key made every read a new entry (audit B-2).
    func liftTrends(weeks: Int) async -> Cached<LiftTrendData>?
    /// The live training plan, its phases and the confirmed phase per track.
    func season() async -> Cached<SeasonSnapshot>?
    /// Dated days of live confirmed programs between two local dates
    /// (YYYY-MM-DD, inclusive), and which of them are done.
    func calendar(from: String, to: String) async -> Cached<PlanCalendar>?
}
