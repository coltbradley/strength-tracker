import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync
import SwiftUI

/// The live workout, Version D: Focus (one exercise, the rest timer, LAST SET)
/// or List (every exercise), both above ONE dock editor. Mirrors
/// pwa/src/screens/Session.tsx; the rules are docs/rules/live-session.md.
struct SessionView: View {
    @Environment(AppModel.self) private var app
    @Environment(RestController.self) private var rest
    @State private var model: SessionModel
    @State private var mode: Mode = .focus
    @State private var fixing: SetRow?
    @State private var finishing = false
    @State private var adding = false
    /// List is the short one, whose order can be changed.
    @State private var ordering = false
    @State private var noting: SetRow?
    @State private var skipping: Entry?
    @State private var swapping: Entry?
    /// The exercise whose own settings are open (ExercisePrefsSheet).
    @State private var configuring: Entry?
    @State private var demo: ExerciseDemoSheet.Target?
    /// The lift whose own page is open (LiftSheet).
    @State private var history: ExerciseDemoSheet.Target?
    /// "Add a set" after everything is done: the editor is back until it is logged.
    @State private var addingSet = false
    /// The session just ended, shown before going back to Today.
    @State private var ended: SessionSummary?

    enum Mode { case focus, list }

    init(model: SessionModel) {
        _model = State(initialValue: model)
    }

    var focus: Entry? { model.entries.first { $0.id == model.openEntryId } }

    /// This session's rest, while one is shown.
    var resting: RestState? { rest.rest.flatMap { $0.sessionId == model.session.id ? $0 : nil } }
    /// Nothing is left and no extra set was asked for.
    var isDone: Bool { model.nothingLeft && !addingSet }

    var body: some View { screen.modifier(KeepsAwake(isOn: ended == nil)) }

