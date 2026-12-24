// Every local view against the real one's recorded answers (ST-167):
// native/fixtures/local-views.json, which scripts/build-local-views-fixtures.mjs
// records from the migrations and scripts/local-views-fixtures.test.mjs keeps
// current. Then every rule of every local view broken, one at a time, to prove
// the comparison would notice.

import Foundation
import GRDB
import Testing
@testable import SyncedStore

private struct Recording: Decodable {
    struct Page: Decodable { var group: String; var streams: [String]; var page: String }
    struct Answer: Decodable { var at: String; var views: [String: [Row]] }
    struct Scenario: Decodable { var name: String; var owner: String; var pages: [Page]; var answers: [Answer] }
    var ported: [String]
    var scenarios: [Scenario]

    static let shared: Recording = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures/local-views.json")
        return try! JSONDecoder().decode(Recording.self, from: Data(contentsOf: file))
    }()
}

private typealias Row = [String: JSONValue]

/// One recorded moment: the store as the device had it, and the server's answers.
private struct Moment {
    var name: String
    var store: LocalStore
    var now: Date
    var views: [String: [Row]]
}

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

/// The same rows in one order, so that only what they hold is compared.
private func sorted(_ rows: [Row]) -> [Row] {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return rows.map { ($0, String(decoding: try! encoder.encode($0), as: UTF8.self)) }.sorted { $0.1 < $1.1 }.map(\.0)
}

private func ask(_ view: LocalView, _ moment: Moment) throws -> [Row] {
    try moment.store.read(now: moment.now) { reads in
        let arguments: StatementArguments = try view.sql.contains(":today") ? ["today": reads.today()] : StatementArguments()
        return try String.fetchAll(reads.db, sql: view.sql, arguments: arguments).map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
    }
}

/// Plays the recording's pulls, and shows each moment to `body`. One account's
/// scenarios go into one store, in order, as its device would have them.
private func replay(_ body: (Moment) throws -> Void) async throws {
    let folder = Folder()
    var stores: [String: LocalStore] = [:]
    for scenario in Recording.shared.scenarios {
        let store = try stores[scenario.owner] ?? folder.open(scenario.owner)
        stores[scenario.owner] = store
        for page in scenario.pages {
            try await store.take(PullPage(Data(page.page.utf8)), StreamGroup(page.group, page.streams))
        }
        for answer in scenario.answers {
            try body(Moment(name: "\(scenario.name), \(answer.at)", store: store, now: instant(answer.at), views: answer.views))
        }
    }
}

@Suite struct LocalViewsTests {
    @Test func theRecordingHasEveryLocalView() {
        #expect(Set(Recording.shared.ported) == Set(LocalView.all.map(\.name)))
        #expect(Recording.shared.scenarios.allSatisfy { $0.pages.map(\.group) == StreamGroup.all.map(\.name) })
    }

    /// Every column of every row, at every recorded moment.
    @Test func everyLocalViewAnswersAsTheServerDoes() async throws {
        try await replay { moment in
            for view in LocalView.all {
                let local = try sorted(ask(view, moment))
                #expect(local == sorted(moment.views[view.name]!), "\(view.name): \(moment.name)")
            }
        }
    }

    /// What a screen gets is the view's rows, whole: read through LocalReads and
    /// written back, only `user_id` is missing.
    @Test func theTypedReadsLoseNothing() async throws {
        try await replay { moment in
            func same<T: Codable>(_ rows: [T], _ view: LocalView, where kept: (Row) -> Bool = { _ in true }) throws {
                let read = try rows.map { try JSONDecoder().decode(Row.self, from: JSONEncoder().encode($0)) }
                let server = moment.views[view.name]!.filter(kept).map { $0.filter { $0.key != "user_id" && $0.value != .null } }
                #expect(sorted(read) == sorted(server), "\(view.name): \(moment.name)")
            }
            func ids(_ view: LocalView, _ column: String) -> [String] {
                moment.views[view.name]!.compactMap { if case .string(let id)? = $0[column] { id } else { nil } }
            }
            try moment.store.read(now: moment.now) { r in
                let sessions = ids(.sessionSetCounts, "session_id"), days = ids(.planWorkouts, "id")
                try same(sessions.flatMap(r.liveSets(session:)), .liveSets)
                try same(r.setCounts(sessions: sessions), .sessionSetCounts)
                try same(r.bodyweights(since: .distantPast), .bodyweight)
                try same(r.planWorkouts(ids: days), .planWorkouts)
                try same(r.planWorkouts(from: "2026-12-08", to: "2026-12-09", unconfirmed: true), .planWorkouts) {
                    $0["scheduled_date"] == .string("2026-12-08") || $0["scheduled_date"] == .string("2026-12-09")
                }
                try same(r.prescriptions(days: Set(ids(.resolvedPrescriptions, "planned_workout_id")).sorted()), .resolvedPrescriptions)
                try same(r.activities(limit: 100), .liveActivities)
                try same(r.activities(from: instant("2026-12-03T14:00:00Z"), to: instant("2026-12-04T00:00:00Z")), .liveActivities) {
                    $0["started_at"] == .string("2026-12-03T14:00:00+00:00")
                }
                try same(r.phasesInEffect(), .phaseState)
                try same(r.phaseTransitionProposals(), .phaseTransitionProposals)
                try same(r.disruptions(), .disruptions)
                try same(r.disruptionProposals(), .disruptionProposals)
                try same(r.injuryProposals(), .injuryProposals)
                try same(r.adaptationProposals(), .adaptationProposals)
                try same(r.activeAdaptations(), .activeAdaptations)
                try same(r.activeGuardrailOverrides(), .activeGuardrailOverrides)
                try same(ids(.liveActivities, "id").compactMap(r.annotation(activity:)), .annotations)
                try same(r.annotationProposals(), .annotationProposals)
                try same(r.raceDebriefs(), .raceDebriefs)
                try same(r.raceDebriefProposals(), .raceDebriefProposals)
                try same(r.cycleScreen().map { [$0] } ?? [], .cycleScreen)
            }
        }
    }

