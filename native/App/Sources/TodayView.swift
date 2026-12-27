import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI

/// TRAIN: the date, the week strip, today's day and its first exercise, Go.
/// Mirrors pwa/src/screens/Today.tsx. A coach's planned run sits under the
/// lifting (RunningPlanViews.swift), and what a watch recorded under that
/// (DoneActivityViews.swift). Lifting never waits for either.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var plan: Cached<TodayPlan>?
    @State private var rx: [ResolvedPrescription] = []
    @State private var loading = true
    /// The last load to start, so an earlier one's answer is not shown over it.
    @State private var latest = 0
    @State private var checkingIn = false
    /// The orphan card's Discard is two taps: the first arms it.
    @State private var orphanArmed: String?
    @State private var running = RunningPlanSide()
    @State private var done = DoneActivitySide()

    var week: [String] { Self.weekDates(model.localDate, startsOn: model.settings[SettingKeys.weekStartsOn]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                HStack {
                    Text(Self.longDate(model.localDate)).eyebrow(size: 13, weight: .bold)
                    Spacer()
                    Button("Check in") { checkingIn = true }
                        .buttonStyle(KeyButtonStyle(size: 16)).fixedSize()
                        .accessibilityIdentifier("check-in")
                }
                .padding(.top, Tokens.s9)
                WeekStrip(dates: week, today: model.localDate, plan: plan?.value,
                          finishedHere: finishedOnThisPhone, runs: running.strip(device: model.localDate), done: done.days)
                if let stale = plan?.stale, let at = plan?.fetchedAt { StaleNote(stale: stale, asOf: at) }
                if let hold = run?.hold { RunHoldLine(hold: hold) }
                if let warning = model.expiry?.warning(unsent: model.counts.pending + model.counts.dead + model.counts.held) {
                    Text(warning).font(Typeface.sans(15, .bold)).foregroundStyle(Theme.danger)
                        .accessibilityIdentifier("build-expiry")
                }
                InjuryProposalCard()
                if let notice = model.notice { noticeLine(notice) }
                if let orphan = model.orphan { orphanCard(orphan) }

                if let active = model.activeSession {
                    resumeCard(active)
                } else if loading && plan == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Tokens.s9)
                } else if todays.isEmpty {
                    restDay
                } else {
                    ForEach(todays) { w in dayBlock(w) }
                }
                if let run { RunningTodayCard(today: run) }
                DoneActivityRows(done: done, day: model.localDate)
                // A weigh-in on any day, mostly the ones with no session (BodyweightRow).
                if model.activeSession == nil { BodyweightCard() }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Tokens.s9)
        }
        .refreshable {
            Task { await running.load(model, verdict: true) }
            Task { await done.load(model) }
            await load(refreshing: true)
        }
        .sheet(isPresented: $checkingIn) { CheckInSheet() }
        .task(id: "\(model.localDate)|\(model.activeSession?.id ?? "")") { await load() }
        .onChange(of: model.localRevision) { Task { await load() } }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)|run") { await running.load(model, verdict: true) }
        .task(id: "\(model.account?.ownerId ?? "")|\(model.localDate)|done") { await done.load(model) }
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

    func resumeCard(_ s: ActiveSession) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text("In progress").eyebrow(Theme.current, weight: .bold)
            Text(s.label ?? "Workout").font(Typeface.sans(34, .heavy, relativeTo: .largeTitle))
                .tracking(34 * Tokens.trackTight).foregroundStyle(Theme.text)
            Button("Resume") { model.presentedSession = s }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                .accessibilityIdentifier("resume")
        }
        .padding(.top, Tokens.s4)
    }

    func noticeLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s5) {
            Text(text).font(Typeface.sans(15)).foregroundStyle(Theme.text)
                .accessibilityIdentifier("today-notice")
            Spacer()
            Button("Dismiss") { model.notice = nil }
                .font(Typeface.sans(15, .bold)).foregroundStyle(Theme.text)
                .frame(minHeight: Theme.minTarget)
        }
    }

    /// A same-day open session this phone lost track of (another phone, or a
    /// reinstall): resume it, finish it, or discard it (Today.tsx).
    func orphanCard(_ o: OpenSessionRow) -> some View {
        let time = ISOTime.date(o.startedAt).map { $0.formatted(date: .omitted, time: .shortened) } ?? ""
        return VStack(alignment: .leading, spacing: Tokens.s6) {
            Text("Open session · started \(time)").eyebrow(Theme.current, weight: .bold)
            Text("Started earlier today but this phone lost track of it. Pick it back up, finish it, or discard it.")
                .font(Typeface.sans(16)).foregroundStyle(Theme.text)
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
        .padding(.top, Tokens.s4)
    }

    var restDay: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text(run == nil ? "Nothing planned today" : "No lifting planned today").font(Typeface.sans(28, .heavy, relativeTo: .title)).foregroundStyle(Theme.text)
            Text(run == nil ? "Rest, or log a session by feel." : "You can still log a session by feel.").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
            if canStart {
                Button("Start without a plan") { start(nil) }.buttonStyle(KeyButtonStyle())
            }
        }
        .padding(.top, Tokens.s4)
    }

    @ViewBuilder
    func dayBlock(_ w: PlannedWorkout) -> some View {
        let serverDone = plan?.value.doneWorkoutIds.contains(w.id) ?? false
        let finished = finishedOnThisPhone.contains(w.id)
        let draft = (w.exerciseCount ?? 1) == 0
        let program = plan?.value.programNames[w.programId]
        let mine = rx.filter { $0.plannedWorkoutId == w.id }
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text(["Today", program].compactMap { $0 }.joined(separator: " · ")).eyebrow(weight: .bold)
            Text(w.label ?? "Day \(w.dayIndex ?? 0)")
                .font(Typeface.sans(34, .heavy, relativeTo: .largeTitle)).tracking(34 * Tokens.trackTight)
                .foregroundStyle(Theme.text)
            if !mine.isEmpty {
                let movements = Set(mine.map(\.exerciseId)).count
                let sets = mine.reduce(0) { $0 + $1.sets }
                Text("\(movements) movements · \(sets) sets").eyebrow(size: 13)
            }
            if serverDone || finished {
                Text(serverDone ? "Done" : "Finished · on this phone").eyebrow(Theme.completed, weight: .bold)
            } else if w.skippedAt != nil {
                Text("Skipped").eyebrow(weight: .bold)
            } else if draft {
                Text("Draft · nothing programmed yet").eyebrow(weight: .bold)
            }
            if let first = mine.sorted(by: { $0.position < $1.position }).first {
                firstUp(first, all: mine)
            }
            if let notes = w.notes, !notes.isEmpty {
                HStack(alignment: .top, spacing: Tokens.s5) {
                    Image(systemName: "bubble.left").foregroundStyle(Theme.text)
                    (Text("Coach ").font(Typeface.sans(16, .bold)) + Text(notes).font(Typeface.sans(16)))
                        .foregroundStyle(Theme.text)
                }
            }
            if let note = w.planNote, !note.isEmpty {
                Text(note).font(Typeface.sans(16)).foregroundStyle(Theme.text)
            }
            if canStart && !serverDone && !finished && !draft && w.skippedAt == nil {
                Button("Go") { start(w) }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                    .accessibilityIdentifier("start-\(w.id)")
                    .padding(.top, Tokens.s4)
            }
        }
        .padding(.top, Tokens.s4)
    }

    func firstUp(_ first: ResolvedPrescription, all: [ResolvedPrescription]) -> some View {
        let unit = model.settings.unit
        let ramp = all.filter { $0.exerciseId == first.exerciseId }.sorted { $0.position < $1.position }
        let next = all.sorted { $0.position < $1.position }.first { $0.exerciseId != first.exerciseId }
        return VStack(alignment: .leading, spacing: Tokens.s3) {
            Text("First up").eyebrow(weight: .bold)
            Text(first.exerciseName).font(Typeface.sans(20, .bold, relativeTo: .title3)).foregroundStyle(Theme.text)
            Text(ramp.map { schemeText($0, unit: unit) }.joined(separator: " · "))
                .font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
            if let next {
                Text("then \(next.exerciseName) · \(schemeText(next, unit: unit))")
                    .font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
    }

    // MARK: data

    /// Planned days whose session this phone finished (its end not yet confirmed by the server).
    var finishedOnThisPhone: Set<String> {
        _ = model.logRevision
        guard let all = try? model.account?.log.all() else { return [] }
        let ended = Set(all.filter { $0.name == .patchSession }.compactMap { m -> String? in
            guard let p = try? m.decodeArgs(SessionPatch.self), p.endedAt != nil else { return nil }
            return p.sessionId
        })
        return Set(all.filter { $0.name == .insertSession }.compactMap { m -> String? in
            guard let s = try? m.decodeArgs(SessionInsert.self), ended.contains(s.id) else { return nil }
            return s.plannedWorkoutId
        })
    }

    func load(refreshing: Bool = false) async {
        loading = true
        defer { loading = false }
        guard let account = model.account else { return }
        latest += 1
        let mine = latest, week = self.week
        // The synced rows (ST-167). They leave the week in the cache too, so
        // the session opens in a basement.
        if let rows = await account.localRows(refreshing: refreshing, online: model.isOnline),
           let answer = await rows.week(from: week.first!, to: week.last!, saving: account.cache) {
            guard mine == latest else { return }
            plan = Cached(value: answer.value.plan, fetchedAt: answer.fetchedAt, stale: answer.stale)
            rx = todays.flatMap { answer.value.prescriptions[$0.id] ?? [] }
            return
        }
        guard mine == latest else { return }
        let reads = account.reads
        let read = await reads.week(from: week.first!, to: week.last!)
        guard mine == latest else { return }
        plan = read
        var all: [ResolvedPrescription] = []
        for w in todays {
            // Also warms the cache, so the session opens in a basement.
            if let r = await reads.prescriptions(plannedWorkoutId: w.id) { all += r.value }
        }
        guard mine == latest else { return }
        rx = all
    }

    func start(_ w: PlannedWorkout?) { model.startSession(w) }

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
        guard let d = iso.date(from: date) else { return [date] }
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = startsOn + 1
        let start = cal.dateInterval(of: .weekOfYear, for: d)?.start ?? d
        return (0..<7).map { iso.string(from: cal.date(byAdding: .day, value: $0, to: start)!) }
    }

    static func longDate(_ date: String) -> String {
        guard let d = iso.date(from: date) else { return date }
        let f = DateFormatter()
        f.dateFormat = "EEEE d MMMM"
        return f.string(from: d)
    }
}

