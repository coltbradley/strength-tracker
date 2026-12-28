import CoreBridge
import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

/// PROGRAM (pwa/src/screens/Plan.tsx, read side): any coach drafts waiting
/// for a yes or no, then this week day by day with the selected day's work, or
/// the month round it (ProgramMonthView.swift).
/// Each day opens the plan editor (DayEditorView); an empty date can be
/// planned from scratch or from a saved workout. A running coach's plan sits
/// under the lifting (RunningPlanViews.swift) and never holds it up.
struct ProgramView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @State private var drafts: [CoachDraft] = []
    @State private var plan: Cached<TodayPlan>?
    @State private var selected: String = AppModel.today()
    @State private var rx: [String: [ResolvedPrescription]] = [:]
    /// `rx` is the synced rows' (ST-167): all of the week, and not to be kept
    /// beside days read from the server.
    @State private var rxIsLocal = false
    /// Days whose exercises gave neither an answer nor a saved copy.
    @State private var missing: Set<String> = []
    /// The last load to start, so an earlier one's answer is not shown over it.
    @State private var latest = 0
    @State private var lastRead = LastRead()
    @State private var loading = true
    @State private var editingDay: PlannedWorkout?
    @State private var pickingTemplate = false
    @State private var planError: String?
    @State private var running = RunningPlanSide()
    @State private var showWeek = false
    @State private var shows = ProgramShows.saved
    @State private var month = ProgramMonthSide()
    @State private var lifted = DoneLiftingSide()
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The days whose plan is held or on its way.
    @State private var daysShown: [String] = []
    /// The days `plan` is an answer about: a week's stands while its month is read.
    @State private var held: ClosedRange<String>?
    @State private var planRead = LastRead()
    /// The drafts on screen are from before a read that failed.
    @State private var draftsAreOld = false
    @State private var opened: FinishedDay?

    private var weekStartsOn: Int { model.settings[SettingKeys.weekStartsOn] }

    /// Weeks from this one: 1 is next week.
    private var weeksAway: Int { ProgramWeek.away(selected, today: model.localDate, startsOn: weekStartsOn) ?? 0 }

    /// The chosen day's week.
    var week: [String] { ProgramWeek.dates(selected, startsOn: weekStartsOn) }

    /// The weeks its month lies in.
    private var monthDays: [String] { ProgramMonth.dates(selected, startsOn: weekStartsOn) }

    private var isMonth: Bool { shows == .month }

    private var shownDays: [String] { isMonth ? monthDays : week }

    /// Whose days are shown, and which.
    private var shownKey: String { "\(model.account?.ownerId ?? "")|\(shownDays.first ?? "")|\(shownDays.last ?? "")" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                if let draft = running.week(device: model.localDate)?.draft {
                    RunningPlanDraftCard(draft: draft) { running.importing = true }
                        .padding(.top, Tokens.s9)
                }
                ForEach(drafts) { d in
                    DraftCard(draft: d) { await planChanged() }
                }
                if draftsAreOld, !drafts.isEmpty {
                    Text("Couldn’t check your coach’s drafts just now.").font(Words.note).foregroundStyle(Theme.textDim)
                }
                VStack(alignment: .leading, spacing: Tokens.s3) {
                    title
                    if isMonth { monthSwitch } else { weekSwitch }
                    if !isMonth, let name = programName { Text(name).font(Words.heading).foregroundStyle(Theme.text) }
                }
                .padding(.top, drafts.isEmpty ? Tokens.s8 : 0)
                if let stale = plan?.stale, let at = plan?.fetchedAt {
                    StaleNote(stale: stale, asOf: at)
                } else if isMonth, let beside = month.held(monthDays)?.answer, let stale = beside.stale {
                    StaleNote(stale: stale, asOf: beside.fetchedAt)
                } else if let stale = lifted.found?.stale, let at = lifted.found?.fetchedAt {
                    StaleNote(stale: stale, asOf: at)
                }
                if isMonth {
                    ProgramMonthGrid(month: month.month(monthFacts), selected: selected, pick: choose, turn: turn) { dayDetails }
                } else {
                    dayChips
                    dayDetails
                }
                if let planError { Text(planError).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                TrainingWeekRow { showWeek = true }
                RunningPlanSection(running: running, days: week, away: weeksAway, showsRuns: !isMonth)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Tokens.s9)
        }
        .refreshable {
            // Its own task: the lifting is refreshed when the lifting is.
            Task { await running.load(model, days: runDays) }
            Task { await loadMonth() }
            Task { await lifted.load(model, shownDays, refreshing: true) }
            await load(refreshing: true)
        }
        .task(id: model.localDate) {
            show(askedDay() ?? model.localDate)
            await load()
        }
        .task(id: selected) { await loadRx() }
        // A widget's next workout opens its own day.
        .onChange(of: tabIsShown ? Asks.shared.place : nil) {
            if let asked = askedDay(), show(asked) { reloadWeek() }
        }
        .onChange(of: model.localRevision) {
            reloadWeek()
            Task { await loadMonth(ifNeeded: true) }
            Task { await lifted.load(model, shownDays, ifNeeded: true) }
        }
        // A session started or finished, or another tab came back to this one.
        .onChange(of: model.activeSession?.id) {
            reloadWeek()
            Task { await lifted.load(model, shownDays, ifNeeded: true) }
        }
        // The same day, in its week or in its month.
        .onChange(of: shows) {
            shows.save()
            if show(selected) { reloadWeek() }
        }
        .onChange(of: weekStartsOn) { if show(selected) { reloadWeek() } }
        .task(id: isMonth ? shownKey : "") { await loadMonth(ifNeeded: true) }
        .onChange(of: tabIsShown) { _, isShown in
            guard isShown else { return }
            Task { await running.load(model, days: runDays, isShownAgain: true) }
            Task { await loadMonth(ifNeeded: true) }
            Task { await lifted.load(model, shownDays, ifNeeded: true) }
            if !lastRead.holds(model.readKey) { Task { await load() } }
        }
        .task(id: shownKey) { await lifted.load(model, shownDays, ifNeeded: true) }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)") { await running.load(model, days: runDays) }
        .modifier(RunningPlanSheets(running: running) { Task { await loadMonth() } })
        .sheet(isPresented: $showWeek) { TrainingWeekSheet() }
        .sheet(item: $opened) { FinishedSessionSheet(day: $0) }
        .sheet(item: $editingDay) { w in
            DayEditorView(workout: w) { await refresh(w.id) }
        }
        .sheet(isPresented: $pickingTemplate) {
            TemplatePicker(date: selected, programId: weekWorkouts.first?.programId) { await planChanged() }
        }
    }

    /// The day asked for from outside, taken once.
    private func askedDay() -> String? {
        guard case .program(let day)? = Asks.shared.place else { return nil }
        Asks.shared.place = nil
        return ProgramWeek.away(day, today: model.localDate, startsOn: weekStartsOn) == nil ? nil : day
    }

    /// The days the coach's runs are listed for. The month reads its own.
    private var runDays: [String] { isMonth ? [] : week }

    /// Puts a day on screen, with its week or its month. True when days are shown that are to be read.
    @discardableResult
    private func show(_ day: String) -> Bool {
        selected = day
        let days = shownDays
        guard days != daysShown, let first = days.first, let last = days.last else { return false }
        daysShown = days
        running.show(runDays)
        if let held, held.contains(first), held.contains(last), planRead.holds(model.readKey) { return false }
        // Another week's days are not this one's: nothing shows until they are read.
        // A day that was read stays while the rest of its month is.
        loading = true
        if held?.contains(day) != true {
            plan = nil
            held = nil
            rx = [:]
            missing = []
        }
        planError = nil
        return true
    }

    /// A day of the month's grid. One of a neighbour opens that month.
    private func choose(_ day: String) {
        planError = nil
        if show(day) { reloadWeek() }
    }

    /// A month on, or back: today in its own month, else the first.
    private func turn(_ by: Int) {
        guard let first = ProgramMonth.first(ofMonth: by, from: selected) else { return }
        choose(ProgramMonth.isSame(first, model.localDate) ? model.localDate : first)
    }

    private func loadMonth(ifNeeded: Bool = false) async {
        if isMonth { await month.load(model, monthDays, ifNeeded: ifNeeded) }
    }

    private func open(_ w: PlannedWorkout) async {
        guard let account = model.account else { return }
        let rows = await account.localRows(refreshing: false, online: model.isOnline)
        guard let s = await account.finishedSession(w.id, rows) else {
            planError = "Couldn’t open this session just now. Try again, or look in Record."
            return
        }
        planError = nil
        opened = FinishedDay(summary: s, title: DayTitle.of(w.label, index: w.dayIndex), sets: nil)
    }

    private func reloadWeek() {
        Task {
            await loadWeek()
            await loadRx(again: true)
        }
    }

    /// The chosen week's own, when a month is held.
    private var weekWorkouts: [PlannedWorkout] {
        let week = Set(self.week)
        return (plan?.value.workouts ?? []).filter { week.contains($0.scheduledDate ?? "") }
    }

    /// The program of the week, when there is one to name.
    var programName: String? {
        guard let plan else { return nil }
        return weekWorkouts.first.flatMap { plan.value.programNames[$0.programId] } ?? plan.value.programNames.values.sorted().first
    }

    /// After an edit: drop this day's rows and read the week again.
    func refresh(_ id: String) async {
        rx[id] = nil
        await planChanged()
    }

    /// A plan was written here. The widgets and Siri are to say it too.
    private func planChanged() async {
        model.glance.planChanged(model)
        await load()
    }

    /// createPlannedWorkout: a dated, empty day in the newest confirmed
    /// program (or a new confirmed one), then straight into its editor.
    func planDay() async {
        guard let account = model.account else { return }
        let intent = "manual:\(selected):"
        let op = PlanOperations.id(owner: account.ownerId, intent: intent)
        do {
            let made = try await account.plans.createDay(ownerId: account.ownerId, operationId: op, programId: nil, label: nil,
                                                         scheduledDate: selected, isTemplate: false, prescriptions: [])
            PlanOperations.done(owner: account.ownerId, intent: intent)
            planError = nil
            await planChanged()
            editingDay = plan?.value.workouts.first { $0.id == made.plannedWorkoutId }
        } catch {
            planError = error.localizedDescription
        }
    }

    // MARK: data

    func workouts(on date: String) -> [PlannedWorkout] {
        (plan?.value.workouts ?? []).filter { $0.scheduledDate == date }
    }

    /// Done to the server, or finished on this phone and not confirmed yet.
    func isDone(_ w: PlannedWorkout) -> Bool {
        plan?.value.doneWorkoutIds.contains(w.id) == true || model.finishedHere(readAt: plan?.fetchedAt).contains(w.id)
    }

    /// Its day has passed. A draft is never missed.
    func isMissed(_ w: PlannedWorkout) -> Bool {
        !isDone(w) && w.skippedAt == nil && (w.exerciseCount ?? 1) > 0 && (w.scheduledDate ?? "") < model.localDate
    }

    var summary: String {
        let shown = isMonth ? (plan?.value.workouts ?? []).filter { ProgramMonth.isSame($0.scheduledDate ?? "", selected) } : weekWorkouts
        let days = shown.filter { ($0.exerciseCount ?? 1) > 0 }
        let done = days.filter(isDone).count
        let skipped = days.filter { !isDone($0) && $0.skippedAt != nil }.count
        let missed = days.filter(isMissed).count
        let plan = PlanWords.week(done: done, toGo: days.count - done - skipped - missed, missed: missed, skipped: skipped)
        let week = Set(self.week), day = selected
        return DoneLifting.summary(plan, besidePlan) { isMonth ? ProgramMonth.isSame($0, day) : week.contains($0) }
    }

    func load(refreshing: Bool = false) async {
        guard let account = model.account else { return }
        let key = model.readKey
        defer { if !Task.isCancelled { lastRead.keep(key) } }
        await loadWeek(refreshing: refreshing)
        await loadRx(again: true)
        do {
            drafts = try await account.drafts.drafts(ownerId: account.ownerId, today: model.localDate)
            draftsAreOld = false
        } catch {
            draftsAreOld = true
        }
    }

    /// The week or the month from the synced rows when they answer, or from the server.
    private func loadWeek(refreshing: Bool = false) async {
        let days = shownDays
        guard let account = model.account, let from = days.first, let to = days.last else { return }
        let key = model.readKey
        loading = true
        latest += 1
        let mine = latest
        // A read that was overtaken leaves this to the one that overtook it.
        defer { if mine == latest { loading = false } }
        // The first look at a week is the copy this phone saved, while the server is asked.
        if held.map({ $0.contains(from) && $0.contains(to) }) != true, let saved = account.reads.savedWeek(from: from, to: to) {
            plan = saved
            held = from...to
            // Of a month, only the chosen day's exercises are on screen.
            for w in saved.value.workouts where rx[w.id] == nil && (!isMonth || w.scheduledDate == selected) {
                rx[w.id] = account.reads.savedPrescriptions(plannedWorkoutId: w.id)?.value
            }
        }
        if let rows = await account.localRows(refreshing: refreshing, online: model.isOnline),
           let answer = await rows.week(from: from, to: to, saving: account.cache) {
            guard mine == latest else { return }
            held = from...to
            planRead.keep(key)
            plan = Cached(value: answer.value.plan, fetchedAt: answer.fetchedAt, stale: answer.stale)
            rx = answer.value.prescriptions
            rxIsLocal = true
            return
        }
        guard mine == latest else { return }
        let read = await account.reads.week(from: from, to: to)
        guard mine == latest else { return }
        if let read {
            plan = read
            held = from...to
            planRead.keep(key)
        } else if let old = plan, held?.contains(selected) == true {
            plan = Cached(value: old.value, fetchedAt: old.fetchedAt, stale: old.stale ?? (model.isOnline ? .refused("no answer") : .offline))
        } else {
            plan = nil
            held = nil
        }
        if rxIsLocal {
            rx = [:]
            rxIsLocal = false
            await loadRx()
        }
    }

    /// The chosen day's exercises. `again` reads what is already held once more;
    /// other days are dropped then, and read when they are opened.
    func loadRx(again: Bool = false) async {
        guard let reads = model.account?.reads, !rxIsLocal else { return }
        let days = workouts(on: selected)
        if again { rx = rx.filter { id, _ in days.contains { $0.id == id } } }
        for w in days where again || rx[w.id] == nil {
            if rx[w.id] == nil { rx[w.id] = reads.savedPrescriptions(plannedWorkoutId: w.id)?.value }
            if let r = await reads.prescriptions(plannedWorkoutId: w.id) {
                rx[w.id] = r.value
                missing.remove(w.id)
            } else if rx[w.id] == nil {
                missing.insert(w.id)
            }
        }
    }

    // MARK: pieces

    private var title: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.s4)) : AnyLayout(HStackLayout(spacing: Tokens.s8))
        return layout {
            Text("Program").font(Typeface.sans(30, .heavy, relativeTo: .largeTitle)).tracking(30 * Tokens.trackTight)
                .foregroundStyle(Theme.text).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
            Picker("Show", selection: $shows) {
                Text("Week").tag(ProgramShows.week)
                Text("Month").tag(ProgramShows.month)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 200, minHeight: Theme.minTarget)
            .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
            .accessibilityIdentifier("program-shows")
        }
    }

    /// The chosen day: its workouts, or the ways to plan one.
    @ViewBuilder private var dayDetails: some View {
        if isMonth {
            ForEach(month.held(monthDays)?.answer.value.races.filter { $0.eventOn == selected } ?? []) { race in
                Label { Text(verbatim: "Race: \(race.name)") } icon: { Image(systemName: "flag.checkered") }
                    .font(Words.heading).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("month-race")
            }
        }
        ForEach(workouts(on: selected)) { w in dayCard(w) }
        if plan == nil, loading { ProgressView().frame(maxWidth: .infinity) }
        if workouts(on: selected).isEmpty, plan != nil || !loading {
            let nothing = (isMonth ? monthRuns != nil : running.speaks(on: selected)) ? "No lifting" : "Nothing"
            Text(plan == nil && !loading ? "Couldn’t load this \(isMonth ? "month" : "week"). Pull down to try again." : "\(nothing) planned on \(Self.short(selected)).")
                .font(Words.body).foregroundStyle(Theme.textDim)
            FlowLayout(spacing: Tokens.s4) {
                Button("Plan a workout") { Task { await planDay() } }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 17)).fixedSize()
                    .accessibilityIdentifier("plan-day")
                Button("Use a saved workout") { pickingTemplate = true }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 17)).fixedSize()
                    .accessibilityIdentifier("plan-from-template")
            }
        }
        if isMonth, let day = monthRuns { PlannedDayRow(day: day, today: running.day(device: model.localDate)) }
        DoneLiftingRows(sessions: besidePlan[selected] ?? []) { id in
            if let s = lifted.summaries[id] { opened = FinishedDay(summary: s, title: lifted.title(s), sets: nil) }
        }
        if lifted.isFailed {
            Text("Couldn’t read your finished sessions. Pull down to try again.").font(Words.note).foregroundStyle(Theme.textDim)
        }
        if isMonth { monthBeside }
    }

    /// Finished lifting that no planned day on screen stands for.
    private var besidePlan: [String: [DoneLifting]] {
        let days = shownDays
        let planned = (plan?.value.workouts ?? []).filter { days.contains($0.scheduledDate ?? "") }.map(\.id)
        return DoneLifting.besidePlan(lifted.days, on: days, planned: isRead(days) ? Set(planned) : nil)
    }

    /// What was recorded on the chosen day, and what of the month could not be read.
    @ViewBuilder private var monthBeside: some View {
        DoneActivityRows(items: month.held(monthDays)?.done[selected] ?? [], source: month.source, zone: month.zone, title: "Recorded")
        if plan != nil, !loading, !isRead(monthDays) {
            Text("Couldn’t load the whole month. Pull down to try again.").font(Words.note).foregroundStyle(Theme.textDim)
        }
        if month.isFailed(monthDays) {
            Text("Couldn’t read this month’s runs and races. Pull down to try again.").font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    private func isRead(_ days: [String]) -> Bool {
        guard let held, let from = days.first, let to = days.last else { return false }
        return held.contains(from) && held.contains(to)
    }

    /// The coach's runs on the chosen day, as the week lists them.
    private var monthRuns: PlanWeekDay? {
        let today = running.day(device: model.localDate)
        let state = RunningPlanState(today: today, weekStart: Dates.weekStart(selected) ?? selected, live: running.answer?.value.live,
                                     runs: month.held(monthDays)?.answer.value.runs ?? [])
        return ShownRuns.build([selected], from: [state], today: today).days.first
    }

    private var monthFacts: ProgramMonth.Facts {
        let beside = month.held(monthDays)
        let unread = Set((running.answer?.value.live?.unreadable ?? []).compactMap(\.on))
        return ProgramMonth.Facts(
            day: selected, startsOn: weekStartsOn, today: model.localDate,
            lifts: (plan?.value.workouts ?? []).compactMap { w in
                w.scheduledDate.map { ProgramMonth.Lift(date: $0, title: DayTitle.of(w.label, index: w.dayIndex), work: work(w)) }
            },
            read: held, runs: beside?.answer.value.runs ?? [], unread: unread, done: beside?.done ?? [:],
            lifted: besidePlan, races: beside?.answer.value.races ?? [], phases: beside?.answer.value.phases ?? [])
    }

    /// The month by name between its two arrows, and what it holds.
    private var monthSwitch: some View {
        HStack(spacing: Tokens.s2) {
            VStack(alignment: .leading, spacing: 0) {
                Text(ProgramMonth.name(selected)).font(Words.heading).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("program-month")
                if !summary.isEmpty { Text(summary).font(Words.note).foregroundStyle(Theme.textDim) }
            }
            Spacer(minLength: 0)
            if !ProgramMonth.isSame(selected, model.localDate) {
                Button("Today") { choose(model.localDate) }.buttonStyle(LinkButtonStyle()).accessibilityIdentifier("month-today")
            }
            arrow("chevron.left", "Month before", "month-before") { turn(-1) }
            arrow("chevron.right", "Month after", "month-after") { turn(1) }
        }
    }

    /// The week by name between its two arrows, and what it holds.
    var weekSwitch: some View {
        HStack(spacing: Tokens.s2) {
            VStack(alignment: .leading, spacing: 0) {
                Text(PlanWords.weekName(weeksAway, from: Self.short(week.first ?? model.localDate))).font(Words.heading).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("program-week")
                if !summary.isEmpty { Text(summary).font(Words.note).foregroundStyle(Theme.textDim) }
            }
            Spacer(minLength: 0)
            if weeksAway != 0 {
                Button("Today") { move(to: 0) }.buttonStyle(LinkButtonStyle()).accessibilityIdentifier("week-today")
            }
            arrow("chevron.left", "Week before", "week-before") { move(to: weeksAway - 1) }
            arrow("chevron.right", "Week after", "week-after") { move(to: weeksAway + 1) }
        }
    }

    private func arrow(_ symbol: String, _ name: String, _ id: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.key, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    private func move(to away: Int) {
        let first = ProgramWeek.dates(model.localDate, startsOn: weekStartsOn, away: away).first
        if show(away == 0 ? model.localDate : first ?? model.localDate) { reloadWeek() }
    }

    private func mark(_ date: String) -> PlanDayMark {
        PlanDayMark.of(workouts(on: date).map(work), on: date, today: model.localDate)
    }

    private func work(_ w: PlannedWorkout) -> PlanDayMark.Work {
        .init(isDone: isDone(w), isSkipped: w.skippedAt != nil, isDraft: (w.exerciseCount ?? 1) == 0)
    }

    var dayChips: some View {
        HStack(spacing: Tokens.s3) {
            ForEach(week, id: \.self) { d in
                Button {
                    selected = d
                    planError = nil
                } label: { chip(d) }
                .buttonStyle(.plain)
                .accessibilityLabel(spoken(d))
                .accessibilityAddTraits(d == selected ? .isSelected : [])
                .accessibilityIdentifier("day-\(d)")
            }
        }
    }

    private func spoken(_ d: String) -> String {
        var words = [Self.short(d)]
        if d == model.localDate { words.append("today") }
        if plan != nil { words.append(mark(d).spoken) }
        return words.joined(separator: ", ")
    }

    /// The day's letter and number over the same mark as Today's strip.
    private func chip(_ d: String) -> some View {
        let isToday = d == model.localDate, isSelected = d == selected
        return VStack(spacing: Tokens.s2) {
            Text(WeekStrip.letter(d)).font(Typeface.mono(13, .bold)).foregroundStyle(isToday ? Theme.accent : Theme.textDim)
            Text(Self.dayNumber(d)).font(Typeface.sans(20, .bold)).foregroundStyle(Theme.text)
            DayMarkView(mark: mark(d)).frame(height: 20)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard)
            .stroke(isSelected ? Theme.accent : Theme.ruleHair, lineWidth: isSelected ? 2 : 1))
    }

    private func start(_ w: PlannedWorkout) { planError = model.startSession(w) ? nil : model.notice }

    func dayCard(_ w: PlannedWorkout) -> some View {
        let list = (rx[w.id] ?? []).sorted { $0.position < $1.position }
        let entries = buildEntries(list, equipment: [:])
        let isDone = self.isDone(w)
        let isToday = w.scheduledDate == model.localDate
        return VStack(alignment: .leading, spacing: Tokens.s6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(Self.short(w.scheduledDate ?? "")).eyebrow(Theme.accent, weight: .bold)
                    Text(DayTitle.of(w.label, index: w.dayIndex)).font(Typeface.sans(22, .bold)).foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Text(isDone ? "Done" : w.skippedAt != nil ? "Skipped" : isMissed(w) ? "Missed" : isToday ? "Today" : "").eyebrow(size: 13)
                // A day with a session is locked for good, so there is nothing to edit.
                if isDone {
                    Button("Open session") { Task { await open(w) } }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("open-\(w.id)")
                } else {
                    Button("Edit") { editingDay = w }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("edit-\(w.id)")
                }
            }
            if !isDone && w.skippedAt == nil && model.activeSession == nil && model.orphan == nil && (w.exerciseCount ?? 1) > 0 {
                if isToday {
                    Button("Start session") { start(w) }
                        .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                        .accessibilityIdentifier("program-start")
                } else {
                    // The day keeps its date: trained early or late, it is still that day's workout.
                    Button("Do this workout now") { start(w) }
                        .buttonStyle(KeyButtonStyle(height: Tokens.tap))
                        .accessibilityIdentifier("program-do-now")
                }
            }
            if !entries.isEmpty {
                let notes = entries.reduce(0) { $0 + PlanWords.notes($1.brackets.map(\.notes)).count }
                FoldSection(planCounts(entries), line: Folds.lifts(entries.map(\.name), notes: notes), fold: .planDay, face: .label) {
                    ForEach(entries) { e in entryRow(e) }
                }
            }
            if list.isEmpty {
                if (w.exerciseCount ?? 1) == 0 {
                    Text("A draft. Nothing is in it yet: press Edit to add exercises.").font(Words.plain).foregroundStyle(Theme.textDim)
                } else if missing.contains(w.id) {
                    Text("Its exercises are not saved on this phone. Pull down to try again.").font(Words.plain).foregroundStyle(Theme.textDim)
                } else {
                    ProgressView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
    }

    /// A lift, its plan, and every different note its sets carry.
    private func entryRow(_ e: Entry) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Rectangle().fill(Theme.ruleHair).frame(height: 1)
            PlanLiftRow(entry: e, unit: model.settings.unit)
            let notes = PlanWords.notes(e.brackets.map(\.notes))
            if !notes.isEmpty { CoachNote(text: notes.joined(separator: "\n")) }
        }
    }

    static func short(_ date: String) -> String { Dates.shortDay(date) }

    static func dayNumber(_ date: String) -> String { Int(date.suffix(2)).map(String.init) ?? "" }
}

/// "Draft from your coach": what it holds, what it doubles up on, and the
/// lifter's Confirm or Discard. Online; nothing is queued.
struct DraftCard: View {
    @Environment(AppModel.self) private var model
    let draft: CoachDraft
    let reload: () async -> Void
    @State private var busy = false
    @State private var error: String?
    @State private var askDiscard = false
    /// The revision the lifter attested to, not a bare yes: when the card
    /// reloads changed content, the tick is gone with what it was given for.
    @State private var attestedFor: Int?

    var attested: Bool { attestedFor == draft.revision }
    var claimsCoach: Bool { draft.review?.authoredBy == .humanCoach }
    var notes: [GuardrailNote] { draft.review?.warnings ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Draft from your coach").eyebrow(weight: .bold)
                Spacer()
                Text("Not on your plan yet").eyebrow(size: 12)
            }
            Text("Check it matches what your coach sent. Nothing goes on your calendar until you confirm.")
                .font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            Text(draft.name).font(Typeface.sans(22, .bold)).foregroundStyle(Theme.text)
                .accessibilityIdentifier("draft-name")
            if let same = draft.sameNameAs {
                warning("You already have a program called \(same). Confirming adds a second one.")
            }
            ForEach(draft.overlaps, id: \.draftDayId) { o in
                let when = o.scheduledDate.map(ProgramView.short) ?? "an undated day"
                let what = o.dayLabel.map { "\($0) (\(when))" } ?? when
                warning(o.reason == .sameDate ? "\(o.programName) already has \(what) on that date"
                        : "\(o.programName) already has a similar day: \(what)")
            }
            if draft.days.isEmpty {
                Text("This draft has no days yet.").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            }
            ForEach(draft.days) { d in
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(d.scheduledDate.map(ProgramView.short) ?? "Day \(d.dayIndex + 1)").eyebrow(Theme.accent, weight: .bold)
                    if let l = d.label { Text(l).font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text) }
                    Text(d.exercises.map(\.name).joined(separator: " · ")).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                }
            }
            if draft.review != nil && (claimsCoach || !notes.isEmpty) { guardrails }
            if let error { Text(error).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
            FlowLayout(spacing: Tokens.s4) {
                Button(busy ? "Saving…" : "Confirm") { Task { await act(confirm: true) } }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 18, enabled: !claimsCoach || attested)).fixedSize()
                    .disabled(busy || (claimsCoach && !attested))
                    .accessibilityIdentifier("draft-confirm")
                Button("Discard") { askDiscard = true }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18)).fixedSize()
                    .disabled(busy)
                    .accessibilityIdentifier("draft-discard")
            }
            Rectangle().fill(Theme.rule).frame(height: 1).padding(.top, Tokens.s4)
        }
        .padding(.top, Tokens.s9)
        .confirmationDialog("Discard \(draft.name)?", isPresented: $askDiscard, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) { Task { await act(confirm: false) } }
        } message: {
            Text("It leaves your drafts. It is kept on the server, not deleted.")
        }
    }

    /// #65: what the safety rules say, and the lifter's own word when the
    /// coach claims the program is their human coach's.
    var guardrails: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if claimsCoach {
                Text("The coach says this is a program your own coach wrote. It cannot check that, so it kept the program as written and is showing you what the safety rules say. Confirm only if it is your coach’s.")
                    .font(Typeface.sans(15)).foregroundStyle(Theme.text)
            }
            if !notes.isEmpty {
                Text(claimsCoach ? "These rules flag it:" : "Heads up before you confirm:")
                    .font(Typeface.sans(15, .bold)).foregroundStyle(Theme.text)
                ForEach(Array(notes.enumerated()), id: \.offset) { _, n in
                    Text("• " + (n.scheduledDate.map { ProgramView.short($0) + ": " } ?? "") + n.reason
                         + (n.downgradedFrom != nil ? " (would have been refused as the coach’s own plan)" : ""))
                        .font(Typeface.sans(15)).foregroundStyle(Theme.text)
                }
            }
            if claimsCoach {
                Toggle(isOn: Binding(get: { attested }, set: { attestedFor = $0 ? draft.revision : nil })) {
                    Text("This is the program my coach wrote").font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                }
                .toggleStyle(CheckboxStyle())
                .disabled(busy)
                .accessibilityIdentifier("draft-attest")
            }
        }
        .padding(Tokens.s6)
        .background(Theme.surfaceDanger, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Guardrail notes")
    }

    func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(Typeface.sans(14)).foregroundStyle(Theme.danger)
    }

    func act(confirm: Bool) async {
        guard let drafts = model.account?.drafts else { return }
        busy = true
        defer { busy = false }
        do {
            if confirm { try await drafts.confirm(draft, now: Date()) } else { try await drafts.discard(draft, now: Date()) }
            error = nil
            await reload()
        } catch CoachDraftError.notAsReviewed(let m) {
            error = "\(m). Showing the latest."
            await reload()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A real checkbox (the PWA's), at least 44 pt.
struct CheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: Tokens.s5) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 24)).foregroundStyle(configuration.isOn ? Theme.accent : Theme.controlOutline)
                configuration.label
            }
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