    @ViewBuilder
    var screen: some View {
        if let ended {
            NavigationStack {
                SessionDetailView(id: ended.id, summary: ended, title: model.session.label, unit: model.unit)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { app.presentedSession = nil }.accessibilityIdentifier("session-done")
                        }
                    }
            }
        } else {
            live
        }
    }

    var live: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                Group {
                    if mode == .focus { focusBody } else if ordering { orderBody } else { listBody }
                }
                .frame(maxHeight: .infinity)
                // Nothing is logged while the order is being changed, and the list needs the room.
                if !(mode == .list && ordering) {
                    Dock(model: model, namesExercise: mode == .list, noting: $noting,
                         skipping: $skipping, addingSet: $addingSet, finish: { finishing = true })
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $finishing) {
                EndView(model: model) { summary in
                    app.setActive(nil)
                    // An empty session has no page worth a stop.
                    if let summary, !model.sets.isEmpty { ended = summary } else { app.presentedSession = nil }
                }
            }
            .sheet(item: $fixing) { s in CorrectionSheet(model: model, original: s) }
            .sheet(isPresented: $adding) { AddExerciseSheet(model: model) }
            .sheet(item: $noting) { s in NoteSheet(model: model, target: s) }
            .sheet(item: $skipping) { e in SkipSheet(model: model, entry: e) }
            .sheet(item: $swapping) { e in SwapSheet(model: model, entry: e) }
            .sheet(item: $demo) { ExerciseDemoSheet(account: model.account, target: $0) }
            .sheet(item: $history) { LiftSheet(exerciseId: $0.id, name: $0.name) }
            .sheet(item: $configuring) { e in ExercisePrefsSheet(model: model, entry: e) }
        }
        .task {
            model.settings = app.settings
            await model.load()
            // The orphan card's Finish opens straight on the End screen.
            if app.presentedSessionOpensAtEnd {
                app.presentedSessionOpensAtEnd = false
                finishing = true
            }
        }
        .onChange(of: app.logRevision) { _, _ in model.refreshSets() }
        // Back after a while, or a pull has ended: another device may have changed this session's sets.
        .onChange(of: app.localRevision) { _, _ in Task { await model.readSetsAgain() } }
        .onChange(of: model.openEntryId) { _, _ in addingSet = false }
        .sensoryFeedback(.detent, trigger: model.orderChanges)
    }

    // MARK: header (≡ n/total · Focus | List · sync)

    var header: some View {
        HStack(spacing: Tokens.s5) {
            Menu {
                Button("Home") { app.presentedSession = nil }
                Button("Finish session") { finishing = true }
                Button("Add exercise") { adding = true }
                if let e = focus {
                    if model.skips[e.id]?.scope != .exercise {
                        Button("Swap this lift") { swapping = e }.disabled(!model.ready)
                    }
                    Button("\(e.name) settings") { configuring = e }
                }
                Picker("Unit for this session", selection: Binding(get: { model.unit }, set: { model.setUnit($0) })) {
                    Text("kg").tag(LoadUnit.kg)
                    Text("lb").tag(LoadUnit.lb)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal")
                    let totals = model.totals
                    Text("\(totals.done)/\(totals.target)")
                }
                .font(Typeface.sans(16, .bold))
                .foregroundStyle(Theme.text)
                .frame(minWidth: 72, minHeight: Theme.minTarget)
                .padding(.horizontal, Tokens.s4)
                .overlay(Capsule().stroke(Theme.text, lineWidth: 1.5))
            }
            .accessibilityIdentifier("session-menu")

            HStack(spacing: 0) {
                modeButton("Focus", .focus)
                modeButton("List", .list)
            }
            .padding(2)
            .overlay(Capsule().stroke(Theme.text, lineWidth: 1.5))

            Spacer(minLength: 0)
            BugBarButton(screen: "Workout").inBar
            SyncChip()
        }
        .padding(.horizontal, Theme.gutter)
        .frame(minHeight: 64)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    func modeButton(_ title: String, _ m: Mode) -> some View {
        Button {
            mode = m
            ordering = false
        } label: {
            Text(title).font(Typeface.sans(15, .bold))
                .foregroundStyle(mode == m ? Theme.onAccent : Theme.textDim)
                .frame(minWidth: 56, minHeight: Theme.minTarget)
                .background(mode == m ? Theme.accent : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(mode == m ? .isSelected : [])
        .accessibilityIdentifier("mode-\(title.lowercased())")
    }

    // MARK: Focus

    var focusBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                if let stale = model.stale, let asOf = model.asOf { StaleNote(stale: stale, asOf: asOf) }
                if let e = focus {
                    if let line = model.supersetLine(e) {
                        Text(line).eyebrow(Theme.accent, weight: .bold)
                    }
                    HStack(alignment: .top) {
                        Text(e.name).font(Typeface.sans(32, .heavy, relativeTo: .largeTitle))
                            .tracking(32 * Tokens.trackTight).foregroundStyle(Theme.text)
                            .accessibilityIdentifier("focus-title")
                        Spacer(minLength: 0)
                        Button { demo = .init(id: e.exerciseId, name: e.name) } label: {
                            Image(systemName: "info.circle").font(.title2).foregroundStyle(Theme.textDim)
                                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                        }
                        .accessibilityLabel("How to do \(e.name)")
                        .accessibilityIdentifier("show-demo")
                    }
                    if let from = model.replaced(by: e) { standingIn(e, for: from) }
                    if model.canRemove(e) { added(e) }
                    progress(e)
                    if let skip = model.skips[e.id], skip.scope == .exercise {
                        skippedBlock(e, skip)
                    } else {
                        // The plan, last time and the coach stay put whether or not the rest is running.
                        if let r = resting, !isDone {
                            if rest.isOver { RestOverLine(startedAt: r.startedAt) } else { RestBlock(rest: r) }
                        }
                        facts(e)
                        if !isDone { WarmUpHelp(model: model, entry: e).id(e.id) }
                        if !isDone { LoadPicture(model: model, entry: e, compact: resting != nil && !rest.isOver, openSettings: { configuring = e }) }
                    }
                    if let last = model.lastSet { LastSetCard(model: model, last: last, fixing: $fixing) }
                    if !model.nothingLeft, model.firstUnfinished() == nil {
                        Button("Finish session") { finishing = true }.buttonStyle(KeyButtonStyle())
                    }
                    upNext(after: e)
                } else if !model.loading, model.isPlanMissing {
                    Text("This workout’s plan isn’t on this phone, and it could not be read. Try again with a connection, or add an exercise.")
                        .font(Words.body).foregroundStyle(Theme.textDim)
                    Button("Try again") { Task { await model.load() } }.buttonStyle(KeyButtonStyle())
                    Button("Add exercise") { adding = true }.buttonStyle(KeyButtonStyle())
                } else if !model.loading {
                    Text("No exercises yet. Add one to start logging.").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                    Button("Add exercise") { adding = true }.buttonStyle(KeyButtonStyle())
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s6)
        }
    }

    /// "Set 2 of 3" and its segments, the only place Focus says it.
    @ViewBuilder
    func progress(_ e: Entry) -> some View {
        let isWarmup = model.nextKind(e) == .warmup
        let total = isWarmup ? e.warmupSets : e.targetSets
        HStack(spacing: Tokens.s4) {
            Text(model.step(e)).eyebrow(size: 14).rolls(model.step(e)).accessibilityIdentifier("step")
            Spacer(minLength: 0)
            DoLaterButton(model: model, entry: e)
        }
        if total > 0 {
            SetSegments(done: min(isWarmup ? model.count(e, .warmup) : model.progress(e), total), total: total)
        }
    }

    /// What is asked for, what was done last time, and what the coach says.
    @ViewBuilder
    func facts(_ e: Entry) -> some View {
        let plan = isDone ? nil : model.nextBracket(e), last = model.lastTimeText(e)
        if plan != nil || last != nil {
            HStack(spacing: Tokens.s4) {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    if let plan {
                        Text(schemeText(plan, unit: model.unit)).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                            .accessibilityIdentifier("plan-line")
                    }
                    if let last {
                        Text(last).font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                            .accessibilityIdentifier("last-time")
                    }
                }
                Spacer(minLength: 0)
                if last != nil {
                    Button("History") { history = .init(id: e.exerciseId, name: e.name) }.buttonStyle(LinkButtonStyle())
                        .accessibilityLabel("History of \(e.name)")
                        .accessibilityIdentifier("lift-history")
                }
            }
        }
        // "Coach" once, however many notes: the load to put on comes right under them.
        let notes = isDone ? [] : model.coachNotes(e)
        if !notes.isEmpty {
            (Text("Coach ").font(Typeface.sans(16, .bold)) + Text(verbatim: notes.joined(separator: "\n")).font(Typeface.sans(16)))
                .foregroundStyle(Theme.text)
                .accessibilityIdentifier("coach-note")
        }
    }

    /// Which lift this one is done in place of, and the way back while nothing is logged on it.
    func standingIn(_ e: Entry, for from: Entry) -> some View {
        HStack(spacing: Tokens.s4) {
            Text("In place of \(from.name)").font(Words.body).foregroundStyle(Theme.textDim)
                .accessibilityIdentifier("swapped-from")
            Spacer(minLength: 0)
            if model.canUndoSwap(from) {
                Button("Undo") { model.unskip(from) }.buttonStyle(LinkButtonStyle())
                    .accessibilityLabel("Go back to \(from.name)")
                    .accessibilityIdentifier("swap-undo")
            }
        }
    }

    /// Not in the plan, and nothing logged yet: it can still go.
    func added(_ e: Entry) -> some View {
        HStack(spacing: Tokens.s4) {
            Text("Added today").font(Words.body).foregroundStyle(Theme.textDim)
            Spacer(minLength: 0)
            Button("Remove") { model.removeExtra(e) }.buttonStyle(LinkButtonStyle())
                .disabled(!model.ready)
                .accessibilityLabel("Remove \(e.name) from this workout")
                .accessibilityIdentifier("remove-added")
        }
    }

    func skippedBlock(_ e: Entry, _ skip: SkipRecord) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Skipped").eyebrow(Theme.danger, weight: .bold)
            if let r = model.skipReason(e.id) { Text(r).font(Typeface.sans(16)).foregroundStyle(Theme.text) }
            if model.canUndoSwap(e), let x = model.standIn(for: e) {
                Text("\(x.name) is in its place.").font(Typeface.sans(16)).foregroundStyle(Theme.text)
            }
            Text("Recorded when you finish, so the coach knows why.").font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
            Button("Unskip") { model.unskip(e) }.buttonStyle(KeyButtonStyle()).fixedSize()
                .accessibilityIdentifier("unskip")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.rPanel)
    }

    @ViewBuilder
    func upNext(after e: Entry) -> some View {
        if model.isFinished(e), let next = model.firstUnfinished(), next.id != e.id {
            Button { model.openEntryId = next.id } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Up next").eyebrow(weight: .bold)
                    Text(next.name).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle(radius: Tokens.rPanel)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: List

    var orderBody: some View {
        VStack(spacing: 0) {
            if let r = resting, !isDone {
                Group { if rest.isOver { RestOverLine(startedAt: r.startedAt) } else { RestBlock(rest: r, isCompact: true) } }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, Tokens.s6)
            }
            LiftOrderView(model: model) { ordering = false }
        }
    }

    var listBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                if let stale = model.stale, let asOf = model.asOf { StaleNote(stale: stale, asOf: asOf) }
                HStack {
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text(SessionPage.title(session: model.session.id, label: model.session.label, lifts: [])).eyebrow(weight: .bold)
                        Text("\(model.entries.filter(model.isFinished).count) of \(model.entries.count) done").eyebrow()
                    }
                    Spacer(minLength: Tokens.s4)
                    if model.canReorder {
                        Button("Change order") {
                            Keyboard.hide()
                            ordering = true
                        }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("change-order")
                    }
                }
                if let r = resting, !isDone {
                    if rest.isOver { RestOverLine(startedAt: r.startedAt) } else { RestBlock(rest: r, isCompact: true) }
                }
                ForEach(model.entries) { e in
                    if let heading = model.heading(e) {
                        Text(heading).eyebrow(weight: .bold).padding(.top, Tokens.s4)
                    }
                    EntryCard(model: model, entry: e) { fixing = $0 }
                        .id(e.id)
                        .onTapGesture {
                            model.openEntryId = e.id
                            mode = .focus
                        }
                }
                HStack(spacing: Tokens.s6) {
                    Button("Home") { app.presentedSession = nil }.buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                    Button("Finish session") { finishing = true }.buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                        .accessibilityIdentifier("list-finish")
                }
                .padding(.top, Tokens.s6)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s8)
        }
    }
}

