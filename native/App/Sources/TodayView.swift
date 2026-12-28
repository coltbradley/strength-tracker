import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

/// TRAIN: the date, the week strip, today's workout with its Start, and all of
/// it as one list. Mirrors pwa/src/screens/Today.tsx. A coach's planned run sits
/// under the lifting (RunningPlanViews.swift), what a watch recorded under that
/// (DoneActivityViews.swift), and what is only asked comes last. Lifting never
/// waits for any of them.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @State private var plan: Cached<TodayPlan>?
    @State private var rx: [ResolvedPrescription] = []
    @State private var loading = true
    /// The last load to start, so an earlier one's answer is not shown over it.
    @State private var latest = 0
    @State private var lastRead = LastRead()
    @State private var checkingIn = false
    /// The orphan card's Discard is two taps: the first arms it.
    @State private var orphanArmed: String?
    @State private var running = RunningPlanSide()
    @State private var done = DoneActivitySide()
    /// Today's finished sessions, by planned day.
    @State private var finished: [String: FinishedDay] = [:]
    @State private var opened: FinishedDay?
    @State private var filling: PlannedWorkout?
    /// Next week's workouts, read when nothing is left in this one.
    @State private var later: [PlannedWorkout] = []
    @State private var side = TodayLineSide()
    /// The plan on screen is this phone's copy, and nothing newer was read yet.
    @State private var isPlanSaved = false
    @State private var openLine: TodayLine?
    /// What was chosen on the line's page, done once that page has closed.
    @State private var chosen: TodayLine.Action?
    @State private var fuelling: FuelSubject?
    @State private var fuelProblem: String?
    /// The reasons put away today, on this phone only (TodayIgnored).
    @AppStorage("today-line-ignored") private var ignored = ""

    var week: [String] { Self.weekDates(model.localDate, startsOn: model.settings[SettingKeys.weekStartsOn]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                top
                said
                // A safety flag is said whatever else is on the page or still being read.
                let line = isPlanning ? self.line : TodayLine.safety(facts)
                // A hold above says it all: no place is kept under it.
                if line != nil || (isPlanning && run?.hold == nil) { TodayLineSlot(line: line) { openLine = $0 } }
                if let active = model.activeSession {
                    resumeCard(active)
                } else if loading && plan == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Tokens.s9)
                } else if todays.isEmpty {
                    restDay
                } else {
                    ForEach(todays) { w in dayBlock(w) }
                }
                if canStart && plan != nil { startElse }
                if let run { RunningTodayCard(today: run) }
                DoneActivityRows(items: done.days[model.localDate] ?? [], source: done.source, zone: done.zone, status: done.status)
                if model.activeSession == nil, let last = done.yesterday(model.localDate) {
                    DoneActivityRows(items: [last], source: done.source, zone: done.zone, title: "Recorded yesterday", status: done.status)
                }
                if model.activeSession == nil { WeekReviewRow(zone: done.zone) }
                OnTrackToday(zone: done.zone)
                InjuryProposalCard()
                // A weigh-in on any day, mostly the ones with no session (BodyweightRow).
                if model.activeSession == nil { BodyweightCard() }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Tokens.s9)
        }
        .refreshable {
            loadBeside()
            await load(refreshing: true)
        }
        .sheet(isPresented: $checkingIn, onDismiss: { loadBeside() }) { CheckInSheet() }
        .sheet(item: $openLine, onDismiss: actOnLine) { lineSheet($0) }
        .sheet(item: $fuelling) { RunFuelSheet(run: $0) }
        .alert("Not saved", isPresented: Binding(get: { fuelProblem != nil }, set: { if !$0 { fuelProblem = nil } })) {
            Button("OK") {}
        } message: { Text(fuelProblem ?? "") }
        .sheet(item: $opened) { FinishedSessionSheet(day: $0) }
        .sheet(item: $filling) { w in DayEditorView(workout: w) { await planChanged() } }
        .task(id: "\(model.localDate)|\(model.activeSession?.id ?? "")") { await load() }
        .onChange(of: model.localRevision) { Task { await load() } }
        .onChange(of: finishedOnThisPhone) { Task { await loadFinished(latest) } }
        // Shown again: another tab may have changed the plan.
        .onChange(of: tabIsShown) { _, isShown in
            guard isShown else { return }
            loadBeside(isShownAgain: true)
            if !lastRead.holds(model.readKey) { Task { await load() } }
        }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)|run") {
            await running.load(model, days: week, verdict: true)
            keepGlance()
        }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)|done") {
            await done.load(model)
            keepGlance()
        }
        .task(id: "\(done.owner ?? "")|\(model.localDate)|\(done.newest ?? "")|status") { await done.loadStatus() }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)|line") { await side.load(model) }
        // The question is on a widget too, until it is answered.
        .onChange(of: facts.fuelRun) { keepGlance() }
        .task(id: Asks.shared.start) { await startAsked() }
        // The overnight sweep: on open, and again when the day changes (it
        // stands down then while a live session is held; AppModel.reconcile).
        // Not on every start or finish: that is not what it is for.
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)") { await model.reconcileOpenSessions() }
    }

    /// What a running coach's plan says about today, once it is read.
    var run: RunningPlanSide.Today? { running.today(device: model.localDate) }

    /// While an orphan is unresolved, it owns the next step: no new start.
    var canStart: Bool { model.activeSession == nil && model.orphan == nil }

    var todays: [PlannedWorkout] {
        (plan?.value.workouts ?? []).filter { $0.scheduledDate == model.localDate }
    }

    // MARK: blocks

    @ViewBuilder
    var top: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(Self.longDate(model.localDate)).eyebrow(size: 13, weight: .bold)
            Spacer()
            Button("Check in") { checkingIn = true }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("check-in")
        }
        .padding(.top, Tokens.s4)
        WeekStrip(dates: week, today: model.localDate, plan: plan?.value,
                  finishedHere: finishedOnThisPhone, runs: running.strip(week, device: model.localDate), done: done.days)
    }

    /// What has to be read before starting: safety first, then what is wrong.
    @ViewBuilder
    var said: some View {
        if let hold = run?.hold { RunHoldLine(hold: hold) }
        if let stale = plan?.stale, let at = plan?.fetchedAt { StaleNote(stale: stale, asOf: at) }
        if let warning = model.expiry?.warning(unsent: model.counts.pending + model.counts.dead + model.counts.held) {
            Text(warning).font(Words.plainStrong).foregroundStyle(Theme.danger)
                .accessibilityIdentifier("build-expiry")
        }
        if let notice = model.notice { noticeLine(notice) }
        if let orphan = model.orphan { orphanCard(orphan) }
    }

    func title(_ text: String) -> some View {
        Text(text).font(Typeface.sans(30, .heavy, relativeTo: .largeTitle)).tracking(30 * Tokens.trackTight)
            .foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
    }

    func resumeCard(_ s: ActiveSession) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text("In progress").eyebrow(Theme.current, weight: .bold)
            title(SessionPage.title(session: s.id, label: s.label, lifts: []))
            Button("Resume") { model.presentedSession = s }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                .accessibilityIdentifier("resume")
        }
    }

    func noticeLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s5) {
            Text(text).font(Words.plain).foregroundStyle(Theme.text)
                .accessibilityIdentifier("today-notice")
            Spacer()
            Button("Dismiss") { model.notice = nil }.buttonStyle(LinkButtonStyle())
        }
    }

    /// A same-day open session this phone lost track of (another phone, or a
    /// reinstall): resume it, finish it, or discard it (Today.tsx).
    func orphanCard(_ o: OpenSessionRow) -> some View {
        let time = ISOTime.date(o.startedAt).map { $0.formatted(date: .omitted, time: .shortened) } ?? ""
        return VStack(alignment: .leading, spacing: Tokens.s6) {
            Text("Open session · started \(time)").eyebrow(Theme.current, weight: .bold)
            Text("Started earlier today, but this phone lost track of it. Pick it back up, finish it, or discard it.")
                .font(Words.body).foregroundStyle(Theme.text)
            Button("Resume") { Task { await model.adoptOrphan(o, finish: false) } }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                .accessibilityIdentifier("orphan-resume")
            HStack(spacing: Tokens.s5) {
                Button("Finish") { Task { await model.adoptOrphan(o, finish: true) } }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                    .accessibilityIdentifier("orphan-finish")
                Button(orphanArmed == o.id ? "Discard?" : "Discard") {
                    if orphanArmed == o.id {
                        orphanArmed = nil
                        Task { await model.discardOrphan(o) }
                    } else {
                        orphanArmed = o.id
                    }
                }
                .buttonStyle(KeyButtonStyle(selected: orphanArmed == o.id, height: Tokens.tap, size: 18))
                .accessibilityIdentifier("orphan-discard")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
    }

    /// No lifting today, or no answer about it: the two are never said alike.
    var restDay: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            if let plan {
                let hasProgram = !plan.value.programNames.isEmpty
                title(!hasProgram && run == nil ? "No program yet" : run == nil ? "Nothing planned today" : "No lifting planned today")
                if let next { Text(next).font(Words.body).foregroundStyle(Theme.text) }
            } else {
                title("Couldn’t load your plan")
                Text("Pull down to try again. You can still log a session.").font(Words.body).foregroundStyle(Theme.textDim)
            }
            if canStart {
                Button("Start without a plan") { model.startSession(nil) }.buttonStyle(KeyButtonStyle(height: Tokens.tap))
            }
        }
    }

    /// A session off the plan, or another of this week's days. No day is moved.
    /// A day with nothing planned has "Start without a plan" as a button above.
    @ViewBuilder
    var startElse: some View {
        let days = otherDays
        if !todays.isEmpty || !days.isEmpty {
            Menu("Start something else") {
                if !todays.isEmpty { Button("Without a plan") { startAnother(nil) } }
                ForEach(days) { day in Button(day.label) { startAnother(day.id) } }
            }
            .menuStyle(.button)
            .buttonStyle(LinkButtonStyle(color: Theme.textDim))
            .accessibilityIdentifier("start-something-else")
        }
    }

    var otherDays: [StartElse] {
        StartElse.days((plan?.value.workouts ?? []).map { w in
            StartElse.Day(id: w.id, title: DayTitle.of(w.label, index: w.dayIndex), date: w.scheduledDate, isDone: isDone(w),
                          isSkipped: w.skippedAt != nil, isDraft: (w.exerciseCount ?? 1) == 0)
        }, today: model.localDate)
    }

    /// `id` nil: without a plan. A day that left the plan meanwhile starts nothing.
    private func startAnother(_ id: String?) {
        guard canStart else { return }
        guard let id else {
            model.startSession(nil)
            return
        }
        if let w = plan?.value.workouts.first(where: { $0.id == id }) { model.startSession(w) }
    }

    /// The first workout still to do after today.
    func upcoming(_ workouts: [PlannedWorkout]) -> PlannedWorkout? {
        let toDo = workouts.filter { w in
            guard let day = w.scheduledDate, day > model.localDate, w.skippedAt == nil, !isDone(w) else { return false }
            return (w.exerciseCount ?? 1) > 0
        }
        return toDo.min { ($0.scheduledDate ?? "") < ($1.scheduledDate ?? "") }
    }

    /// The next workout, this week or next, when there is one.
    var next: String? {
        guard let w = upcoming(plan?.value.workouts ?? []) ?? upcoming(later), let day = w.scheduledDate else { return nil }
        return "Next: \(DayTitle.of(w.label, index: w.dayIndex)), \(ProgramView.short(day))"
    }

    func isDone(_ w: PlannedWorkout) -> Bool {
        plan?.value.doneWorkoutIds.contains(w.id) == true || finishedOnThisPhone.contains(w.id)
    }

    @ViewBuilder
    func dayBlock(_ w: PlannedWorkout) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            VStack(alignment: .leading, spacing: Tokens.s2) {
                if let program = plan?.value.programNames[w.programId] { Text(program).eyebrow(weight: .bold) }
                title(finished[w.id]?.title ?? DayTitle.of(w.label, index: w.dayIndex))
            }
            if isDone(w) {
                doneRow(w)
            } else if w.skippedAt != nil {
                Text("Skipped").eyebrow(weight: .bold)
            } else if (w.exerciseCount ?? 1) == 0 {
                Text("A draft. Nothing is in it yet.").font(Words.body).foregroundStyle(Theme.textDim)
                Button("Add exercises") { filling = w }.buttonStyle(KeyButtonStyle(height: Tokens.tap))
                    .accessibilityIdentifier("fill-\(w.id)")
            } else {
                ahead(w)
            }
        }
    }

    /// The workout still to do: Start, then all of it.
    @ViewBuilder
    func ahead(_ w: PlannedWorkout) -> some View {
        let mine = rx.filter { $0.plannedWorkoutId == w.id }
        let entries = buildEntries(mine, equipment: [:])
        if canStart {
            Button("Start session") { model.startSession(w) }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                .accessibilityIdentifier("start-\(w.id)")
        }
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.s5) {
                Text(planCounts(entries)).eyebrow(size: 13)
                ForEach(entries) { PlanLiftRow(entry: $0, unit: model.settings.unit) }
            }
        } else if loading {
            ProgressView()
        } else {
            Text("Its exercises are not saved on this phone. Pull down to try again.").font(Words.body).foregroundStyle(Theme.textDim)
        }
        if let note = w.notes, !note.isEmpty { CoachNote(text: note) }
        if let note = w.planNote, !note.isEmpty { Text(note).font(Words.plain).foregroundStyle(Theme.text) }
    }

    /// "Done · 52 min · 13 sets": opens the session once it is found.
    @ViewBuilder
    func doneRow(_ w: PlannedWorkout) -> some View {
        let onPhone = plan?.value.doneWorkoutIds.contains(w.id) != true
        if let day = finished[w.id] {
            Button { opened = day } label: {
                HStack(spacing: Tokens.s5) {
                    Text(PlanWords.finished(minutes: day.summary.minutes, sets: day.sets?.all, warmups: day.sets?.warmups ?? 0, onPhone: onPhone))
                        .font(Words.strong).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                }
                .frame(minHeight: Theme.minTarget)
                .cardStyle(radius: Tokens.radiusCard)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("done-\(w.id)")
        } else {
            Text(PlanWords.finished(minutes: nil, sets: nil, onPhone: onPhone)).font(Words.strong).foregroundStyle(Theme.text)
        }
    }

    // MARK: the line

    /// Read together, so it is not said and then changed: the running side
    /// brings the server's word on today.
    var isPlanning: Bool { model.activeSession == nil && model.orphan == nil && plan != nil }

    var line: TodayLine? {
        guard let account = model.account, running.askedHold, side.asked else { return TodayLine.safety(facts) }
        return TodayLine.decide(facts, ignored: TodayIgnored.ids(ignored, owner: account.ownerId, day: model.localDate))
    }

    var facts: TodayFacts {
        let workouts = plan?.value.workouts ?? []
        let open = workouts.filter { !isDone($0) && $0.skippedAt == nil && ($0.exerciseCount ?? 1) > 0 }
        let before = week.last { $0 < model.localDate }
        var f = TodayFacts(today: model.localDate, isPlanFresh: plan != nil && plan?.stale == nil && !isPlanSaved)
        f.lifts = open.filter { $0.scheduledDate == model.localDate }.map(lift)
        f.hasDay = !todays.isEmpty
        f.hasLifted = todays.contains(where: isDone)
        f.missed = open.filter { ($0.scheduledDate ?? model.localDate) < model.localDate }.map(lift)
        f.run = run
        f.isRunRead = running.answer != nil
        if let before {
            f.yesterdayPlanned = running.shown([before], device: model.localDate)?.days.flatMap { $0.runs.map(\.planned) } ?? []
            f.yesterdayDone = done.days[before] ?? []
        }
        f.picture = running.told
        f.adaptations = side.adaptations
        f.injuries = side.injuries
        f.fuelRun = FuelHistory.toAsk(side.fuel, book: model.fuelBook, today: model.localDate)
        return f
    }

    private func lift(_ w: PlannedWorkout) -> TodayFacts.Lift {
        let mine = rx.filter { $0.plannedWorkoutId == w.id }
        return TodayFacts.Lift(id: w.id, title: DayTitle.of(w.label, index: w.dayIndex), date: w.scheduledDate ?? "",
                               exercises: Dictionary(mine.map { ($0.exerciseId, $0.exerciseName) }, uniquingKeysWith: { a, _ in a }))
    }

    private func lineSheet(_ line: TodayLine) -> some View {
        TodayLineSheet(line: line, canStart: canStart, decide: { try await side.decide(model, id: $0, accept: $1) },
                       act: { chosen = $0 }, ignore: { ignore(line) })
    }

    private func ignore(_ line: TodayLine) {
        guard let owner = model.account?.ownerId else { return }
        ignored = TodayIgnored.adding(line.id, to: ignored, owner: owner, day: model.localDate)
    }

    /// One sheet cannot open over another that is leaving.
    private func actOnLine() {
        let action = chosen
        chosen = nil
        let workouts = plan?.value.workouts ?? []
        switch action {
        case .openDay(let id, _)?: filling = workouts.first { $0.id == id }
        case .start(let id, _)?: if canStart, let w = workouts.first(where: { $0.id == id }) { model.startSession(w) }
        case .checkIn?: checkingIn = true
        case .addFuel(let run)?: fuelling = run
        case .skipFuel(let id)?:
            do { try model.skipFuel(id) } catch { fuelProblem = error.localizedDescription }
        case .decide?, nil: Task { await side.load(model) }
        }
    }

    // MARK: data

    /// Planned days whose session this phone finished (its end not yet confirmed by the server).
    var finishedOnThisPhone: Set<String> { model.finishedHere(readAt: plan?.fetchedAt) }

    /// The running side and the watch's record, each in a task of its own.
    func loadBeside(isShownAgain: Bool = false) {
        Task { await running.load(model, days: week, verdict: true, isShownAgain: isShownAgain) }
        Task { await done.load(model, isShownAgain: isShownAgain) }
        Task { await side.load(model, isShownAgain: isShownAgain) }
    }

    func load(refreshing: Bool = false) async {
        loading = true
        latest += 1
        let mine = latest, key = model.readKey
        defer { if mine == latest, !Task.isCancelled { lastRead.keep(key) } }
        await loadPlan(refreshing: refreshing, mine)
        guard mine == latest else { return }
        loading = false
        keepGlance()
        await loadFinished(mine)
        await loadLater(mine)
    }

    /// Today's draft was filled in here. The widgets and Siri are to say it too.
    private func planChanged() async {
        model.glance.planChanged(model)
        await load()
    }

    /// Next week's plan, when this week has no more to say.
    private func loadLater(_ mine: Int) async {
        guard let account = model.account, let plan else { return }
        guard todays.isEmpty, upcoming(plan.value.workouts) == nil else {
            later = []
            return
        }
        let days = ProgramWeek.dates(model.localDate, startsOn: model.settings[SettingKeys.weekStartsOn], away: 1)
        guard let from = days.first, let to = days.last else { return }
        let rows = await account.localRows(refreshing: false, online: model.isOnline)
        var found = await rows?.week(from: from, to: to)?.value.plan
        if found == nil { found = await account.reads.week(from: from, to: to)?.value }
        guard mine == latest else { return }
        later = found?.workouts ?? []
    }

    /// What the widgets and Siri's answers say comes from what is read here (GlanceKeeper).
    private func keepGlance() {
        guard let account = model.account, let plan else { return }
        model.glance.soon(model, GlanceKeeper.Shown(
            owner: account.ownerId, day: model.localDate, week: week, unit: model.settings.unit,
            weekStartsOn: model.settings[SettingKeys.weekStartsOn], plan: plan.value, lifts: rx, finished: finishedOnThisPhone,
            runs: running.answer?.value, today: run, isHoldAsked: running.askedHold, recorded: done.zone == nil ? nil : done.days,
            fuel: facts.fuelRun))
    }

    /// "Start today's workout", asked of Siri or a shortcut: the same start as
    /// the button's, once it is known that no other session is open.
    private func startAsked() async {
        guard let asked = Asks.shared.start else { return }
        var checked = false
        if model.activeSession == nil {
            if plan == nil || loading { await load() }
            checked = await model.openSessionsChecked()
        }
        guard !Task.isCancelled else { return }
        Asks.shared.start = nil
        guard model.presentedSession == nil else { return }
        let ready = todays.filter { !isDone($0) && $0.skippedAt == nil && ($0.exerciseCount ?? 1) > 0 }
        switch GlanceStart.decide(asked: asked, now: Date(), hasOpen: model.activeSession != nil, hasOrphan: model.orphan != nil,
                                  checked: checked, ready: ready.map(\.id)) {
        case .resume: model.presentedSession = model.activeSession
        case .start(let id): if let w = ready.first(where: { $0.id == id }) { model.startSession(w) }
        case .leave: break
        }
    }

    private func loadPlan(refreshing: Bool, _ mine: Int) async {
        guard let account = model.account else { return }
        let week = self.week
        // The first look at the day is the copy this phone saved, while the server is asked.
        if plan == nil, let saved = account.reads.savedWeek(from: week.first!, to: week.last!) {
            plan = saved
            isPlanSaved = true
            rx = todays.flatMap { account.reads.savedPrescriptions(plannedWorkoutId: $0.id)?.value ?? [] }
        }
        // The synced rows (ST-167). They leave the week in the cache too, so
        // the session opens in a basement.
        if let rows = await account.localRows(refreshing: refreshing, online: model.isOnline),
           let answer = await rows.week(from: week.first!, to: week.last!, saving: account.cache) {
            guard mine == latest else { return }
            plan = Cached(value: answer.value.plan, fetchedAt: answer.fetchedAt, stale: answer.stale)
            isPlanSaved = false
            rx = todays.flatMap { answer.value.prescriptions[$0.id] ?? [] }
            return
        }
        guard mine == latest else { return }
        let reads = account.reads
        let read = await reads.week(from: week.first!, to: week.last!)
        guard mine == latest else { return }
        plan = read
        isPlanSaved = false
        var all: [ResolvedPrescription] = []
        for w in todays {
            // Also warms the cache, so the session opens in a basement.
            if let r = await reads.prescriptions(plannedWorkoutId: w.id) { all += r.value }
        }
        guard mine == latest else { return }
        rx = all
    }

    /// The session behind each of today's done days, with this phone's log over it.
    private func loadFinished(_ mine: Int) async {
        guard let account = model.account else { return }
        let days = todays.filter(isDone)
        guard !days.isEmpty else {
            finished = [:]
            return
        }
        let rows = await account.localRows(refreshing: false, online: model.isOnline)
        let sessions = await account.sessions(rows)
        var found: [String: FinishedDay] = [:]
        for w in days {
            guard let s = SessionHistory.finished(w.id, in: sessions) else { continue }
            found[w.id] = FinishedDay(summary: s, label: DayTitle.of(w.label, index: w.dayIndex), sets: await setCount(s.id, account, rows))
        }
        guard mine == latest else { return }
        finished = found
    }

    /// How many sets the session holds, or nil when this phone cannot know.
    private func setCount(_ id: String, _ account: Account, _ rows: LocalSync?) async -> SetTally? {
        let isMe = account.worker.identityMatches()
        if let one = await rows?.session(id, identityMatches: isMe) { return SetTally(one.value.sets) }
        // What the server had been given before it was asked: a set among it that is not in a fresh answer was fixed elsewhere.
        let sent = Set((try? account.log.ackedIds()) ?? [])
        let server = await account.reads.sessionSets(sessionId: id)
        let isFresh = server != nil && server?.stale == nil
        // Begun here, every set of it is in this phone's log.
        let begunHere = ((try? account.log.forSession(id)) ?? []).contains { $0.name == .insertSession }
        guard isFresh || begunHere else { return nil }
        return (try? SessionWrites.liveSets(account.log, sessionId: id, serverSets: server?.value ?? [], identityMatches: isMe,
                                              settled: isFresh ? sent : [])).map { SetTally($0) }
    }

    // MARK: dates

    static let iso: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The seven days around `date`, from the lifter's week start (0 = Sunday).
    static func weekDates(_ date: String, startsOn: Int) -> [String] {
        ProgramWeek.dates(date, startsOn: startsOn)
    }

    static func longDate(_ date: String) -> String {
        guard let d = iso.date(from: date) else { return date }
        let f = DateFormatter()
        f.dateFormat = "EEEE d MMMM"
        return f.string(from: d)
    }
}

