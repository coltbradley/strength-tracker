import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import StrengthUI
import SwiftUI

/// PROGRAM (pwa/src/screens/Plan.tsx, read side): any coach drafts waiting
/// for a yes or no, then this week day by day with the selected day's work.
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

    /// Weeks from this one: 1 is next week.
    @State private var weeksAway = 0
    /// The first day of the week whose plan is held or on its way.
    @State private var weekShown: String?
    /// The drafts on screen are from before a read that failed.
    @State private var draftsAreOld = false
    @State private var opened: FinishedDay?

    var week: [String] { week(weeksAway) }

    private func week(_ away: Int) -> [String] {
        ProgramWeek.dates(model.localDate, startsOn: model.settings[SettingKeys.weekStartsOn], away: away)
    }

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
                    Text("Program").font(Typeface.sans(30, .heavy, relativeTo: .largeTitle)).tracking(30 * Tokens.trackTight)
                        .foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    weekSwitch
                    if let name = programName { Text(name).font(Words.heading).foregroundStyle(Theme.text) }
                }
                .padding(.top, drafts.isEmpty ? Tokens.s8 : 0)
                if let stale = plan?.stale, let at = plan?.fetchedAt { StaleNote(stale: stale, asOf: at) }
                dayChips
                ForEach(workouts(on: selected)) { w in dayCard(w) }
                if plan == nil, loading { ProgressView().frame(maxWidth: .infinity) }
                if workouts(on: selected).isEmpty, plan != nil || !loading {
                    let nothing = running.speaks(on: selected) ? "No lifting" : "Nothing"
                    Text(plan == nil && !loading ? "Couldn’t load this week. Pull down to try again." : "\(nothing) planned on \(Self.short(selected)).")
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
                if let planError { Text(planError).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                TrainingWeekRow { showWeek = true }
                RunningPlanSection(running: running, days: week, away: weeksAway)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Tokens.s9)
        }
        .refreshable {
            // Its own task: the lifting is refreshed when the lifting is.
            Task { await running.load(model, days: week) }
            await load(refreshing: true)
        }
        .task(id: model.localDate) {
            let asked = askedDay()
            show(asked?.away ?? 0, day: asked?.day ?? model.localDate)
            await load()
        }
        .task(id: selected) { await loadRx() }
        // A widget's next workout opens its own day.
        .onChange(of: tabIsShown ? Asks.shared.place : nil) {
            if let asked = askedDay(), show(asked.away, day: asked.day) { reloadWeek() }
        }
        .onChange(of: model.localRevision) { reloadWeek() }
        // A session started or finished, or another tab came back to this one.
        .onChange(of: model.activeSession?.id) { reloadWeek() }
        .onChange(of: tabIsShown) { _, isShown in
            guard isShown else { return }
            Task { await running.load(model, days: week, isShownAgain: true) }
            if !lastRead.holds(model.readKey) { Task { await load() } }
        }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)") { await running.load(model, days: week) }
        .modifier(RunningPlanSheets(running: running))
        .sheet(isPresented: $showWeek) { TrainingWeekSheet() }
        .sheet(item: $opened) { FinishedSessionSheet(day: $0) }
        .sheet(item: $editingDay) { w in
            DayEditorView(workout: w) { await refresh(w.id) }
        }
        .sheet(isPresented: $pickingTemplate) {
            TemplatePicker(date: selected, programId: plan?.value.workouts.first?.programId) { await planChanged() }
        }
    }

    /// The day asked for from outside, taken once, and how far its week is from this one.
    private func askedDay() -> (away: Int, day: String)? {
        guard case .program(let day)? = Asks.shared.place else { return nil }
        Asks.shared.place = nil
        return ProgramWeek.away(day, today: model.localDate, startsOn: model.settings[SettingKeys.weekStartsOn]).map { (away: $0, day: day) }
    }

    /// Puts a day on screen. True when it is in another week, which is then to be read.
    @discardableResult
    private func show(_ away: Int, day: String) -> Bool {
        let days = week(away)
        weeksAway = away
        selected = day
        guard days.first != weekShown else { return false }
        weekShown = days.first
        // Another week's days are not this one's: nothing shows until they are read.
        loading = true
        plan = nil
        rx = [:]
        missing = []
        planError = nil
        running.show(days)
        return true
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

    /// The program of the week, when there is one to name.
    var programName: String? {
        guard let plan else { return nil }
        return plan.value.workouts.first.flatMap { plan.value.programNames[$0.programId] } ?? plan.value.programNames.values.sorted().first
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
        let days = (plan?.value.workouts ?? []).filter { ($0.exerciseCount ?? 1) > 0 }
        let done = days.filter(isDone).count
        let skipped = days.filter { !isDone($0) && $0.skippedAt != nil }.count
        let missed = days.filter(isMissed).count
        return PlanWords.week(done: done, toGo: days.count - done - skipped - missed, missed: missed, skipped: skipped)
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

    /// The week from the synced rows when they answer, or from the server.
    private func loadWeek(refreshing: Bool = false) async {
        guard let account = model.account else { return }
        loading = true
        latest += 1
        let mine = latest, week = self.week
        // A read that was overtaken leaves this to the one that overtook it.
        defer { if mine == latest { loading = false } }
        // The first look at a week is the copy this phone saved, while the server is asked.
        if plan == nil, let saved = account.reads.savedWeek(from: week.first!, to: week.last!) {
            plan = saved
            for w in saved.value.workouts { rx[w.id] = account.reads.savedPrescriptions(plannedWorkoutId: w.id)?.value }
        }
        if let rows = await account.localRows(refreshing: refreshing, online: model.isOnline),
           let answer = await rows.week(from: week.first!, to: week.last!, saving: account.cache) {
            guard mine == latest else { return }
            plan = Cached(value: answer.value.plan, fetchedAt: answer.fetchedAt, stale: answer.stale)
            rx = answer.value.prescriptions
            rxIsLocal = true
            return
        }
        guard mine == latest else { return }
        let read = await account.reads.week(from: week.first!, to: week.last!)
        guard mine == latest else { return }
        plan = read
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
            if let r = await reads.prescriptions(plannedWorkoutId: w.id) {
                rx[w.id] = r.value
                missing.remove(w.id)
            } else if rx[w.id] == nil {
                missing.insert(w.id)
            }
        }
    }

    // MARK: pieces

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
            arrow("chevron.left", "Week before", "week-before", weeksAway - 1)
            arrow("chevron.right", "Week after", "week-after", weeksAway + 1)
        }
    }

    private func arrow(_ symbol: String, _ name: String, _ id: String, _ to: Int) -> some View {
        Button { move(to: to) } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.key, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    private func move(to away: Int) {
        if show(away, day: away == 0 ? model.localDate : week(away).first ?? model.localDate) { reloadWeek() }
    }

    private func mark(_ date: String) -> PlanDayMark {
        let work = workouts(on: date).map {
            PlanDayMark.Work(isDone: isDone($0), isSkipped: $0.skippedAt != nil, isDraft: ($0.exerciseCount ?? 1) == 0)
        }
        return PlanDayMark.of(work, on: date, today: model.localDate)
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