// MARK: - pieces

/// The phone does not lock itself between sets. Off again once the session is
/// ended, its screen is left, or the app is not in front.
private struct KeepsAwake: ViewModifier {
    let isOn: Bool
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: isOn && phase == .active, initial: true) { _, isAwake in UIApplication.shared.isIdleTimerDisabled = isAwake }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

/// One segment per planned set: done, current, future.
struct SetSegments: View {
    let done: Int
    let total: Int
    var body: some View {
        HStack(spacing: Tokens.s2) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i < done ? Theme.completed : i == done ? Theme.current : .clear)
                    .overlay(Capsule().stroke(i <= done ? .clear : Theme.future, lineWidth: 1.5))
                    .frame(height: 12)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) sets done")
    }
}

/// The countdown, −30, +30 and End, over the bar that runs down. Focus shows
/// it large, List small.
struct RestBlock: View {
    let rest: RestState
    var isCompact = false
    @Environment(RestController.self) private var controller

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            HStack(spacing: Tokens.s4) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    clock(max(0, rest.endsAt.timeIntervalSince(ctx.date)))
                }
                Spacer(minLength: 0)
                Button("−30") { controller.add(seconds: -30) }.buttonStyle(RoundKeyStyle())
                    .accessibilityLabel("30 seconds less rest")
                Button("+30") { controller.add(seconds: 30) }.buttonStyle(RoundKeyStyle())
                    .accessibilityLabel("30 seconds more rest")
                Button("End") { controller.endEarly() }.buttonStyle(RoundKeyStyle())
                    .accessibilityLabel("End rest now")
                    .accessibilityIdentifier("end-rest")
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in bar(ctx.date) }
        }
    }

    func clock(_ left: TimeInterval) -> some View {
        Text(Self.clock(left))
            .font(Typeface.sans(isCompact ? 28 : 54, .heavy, relativeTo: .largeTitle).monospacedDigit())
            .foregroundStyle(Theme.text)
            .lineLimit(1).minimumScaleFactor(0.5)
            .accessibilityLabel("Resting, \(Self.clock(left)) left")
            .accessibilityIdentifier("rest-clock")
    }

    func bar(_ now: Date) -> some View {
        let left = max(0, rest.endsAt.timeIntervalSince(now))
        let total = max(1, rest.endsAt.timeIntervalSince(rest.startedAt))
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ruleHair)
                Capsule().fill(Theme.accent).frame(width: g.size.width * min(1, left / total))
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }

    static func clock(_ s: TimeInterval) -> String {
        let n = Int(s.rounded(.up))
        return "\(n / 60):\(String(format: "%02d", n % 60))"
    }
}

/// "Rest over · 2:07": one line, still counting, because the next set records it.
struct RestOverLine: View {
    let startedAt: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let line = RestRules.overLine(elapsed: ctx.date.timeIntervalSince(startedAt)) {
                Text(line).font(Typeface.sans(18, .bold).monospacedDigit()).foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("rest-over")
            }
        }
    }
}

struct RoundKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(17, .bold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .frame(minWidth: 52, minHeight: Theme.minTarget)
            .background(configuration.isPressed ? Theme.keyPress : Theme.key, in: Capsule())
    }
}

/// LAST SET: one set's own receipt, never a claim it has not earned.
struct LastSetCard: View {
    @Bindable var model: SessionModel
    let last: LoggedSet
    @Binding var fixing: SetRow?

    /// Its exercise is named only when it is not the one on screen.
    var line: String {
        let text = formatSet(last.row, unit: model.unit)
        let isOpen = model.entries.first { $0.id == model.openEntryId }?.exerciseId == last.row.exerciseId
        return isOpen ? text : "\(model.entryName(for: last.row.exerciseId)) · \(text)"
    }

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Tokens.s2) {
                Text("Last set").eyebrow(size: 13)
                Text(line)
                    .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("last-set-line")
                if let best = model.bestText(last.row) {
                    Text(best).font(Words.noteStrong).foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("last-set-best")
                }
                if let note = model.notes[last.row.id] {
                    Text("Note · \(note)").font(Typeface.sans(14)).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("last-set-note")
                }
                ReceiptLabel(receipt: last.receipt)
            }
            Spacer()
            Button("Fix") { fixing = last.row }.buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("fix-last-card")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.rPanel)
    }
}

struct EntryCard: View {
    @Bindable var model: SessionModel
    let entry: Entry
    /// Any logged set can be fixed, not only the last.
    let fix: (SetRow) -> Void