/// A session's sets, and how many of them were warm-ups.
struct SetTally: Equatable {
    let all: Int
    let warmups: Int

    init(_ sets: [LoggedSet]) {
        all = sets.count
        warmups = sets.filter { $0.row.setType == .warmup }.count
    }
}

extension Account {
    /// The sessions as this phone knows them, its own log laid over what was read.
    @MainActor func sessions(_ rows: LocalSync?) async -> [SessionSummary] {
        if let record = await rows?.record() { return record.value.sessions }
        let page = await reads.recentSessions()
        return SessionHistory.merged(page?.value ?? [], log: (try? log.all()) ?? [], readAt: page?.fetchedAt)
    }

    /// The finished session of a planned day, however long ago it was.
    @MainActor func finishedSession(_ plannedWorkoutId: String, _ rows: LocalSync?) async -> SessionSummary? {
        if let recent = SessionHistory.finished(plannedWorkoutId, in: await sessions(rows)) { return recent }
        guard let own = await reads.sessions(plannedWorkoutId: plannedWorkoutId) else { return nil }
        return SessionHistory.finished(plannedWorkoutId, in: SessionHistory.merged(own.value, log: (try? log.all()) ?? [], readAt: own.fetchedAt))
    }
}

/// A finished planned day: its session, and what Today says of it.
struct FinishedDay: Identifiable {
    let summary: SessionSummary
    /// The planned day's name; nil for a workout that was not planned.
    let label: String?
    let sets: SetTally?
    var id: String { summary.id }
    var title: String { SessionPage.title(session: id, label: label, lifts: []) }
}

