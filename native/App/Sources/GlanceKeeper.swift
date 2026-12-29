// Keeps the snapshot the widgets and Siri's answers read (StrengthPresentation's
// GlanceSnapshot): written when Today is read and when a workout begins or ends,
// deleted at sign-out and when another account opens.

import CoreBridge
import ErrorReports
import Foundation
import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import WidgetKit

@MainActor
final class GlanceKeeper {
    /// Shared with the widgets where the app group is held; else this app's own.
    nonisolated static let file = GlanceFile.shared ?? GlanceFile(directory: AppModel.dataDirectory)

    /// What Today showed when it asked. The same again within ten minutes is no news.
    struct Shown: Equatable {
        var owner: String
        var day: String
        var week: [String]
        var unit: LoadUnit
        var weekStartsOn: Int
        var plan: TodayPlan
        var lifts: [ResolvedPrescription]
        var finished: Set<String>
        /// nil: no answer about the running yet.
        var runs: RunningPlanState?
        var today: PlanToday?
        var isHoldAsked: Bool
        /// nil: no answer yet.
        var recorded: [String: [DoneActivity]]?
        /// The long run Today asks about.
        var fuel: FuelRun?
    }

    /// The files of the other widgets.
    let shelf = ShelfKeeper()
    private var work: Task<Void, Never>?
    private var last: (shown: Shown, at: Date)?
    /// What Today last showed, to start from when a plan is changed elsewhere.
    private var asked: Shown?

    /// Today was read. The days after it are read here, and nothing on screen waits for them.
    func soon(_ model: AppModel, _ shown: Shown) {
        shelf.soon(model)
        asked = shown
        if let last, last.shown == shown, Date().timeIntervalSince(last.at) < 600 { return }
        work?.cancel()
        work = Task { [weak self, weak model] in
            // The lifting, the runs and the watch's record arrive one after the other.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, let model else { return }
            await self.keep(model, shown)
        }
    }

    /// A plan was changed here, on any day: read again now, whatever Today showed.
    func planChanged(_ model: AppModel) {
        last = nil
        work?.cancel()
        guard let before = asked, before.owner == model.account?.ownerId, before.day == model.localDate else { return }
        work = Task { [weak self, weak model] in
            // An edit is often one of several.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, let model else { return }
            var shown = before
            shown.lifts = [] // From before the change.
            if shown.runs != nil, let now = await RunReads.source(for: model)?.runningPlan(week: 0)?.value, now != shown.runs {
                shown.runs = now
                shown.today = PlanToday.build(now, day: shown.day, picture: nil)
                shown.isHoldAsked = false
            }
            guard !Task.isCancelled else { return }
            await self.keep(model, shown)
        }
    }

    /// A workout began or ended here: said at once, from this phone's own log.
    func session(_ model: AppModel) {
        guard var s = Self.file.read(), s.owner == model.account?.ownerId else { return }
        s.session(open(model), finished: model.finishedHere(readAt: nil))
        save(s, model)
    }

    /// Another account's snapshot goes before this one's is made.
    func opened(_ owner: String, _ reporter: ErrorReporter) {
        if let s = Self.file.read(), s.owner != owner { forget(reporter) }
        shelf.opened(owner, reporter)
    }