/// "3×3-5 @ 112.5 kg", read-only quote of the plan.
func schemeText(_ b: ResolvedPrescription, unit: LoadUnit) -> String {
    let reps = b.tracking == "done" ? "done" : b.tracking == "time" ? "timed"
        : b.repsMin == b.repsMax ? "\(b.repsMin)" : "\(b.repsMin)-\(b.repsMax)"
    var s = "\(b.sets)×\(reps)"
    if let kg = b.resolvedLoadKg ?? b.loadKg {
        let typed = b.enteredLoad.flatMap { v in b.enteredUnit.flatMap(LoadUnit.init(rawValue:)).map { TypedValue(value: v * (b.loadEntry == "per_side" ? 2 : 1), unit: $0) } }
        s += " @ \(formatLoadWithUnit(kg, unit, typed: typed))"
        if b.loadEntry == "per_side" { s += " total" }
    } else if let pct = b.loadPctTm {
        s += " @ \(jsNumberText(pct))% TM (no TM set)"
    }
    return s
}

/// M T W T F S S with each day's state, as the PWA's week strip shows it.
/// A draft is never MISSED; a day that has not happened is never failed.
struct WeekStrip: View {
    let dates: [String]
    let today: String
    let plan: TodayPlan?
    let finishedHere: Set<String>
    /// What a coach's plan says on a day with no lifting ("RUN", "UNREAD"), so it is not called rest.
    var runs: [String: String] = [:]
    /// The runs and ski days recorded, which leave the lifting's own state alone.
    var done: DoneActivitySide.Days = [:]