    var body: some View {
        let logged = model.setsFor(entry)
        let upcoming = model.upcoming(entry)
        let planned = logged.count + upcoming.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                if let label = model.supersetLabel(entry) {
                    Text(label).font(Typeface.mono(14, .bold)).foregroundStyle(Theme.accent)
                }
                Text(entry.name).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text(entry.targetSets > 0 ? "\(model.progress(entry))/\(entry.targetSets)" : "\(logged.count)")
                    .font(Typeface.mono(14)).foregroundStyle(Theme.textDim)
            }
            .padding(.bottom, Tokens.s4)
            ForEach(0..<planned, id: \.self) { i in
                row(i, logged: logged, upcoming: upcoming)
            }
            if planned == 0 {
                Text("No sets yet").font(Typeface.mono(14)).foregroundStyle(Theme.textDim).padding(.vertical, Tokens.s4)
            }
        }
        .cardStyle(padding: Tokens.s8, radius: Tokens.radiusCard)
        .overlay(alignment: .leading) {
            if model.openEntryId == entry.id {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3).padding(.vertical, Tokens.s6)
            }
        }
        .contentShape(Rectangle())
        .accessibilityIdentifier("entry-\(entry.exerciseId)")
    }

    @ViewBuilder
    func row(_ i: Int, logged: [LoggedSet], upcoming: [ResolvedPrescription]) -> some View {
        if i < logged.count {
            let s = logged[i]
            Button { fix(s.row) } label: { loggedRow(s, logged[...i].filter { $0.row.setType != .warmup }.count) }
                .buttonStyle(.plain)
                .disabled(!model.ready)
                .accessibilityHint("Fixes this set")
                .accessibilityIdentifier("logged-set")
        } else {
            let isNext = i == logged.count
            let at = i - logged.count
            let b = upcoming.indices.contains(at) ? upcoming[at] : nil
            let before = logged.filter { $0.row.setType != .warmup }.count + upcoming.prefix(at + 1).filter { $0.setType != .warmup }.count
            HStack(spacing: Tokens.s6) {
                number(b?.setType == .warmup, before).font(Typeface.mono(14, isNext ? .bold : .regular))
                    .foregroundStyle(isNext ? Theme.current : Theme.textDim).frame(width: 22, alignment: .leading)
                Text(b.map { plannedLine($0) } ?? "—").font(Typeface.mono(15, isNext ? .bold : .regular))
                    .foregroundStyle(isNext ? Theme.text : Theme.textDim)
                Spacer()
                if isNext { Text("NEXT").font(Typeface.mono(13, .bold)).tracking(13 * Tokens.track2).foregroundStyle(Theme.current) }
            }
            .frame(minHeight: Theme.minTarget)
            .padding(.horizontal, isNext ? Tokens.s4 : 0)
            .background(isNext ? Theme.surfaceCurrent : .clear, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        }
    }

    func loggedRow(_ s: LoggedSet, _ n: Int) -> some View {
        let rest = s.row.restSecondsActual.map { " · rest \(RestBlock.clock(TimeInterval($0)))" } ?? ""
        return HStack(spacing: Tokens.s6) {
            number(s.row.setType == .warmup, n)
                .font(Typeface.mono(14)).foregroundStyle(Theme.textDim).frame(width: 22, alignment: .leading)
            Text(formatSet(s.row, unit: model.unit, namesWarmup: false) + rest)
                .font(Typeface.mono(15)).foregroundStyle(Theme.text)
            Spacer()
            Text(receiptMark(s.receipt)).font(Typeface.mono(15, .bold)).foregroundStyle(receiptColor(s.receipt))
                .accessibilityLabel(s.receipt.label)
            Image(systemName: "chevron.right").font(Words.note).foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "W" for a warm-up; working sets count from 1, as "Set 1 of 3" does.
    func number(_ isWarmup: Bool, _ n: Int) -> Text {
        isWarmup ? Text("W").accessibilityLabel("Warm-up") : Text("\(n)").accessibilityLabel("Set \(n)")
    }

    func plannedLine(_ b: ResolvedPrescription) -> String {
        let load = (b.resolvedLoadKg ?? b.loadKg).map {
            WrittenSet(kg: $0, entry: b.loadEntry, enteredLoad: b.enteredLoad, enteredUnit: b.enteredUnit, reps: 0)
        }
        return SessionWords.planned(load: load, tracking: b.tracking, repsMin: b.repsMin, repsMax: b.repsMax, model.unit)
    }
}

func writtenSet(_ s: SetRow) -> WrittenSet {
    WrittenSet(kg: s.loadKg, entry: s.loadEntry, enteredLoad: s.enteredLoad, enteredUnit: s.enteredUnit, reps: s.reps,
               seconds: s.durationSeconds)
}

/// "60 kg × 15 · RPE 8 · warm-up". `namesWarmup` false where the kind is said beside it.
func formatSet(_ s: SetRow, unit: LoadUnit, namesWarmup: Bool = true) -> String {
    let isSaid = !namesWarmup && s.setType == .warmup
    return SetWords.one(writtenSet(s), unit) + SessionWords.tail(rpe: s.rpe, type: isSaid ? nil : s.setType)
}

func receiptMark(_ r: SetReceipt) -> String {
    switch r {
    case .saved: "✓"
    case .onThisPhone, .correctionWaiting: "◐"
    case .sending: "↑"
    case .needsReview: "!"
    case .held: "‖"
    }
}

func receiptColor(_ r: SetReceipt) -> Color {
    switch r {
    case .needsReview: Theme.danger
    case .saved: Theme.text
    default: Theme.textDim
    }
}

struct ReceiptLabel: View {
    let receipt: SetReceipt
    var body: some View {
        Text("\(receiptMark(receipt)) \(receipt.label)")
            .font(Typeface.mono(13))
            .foregroundStyle(receipt.isReview ? Theme.danger : Theme.textDim)
            .accessibilityIdentifier("receipt")
    }
}

extension SetReceipt {
    var isReview: Bool { if case .needsReview = self { return true } else { return false } }
}

// MARK: - the dock

/// The ONE editor: the load and reps cards, the keys, LOG SET. Never reads or
/// writes a correction's draft. When nothing is left it leads with the finish,
/// and "Add a set" brings the editor back.
struct Dock: View {
    @Bindable var model: SessionModel
    /// List has no exercise at the top, so the dock says which one this is.
    let namesExercise: Bool
    @Binding var noting: SetRow?
    @Binding var skipping: Entry?
    @Binding var addingSet: Bool
    let finish: () -> Void
    @FocusState private var loadFocused: Bool
    /// What the open RPE row is for. Fixed when it opens: the rest may end under the thumb.
    @State private var rating: Rating?

    /// Bodyweight lifts whose load field was asked for.
    @State private var addingLoad: Set<String> = []
    @State private var keyboardIsUp = false

    enum Rating: Equatable { case next, logged(SetRow) }

    var entry: Entry? { model.entries.first { $0.id == model.openEntryId } }

    var body: some View {
        VStack(spacing: Tokens.s6) {
            if let e = entry {
                if namesExercise {
                    Text("\(e.name) · \(model.step(e))").font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let reason = model.blockedReason {
                    HStack {
                        Text(reason).font(Typeface.sans(14)).foregroundStyle(Theme.danger)
                        Spacer()
                        Button("Reload") { Task { await model.load() } }.buttonStyle(KeyButtonStyle()).fixedSize()
                    }
                }
                if let error = model.error, error != model.blockedReason {
                    Text(error).font(Typeface.sans(14)).foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.nothingLeft && !addingSet {
                    finishFirst
                } else {
                    // Until the first reads answer, a set could be given the wrong
                    // place, or one hand's load taken for the whole.
                    editor(e).disabled(!model.ready).opacity(model.ready ? 1 : 0.5)
                }
            }
        }
        .onChange(of: model.openEntryId) { _, _ in rating = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardIsUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardIsUp = false }
        .padding(.horizontal, Tokens.s6)
        .padding(.top, Tokens.s8)
        .padding(.bottom, Tokens.s4)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: Tokens.rDock, topTrailingRadius: Tokens.rDock)
                .fill(Theme.dock)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: Tokens.rDock, topTrailingRadius: Tokens.rDock)
                    .stroke(Theme.dockEdge, lineWidth: 1).padding(.bottom, -2))
                .ignoresSafeArea(edges: .bottom)
        )
    }

    @ViewBuilder
    var finishFirst: some View {
        HStack(spacing: Tokens.s4) {
            Button("Add a set") { addingSet = true }.buttonStyle(KeyButtonStyle())
                .accessibilityIdentifier("add-set")
            Button("Note") { noting = model.lastSet?.row }.buttonStyle(KeyButtonStyle())
                .disabled(model.lastSet == nil)
                .opacity(model.lastSet == nil ? 0.5 : 1)
                .accessibilityLabel("Note on the last set")
                .accessibilityIdentifier("note")
        }
        Button("Finish session", action: finish)
            .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 24, weight: .heavy))
            .accessibilityIdentifier("finish-session")
    }

    @ViewBuilder
    func editor(_ e: Entry) -> some View {
        let d = Binding(get: { model.draft(for: e) }, set: { model.drafts[e.id] = $0 })
        if !e.isTick {
            HStack(spacing: Tokens.s6) {
                if showsLoad(e, d.wrappedValue) { loadCard(e, d) }
                if e.isTimed {
                    NumberCard(minus: { setSeconds(e, d, max(5, d.wrappedValue.durationSeconds - 5)) },
                               plus: { setSeconds(e, d, min(7200, d.wrappedValue.durationSeconds + 5)) },
                               caption: "sec", minusLabel: "Shorter", plusLabel: "Longer") {
                        CountField(value: Binding(get: { d.wrappedValue.durationSeconds }, set: { setSeconds(e, d, $0) }),
                                   least: 1, most: 7200, unit: "seconds").id(e.id)
                    }
                    .frame(maxWidth: showsLoad(e, d.wrappedValue) ? 150 : .infinity)
                } else {
                    NumberCard(minus: { d.wrappedValue.setReps(max(0, d.wrappedValue.reps - 1)) },
                               plus: { d.wrappedValue.setReps(min(100, d.wrappedValue.reps + 1)) },
                               caption: "reps", minusLabel: "Fewer reps", plusLabel: "More reps") {
                        CountField(value: Binding(get: { d.wrappedValue.reps }, set: { d.wrappedValue.setReps($0) }), most: 100, unit: "reps").id(e.id)
                            .accessibilityIdentifier("reps-value")
                    }
                    .frame(maxWidth: showsLoad(e, d.wrappedValue) ? 150 : .infinity)
                }
            }
        }
        // While a number is typed the keyboard has their place.
        if !keyboardIsUp {
            if e.isBodyweight, !e.isTick { addedLoadKey(e, d) }
            if e.isTimed { holdKey(e) }
            if let rating { rpeRow(rating, d) }
            keys(e, d)
            if e.warmupSets > 0, rating == nil { kindChoice(e) }
        }
        Button(SessionWords.logLabel(isTick: e.isTick, isWarmup: model.nextKind(e) == .warmup)) {
            Keyboard.hide()
            // Logged with the clock running: the hold ends here.
            model.stopHold(e)
            if model.log(e, draft: d.wrappedValue) {
                rating = nil
                addingSet = false
            }
        }
        .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 26, weight: .heavy, uppercase: true,
                                        enabled: model.blockedReason == nil))
        .disabled(model.blockedReason != nil)
        .accessibilityIdentifier("log-set")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if loadFocused, let fine = model.fineStepValue(e) {
                    let step = jsNumberText(fine)
                    Button("− \(step)") { bump(e, d, -fine) }
                        .accessibilityLabel("Decrease load by \(step) \(model.unit.rawValue)")
                    Button("+ \(step)") { bump(e, d, fine) }
                        .accessibilityLabel("Increase load by \(step) \(model.unit.rawValue)")
                }
                Spacer()
                Button("Done") { Keyboard.hide() }
            }
        }
    }

    /// Seconds set by hand. A clock still running would write over them at Log.
    func setSeconds(_ e: Entry, _ d: Binding<Draft>, _ seconds: Int) {
        model.dropHold(e)
        d.wrappedValue.setSeconds(seconds)
    }

    func showsLoad(_ e: Entry, _ d: Draft) -> Bool {
        AddedLoad.isShown(isBodyweight: e.isBodyweight, isAsked: addingLoad.contains(e.id), typed: d.typedForWrite(model.unit)?.value)
    }

    func loadCard(_ e: Entry, _ d: Binding<Draft>) -> some View {
        NumberCard(
            minus: { bump(e, d, -model.stepValue(e)) }, plus: { bump(e, d, model.stepValue(e)) },
            caption: caption(e, d.wrappedValue), minusLabel: "Less weight", plusLabel: "More weight"
        ) {
            TextField("0", text: Binding(get: { d.wrappedValue.load }, set: { typeLoad(e, d, $0) }))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .font(Typeface.sans(44, .heavy, relativeTo: .largeTitle).monospacedDigit())
                .foregroundStyle(Theme.text)
                .minimumScaleFactor(0.5)
                .focused($loadFocused)
                .accessibilityIdentifier("load-field")
        }
        .frame(maxWidth: .infinity)
    }

    func addedLoadKey(_ e: Entry, _ d: Binding<Draft>) -> some View {
        let isOn = showsLoad(e, d.wrappedValue)
        return Button(isOn ? "Remove load" : "+ Add load") {
            if isOn {
                Keyboard.hide()
                d.wrappedValue.type("0")
                addingLoad.remove(e.id)
            } else {
                d.wrappedValue.type("")
                addingLoad.insert(e.id)
                loadFocused = true
            }
        }
        .buttonStyle(LinkButtonStyle())
        .accessibilityHint(isOn ? "Back to bodyweight alone" : "A belt or a vest")
        .accessibilityIdentifier("added-load")
    }

    /// The lifter's own number. Its field stays while it is typed, zero or blank too.
    func typeLoad(_ e: Entry, _ d: Binding<Draft>, _ text: String) {
        if e.isBodyweight, text != d.wrappedValue.load { addingLoad.insert(e.id) }
        d.wrappedValue.type(text)
    }

    /// Starts and stops the clock of a timed hold.
    @ViewBuilder
    func holdKey(_ e: Entry) -> some View {
        if let start = model.holdStart(e) {
            Button { model.stopHold(e) } label: {
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                    Text("Stop · \(RestBlock.clock(TimeInterval(Hold.seconds(from: start, to: ctx.date))))").monospacedDigit()
                }
            }
            .buttonStyle(KeyButtonStyle(selected: true))
            .accessibilityLabel("Stop the timer")
            .accessibilityIdentifier("hold-stop")
        } else {
            Button("Start timer") {
                Keyboard.hide()
                model.startHold(e)
            }
            .buttonStyle(KeyButtonStyle())
            .accessibilityHint("Times the hold and fills in the seconds")
            .accessibilityIdentifier("hold-start")
        }
    }

    /// What the set about to be logged is. The plan suggests, one tap decides.
    func kindChoice(_ e: Entry) -> some View {
        let kind = model.nextKind(e)
        return HStack(spacing: Tokens.s4) {
            kindKey("Warm-up", .warmup, e, kind)
            kindKey("Working", .working, e, kind)
        }
    }

    func kindKey(_ title: String, _ kind: BracketKind, _ e: Entry, _ now: BracketKind) -> some View {
        Button(title) { model.setKind(e, kind) }
            .buttonStyle(KeyButtonStyle(selected: kind == now, height: Theme.minTarget))
            .accessibilityAddTraits(kind == now ? .isSelected : [])
            .accessibilityIdentifier("kind-\(kind.rawValue)")
    }

    func keys(_ e: Entry, _ d: Binding<Draft>) -> some View {
        HStack(spacing: Tokens.s4) {
            let last = model.ratedSet(e)
            // A movement that is only ticked off has no effort of its own to rate.
            if !e.isTick || last != nil { rpeKey(last, d) }
            Button("Note") { noting = model.lastSet?.row }
                .buttonStyle(KeyButtonStyle())
                .disabled(model.lastSet == nil)
                .opacity(model.lastSet == nil ? 0.5 : 1)
                .accessibilityIdentifier("note")
            Button(model.skips[e.id] == nil ? "Skip" : model.warmupsSkipped(e) ? "Undo warm-up skip" : "Unskip") {
                if model.skips[e.id] == nil { skipping = e } else { model.unskip(e) }
            }
            .buttonStyle(KeyButtonStyle())
            .accessibilityIdentifier("skip")
        }
    }

    /// `last`: the set just logged, while it is the one to rate.
    func rpeKey(_ last: SetRow?, _ d: Binding<Draft>) -> some View {
        let rpe = last == nil ? d.wrappedValue.rpe : last?.rpe
        return Button(rpe.map { "RPE \(jsNumberText($0))" } ?? "RPE") {
            if rating != nil { rating = nil } else if let last { rating = .logged(last) } else { rating = .next }
        }
        .buttonStyle(KeyButtonStyle(selected: rpe != nil))
        .accessibilityHint(last == nil ? "Rates the next set" : "Rates the set just logged")
        .accessibilityIdentifier("rpe")
    }

    /// One tap rates the set and puts the grid away; the key then reads "RPE 8".
    func rpeRow(_ rating: Rating, _ d: Binding<Draft>) -> some View {
        var last: SetRow?
        if case let .logged(s) = rating { last = s }
        let rpe = last == nil ? d.wrappedValue.rpe : last?.rpe
        return VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(RpeKey.question(last: last.map { model.describe($0) })).font(Words.noteStrong).foregroundStyle(Theme.text)
                .accessibilityIdentifier("rpe-question")
            KeyGrid(values: Rpe.choices) { v in
                Button(jsNumberText(v)) { rate(rating, rpe == v ? nil : v, d) }
                    .buttonStyle(KeyButtonStyle(selected: rpe == v, size: 18))
                    .accessibilityLabel("RPE \(jsNumberText(v))")
            }
        }
    }

    func rate(_ rating: Rating, _ rpe: Double?, _ d: Binding<Draft>) {
        switch rating {
        case .next: d.wrappedValue.rpe = rpe
        case let .logged(s): model.rate(s, rpe)
        }
        self.rating = nil
    }

    func caption(_ e: Entry, _ d: Draft) -> String {
        var s = d.loadEntry == .perSide ? "\(model.unit.rawValue) per hand" : model.unit.rawValue
        if e.isBodyweight { s += " added" }
        if let source = d.source { s += " · \(source)" }
        return s
    }

    func bump(_ e: Entry, _ d: Binding<Draft>, _ delta: Double) {
        let current = Double(d.wrappedValue.load.replacingOccurrences(of: ",", with: ".")) ?? 0
        let next = max(0, ((current + delta) * 1000).rounded() / 1000)
        typeLoad(e, d, jsNumberText(next))
    }
}