/// The finished session, opened over Today.
struct FinishedSessionSheet: View {
    let day: FinishedDay
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SessionDetailView(id: day.summary.id, summary: day.summary, title: day.label)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

/// A lift's page over the screen it was asked from.
struct LiftSheet: View {
    let exerciseId: String
    let name: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LiftView(exerciseId: exerciseId, name: name)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

/// "3×3-5 @ 112.5 kg", read-only quote of the plan (StrengthCore.PlanWords).
func schemeText(_ b: ResolvedPrescription, unit: LoadUnit) -> String { PlanWords.line(plannedLine(b), unit) }

func plannedLine(_ b: ResolvedPrescription) -> PlannedLine {
    PlannedLine(sets: b.sets, repsMin: b.repsMin, repsMax: b.repsMax, tracking: b.tracking, kg: b.resolvedLoadKg ?? b.loadKg,
                pctTm: b.loadPctTm, entry: b.loadEntry, enteredLoad: b.enteredLoad, enteredUnit: b.enteredUnit)
}

/// "4 exercises · 12 sets + 1 warm-up".
func planCounts(_ entries: [Entry]) -> String {
    let rows = entries.flatMap(\.brackets)
    let warmups = rows.reduce(0) { $0 + ($1.setType == .warmup ? $1.sets : 0) }
    let working = rows.reduce(0) { $0 + ($1.setType == .warmup ? 0 : $1.sets) }
    return PlanWords.day(exercises: Set(entries.map(\.exerciseId)).count, working: working, warmups: warmups)
}

/// One lift of a planned day: its superset letter, its name, its plan. On one
/// line where they fit, or the plan under the name.
struct PlanLiftRow: View {
    let entry: Entry
    let unit: LoadUnit
    @State private var isOpen = false