    func forget(_ reporter: ErrorReporter) {
        work?.cancel()
        last = nil
        asked = nil
        shelf.forget(reporter)
        do { try Self.file.delete() } catch {
            reporter.report(ErrorEvents.failedRead(read: "clear_glance", status: nil, code: nil))
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: gathering

    private func keep(_ model: AppModel, _ shown: Shown) async {
        guard let account = model.account, account.ownerId == shown.owner,
              let from = shown.week.first, let end = shown.week.last.flatMap(Dates.dayNumber) else { return }
        var through = end + 7
        var runWeeks: [RunningPlanState] = []
        if let runs = shown.runs {
            let source = RunReads.source(for: model)
            runWeeks = [runs]
            if let next = await source?.runningPlan(week: 1)?.value { runWeeks.append(next) }
            // A week that starts before Monday begins in the plan's week before.
            if from < runs.weekStart, let before = await source?.runningPlan(week: -1)?.value { runWeeks.append(before) }
            // Two weeks of runs are read, so nothing is said past them.
            if let monday = Dates.dayNumber(runs.weekStart) { through = min(through, monday + 13) }
        }
        let to = Dates.day(fromNumber: through)
        guard let ahead = await plan(account, model, from: from, to: to, shown) else { return }
        // Another account, or a newer read, is not this one's to write over.
        guard !Task.isCancelled, model.account === account else { return }

        let kept = Self.file.read().flatMap { $0.owner == shown.owner ? $0 : nil }
        let finished = model.finishedHere(readAt: ahead.readAt)
        var days: [GlanceDay] = []
        for n in (Dates.dayNumber(from) ?? through)...through {
            let day = Dates.day(fromNumber: n), old = kept?.day(day)
            var d = GlanceDay(day: day, runs: old?.runs ?? [], recorded: old?.recorded ?? [], isRunUnread: old?.isRunUnread ?? false)
            d.lifting = ahead.plan.workouts.filter { $0.scheduledDate == day }
                .map { workout($0, ahead, finished, shown.unit) }
            if shown.runs?.live == nil, shown.runs != nil { d.runs = [] }
            // A week that gave no answer keeps what was known of it.
            if let state = runWeeks.first(where: { $0.covers(day) }) {
                let isToday = day == shown.day
                let said = isToday ? shown.today : PlanToday.build(state, day: day, picture: nil)
                d.runs = (said.map(GlanceRun.today) ?? []).map { planned -> GlanceRun in
                    var run = planned
                    if isToday, !shown.isHoldAsked { run.asksFirst = true }
                    return run
                }
                d.isRunUnread = said?.unread != nil
            }
            if let recorded = shown.recorded { d.recorded = (recorded[day] ?? []).map { $0.word.lowercased() } }
            days.append(d)
        }
        last = (shown, Date())
        save(GlanceSnapshot(owner: shown.owner, savedAt: Date(), from: from, through: to, weekStartsOn: shown.weekStartsOn,
                            hasProgram: !ahead.plan.programNames.isEmpty, days: days, open: open(model),
                            fuel: GlanceFuel(shown.fuel)), model)
    }

    private struct Ahead {
        var plan: TodayPlan
        var readAt: Date
        var lifts: [String: [ResolvedPrescription]]
    }

    /// This week and the next, and what is on the coming days. nil: no answer, and the snapshot stays as it is.
    private func plan(_ account: Account, _ model: AppModel, from: String, to: String, _ shown: Shown) async -> Ahead? {
        if let rows = await account.localRows(refreshing: false, online: model.isOnline),
           let week = await rows.week(from: from, to: to) {
            return Ahead(plan: week.value.plan, readAt: week.fetchedAt, lifts: week.value.prescriptions)
        }
        guard let read = await account.reads.week(from: from, to: to) else { return nil }
        var lifts = Dictionary(grouping: shown.lifts, by: \.plannedWorkoutId)
        let coming = read.value.workouts.filter { w in
            guard let day = w.scheduledDate, day >= shown.day, w.skippedAt == nil, lifts[w.id] == nil else { return false }
            return (w.exerciseCount ?? 1) > 0
        }
        // Read ahead for the next four; a later one is named without its lifts.
        for w in coming.prefix(4) {
            guard !Task.isCancelled else { return nil }
            lifts[w.id] = await account.reads.prescriptions(plannedWorkoutId: w.id)?.value
        }
        return Ahead(plan: read.value, readAt: read.fetchedAt, lifts: lifts)
    }

    private func workout(_ w: PlannedWorkout, _ ahead: Ahead, _ finished: Set<String>, _ unit: LoadUnit) -> GlanceWorkout {
        let state: GlanceWorkout.State = ahead.plan.doneWorkoutIds.contains(w.id) ? .done
            : finished.contains(w.id) ? .doneOnPhone
            : w.skippedAt != nil ? .skipped
            : (w.exerciseCount ?? 1) == 0 ? .draft : .planned
        let lifts = buildEntries(ahead.lifts[w.id] ?? [], equipment: [:]).map { entry in
            GlanceLift(name: entry.name, rows: entry.brackets.map { (words: schemeText($0, unit: unit), isWarmup: $0.setType == .warmup) })
        }
        return GlanceWorkout(id: w.id, title: DayTitle.of(w.label, index: w.dayIndex), state: state, lifts: lifts)
    }

    private func open(_ model: AppModel) -> GlanceOpen? {
        model.activeSession.map { GlanceOpen(title: SessionPage.title(session: $0.id, label: $0.label, lifts: []), day: OpenSessions.localDay(of: $0.startedAt) ?? model.localDate) }
    }

    private func save(_ s: GlanceSnapshot, _ model: AppModel) {
        if let old = Self.file.read(), old.says(sameAs: s) { return }
        do { try Self.file.write(s) } catch {
            model.reporter.report(ErrorEvents.failedRead(read: "save_glance", status: nil, code: nil))
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "next-workout")
    }
}