/// Keys in rows of four: even columns inside the margins on every phone.
/// (A key is at least 60 pt wide with its padding, so six or eight do not fit.)
struct KeyGrid<Value: Hashable, Key: View>: View {
    let values: [Value]
    @ViewBuilder let key: (Value) -> Key

    private var rows: [[Value]] {
        stride(from: 0, to: values.count, by: 4).map { Array(values[$0..<min($0 + 4, values.count)]) }
    }

    var body: some View {
        Grid(horizontalSpacing: Tokens.s4, verticalSpacing: Tokens.s4) {
            ForEach(rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { key($0) }
                }
            }
        }
    }
}

/// A white number card: − value +, the unit caption under the value.
struct NumberCard<Value: View>: View {
    var minus: (() -> Void)?
    var plus: (() -> Void)?
    let caption: String
    var minusLabel = ""
    var plusLabel = ""
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(spacing: 0) {
            if let minus {
                key("minus", minus).accessibilityLabel(minusLabel)
            }
            VStack(spacing: 0) {
                value()
                Text(caption).font(Typeface.mono(13)).foregroundStyle(Theme.textDim).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            if let plus {
                key("plus", plus).accessibilityLabel(plusLabel)
            }
        }
        .foregroundStyle(Theme.text)
        .frame(minHeight: 84)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rPanel))
    }

    /// The whole frame takes the tap: around the button, it would be the thin sign alone.
    private func key(_ sign: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: sign).font(.system(size: 22, weight: .semibold))
                .frame(width: Theme.minTarget, height: 64)
                .contentShape(Rectangle())
        }
        // Held down, it goes on counting.
        .buttonRepeatBehavior(.enabled)
    }
}