    enum DayState { case done, missed, skip, rest, today, draft, planned }

    func state(_ date: String) -> DayState {
        let days = (plan?.workouts ?? []).filter { $0.scheduledDate == date }
        guard !days.isEmpty else { return date == today ? .today : .rest }
        if days.contains(where: { plan!.doneWorkoutIds.contains($0.id) || finishedHere.contains($0.id) }) { return .done }
        if days.allSatisfy({ $0.skippedAt != nil }) { return .skip }
        if days.allSatisfy({ ($0.exerciseCount ?? 1) == 0 }) { return .draft }
        if date == today { return .today }
        return date < today ? .missed : .planned
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(dates, id: \.self) { d in
                let st = state(d)
                VStack(spacing: Tokens.s4) {
                    Text(Self.letter(d)).font(Typeface.mono(13)).foregroundStyle(Theme.textDim)
                    mark(st).frame(height: 22)
                    // A day with no lifting says what was done, else what was planned.
                    Text(st == .rest ? done[d]?.last?.word ?? runs[d] ?? label(st) : label(st)).font(Typeface.mono(11, .bold)).foregroundStyle(color(st))
                    recorded(d)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
                .padding(.vertical, Tokens.s4)
                .background(d == today ? Theme.key : .clear, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The sport's symbols, one of each. The line is kept on every day once any
    /// day has one, so the days stay level.
    @ViewBuilder
    func recorded(_ date: String) -> some View {
        if dates.contains(where: { done[$0] != nil }) {
            let items = done[date] ?? []
            HStack(spacing: Tokens.s1) {
                ForEach(Array(Set(items.map(\.symbol))).sorted().prefix(2), id: \.self) {
                    Image(systemName: $0).font(.system(size: 12)).foregroundStyle(Theme.textDim)
                }
            }
            .frame(height: 14)
            .accessibilityElement()
            .accessibilityLabel(items.map(\.spoken).joined(separator: ", "))
            .accessibilityHidden(items.isEmpty)
        }
    }

    @ViewBuilder
    func mark(_ s: DayState) -> some View {
        switch s {
        case .done: Text("✓").font(Typeface.sans(20)).foregroundStyle(Theme.text)
        case .missed: Text("!").font(Typeface.sans(20, .bold)).foregroundStyle(Theme.danger)
        case .skip: Text("—").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        case .today, .planned: Circle().fill(Theme.accent).frame(width: 14, height: 14)
        case .draft: Circle().stroke(Theme.controlOutline, lineWidth: 1.5).frame(width: 12, height: 12)
        case .rest: Text("·").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
        }
    }

    func label(_ s: DayState) -> String {
        switch s {
        case .done: "DONE"
        case .missed: "MISSED"
        case .skip: "SKIP"
        case .rest: "REST"
        case .today: "TODAY"
        case .draft: "DRAFT"
        case .planned: "PLAN"
        }
    }

    func color(_ s: DayState) -> Color {
        switch s {
        case .missed: Theme.danger
        case .today: Theme.accent
        default: Theme.textDim
        }
    }

    static func letter(_ date: String) -> String {
        guard let d = TodayView.iso.date(from: date) else { return "" }
        let f = DateFormatter()
        f.dateFormat = "EEEEE"
        return f.string(from: d)
    }
}

struct StaleNote: View {
    let stale: StaleReason
    let asOf: Date
    var body: some View {
        let when = asOf.formatted(.relative(presentation: .named))
        switch stale {
        case .offline:
            Label("Offline — showing what this phone saved \(when)", systemImage: "wifi.slash")
                .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
        case .refused:
            Label("Couldn’t refresh — showing what this phone saved \(when)", systemImage: "exclamationmark.circle")
                .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
        }
    }
}
