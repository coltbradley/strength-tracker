// What a screen asks of the local views, and following an answer as pages
// arrive (ST-167).
//
// A read answers from the rows that are here. It is as fresh, and as whole, as
// the groups its tables come in: before a group's first finished round an
// answer may be missing rows (`LocalStore.state(of:)`). A day's prescriptions
// need `plan` and `library`, everything in the training record `training`.

import Foundation
import GRDB

/// One moment of the store: every read of one `LocalReads` sees the same rows,
/// even while a page is being applied. Use it inside the closure it is given to.
public struct LocalReads {
    let db: Database
    let now: Date

    // MARK: The account's day

    /// Today ("YYYY-MM-DD") where the account lives, as `app_tz` decides it:
    /// the account's own zone, or the server's default, or UTC. Never the
    /// device's zone. A zone this device does not know throws, because any
    /// other zone could be the wrong day.
    public func today() throws -> String {
        let name = try String.fetchOne(db, sql: """
            SELECT coalesce((SELECT json_extract(r, '$.tz') FROM synced_rows WHERE tbl = 'user_config'),
                            (SELECT json_extract(r, '$.value') FROM synced_rows WHERE tbl = 'app_config' AND k = 'tz'), 'UTC')
            """)!
        guard let zone = TimeZone(identifier: name) else { throw LocalStoreError.unknownTimeZone(name) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", day.year!, day.month!, day.day!)
    }

    // MARK: The training record

    /// Sessions that were not discarded, newest first.
    public func sessions(limit: Int) throws -> [StoredSession] {
        try decode("""
            SELECT r FROM synced_rows
             WHERE tbl = 'sessions' AND json_extract(r, '$.discarded_at') IS NULL
             ORDER BY json_extract(r, '$.started_at') DESC, k DESC LIMIT :limit
            """, ["limit": limit])
    }

    /// A session's sets, not voided, in the order they were performed. None for
    /// a discarded session.
    public func liveSets(session: String) throws -> [StoredSet] {
        try decode(LocalView.liveSets.sql(and: "json_extract(s.r, '$.session_id') = :session")
            + " ORDER BY json_extract(s.r, '$.performed_at'), json_extract(s.r, '$.set_index'), s.k", ["session": session])
    }

    /// A session with no live set is not in the answer. One question a session:
    /// SQLite uses the index for `=`, and reads every set for a list.
    public func setCounts(sessions: [String]) throws -> [SessionSetCounts] {
        let sql = LocalView.sessionSetCounts.sql(and: "json_extract(s.r, '$.session_id') = :session")
        return try sessions.flatMap { try decode(sql, ["session": $0]) as [SessionSetCounts] }
    }

    /// Weights since a moment, oldest first.
    public func bodyweights(since: Date) throws -> [BodyweightReading] {
        try decode(LocalView.bodyweight.sql(and: "json_extract(reading, '$.measured_at') >= :since")
            + " ORDER BY json_extract(reading, '$.measured_at'), json_extract(reading, '$.source_id')", ["since": Self.stamp(since)])
    }

    // MARK: The plan

    /// The planned days dated `from` through `to`, in order. The view itself
    /// also holds the days of a program the lifter has not confirmed; they are
    /// a proposal, so they are here only when asked for.
    public func planWorkouts(from: String, to: String, unconfirmed: Bool = false) throws -> [PlanWorkout] {
        let confirmed = unconfirmed ? "" : " AND json_extract(pr.r, '$.confirmed_at') IS NOT NULL"
        return try decode(LocalView.planWorkouts.sql(and: "json_extract(w.r, '$.scheduled_date') BETWEEN :from AND :to" + confirmed)
            + " ORDER BY json_extract(w.r, '$.scheduled_date'), json_extract(w.r, '$.day_index'), w.k", ["from": from, "to": to])
    }

    /// Days by id, whatever their date or program: what a session points at.
    public func planWorkouts(ids: [String]) throws -> [PlanWorkout] {
        try decode(LocalView.planWorkouts.sql(and: "w.k IN (SELECT value FROM json_each(:ids))") + " ORDER BY w.k", ["ids": Self.list(ids)])
    }

    /// The prescriptions of some days: the days as given, each in its order.
    public func prescriptions(days: [String]) throws -> [ResolvedPrescription] {
        let sql = LocalView.resolvedPrescriptions.sql(and: "json_extract(p.r, '$.planned_workout_id') = :day")
            + " ORDER BY json_extract(x.r, '$.position')"
        let today = try today()
        return try days.flatMap { try decode(sql, ["day": $0, "today": today]) as [ResolvedPrescription] }
    }

    /// The exercise's name, or nil when this account cannot see it.
    public func exerciseName(_ id: String) throws -> String? {
        try String.fetchOne(db, sql: "SELECT json_extract(r, '$.name') FROM synced_rows WHERE tbl = 'exercises' AND k = ?", arguments: [id])
    }

    // MARK: Endurance

    /// The newest activities, newest first.
    public func activities(limit: Int) throws -> [LiveActivity] {
        try decode(LocalView.liveActivities.sql + " ORDER BY json_extract(a.r, '$.started_at') DESC, a.k DESC LIMIT :limit", ["limit": limit])
    }

    /// Activities started at or after `from` and before `to`, in order.
    public func activities(from: Date, to: Date) throws -> [LiveActivity] {
        try decode(LocalView.liveActivities.sql(and: "json_extract(a.r, '$.started_at') >= :from AND json_extract(a.r, '$.started_at') < :to")
            + " ORDER BY json_extract(a.r, '$.started_at'), a.k", ["from": Self.stamp(from), "to": Self.stamp(to)])
    }

    public func activity(_ id: String) throws -> LiveActivity? {
        let found: [LiveActivity] = try decode(LocalView.liveActivities.sql(and: "a.k = :id"), ["id": id])
        return found.first
    }

    /// What the athlete said about an activity, on it or on a copy it replaced.
    /// nil when they said nothing.
    public func annotation(activity: String) throws -> ActivityAnnotation? {
        let found: [ActivityAnnotation] = try decode(LocalView.annotations.sql(and: "c.k = :id"), ["id": activity])
        return found.first
    }

    /// Debriefs of races that have been run, the latest race first. Races come
    /// in `plan`: before `endurance` has finished a round, `activity_id` is nil
    /// because it is not known yet.
    public func raceDebriefs() throws -> [RaceDebrief] {
        try decode(LocalView.raceDebriefs.sql + " ORDER BY json_extract(e.r, '$.event_on') DESC, d.k", ["today": today()])
    }

    // MARK: The season

    /// The phase in effect on each side; a side with none is not in the answer.
    public func phasesInEffect() throws -> [PhaseInEffect] {
        try decode(LocalView.phaseState.sql + " ORDER BY track", ["today": today()])
    }

    /// Confirmed disruptions, the latest start first.
    public func disruptions() throws -> [Disruption] {
        try decode(LocalView.disruptions.sql + " ORDER BY json_extract(d.r, '$.starts_on') DESC, d.k", ["today": today()])
    }

    /// Confirmed adaptations that are not over, the first to start first.
    public func activeAdaptations() throws -> [ActiveAdaptation] {
        try decode(LocalView.activeAdaptations.sql + " ORDER BY json_extract(a.r, '$.starts_on'), a.k", ["today": today()])
    }

    public func activeGuardrailOverrides() throws -> [GuardrailOverride] {
        try decode(LocalView.activeGuardrailOverrides.sql + " ORDER BY json_extract(o.r, '$.created_at'), o.k")
    }

    // MARK: Waiting for the athlete, oldest first

    public func phaseTransitionProposals() throws -> [PhaseTransitionProposal] {
        try decode(LocalView.phaseTransitionProposals.sql + Self.oldest("pt"))
    }

    public func disruptionProposals() throws -> [DisruptionProposal] {
        try decode(LocalView.disruptionProposals.sql + Self.oldest("d"))
    }

    public func injuryProposals() throws -> [InjuryProposal] {
        try decode(LocalView.injuryProposals.sql + Self.oldest("e"))
    }

    public func adaptationProposals() throws -> [AdaptationProposal] {
        try decode(LocalView.adaptationProposals.sql + Self.oldest("a"), ["today": today()])
    }

    public func annotationProposals() throws -> [ActivityAnnotationProposal] {
        try decode(LocalView.annotationProposals.sql + Self.oldest("n"))
    }

    public func raceDebriefProposals() throws -> [RaceDebriefProposal] {
        try decode(LocalView.raceDebriefProposals.sql + Self.oldest("d"))
    }

    // MARK: The body

    /// nil when the athlete does not track their cycle.
    public func cycleScreen() throws -> CycleScreen? {
        let one: [CycleScreen] = try decode(LocalView.cycleScreen.sql, ["today": today()])
        return one.first
    }

    // MARK: -

    private func decode<T: Decodable>(_ sql: String, _ arguments: StatementArguments = StatementArguments()) throws -> [T] {
        let decoder = JSONDecoder()
        return try String.fetchAll(db, sql: sql, arguments: arguments).map { try decoder.decode(T.self, from: Data($0.utf8)) }
    }

    private static func oldest(_ alias: String) -> String { " ORDER BY json_extract(\(alias).r, '$.created_at'), \(alias).k" }

    private static func list(_ ids: [String]) -> String { String(decoding: try! JSONEncoder().encode(ids), as: UTF8.self) }

    /// A moment as Postgres prints it, so the two compare as text: UTC, and a
    /// fraction only when there is one, without trailing zeros.
    static func stamp(_ date: Date) -> String {
        let micros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
        let (second, rest) = micros.quotientAndRemainder(dividingBy: 1_000_000)
        let whole = rest < 0 ? second - 1 : second
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let t = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: Double(whole)))
        var fraction = rest == 0 ? "" : String(format: ".%06d", Int(rest < 0 ? rest + 1_000_000 : rest))
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d", t.year!, t.month!, t.day!, t.hour!, t.minute!, t.second!) + fraction + "+00:00"
    }
}