enum Keyboard {
    @MainActor static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The reps or the seconds: a number that can be tapped and typed. The one it
/// had stays, dim, until a digit replaces it.
struct CountField: View {
    @Binding var value: Int
    var least = 0
    let most: Int
    /// "reps", for VoiceOver.
    let unit: String
    var size: CGFloat = 44
    @State private var isTyping = false
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if isTyping {
            TextField("\(value)", text: Binding(get: { text }, set: { type($0) }))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(face).foregroundStyle(Theme.text)
                .minimumScaleFactor(0.5)
                .focused($isFocused)
                .onAppear { isFocused = true }
                .onChange(of: isFocused) { _, isIn in if !isIn { isTyping = false } }
                // − and + beside it, while it is typed: the field shows what will be logged.
                .onChange(of: value) { _, now in if Int(text) != now { text = "\(now)" } }
                .accessibilityLabel(unit)
        } else {
            Button {
                text = ""
                isTyping = true
            } label: {
                Text("\(value)").font(face).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .rolls(value)
                    .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(value) \(unit)")
            .accessibilityHint("Types it")
        }
    }

    private var face: Font { Typeface.sans(size, .heavy, relativeTo: .largeTitle).monospacedDigit() }

    private func type(_ new: String) {
        let typed = CountEntry.typed(new, least: least, most: most)
        text = typed.text
        if let n = typed.value { value = n }
    }
}

/// A number that rolls to its next value, or simply changes under Reduce Motion.
private struct Rolling<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: value)
    }
}

extension View {
    func rolls<Value: Equatable>(_ value: Value) -> some View { modifier(Rolling(value: value)) }
}

// MARK: - sheets

