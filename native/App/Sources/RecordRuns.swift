// The runs, ski days and the rest beside the workouts of the Record tab: read
// from the account's own endurance reads, apart from the workouts, which never
// wait for them. What the pages show is `RecordList`.
//
// A longer list is read whole, not as its older part, so nothing falls between
// two pages when something was added meanwhile.

import Foundation
import StrengthPresentation
import StrengthReads

@MainActor @Observable
final class RecordRuns {
    private(set) var reads: RunReads.Source?
    /// The account's own time zone: without it no day is named.
    private(set) var zone: TimeZone?
    private(set) var page: Cached<ActivityPage>?
    /// The newest season with a ski day in it.
    private(set) var ski: SkiSeason?
    /// How far back `page` goes. Kept, because it is asked for with every drawing.
    private(set) var reach = RecordList.Reach.reading
    /// Asked, with no answer and nothing saved.
    private(set) var failed = false
    private(set) var olderFailed = false
    private(set) var isLoadingOlder = false
    /// Goes up with every read, so an open page reads again.
    private(set) var reload = 0
    /// Goes up when `page`, `zone` or `reach` may be another.
    private(set) var revision = 0

    /// How many to ask for.
    private var asked = 200
    private var latest = 0
    private var lastRead = LastRead()

    var activities: [Activity] { zone == nil ? [] : page?.value.activities ?? [] }
    /// Older ones are asked for without a tap this far.
    var goesOn: Bool { asked < ActivityListModel.reach }

    /// `isShownAgain`: back in sight, and what was read a moment ago stands.
    func load(_ app: AppModel, isShownAgain: Bool = false) async {
        let key = app.readKey
        if isShownAgain, lastRead.holds(key) { return }
        guard let source = RunReads.source(for: app) else {
            failed = true
            settle()
            return
        }
        reads = source
        reload += 1
        latest += 1
        let mine = latest, asked = asked
        // What this phone saved of the last visit, while the server is asked.
        if page == nil {
            async let savedZone = SavedCopy.of { await source.accountTimeZone() }
            async let savedPage = SavedCopy.of { await source.activities(limit: asked) }
            async let savedDays = SavedCopy.of { await source.skiDays() }
            let (saved, held, days) = await (AccountDay.zone(savedZone), savedPage, savedDays)
            guard mine == latest else { return }
            if page == nil, let saved {
                zone = zone ?? saved
                take(held)
                if ski == nil, let days { ski = SkiSeason.build(days.value, timeZone: saved).first }
            }
        }
        async let zoneAnswer = source.accountTimeZone()
        async let pageAnswer = source.activities(limit: asked)
        async let skiAnswer = source.skiDays()
        let (answer, read) = await (AccountDay.zone(zoneAnswer), pageAnswer)
        guard mine == latest else { return }
        if let answer, answer != zone {
            zone = answer
            settle()
        }
        // A longer list has come meanwhile: this one is a part of it.
        if asked == self.asked {
            if let read {
                take(read)
                olderFailed = false
            } else if var held = page {
                held.stale = held.stale ?? .offline
                page = held
            }
        }
        if failed != (zone == nil || page == nil) || reach == .reading {
            failed = zone == nil || page == nil
            settle()
        }
        lastRead.keep(key)
        if let days = await skiAnswer, mine == latest, let zone { ski = SkiSeason.build(days.value, timeZone: zone).first }
    }

    /// Reads further back. `all`: a search or a year is not looked for a page at a time.
    func older(_ app: AppModel, all: Bool) async {
        guard let reads, let page, page.value.hasOlder != false, !isLoadingOlder else { return }
        isLoadingOlder = true
        olderFailed = false
        let next = all && goesOn ? ActivityListModel.reach : ActivityListModel.more(than: asked), before = latest, count = page.value.activities.count
        let read = await reads.activities(limit: next)
        if let read { take(read) }
        // Something further back, or the word that there is nothing.
        if let now = self.page?.value, read != nil, now.activities.count > count || now.hasOlder != true { asked = next } else { olderFailed = true }
        isLoadingOlder = false
        // The newest ones were asked for again meanwhile, and that answer was let go.
        if before != latest { await load(app) }
    }

    private func take(_ read: Cached<ActivityPage>?) {
        guard let read else { return }
        page = read.laid(over: page)
        settle()
    }

    private func settle() {
        reach = .of(zone == nil ? nil : page?.value, failed: failed)
        revision += 1
    }
}