extension LocalStore {
    /// Everything one screen shows, read from one moment of the store.
    public func read<T>(now: Date = Date(), _ reads: (LocalReads) throws -> T) throws -> T {
        try db.read { try reads(LocalReads(db: $0, now: now)) }
    }

    /// The answer now, and again each time a pulled page changes it. A screen
    /// that is slow to look gets the newest answer, not every one in between.
    ///
    /// The rows are watched, not the clock: `now` is asked again with each
    /// change, but a screen that shows "today" starts over when the day turns.
    /// Changes another process makes are not seen. The stream ends when its
    /// task is cancelled or a read throws; end it before closing the store.
    public func updates<T: Equatable & Sendable>(
        now: @escaping @Sendable () -> Date = { Date() }, _ reads: @escaping @Sendable (LocalReads) throws -> T
    ) -> AsyncThrowingStream<T, Error> {
        let observation = ValueObservation.tracking { try reads(LocalReads(db: $0, now: now())) }.removeDuplicates()
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { [db] stream in
            let watch = observation.start(in: db, scheduling: .async(onQueue: DispatchQueue(label: "SyncedStore.updates")),
                                          onError: { stream.finish(throwing: $0) }, onChange: { stream.yield($0) })
            stream.onTermination = { _ in watch.cancel() }
        }
    }
}