    /// A tap opens the lift's own page: what it was last time, and its best.
    var body: some View {
        Button { isOpen = true } label: { words.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this lift’s history")
            .accessibilityIdentifier("plan-lift-\(entry.exerciseId)")
            .sheet(isPresented: $isOpen) { LiftSheet(exerciseId: entry.exerciseId, name: entry.name) }
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
            if let g = entry.supersetGroup {
                Text(Sections.letter(g)).font(Typeface.mono(14, .bold)).foregroundStyle(Theme.textDim)
                    .accessibilityLabel("In superset \(Sections.letter(g))")
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.s5) {
                    name.lineLimit(1)
                    Spacer(minLength: Tokens.s4)
                    plan.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    name
                    plan
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var name: some View { Text(entry.name).font(Words.strong).foregroundStyle(Theme.text) }

    private var plan: some View {
        Text(entry.brackets.map { schemeText($0, unit: unit) }.joined(separator: " · "))
            .font(Typeface.mono(14)).foregroundStyle(Theme.textDim)
    }
}

/// What a coach wrote, on a day or on one of its lifts.
struct CoachNote: View {
    let text: String

    var body: some View {
        (Text("Coach ").font(Words.plainStrong) + Text(verbatim: text).font(Words.plain)).foregroundStyle(Theme.text)
    }
}

/// M T W T F S S with each day's state, as the PWA's week strip shows it.
/// A draft is never MISSED; a day that has not happened is never failed.
struct WeekStrip: View {
    let dates: [String]
    let today: String
    let plan: TodayPlan?
    let finishedHere: Set<String>
    /// What a coach's plan says on a day with no lifting ("Run", "Unread"), so it is not called rest.
    var runs: [String: String] = [:]
    /// The runs and ski days recorded, which leave the lifting's own state alone.
    var done: DoneActivitySide.Days = [:]

    func state(_ date: String) -> PlanDayMark {
        let work = (plan?.workouts ?? []).filter { $0.scheduledDate == date }.map { w in
            PlanDayMark.Work(isDone: plan?.doneWorkoutIds.contains(w.id) == true || finishedHere.contains(w.id),
                             isSkipped: w.skippedAt != nil, isDraft: (w.exerciseCount ?? 1) == 0)
        }
        return PlanDayMark.of(work, on: date, today: today)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(dates, id: \.self) { d in
                let mark = state(d), items = done[d] ?? []
                let face = StripFace.of(mark, isToday: d == today, done: items, planned: runs[d])
                VStack(spacing: Tokens.s2) {
                    Text(Self.letter(d)).font(Typeface.bar(13)).foregroundStyle(Theme.textDim)
                    signs(face, items).frame(height: 22)
                    Text(face.word).font(Typeface.bar(12, .bold)).foregroundStyle(color(d, mark))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.vertical, Tokens.s3)
                .background(d == today ? Theme.key : .clear, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// On one line: the lifting, then what was recorded.
    func signs(_ face: StripFace, _ items: [DoneActivity]) -> some View {
        HStack(spacing: Tokens.s1) {
            if let mark = face.mark { DayMarkView(mark: mark) }
            if face.isRunPlanned { Circle().fill(Theme.textDim).frame(width: 7, height: 7).accessibilityHidden(true) }
            if !face.symbols.isEmpty {
                HStack(spacing: Tokens.s1) {
                    ForEach(face.symbols, id: \.self) { Image(systemName: $0).font(.system(size: 14)).foregroundStyle(Theme.textDim) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(items.map(\.spoken).joined(separator: ", "))
            }
        }
    }

    func color(_ date: String, _ mark: PlanDayMark) -> Color {
        if mark == .missed { return Theme.danger }
        return date == today && (mark == .planned || mark == .rest) ? Theme.accent : Theme.textDim
    }

    static func letter(_ date: String) -> String {
        guard let d = TodayView.iso.date(from: date) else { return "" }
        let f = DateFormatter()
        f.dateFormat = "EEEEE"
        return f.string(from: d)
    }
}

/// A planned day's mark, the same on Today's strip and Program's days.
struct DayMarkView: View {
    let mark: PlanDayMark

    var body: some View {
        switch mark {
        case .done: Text("✓").font(Typeface.sans(20)).foregroundStyle(Theme.text)
        case .missed: Text("!").font(Typeface.sans(20, .bold)).foregroundStyle(Theme.danger)
        case .skipped: Text("—").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        case .planned: Circle().fill(Theme.accent).frame(width: 14, height: 14)
        case .draft: Circle().stroke(Theme.controlOutline, lineWidth: 1.5).frame(width: 12, height: 12)
        case .rest: Text("·").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        }
    }
}

struct StaleNote: View {
    let stale: StaleReason
    let asOf: Date
    var body: some View {
        let when = asOf.formatted(.relative(presentation: .named))
        switch stale {
        case .offline:
            Label("Offline. Showing what this phone saved \(when)", systemImage: "wifi.slash")
                .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
        case .refused:
            Label("Couldn’t refresh. Showing what this phone saved \(when)", systemImage: "exclamationmark.circle")
                .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
        }
    }
}
