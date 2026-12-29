// Keeps the files of the widgets beside "Next workout" (StrengthPresentation's
// GlanceSheet): this week, the next race, last night and the last route. Read
// after Today was, after a Garmin sync and after a race changed; one after the
// other, never while a workout is open, and nothing on screen waits for it. A
// widget is drawn again only when its own file changed.

import CoreBridge
import ErrorReports
import Foundation
import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import StrengthUI
import WidgetKit

@MainActor
final class ShelfKeeper {
    private let shelf = GlanceShelf.shared ?? GlanceShelf(directory: AppModel.dataDirectory)
    private var work: Task<Void, Never>?
    private var last: (key: String, at: Date)?

    /// The same again within ten minutes is no news.
    func soon(_ model: AppModel) {
        let key = "\(news(model))|\(RaceNews.count)"
        if let last, last.key == key, Date().timeIntervalSince(last.at) < 600 { return }
        work?.cancel()
        work = Task { [weak self, weak model] in
            // Behind Today's own reads.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, let model else { return }
            if await self.gather(model) { self.last = (key, Date()) }
        }
    }

    /// A sync brought something, perhaps in the background: inside the time that sync was given.
    func synced(_ model: AppModel) async { _ = await gather(model) }

    /// Another account's files go before this one's are made.
    func opened(_ owner: String, _ reporter: ErrorReporter) {
        do { guard try shelf.keepOnly(owner: owner) else { return } } catch { report(reporter, "clear_glance_sheets") }
        work?.cancel()
        last = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// GlanceKeeper draws every widget again after this.
    func forget(_ reporter: ErrorReporter) {
        work?.cancel()
        last = nil
        do { try shelf.deleteAll() } catch { report(reporter, "clear_glance_sheets") }
    }

    private func news(_ model: AppModel) -> String {
        "\(model.readKey)|\(model.settings.distance.rawValue)|\(model.settings[SettingKeys.weekStartsOn])"
    }

    private func report(_ reporter: ErrorReporter, _ read: String) {
        reporter.report(ErrorEvents.failedRead(read: read, status: nil, code: nil))
    }

    // MARK: gathering

    /// One gathering: whose, and by whose calendar.
    private struct Round {
        let model: AppModel
        let account: Account
        let reads: RunReads.Source
        let zone: TimeZone
        let now: Date
        var today: String { AccountDay(now, zone).today }
        @MainActor var weekStartsOn: Int { model.settings[SettingKeys.weekStartsOn] }
    }

    /// False when it was cut short.
    private func gather(_ model: AppModel) async -> Bool {
        guard let account = model.account, let reads = RunReads.source(for: model),
              let zone = AccountDay.zone(await reads.accountTimeZone()) else { return false }
        let round = Round(model: model, account: account, reads: reads, zone: zone, now: TrendsTab.now)
        let parts: [@MainActor (Round) async -> Void] = [week, races, night, route]
        for part in parts {
            guard goesOn(round) else { return false }
            await part(round)
        }
        return goesOn(round)
    }

    private func goesOn(_ r: Round) -> Bool { !Task.isCancelled && r.model.account === r.account && r.model.activeSession == nil }

    /// Only a fresh answer is written: a saved copy is no newer than the file, which says its own age.
    private func week(_ r: Round) async {
        guard let history = await r.reads.runHistory(today: r.today), history.stale == nil else { return }
        let ski = await r.reads.skiDays(), workouts = await self.workouts(r)
        guard let part = GlanceWeek.build(history.value, workouts: workouts, ski: ski?.value, timeZone: r.zone, startsOn: r.weekStartsOn) else { return }
        save(part, r)
    }

    /// Finished since the week began, by this phone's log and the server's. nil: not known.
    private func workouts(_ r: Round) async -> Int? {
        let sessions: [SessionSummary]
        if let record = await r.account.localRows(refreshing: false, online: r.model.isOnline)?.record() {
            sessions = record.value.sessions
        } else {
            guard let page = await r.account.reads.recentSessions(), page.stale == nil else { return nil }
            sessions = SessionHistory.merged(page.value, log: (try? r.account.log.all()) ?? [], readAt: page.fetchedAt)
        }
        guard let first = ProgramWeek.dates(r.today, startsOn: r.weekStartsOn).first else { return nil }
        return sessions.filter { s in
            guard s.endedAt != nil, let at = Dates.instant(s.startedAt) else { return false }
            return (first...r.today).contains(Dates.localDate(at, r.zone))
        }.count
    }

    private func races(_ r: Round) async {
        guard let desk = r.reads as? any RaceReads, let entries = await desk.races(), entries.stale == nil else { return }
        let today = r.today
        var headlines: [String: String] = [:]
        // The race the widget leads with, in the words the race page and Today have for it.
        let lead = GlanceRaces.face(GlanceSheet(owner: r.account.ownerId, readOn: today, zone: r.zone, part: .build(entries.value, today: today)), on: today)
        if case .face(let face) = lead, case .race(let id) = face.place, let reads = r.reads as? any OnTrackReads, let data = await reads.buildUp(today: today), data.stale == nil {
            let facts = OnTrackFacts(data: data.value, today: today, timeZone: r.zone, weekStartsOn: r.model.settings[SettingKeys.weekStartsOn], raceId: id,
                                     choice: UserDefaults.standard.string(forKey: "on-track-beside") ?? "")
            if let made = await OnTrack.make(facts), made.isForToday { headlines[id] = made.headline }
        }
        save(GlanceRaces.build(entries.value, today: today, onTrack: headlines), r)
    }

    private func night(_ r: Round) async {
        // The Body page's own question, or its saved answer would be written over with a shorter one.
        let day = AccountDay(r.now, r.zone)
        let weighed = r.now.addingTimeInterval(-Double(BodyInsights.daysRead) * 86_400).ISO8601Format()
        guard let read = await r.reads.wellness(since: day.adding(1 - BodyInsights.daysRead), weighedSince: weighed), read.stale == nil else { return }
        save(GlanceNight.build(read.value, today: r.today), r)
    }

    private func route(_ r: Round) async {
        guard let page = await r.reads.activities(limit: 30), page.stale == nil else { return }
        let all = GlanceRoute.candidates(page.value)
        // A run without a line is passed over; three in a row are enough to ask about.
        for a in all.prefix(3) {
            guard goesOn(r), let detail = await r.reads.activity(id: a.id) else { return }
            if let part = GlanceRoute.build(detail.value, today: r.today, timeZone: r.zone) { return save(part, r) }
        }
        // One that was taken away is not shown any longer.
        guard goesOn(r), let kept = shelf.read(GlanceRoute.self), !all.contains(where: { $0.id == kept.part.id }) else { return }
        do { try shelf.delete(GlanceRoute.self) } catch { report(r.model.reporter, "clear_glance_sheets") }
        WidgetCenter.shared.reloadTimelines(ofKind: GlanceRoute.file)
    }

    private func save<Part: GlancePart>(_ part: Part, _ r: Round) {
        guard goesOn(r) else { return }
        do {
            if try shelf.write(GlanceSheet(owner: r.account.ownerId, readOn: r.today, zone: r.zone, part: part)) {
                WidgetCenter.shared.reloadTimelines(ofKind: Part.file)
            }
        } catch { report(r.model.reporter, "save_glance_sheets") }
    }
}