/// Fix a logged set: a void plus a new row at the same place, in the SET's
/// own load convention. Never reads or writes the staged next-set draft.
struct CorrectionSheet<Session: FixableSession>: View {
    let model: Session
    let original: SetRow
    @Environment(\.dismiss) private var dismiss
    @State private var load = ""
    @State private var reps = 0
    @State private var seconds = 0
    @State private var rpe: Double?
    @State private var setType: SetType = .working
    @State private var removing = false

    var unit: LoadUnit { model.fixStart(original).unit }
    var mode: LoadEntryMode { model.fixStart(original).mode }
    var isTimed: Bool { original.durationSeconds != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text("Was").eyebrow()
                        Text(model.describe(original))
                            .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    }
                    HStack(spacing: Tokens.s6) {
                        NumberCard(caption: mode == .perSide ? "\(unit.rawValue) per hand" : unit.rawValue) {
                            TextField("0", text: $load).keyboardType(.decimalPad).multilineTextAlignment(.center)
                                .font(Typeface.sans(40, .heavy).monospacedDigit()).foregroundStyle(Theme.text)
                                .accessibilityIdentifier("fix-load")
                        }
                        countCard.frame(width: 150)
                    }
                    Text("RPE").eyebrow()
                    KeyGrid(values: [nil] + Rpe.scale.map { Optional($0) }) { (v: Double?) in
                        Button(v.map { jsNumberText($0) } ?? "None") { rpe = v }
                            .buttonStyle(KeyButtonStyle(selected: rpe == v, size: 16))
                    }
                    Text("Type").eyebrow()
                    HStack(spacing: Tokens.s2) {
                        ForEach(SetType.allCases, id: \.self) { t in
                            Button(t == .warmup ? "Warm-up" : t == .backoff ? "Back-off" : "Working") { setType = t }.buttonStyle(KeyButtonStyle(selected: setType == t, size: 15))
                        }
                    }
                    if let e = model.error { Text(e).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                    Button("Save fix") {
                        if model.correct(original, load: load, reps: reps, seconds: isTimed ? seconds : nil, rpe: rpe, setType: setType) { dismiss() }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                    .accessibilityIdentifier("fix-save")
                    Button("Remove this set") { removing = true }
                        .buttonStyle(LinkButtonStyle(color: Theme.danger))
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("fix-remove")
                }
                .padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Fix set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog("Remove this set?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove set", role: .destructive) { if model.remove(original) { dismiss() } }
            } message: {
                Text("It no longer counts anywhere.")
            }
            .onAppear {
                model.error = nil // an earlier refusal is not about this
                load = model.fixStart(original).text
                reps = original.reps
                seconds = original.durationSeconds ?? 0
                rpe = original.rpe
                setType = original.setType
            }
        }
        .presentationDetents([.large])
    }

    /// Reps, or a timed set's seconds.
    @ViewBuilder
    var countCard: some View {
        if isTimed {
            NumberCard(minus: { seconds = max(1, seconds - 5) }, plus: { seconds = min(7200, seconds + 5) },
                       caption: "sec", minusLabel: "Shorter", plusLabel: "Longer") {
                CountField(value: $seconds, least: 1, most: 7200, unit: "seconds", size: 40)
            }
        } else {
            NumberCard(minus: { reps = max(0, reps - 1) }, plus: { reps = min(100, reps + 1) },
                       caption: "reps", minusLabel: "Fewer reps", plusLabel: "More reps") {
                CountField(value: $reps, most: 100, unit: "reps", size: 40)
            }
        }
    }
}

/// Finish: how long and how much, each lift beside its last time, then what
/// only the lifter can say, with Finish session always in reach.
struct EndView: View {
    @Bindable var model: SessionModel
    /// The ended session, or nil when it was discarded.
    let onEnded: (SessionSummary?) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var bodyweightProblem: String? { model.end.bodyweight.problem(in: model.unit) }
    var isEmpty: Bool { model.endCount?.confirmedEmpty == true }

    var body: some View {
        let against = model.against
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s9) {
                    Button("‹ Back") { dismiss() }.buttonStyle(LinkButtonStyle())
                    lead(against)
                    if !model.sets.isEmpty || !model.skips.isEmpty { lifts(against) }
                    effort
                    bodyweight
                    note
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s9)
            }
            .scrollDismissesKeyboard(.interactively)
            actions
        }
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            model.error = nil // an earlier refusal is not about finishing
            model.readHistories()
            await model.confirmEmptiness()
        }
        .onChange(of: phase) { _, now in if now != .active { model.keepEnd() } }
        .onDisappear { model.keepEnd() }
        // A discard that was waiting to sync settles when the log changes.
        .onChange(of: app.logRevision) { _, _ in
            if model.discardAttempt != nil, case .discarded? = model.resolveDiscard() { discarded() }
        }
    }

    func lead(_ against: [String: LastTime.Answer]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Text(SessionPage.title(session: model.session.id, label: model.session.label, lifts: [])).eyebrow(weight: .bold)
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                Text(model.finishLead(now: ctx.date)).font(Words.title).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("finish-lead")
            }
            if let line = model.summary(against) {
                WorkoutSummaryLine(text: line)
                // Counts of some of the lifts are not left to look like all of them.
                if let unread = LastTime.unknown(against.values.count { $0 == .unknown }, of: against.count) {
                    Text(unread).font(Words.note).foregroundStyle(Theme.textDim)
                }
            }
            if let line = model.receiptLine {
                Text(line).font(Words.note).foregroundStyle(model.needReview > 0 ? Theme.danger : Theme.textDim)
                    .accessibilityIdentifier("finish-receipts")
            }
        }
    }

    func lifts(_ against: [String: LastTime.Answer]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s8) {
            ForEach(Array(model.finishedLifts.enumerated()), id: \.offset) { _, lift in
                // The sets the line above counted it against, with their day.
                FinishedLiftRow(lift: lift, unit: model.unit, last: lift.last.isEmpty ? nil : against[lift.exerciseId]?.lastTime?.detail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
    }

    var effort: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text("How hard was it overall?").font(Words.strong).foregroundStyle(Theme.text)
            KeyGrid(values: Rpe.sessionChoices) { v in
                Button("\(v)") { model.end.rpe = model.end.rpe == Double(v) ? nil : Double(v) }
                    .buttonStyle(KeyButtonStyle(selected: model.end.rpe == Double(v), size: 18))
                    .accessibilityLabel("\(v) of 10")
            }
        }
    }

    var bodyweight: some View {
        HStack {
            Text("Bodyweight (optional)").font(Words.strong).foregroundStyle(Theme.text)
            Spacer()
            TextField("—", text: Binding(get: { model.end.bodyweight.text }, set: { model.end.bodyweight.type($0) }))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .font(Typeface.sans(20, .heavy).monospacedDigit()).foregroundStyle(Theme.text)
                .frame(maxWidth: 110, minHeight: Theme.minTarget)
                .accessibilityLabel("Bodyweight")
                .accessibilityIdentifier("end-bodyweight")
            Text(model.unit.rawValue).font(Words.body).foregroundStyle(Theme.textDim)
        }
    }

    var note: some View {
        TextField("Note (optional)", text: $model.end.note, axis: .vertical)
            .font(Words.body).foregroundStyle(Theme.text).lineLimit(1...5)
            .padding(Tokens.s8)
            .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
            .accessibilityIdentifier("end-note")
    }

    var actions: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            // Above the button it holds back, wherever the page is scrolled to.
            if let problem = bodyweightProblem ?? model.error { Text(problem).font(Words.note).foregroundStyle(Theme.danger) }
            if isEmpty {
                // An accidental start must not mark the planned day DONE: with
                // nothing logged AND the server agreeing, discard leads. An
                // unconfirmed zero never gets here.
                Text("Nothing was logged. Discard it, or finish it and count the day as done.")
                    .font(Words.body).foregroundStyle(Theme.text)
                Button(model.discardAttempt == nil ? "Discard empty session" : "Discard waiting for sync…") {
                    Task {
                        if case .discarded? = await model.discard() { discarded() }
                    }
                }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 22))
                .disabled(model.discardAttempt != nil)
                .accessibilityIdentifier("discard")
                Button("Finish anyway (counts as done)", action: end)
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                    .disabled(model.discardAttempt != nil)
                    .accessibilityIdentifier("finish")
            } else {
                Button("Finish session", action: end)
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 22))
                    .disabled(model.discardAttempt != nil)
                    .accessibilityIdentifier("finish")
            }
            if let n = model.discardNotice {
                Text(n).font(Words.note).foregroundStyle(Theme.text).accessibilityIdentifier("discard-notice")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, Tokens.s6)
        .background(Theme.dock.ignoresSafeArea(edges: .bottom))
    }

    func end() {
        guard bodyweightProblem == nil,
              let summary = model.finish(sessionRpe: model.end.rpe, bodyweightKg: model.end.bodyweight.kg(in: model.unit), note: model.end.note)
        else { return }
        onEnded(summary)
    }

    func discarded() {
        app.notice = "Session discarded"
        onEnded(nil)
    }
}