    /// One rule of a local view, and the text that breaks it.
    struct Break: CustomTestStringConvertible {
        var view: LocalView, rule: String, find: String, put: String
        init(_ view: LocalView, _ rule: String, _ find: String, _ put: String) {
            (self.view, self.rule, self.find, self.put) = (view, rule, find, put)
        }
        var testDescription: String { "\(view.name): \(rule)" }
    }

    private static func null(_ path: String) -> String {
        let at = path.split(separator: ".")
        return "json_extract(\(at[0]).r, '$.\(at[1])') IS NULL"
    }

    static let breaks: [Break] = [
        Break(.liveSets, "a voided set is not there", "v.tbl = 'set_voids'", "v.tbl = 'nothing'"),
        Break(.liveSets, "nor one of a discarded session", null("ss.discarded_at"), "true"),
        Break(.liveSets, "a null rpe stays null", "s.r -> '$.rpe'", "coalesce(json_extract(s.r, '$.rpe'), 0)"),
        Break(.sessionSetCounts, "voids do not count", "v.tbl = 'set_voids'", "v.tbl = 'nothing'"),
        Break(.sessionSetCounts, "nor a discarded session", null("ss.discarded_at"), "true"),
        Break(.sessionSetCounts, "a warm-up is not a working set", "= 'working'", "IS NOT NULL"),
        Break(.sessionSetCounts, "nor a set without reps", "'$.reps') > 0", "'$.reps') >= 0"),
        Break(.bodyweight, "the log is there", "b.tbl = 'bodyweight_log'", "false"),
        Break(.bodyweight, "a session without a weight is not a reading", "json_extract(s.r, '$.bodyweight_kg') IS NOT NULL", "true"),
        Break(.bodyweight, "nor a discarded one", null("s.discarded_at"), "true"),
        Break(.bodyweight, "measured when the session ended", "json_extract(s.r, '$.ended_at')", "NULL"),
        Break(.bodyweight, "or when it began, while it is open", "json_extract(s.r, '$.started_at')", "NULL"),
        Break(.planWorkouts, "a template is not a day", "NOT json_extract(w.r, '$.is_template')", "true"),
        Break(.planWorkouts, "nor a day of a discarded program", null("pr.discarded_at"), "true"),
        Break(.planWorkouts, "nor a discarded day", null("w.discarded_at"), "true"),
        Break(.planWorkouts, "exercises are counted per day", "json_extract(p.r, '$.planned_workout_id') = +w.k", "true"),
        Break(.resolvedPrescriptions, "a discarded day's are gone", null("w.discarded_at"), "true"),
        Break(.resolvedPrescriptions, "a discarded program's too", null("pr.discarded_at"), "true"),
        Break(.resolvedPrescriptions, "so is an exercise this account cannot see", "JOIN synced_rows e", "LEFT JOIN synced_rows e"),
        Break(.resolvedPrescriptions, "a max counts from its day", "<= :today", "<= '9999' OR :today IS NULL"),
        Break(.resolvedPrescriptions, "the newest max counts", "DESC LIMIT 1", "ASC LIMIT 1"),
        Break(.resolvedPrescriptions, "a max is of one exercise", "json_extract(t.r, '$.exercise_id') = json_extract(p.r, '$.exercise_id')", "true"),
        Break(.resolvedPrescriptions, "half a tenth rounds up", "+ 50000", "+ 49999"),
        Break(.resolvedPrescriptions, "half a plate rounds up", "h + 125", "h + 124"),
        Break(.resolvedPrescriptions, "no max is no load", "round(tm * 100)", "round(coalesce(tm, 0) * 100)"),
        Break(.liveActivities, "activities only", "a.tbl = 'activities'", "a.tbl IN ('activities', 'gear', 'events')"),
        Break(.liveActivities, "an unknown descent stays unknown", "a.r -> '$.descent_m'", "coalesce(json_extract(a.r, '$.descent_m'), 0)"),
        Break(.liveActivities, "a hidden copy is not a second run", null("a.duplicate_of"), "true"),
        Break(.annotations, "a note on a hidden copy is the run's that counts", "coalesce(json_extract(a.r, '$.duplicate_of'), a.k)", "a.k"),
        Break(.annotations, "one hop, and never to a hidden copy", null("c.duplicate_of"), "true"),
        Break(.annotations, "a proposal is not a fact", "json_extract(n.r, '$.confirmed_at') IS NOT NULL", "true"),
        Break(.annotations, "a revised note is history", null("n.superseded_at"), "true"),
        Break(.annotations, "of two, the last confirmed", "'$.confirmed_at') DESC", "'$.confirmed_at') ASC"),
        Break(.annotations, "one note a run", "WHERE nth = 1", "WHERE true"),
        Break(.annotations, "moving time before elapsed", "coalesce(json_extract(c.r, '$.moving_s'), json_extract(c.r, '$.elapsed_s'))", "json_extract(c.r, '$.elapsed_s')"),
        Break(.annotations, "elapsed without it", "coalesce(json_extract(c.r, '$.moving_s'), json_extract(c.r, '$.elapsed_s'))", "json_extract(c.r, '$.moving_s')"),
        Break(.annotations, "a half SQL rounds down", "7 * s % 9 > 4", "false"),
        Break(.annotations, "a half SQL rounds up", "2880000 * q * (9 - 7 * s % 9) > s * s", "true"),
        Break(.annotations, "an amount nobody gave stays unknown", "json_extract(n.r, '$.fluid_ml') q", "coalesce(json_extract(n.r, '$.fluid_ml'), 0) q"),
        Break(.annotations, "a run without gear is still there", "LEFT JOIN synced_rows g", "JOIN synced_rows g"),
        Break(.annotationProposals, "the run it would count for", "coalesce(json_extract(a.r, '$.duplicate_of'), json_extract(n.r, '$.activity_id'))", "json_extract(n.r, '$.activity_id')"),
        Break(.annotationProposals, "one on a discarded run still waits", "LEFT JOIN", "JOIN"),
        Break(.annotationProposals, "a confirmed one is not waiting", null("n.confirmed_at"), "true"),
        Break(.annotationProposals, "nor a dismissed one", null("n.dismissed_at"), "true"),
        Break(.raceDebriefs, "a race on a hidden copy is the run's that counts", "coalesce(json_extract(a.r, '$.duplicate_of'), a.k)", "a.k"),
        Break(.raceDebriefs, "a hidden copy is no race's run", null("c.duplicate_of"), "true"),
        Break(.raceDebriefs, "a race without a run is still there", "LEFT JOIN synced_rows c", "JOIN synced_rows c"),
        Break(.raceDebriefs, "a proposal is not a fact", "json_extract(d.r, '$.confirmed_at') IS NOT NULL", "true"),
        Break(.raceDebriefs, "a revised debrief is history", null("d.superseded_at"), "true"),
        Break(.raceDebriefs, "only of a race", "json_extract(e.r, '$.kind') = 'race'", "true"),
        Break(.raceDebriefs, "that was not struck off", null("e.discarded_at"), "true"),
        Break(.raceDebriefs, "and has been run", "<= :today", "<= '9999' OR :today IS NULL"),
        Break(.raceDebriefProposals, "a confirmed one is not waiting", null("d.confirmed_at"), "true"),
        Break(.raceDebriefProposals, "nor a dismissed one", null("d.dismissed_at"), "true"),
        Break(.raceDebriefProposals, "nor one on a discarded race", null("e.discarded_at"), "true"),
        Break(.phaseState, "an unconfirmed change is not state", "json_extract(pt.r, '$.confirmed_at') IS NOT NULL", "true"),
        Break(.phaseState, "a replaced season is not", null("tp.superseded_at"), "true"),
        Break(.phaseState, "nor a change still to come", "<= :today\n", "<= '9999'\n"),
        Break(.phaseState, "a phase of both sides is on each", "IN (tr.track, 'both')", "= tr.track"),
        Break(.phaseState, "the last to take effect", "track ORDER BY effective_on DESC", "track ORDER BY effective_on ASC"),
        Break(.phaseState, "of two on a day, the last id", "created_at DESC, id DESC", "created_at DESC, id ASC"),
        Break(.phaseState, "an extension does not start it again", "b.kind <> 'extend'", "true"),
        Break(.phaseState, "a repeat does, and drops the old extension", "b.effective_on >= c.started_on", "true"),
        Break(.phaseState, "of two extensions on a day, the last confirmed", "b.effective_on DESC, b.confirmed_at DESC", "b.effective_on DESC, b.confirmed_at ASC"),
        Break(.phaseState, "without one, as long as planned", "date(started_on,", "date(starts_on,"),
        Break(.phaseTransitionProposals, "a confirmed one is not waiting", null("pt.confirmed_at"), "true"),
        Break(.phaseTransitionProposals, "nor a dismissed one", null("pt.dismissed_at"), "true"),
        Break(.phaseTransitionProposals, "nor one of a replaced season", null("tp.superseded_at"), "true"),
        Break(.disruptions, "a proposal is not a fact", "json_extract(d.r, '$.confirmed_at') IS NOT NULL", "true"),
        Break(.disruptions, "an ongoing one counts to today", "'$.ends_on'), :today)", "'$.ends_on'), date(:today, '+1 day'))"),
        Break(.disruptions, "both ends count", "+ 1", "+ 0"),
        Break(.disruptionProposals, "a confirmed one is not waiting", null("d.confirmed_at"), "true"),
        Break(.disruptionProposals, "nor a dismissed one", null("d.dismissed_at"), "true"),
        Break(.injuryProposals, "a confirmed one is not waiting", null("e.confirmed_at"), "true"),
        Break(.injuryProposals, "nor a dismissed one", null("e.dismissed_at"), "true"),
        Break(.injuryProposals, "one with an end is over", "'active', 'resolved'", "'active', 'active'"),
        Break(.adaptationProposals, "a confirmed one is not waiting", null("a.confirmed_at"), "true"),
        Break(.adaptationProposals, "nor a dismissed one", null("a.dismissed_at"), "true"),
        Break(.adaptationProposals, "stale after its last day, not on it", "< :today", "<= :today"),
        Break(.activeAdaptations, "a proposal is not a fact", "json_extract(a.r, '$.confirmed_at') IS NOT NULL", "true"),
        Break(.activeAdaptations, "its last day is still in it", ">= :today", "> :today"),
        Break(.activeAdaptations, "up to 14 days ahead", "+14 days", "+13 days"),
        Break(.activeAdaptations, "in effect from its first day", "'$.starts_on') <= :today", "'$.starts_on') < :today"),
        Break(.activeGuardrailOverrides, "a withdrawal is not an override", null("o.revokes_id"), "true"),
        Break(.activeGuardrailOverrides, "nor what it withdrew", "x.tbl = 'guardrail_overrides'", "x.tbl = 'nothing'"),
        Break(.cycleScreen, "not tracking is no answer", "<> 'not_tracking'", "<> 'nothing'"),
        Break(.cycleScreen, "the last period", "SELECT max(", "SELECT min("),
        Break(.cycleScreen, "a period, not spotting", "json_extract(e.r, '$.kind') = 'period_start'", "true"),
        Break(.cycleScreen, "a referral only without contraception", "IN ('natural', 'irregular_known')", "IS NOT NULL"),
        Break(.cycleScreen, "after twice their length", "2 * coalesce", "1 * coalesce"),
        Break(.cycleScreen, "and never before 90 days", "max(90,", "max(91,"),
        Break(.cycleScreen, "a length nobody said is not a limit", ", 0))", ", 365))"),
    ]

    @Test func everyViewHasARuleToBreak() {
        #expect(Set(Self.breaks.map(\.view.name)) == Set(LocalView.all.map(\.name)))
    }

    @Test func aBrokenRuleIsNoticed() async throws {
        var noticed: Set<Int> = []
        for b in Self.breaks { #expect(b.view.sql.contains(b.find), "\(b.testDescription): the text to break is not in the view") }
        try await replay { moment in
            for (i, b) in Self.breaks.enumerated() where !noticed.contains(i) {
                var broken = b.view
                broken.sql = broken.sql.replacingOccurrences(of: b.find, with: b.put)
                if try sorted(ask(broken, moment)) != sorted(moment.views[b.view.name]!) { noticed.insert(i) }
            }
        }
        for (i, b) in Self.breaks.enumerated() { #expect(noticed.contains(i), "not noticed: \(b.testDescription)") }
    }
}
