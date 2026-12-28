// Finished lifting in Program that the plan does not show: a session begun
// without a planned day, or for a day that is not among those on screen. The
// sessions are Record's own list (RecordView.swift), read the same way.

import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import SwiftUI

@MainActor @Observable
final class DoneLiftingSide {
    /// Record's sessions as far back as was asked for, and its lists of lifts.
    struct Found: Sendable {
        var history = SessionHistory()
        var readAt: Date
        var index: Cached<RecordIndex>
    }

    /// nil until an answer, or when there never was one.
    private(set) var found: Cached<Found>?
    /// Every finished session read, by the account's own days.
    private(set) var days: [String: [DoneLifting]] = [:]
    private(set) var summaries: [String: SessionSummary] = [:]
    private(set) var isFailed = false
    private var labels: [String: String] = [:]
    @ObservationIgnored private var names: [String: String] = [:]
    @ObservationIgnored private var zone: TimeZone?
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var lastRead = LastRead()
    /// The rows on this phone answered: its log is in them.
    @ObservationIgnored private var isLocal = false
    /// The first day that is covered; "" when all of them are.
    @ObservationIgnored private var from: String?
    @ObservationIgnored private var latest = 0

    /// Its planned day's name, where that is known.
    func title(_ s: SessionSummary) -> String? { s.plannedWorkoutId.flatMap { labels[$0] } }

    /// `ifNeeded`: what was read a moment ago stands, if it reaches back to these days.
    func load(_ app: AppModel, _ shown: [String], ifNeeded: Bool = false, refreshing: Bool = false) async {
        guard let account = app.account, let first = shown.first else { return }
        let key = app.readKey
        if ifNeeded, lastRead.holds(key), let from, from <= first { return }
        latest += 1
        let mine = latest
        if owner != account.ownerId {
            owner = account.ownerId
            found = nil
            isFailed = false
            days = [:]
            summaries = [:]
            labels = [:]
            names = [:]
            zone = nil
            from = nil
        }
        guard let source = RunReads.source(for: app) else { return }
        let savedZone = AccountDay.zone(await SavedCopy.of { await source.accountTimeZone() })
        if zone == nil { zone = savedZone }
        if let rows = await account.localRows(refreshing: refreshing, online: app.isOnline), let answer = await rows.record() {
            guard mine == latest, !Task.isCancelled else { return }
            labels = answer.value.labels
            names.merge(answer.value.names) { $1 }
            // The phone's log is in the rows already.
            let index = Cached(value: answer.value.index(e1rms: []), fetchedAt: answer.fetchedAt, stale: answer.stale)
            found = Cached(value: Found(history: SessionHistory(whole: answer.value.sessions), readAt: answer.fetchedAt, index: index),
                           fetchedAt: answer.fetchedAt, stale: answer.stale)
            isLocal = true
            arrange()
        } else {
            isLocal = false
            let reads = account.reads, records = account.records
            if found == nil, let copy = await SavedCopy.of({ await Self.find(reads, records, back: first) }) {
                guard mine == latest, !Task.isCancelled else { return }
                await show(copy, account, isSaved: true)
            }
            // Only further back: the newest page and the lifts stand.
            let held = !refreshing && lastRead.holds(key) ? found?.value : nil
            let new = await Self.find(reads, records, back: first, from: held)
            guard mine == latest, !Task.isCancelled else { return }
            if let new { await show(new, account) }
            guard mine == latest, !Task.isCancelled else { return }
            isFailed = new == nil
        }
        if let told = AccountDay.zone(await source.accountTimeZone()), told != zone, mine == latest {
            zone = told
            arrange(isLocal ? nil : (try? account.log.all()) ?? [])
        }
        guard mine == latest, !Task.isCancelled else { return }
        if zone == nil { isFailed = true }
        if !isFailed { from = found?.value.history.complete == true ? "" : first }
        lastRead.keep(key)
    }