/// One lift on the finish: its sets, and last time's under them.
struct FinishedLiftRow: View {
    let lift: FinishedLift
    let unit: LoadUnit
    var last: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(lift.name).font(Words.strong).foregroundStyle(Theme.text)
            Text(lift.done(unit)).font(Words.body)
                .foregroundStyle(lift.sets.isEmpty ? Theme.textDim : Theme.text)
            if let best = Bests.words(lift.bests) { Text(best).font(Words.noteStrong).foregroundStyle(Theme.accent) }
            if let rest = lift.skippedRest { Text(rest).font(Words.note).foregroundStyle(Theme.textDim) }
            if let last = lift.sets.isEmpty ? nil : last ?? lift.lastTime(unit) { Text(last).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct AddExerciseSheet: View {
    @Bindable var model: SessionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ExercisePicker(account: model.account) {
                    model.addExtra($0)
                    dismiss()
                }
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// A note on the LAST set (set_notes, last-write-wins).
struct NoteSheet: View {
    @Bindable var model: SessionModel
    let target: SetRow
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var excess: Int { SessionWrites.setNoteExcess(trimmed) }
    var canSave: Bool { !trimmed.isEmpty && excess == 0 }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                Text(model.describe(target))
                    .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                TextField("How did it go?", text: $text, axis: .vertical)
                    .font(Typeface.sans(18)).lineLimit(3...6)
                    .padding(Tokens.s8)
                    .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                    .accessibilityIdentifier("note-text")
                if excess > 0 {
                    Text("A note can be \(SessionWrites.setNoteMaxChars) characters. This is \(excess) over.")
                        .font(Typeface.sans(14)).foregroundStyle(Theme.danger)
                } else if let e = model.error {
                    Text(e).font(Typeface.sans(14)).foregroundStyle(Theme.danger)
                }
                Button("Save note") { if model.saveNote(text, on: target) { dismiss() } }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: canSave))
                    .disabled(!canSave)
                    .accessibilityIdentifier("note-save")
                Spacer()
            }
            .padding(Theme.gutter)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                model.error = nil
                text = model.notes[target.id] ?? ""
            }
        }
        .presentationDetents([.medium])
    }
}

/// Skip this exercise (or only its warm-ups), with an optional reason the
/// coach reads next time. Held on the phone; written at Finish.
struct SkipSheet: View {
    @Bindable var model: SessionModel
    let entry: Entry
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var isSwapping = false
    @State private var detent = PresentationDetent.medium
    @FocusState private var isTyping: Bool

    var reasons: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.s4), GridItem(.flexible())], spacing: Tokens.s4) {
            ForEach(SessionWords.skipReasons, id: \.self) { r in
                Button(r) { reason = reason == r ? "" : r }
                    .buttonStyle(KeyButtonStyle(selected: reason == r, height: Theme.minTarget))
                    .accessibilityAddTraits(reason == r ? .isSelected : [])
            }
        }
    }

    var hasUnloggedWarmups: Bool {
        entry.brackets.contains { $0.setType == .warmup } && !model.setsFor(entry).contains { $0.row.setType == .warmup }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                content.padding(Theme.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(isPresented: $isSwapping) {
                SwapList(model: model, entry: entry, reason: reason) { dismiss() }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
    }

    var content: some View {
        VStack(alignment: .leading, spacing: Tokens.s8) {
            Text("Skip \(entry.name)?").font(Typeface.sans(24, .heavy)).foregroundStyle(Theme.text)
            VStack(alignment: .leading, spacing: Tokens.s4) {
                Text("Why (optional)").eyebrow(weight: .bold)
                // With the keyboard up, the room goes to the field and the button.
                if !isTyping { reasons }
                TextField("Sore shoulder, no rack free…", text: $reason)
                    .font(Typeface.sans(18))
                    .padding(.horizontal, Tokens.s8).frame(minHeight: Tokens.tap)
                    .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                    .focused($isTyping)
                    .accessibilityIdentifier("skip-reason")
                Text("\(reason.count)/200").font(Typeface.mono(12)).foregroundStyle(reason.count > 200 ? Theme.danger : Theme.textDim)
            }
            Button("Skip exercise") {
                model.skip(entry, scope: .exercise, reason: reason)
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: reason.count <= 200))
            .disabled(reason.count > 200)
            .accessibilityIdentifier("skip-confirm")
            Button("Swap this lift") {
                detent = .large
                isSwapping = true
            }
            .buttonStyle(KeyButtonStyle(height: Tokens.tap))
            .disabled(reason.count > 200 || !model.ready)
            .accessibilityIdentifier("swap-open")
            if hasUnloggedWarmups {
                Button("Already warm · skip warm-ups only") {
                    model.skip(entry, scope: .warmups, reason: reason)
                    dismiss()
                }
                .buttonStyle(KeyButtonStyle(height: Tokens.tap))
            }
            Text("Skips are saved when you finish the session, so the coach can plan around them.")
                .font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