    /// The newest sessions and as many older pages as reach back to `day`. A page that
    /// does not answer is no answer: a gap would look like days without lifting.
    private nonisolated static func find(_ reads: any StrengthSync, _ records: any RecordSource, back day: String, from held: Found? = nil) async -> Cached<Found>? {
        var found: Found, stale: StaleReason?
        if let held {
            found = held
            stale = held.index.stale
        } else {
            async let newest = reads.recentSessions()
            async let lifts = records.recordIndex()
            guard let page = await newest, let index = await lifts else { return nil }
            found = Found(readAt: page.fetchedAt, index: index)
            found.history.refresh(page.value)
            stale = page.stale ?? index.stale
        }
        // A day more: no zone is further than that from UTC.
        let edge = Dates.dayNumber(day).map { Dates.day(fromNumber: $0 - 1) } ?? day
        while !found.history.complete, let last = found.history.cursor, last.startedAt >= edge {
            guard !Task.isCancelled, let older = await records.sessions(before: last) else { return nil }
            found.history.append(older.value, after: last)
            stale = stale ?? older.stale
            if older.value.isEmpty { break }
        }
        return Cached(value: found, fetchedAt: min(found.readAt, found.index.fetchedAt), stale: stale)
    }

    private func show(_ new: Cached<Found>, _ account: Account, isSaved: Bool = false) async {
        let mine = latest, reads = account.reads
        // All of them, as Record asks: one answer that is saved, whichever days are shown.
        let ids = new.value.index.value.entries.map(\.exerciseId).sorted()
        if ids.contains(where: { names[$0] == nil }) {
            for start in stride(from: 0, to: ids.count, by: 80) {
                let some = Array(ids[start..<min(start + 80, ids.count)])
                let told = isSaved ? await SavedCopy.of { await reads.exercises(ids: some) } : await reads.exercises(ids: some)
                for e in told?.value ?? [] { names[e.id] = e.name }
            }
        }
        guard mine == latest, !Task.isCancelled else { return }
        found = new
        arrange((try? account.log.all()) ?? [])
    }

    /// `log`: this phone's, laid over what does not have it yet. nil: it is in the rows.
    private func arrange(_ log: [Mutation]? = nil) {
        guard let zone, let found = found?.value else { return }
        let sessions = log.map { SessionHistory.merged(found.history.sessions, log: $0, readAt: found.readAt) } ?? found.history.sessions
        let lists = found.index.value.entries
        let contents = Records.contents(log.map { Records.overlay(lists, log: $0, readAt: found.index.fetchedAt) } ?? lists)
        let past = sessions.compactMap { s -> (session: PastSession, plannedId: String?)? in
            guard let started = Records.at(s.startedAt) else { return nil }
            let held = contents[s.id]
            return (session: PastSession(id: s.id, started: started, ended: s.endedAt.flatMap(Records.at), label: nil,
                                         lifts: (held?.lifts ?? []).compactMap { names[$0] }, sets: held?.sets),
                    plannedId: s.plannedWorkoutId)
        }
        summaries = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        days = DoneLifting.byDay(past, isWhole: !found.index.value.truncated, timeZone: zone)
        isFailed = false
    }
}

/// The lifting done on one day beside the plan. Nothing when there was none.
struct DoneLiftingRows: View {
    let sessions: [DoneLifting]
    let open: (String) -> Void

    var body: some View {
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                Text("Lifting done").eyebrow(weight: .bold)
                ForEach(sessions) { row($0) }
            }
            .padding(.top, Tokens.s4)
        }
    }

    private func row(_ s: DoneLifting) -> some View {
        Button { open(s.id) } label: {
            HStack(spacing: Tokens.s5) {
                Image(systemName: "dumbbell.fill").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Text(verbatim: s.lifts.isEmpty ? "Session" : s.lifts).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                    Text(s.facts).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTarget)
            .cardStyle()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("done-lifting-\(s.id)")
    }
}
