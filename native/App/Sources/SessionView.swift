import CoreBridge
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
    @State private var showRpe = false
    @State private var noting: SetRow?
    @State private var skipping: Entry?
    /// The exercise whose own settings are open (ExercisePrefsSheet).
    @State private var configuring: Entry?
    @State private var demo: ExerciseDemoSheet.Target?
    @State private var reporting = false

    enum Mode { case focus, list }

    init(model: SessionModel) {
        _model = State(initialValue: model)
    }

    var focus: Entry? { model.entries.first { $0.id == model.openEntryId } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                Group {
                    if mode == .focus { focusBody } else { listBody }
                }
                .frame(maxHeight: .infinity)
                Dock(model: model, fixing: $fixing, showRpe: $showRpe, noting: $noting, skipping: $skipping)
            }
            .background(Theme.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $finishing) {
                EndView(model: model) {
                    app.setActive(nil)
                    app.presentedSession = nil
                }
            }
            .sheet(item: $fixing) { s in CorrectionSheet(model: model, original: s) }
            .sheet(isPresented: $adding) { AddExerciseSheet(model: model) }
            .sheet(item: $noting) { s in NoteSheet(model: model, target: s) }
            .sheet(item: $skipping) { e in SkipSheet(model: model, entry: e) }
            .sheet(item: $demo) { ExerciseDemoSheet(account: model.account, target: $0) }
            .sheet(isPresented: $reporting) {
                NavigationStack {
                    ReportProblemView(screen: "Workout")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { reporting = false } } }
                }
            }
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
    }

    // MARK: header (≡ n/total · Focus | List · sync)

    var header: some View {
        HStack(spacing: Tokens.s5) {
            Menu {
                Button("Home") { app.presentedSession = nil }
                Button("Finish workout") { finishing = true }
                Button("Add exercise") { adding = true }
                if let e = focus {
                    Button("\(e.name) settings") { configuring = e }
                }
                Button("Report a problem") { reporting = true }
                Picker("Unit for this workout", selection: Binding(get: { model.unit }, set: { model.setUnit($0) })) {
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

            Spacer()
            SyncChip()
        }
        .padding(.horizontal, Theme.gutter)
        .frame(minHeight: 64)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }

    func modeButton(_ title: String, _ m: Mode) -> some View {
        Button { mode = m } label: {
            Text(title).font(Typeface.sans(15, .bold))
                .foregroundStyle(mode == m ? Theme.onAccent : Theme.textDim)
                .frame(minWidth: 56, minHeight: 40)
                .background(mode == m ? Theme.accent : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mode-\(title.lowercased())")
    }

    // MARK: Focus

    var focusBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                if let stale = model.stale, let asOf = model.asOf { StaleNote(stale: stale, asOf: asOf) }
                if let e = focus {
                    if let label = model.supersetLabel(e) {
                        Text("\(label) · superset").eyebrow(Theme.accent, weight: .bold)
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
                    if model.nextKind(e) == .warmup {
                        // Warmups are their own count, never part of "Set n of N".
                        Text("Warmup \(min(model.count(e, .warmup) + 1, e.warmupSets)) of \(e.warmupSets)").eyebrow(size: 14)
                        SetSegments(done: model.count(e, .warmup), total: e.warmupSets)
                    } else if e.targetSets > 0 {
                        Text("Set \(min(model.progress(e) + 1, e.targetSets)) of \(e.targetSets)").eyebrow(size: 14)
                        SetSegments(done: min(model.progress(e), e.targetSets), total: e.targetSets)
                    }
                    if let skip = model.skips[e.id], skip.scope == .exercise {
                        skippedBlock(e, skip)
                    } else if let r = rest.rest, r.sessionId == model.session.id {
                        RestBlock(rest: r)
                        if let last = model.lastSet { LastSetCard(model: model, last: last, fixing: $fixing) }
                        LoadPicture(model: model, entry: e, compact: true)
                    } else {
                        if let b = model.nextBracket(e) {
                            Text(schemeText(b, unit: model.unit)).font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                            if let n = b.notes, !n.isEmpty {
                                (Text("Coach cue · ").font(Typeface.sans(16, .bold)).foregroundStyle(Theme.info)
                                 + Text(n).font(Typeface.sans(16)).foregroundStyle(Theme.text))
                            }
                        }
                        LoadPicture(model: model, entry: e, openSettings: { configuring = e })
                        if let last = model.lastTimeText(e) {
                            Text(last).font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                                .accessibilityIdentifier("last-time")
                        }
                        if let last = model.lastSet { LastSetCard(model: model, last: last, fixing: $fixing) }
                    }
                    upNext(after: e)
                } else if !model.loading {
                    Text("No exercises yet. Add one to start logging.").font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                    Button("Add exercise") { adding = true }.buttonStyle(KeyButtonStyle())
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s6)
        }
    }

    func skippedBlock(_ e: Entry, _ skip: SkipRecord) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Skipped").eyebrow(Theme.danger, weight: .bold)
            if let r = skip.reason { Text(r).font(Typeface.sans(16)).foregroundStyle(Theme.text) }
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

    var listBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                if let stale = model.stale, let asOf = model.asOf { StaleNote(stale: stale, asOf: asOf) }
                HStack {
                    Text(model.session.label ?? "Workout").eyebrow(weight: .bold)
                    Spacer()
                    Text("\(model.entries.filter(model.isFinished).count) of \(model.entries.count) done").eyebrow()
                }
                if let r = rest.rest, r.sessionId == model.session.id { RestStrip(rest: r, next: r.next) }
                ForEach(Array(model.entries.enumerated()), id: \.element.id) { i, e in
                    if let section = e.section, i == 0 || model.entries[i - 1].section != section {
                        Text(section).eyebrow(weight: .bold).padding(.top, Tokens.s4)
                    } else if e.section == nil, i > 0, model.entries[i - 1].section != nil {
                        Text("Main work").eyebrow(weight: .bold).padding(.top, Tokens.s4)
                    }
                    EntryCard(model: model, entry: e)
                        .id(e.id)
                        .onTapGesture {
                            model.openEntryId = e.id
                            mode = .focus
                        }
                }
                HStack(spacing: Tokens.s6) {
                    Button("Home") { app.presentedSession = nil }.buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                    Button("Finish") { finishing = true }.buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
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

/// RESTING, ±30, the big countdown and its bar (Focus).
struct RestBlock: View {
    let rest: RestState
    @Environment(RestController.self) private var controller

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            HStack {
                Label("Resting", systemImage: "clock").eyebrow(Theme.accent, size: 14, weight: .bold)
                Spacer()
                Button("−30") { controller.add(seconds: -30) }.buttonStyle(RoundKeyStyle())
                Button("+30") { controller.add(seconds: 30) }.buttonStyle(RoundKeyStyle())
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = max(0, rest.endsAt.timeIntervalSince(ctx.date))
                let total = max(1, rest.endsAt.timeIntervalSince(rest.startedAt))
                VStack(alignment: .leading, spacing: Tokens.s4) {
                    Text(left > 0 ? Self.clock(left) : "Go")
                        .font(Typeface.sans(54, .heavy, relativeTo: .largeTitle).monospacedDigit())
                        .foregroundStyle(Theme.text)
                        .accessibilityIdentifier("rest-clock")
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.ruleHair)
                            Capsule().fill(Theme.accent).frame(width: g.size.width * min(1, left / total))
                        }
                    }
                    .frame(height: 5)
                }
            }
        }
    }

    static func clock(_ s: TimeInterval) -> String {
        let n = Int(s.rounded(.up))
        return "\(n / 60):\(String(format: "%02d", n % 60))"
    }
}

/// The compact rest strip in List.
struct RestStrip: View {
    let rest: RestState
    let next: String?
    @Environment(RestController.self) private var controller

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            HStack(spacing: Tokens.s5) {
                Label("Resting", systemImage: "clock").eyebrow(Theme.accent, size: 13, weight: .bold)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(RestBlock.clock(max(0, rest.endsAt.timeIntervalSince(ctx.date))))
                        .font(Typeface.sans(24, .heavy).monospacedDigit()).foregroundStyle(Theme.text)
                }
                Spacer()
                Button("−30") { controller.add(seconds: -30) }.buttonStyle(LinkButtonStyle(color: Theme.text))
                Button("+30") { controller.add(seconds: 30) }.buttonStyle(LinkButtonStyle(color: Theme.text))
            }
            if let next { Text("Next: \(next)").font(Typeface.mono(13)).foregroundStyle(Theme.textDim) }
        }
        .padding(Tokens.s6)
        .background(Theme.key, in: RoundedRectangle(cornerRadius: Tokens.rCard))
    }
}

struct RoundKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.sans(17, .bold))
            .foregroundStyle(Theme.text)
            .frame(minWidth: 52, minHeight: Theme.minTarget)
            .background(configuration.isPressed ? Theme.keyPress : Theme.key, in: Capsule())
    }
}

/// LAST SET: one set's own receipt, never a claim it has not earned.
struct LastSetCard: View {
    @Bindable var model: SessionModel
    let last: LoggedSet
    @Binding var fixing: SetRow?

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Tokens.s2) {
                Text("Last set").eyebrow(size: 13)
                Text("\(model.entryName(for: last.row.exerciseId)) · set \(model.ordinal(of: last.row)) · \(formatSet(last.row, unit: model.unit))")
                    .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    .accessibilityIdentifier("last-set-line")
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
            HStack(spacing: Tokens.s6) {
                Text("\(i + 1)").font(Typeface.mono(14)).foregroundStyle(Theme.textDim).frame(width: 22, alignment: .leading)
                Text(formatSet(s.row, unit: model.unit) + (s.row.restSecondsActual.map { " · rest \(RestBlock.clock(TimeInterval($0)))" } ?? ""))
                    .font(Typeface.mono(15)).foregroundStyle(Theme.text)
                Spacer()
                Text(receiptMark(s.receipt)).font(Typeface.mono(15, .bold)).foregroundStyle(receiptColor(s.receipt))
                    .accessibilityLabel(s.receipt.label)
            }
            .frame(minHeight: Theme.minTarget)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("logged-set")
        } else {
            let isNext = i == logged.count
            let b = upcoming.indices.contains(i - logged.count) ? upcoming[i - logged.count] : nil
            HStack(spacing: Tokens.s6) {
                Text("\(i + 1)").font(Typeface.mono(14, isNext ? .bold : .regular))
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

    func plannedLine(_ b: ResolvedPrescription) -> String {
        let reps = b.tracking == "done" ? "done" : b.tracking == "time" ? "timed"
            : b.repsMin == b.repsMax ? "\(b.repsMin)" : "\(b.repsMin)-\(b.repsMax)"
        guard let kg = b.resolvedLoadKg ?? b.loadKg else { return "× \(reps)" }
        let typedUnit = b.enteredUnit.flatMap(LoadUnit.init(rawValue:))
        if b.loadEntry == "per_side" {
            let side = (b.enteredLoad.flatMap { v in typedUnit == model.unit ? jsNumberText(v) : nil })
                ?? jsNumberText(convertedLoadValue(kg / 2, model.unit))
            return "\(side) × 2 \(model.unit.rawValue) × \(reps)"
        }
        let typed = b.enteredLoad.flatMap { v in typedUnit.map { TypedValue(value: v, unit: $0) } }
        return "\(formatLoadWithUnit(kg, model.unit, typed: typed)) × \(reps)"
    }
}

/// "60 kg × 15", "30 × 2 kg × 10" (per hand), "BW × 12"; typed loads read back as typed.
func formatSet(_ s: SetRow, unit: LoadUnit) -> String {
    let typedUnit = s.enteredUnit.flatMap(LoadUnit.init(rawValue:))
    var load: String
    if s.loadKg == 0 {
        load = "BW"
    } else if s.loadEntry == "per_side" {
        let side = (s.enteredLoad.flatMap { v in typedUnit == unit ? jsNumberText(v) : nil })
            ?? jsNumberText(convertedLoadValue(s.loadKg / 2, unit))
        load = "\(side) × 2 \(unit.rawValue)"
    } else {
        let typed = s.enteredLoad.flatMap { v in typedUnit.map { TypedValue(value: v, unit: $0) } }
        load = formatLoadWithUnit(s.loadKg, unit, typed: typed)
    }
    var out: String
    if let d = s.durationSeconds { out = "\(load) · \(d)s" } else if s.reps == 0 && s.loadKg == 0 { out = "Done" } else { out = "\(load) × \(s.reps)" }
    if let rpe = s.rpe { out += " @\(jsNumberText(rpe))" }
    if s.setType != .working { out += " · \(s.setType.rawValue)" }
    return out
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

/// The ONE editor: NEXT SET eyebrow (+ End rest now), the load and reps cards,
/// the keys, LOG SET. Never reads or writes a correction's draft.
struct Dock: View {
    @Bindable var model: SessionModel
    @Binding var fixing: SetRow?
    @Binding var showRpe: Bool
    @Binding var noting: SetRow?
    @Binding var skipping: Entry?
    @Environment(RestController.self) private var rest
    @FocusState private var loadFocused: Bool

    var entry: Entry? { model.entries.first { $0.id == model.openEntryId } }

    var body: some View {
        VStack(spacing: Tokens.s6) {
            if let e = entry {
                HStack {
                    Text(eyebrowText(e)).eyebrow(Theme.current, size: 13, weight: .bold).lineLimit(1)
                    Spacer()
                    if let r = rest.rest, r.sessionId == model.session.id {
                        Button { rest.stop(cancelNotification: true) } label: {
                            Text("End rest now ›").underline()
                        }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("end-rest")
                    }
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
                editor(e)
            }
        }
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

    func eyebrowText(_ e: Entry) -> String {
        let label = model.supersetLabel(e).map { "\($0) · " } ?? ""
        if model.nextKind(e) == .warmup {
            return "\(label)Next set · warmup \(model.count(e, .warmup) + 1) of \(e.warmupSets)"
        }
        let n = model.progress(e) + 1
        if e.targetSets > 0 {
            return n > e.targetSets ? "\(label)Extra set \(n)" : "\(label)Next set · set \(n) of \(e.targetSets)"
        }
        return "\(label)Set \(n)"
    }

    @ViewBuilder
    func editor(_ e: Entry) -> some View {
        let d = Binding(get: { model.draft(for: e) }, set: { model.drafts[e.id] = $0 })
        if !e.isTick {
            HStack(spacing: Tokens.s6) {
                NumberCard(
                    minus: { bump(d, -model.stepValue(e)) }, plus: { bump(d, model.stepValue(e)) },
                    caption: caption(d.wrappedValue), minusLabel: "Less weight", plusLabel: "More weight"
                ) {
                    TextField("0", text: d.load)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .font(Typeface.sans(44, .heavy, relativeTo: .largeTitle).monospacedDigit())
                        .foregroundStyle(Theme.text)
                        .minimumScaleFactor(0.5)
                        .focused($loadFocused)
                        .accessibilityIdentifier("load-field")
                }
                .frame(maxWidth: .infinity)
                if e.isTimed {
                    NumberCard(minus: { d.wrappedValue.durationSeconds = max(5, d.wrappedValue.durationSeconds - 5) },
                               plus: { d.wrappedValue.durationSeconds = min(7200, d.wrappedValue.durationSeconds + 5) },
                               caption: "sec", minusLabel: "Shorter", plusLabel: "Longer") {
                        Text("\(d.wrappedValue.durationSeconds)").font(Typeface.sans(44, .heavy).monospacedDigit())
                            .foregroundStyle(Theme.text)
                    }
                    .frame(width: 150)
                } else {
                    NumberCard(minus: { d.wrappedValue.reps = max(0, d.wrappedValue.reps - 1) },
                               plus: { d.wrappedValue.reps = min(100, d.wrappedValue.reps + 1) },
                               caption: "reps", minusLabel: "Fewer reps", plusLabel: "More reps") {
                        Text("\(d.wrappedValue.reps)").font(Typeface.sans(44, .heavy).monospacedDigit())
                            .foregroundStyle(Theme.text)
                            .accessibilityIdentifier("reps-value")
                    }
                    .frame(width: 150)
                }
            }
            if showRpe { rpeRow(d) }
            HStack(spacing: Tokens.s4) {
                Button(d.wrappedValue.rpe.map { "RPE \(jsNumberText($0))" } ?? "RPE") { showRpe.toggle() }
                    .buttonStyle(KeyButtonStyle(selected: d.wrappedValue.rpe != nil))
                Button("Note") { noting = model.lastSet?.row }
                    .buttonStyle(KeyButtonStyle())
                    .disabled(model.lastSet == nil)
                    .opacity(model.lastSet == nil ? 0.5 : 1)
                    .accessibilityIdentifier("note")
                Button(model.skips[e.id] == nil ? "Skip" : "Unskip") {
                    if model.skips[e.id] == nil { skipping = e } else { model.unskip(e) }
                }
                .buttonStyle(KeyButtonStyle())
                .accessibilityIdentifier("skip")
                Button("Fix last") { fixing = model.lastSet?.row }
                    .buttonStyle(KeyButtonStyle())
                    .disabled(model.lastSet == nil)
                    .opacity(model.lastSet == nil ? 0.5 : 1)
                    .accessibilityIdentifier("fix-last")
            }
        }
        Button("Log set") {
            loadFocused = false
            if model.log(e, draft: d.wrappedValue) { showRpe = false }
        }
        .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 26, weight: .heavy, uppercase: true,
                                        enabled: model.blockedReason == nil))
        .disabled(model.blockedReason != nil)
        .accessibilityIdentifier("log-set")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if !e.isTick, let fine = model.fineStepValue(e) {
                    let step = jsNumberText(fine)
                    Button("− \(step)") { bump(d, -fine) }
                        .accessibilityLabel("Decrease load by \(step) \(model.unit.rawValue)")
                    Button("+ \(step)") { bump(d, fine) }
                        .accessibilityLabel("Increase load by \(step) \(model.unit.rawValue)")
                }
                Spacer()
                Button("Done") { loadFocused = false }
            }
        }
    }

    func rpeRow(_ d: Binding<Draft>) -> some View {
        HStack(spacing: Tokens.s2) {
            ForEach([6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10] as [Double], id: \.self) { v in
                Button(jsNumberText(v)) { d.wrappedValue.rpe = d.wrappedValue.rpe == v ? nil : v }
                    .buttonStyle(KeyButtonStyle(selected: d.wrappedValue.rpe == v, size: 14))
            }
        }
    }

    func caption(_ d: Draft) -> String {
        var s = d.loadEntry == .perSide ? "\(model.unit.rawValue) per hand" : model.unit.rawValue
        if let source = d.source { s += " · \(source)" }
        return s
    }

    func bump(_ d: Binding<Draft>, _ delta: Double) {
        let current = Double(d.wrappedValue.load.replacingOccurrences(of: ",", with: ".")) ?? 0
        let next = max(0, ((current + delta) * 1000).rounded() / 1000)
        d.wrappedValue.load = jsNumberText(next)
        d.wrappedValue.source = nil
        d.wrappedValue.carried = nil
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
                Button(action: minus) { Image(systemName: "minus").font(.system(size: 22, weight: .semibold)) }
                    .frame(width: Theme.minTarget, height: 64)
                    .accessibilityLabel(minusLabel)
            }
            VStack(spacing: 0) {
                value()
                Text(caption).font(Typeface.mono(13)).foregroundStyle(Theme.textDim).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            if let plus {
                Button(action: plus) { Image(systemName: "plus").font(.system(size: 22, weight: .semibold)) }
                    .frame(width: Theme.minTarget, height: 64)
                    .accessibilityLabel(plusLabel)
            }
        }
        .foregroundStyle(Theme.text)
        .frame(minHeight: 84)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rPanel))
    }
}

// MARK: - sheets

/// Fix a logged set: a void plus a new row at the same place, in the SET's
/// own load convention. Never reads or writes the staged next-set draft.
struct CorrectionSheet: View {
    @Bindable var model: SessionModel
    let original: SetRow
    @Environment(\.dismiss) private var dismiss
    @State private var load = ""
    @State private var reps = 0
    @State private var rpe: Double?
    @State private var setType: SetType = .working

    var unit: LoadUnit { SessionModel.correctionPrefill(original).unit }
    var mode: LoadEntryMode { LoadEntryMode(rawValue: original.loadEntry ?? "total") ?? .total }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text("Was").eyebrow()
                        Text("\(model.entryName(for: original.exerciseId)) · set \(model.ordinal(of: original)) · \(formatSet(original, unit: model.unit))")
                            .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    }
                    HStack(spacing: Tokens.s6) {
                        NumberCard(caption: mode == .perSide ? "\(unit.rawValue) per hand" : unit.rawValue) {
                            TextField("0", text: $load).keyboardType(.decimalPad).multilineTextAlignment(.center)
                                .font(Typeface.sans(40, .heavy).monospacedDigit()).foregroundStyle(Theme.text)
                                .accessibilityIdentifier("fix-load")
                        }
                        NumberCard(minus: { reps = max(0, reps - 1) }, plus: { reps = min(100, reps + 1) },
                                   caption: "reps", minusLabel: "Fewer reps", plusLabel: "More reps") {
                            Text("\(reps)").font(Typeface.sans(40, .heavy).monospacedDigit()).foregroundStyle(Theme.text)
                        }
                        .frame(width: 150)
                    }
                    Text("RPE").eyebrow()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.s2), count: 6), spacing: Tokens.s2) {
                        Button("—") { rpe = nil }.buttonStyle(KeyButtonStyle(selected: rpe == nil, size: 14))
                        ForEach([5, 5.5, 6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10] as [Double], id: \.self) { v in
                            Button(jsNumberText(v)) { rpe = v }.buttonStyle(KeyButtonStyle(selected: rpe == v, size: 14))
                        }
                    }
                    Text("Type").eyebrow()
                    HStack(spacing: Tokens.s2) {
                        ForEach(SetType.allCases, id: \.self) { t in
                            Button(t.rawValue.capitalized) { setType = t }.buttonStyle(KeyButtonStyle(selected: setType == t, size: 15))
                        }
                    }
                    if let e = model.error { Text(e).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                    Button("Save fix") {
                        if model.correct(original, load: load, reps: reps, rpe: rpe, setType: setType) { dismiss() }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                    .accessibilityIdentifier("fix-save")
                    Text("Fixing replaces this set and removes the original. Its place in the workout stays the same.")
                        .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                }
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Fix set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                load = SessionModel.correctionPrefill(original).text
                reps = original.reps
                rpe = original.rpe
                setType = original.setType
            }
        }
        .presentationDetents([.large])
    }
}

/// Finish: "That’s the session.", the server / phone receipt counts, the
/// optional session RPE, End session. Mirrors pwa/src/screens/End.tsx.
struct EndView: View {
    @Bindable var model: SessionModel
    let onEnded: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var rpe: Double?
    /// An optional weigh-in on this session (`sessions.bodyweight_kg`).
    @State private var bodyweight = ""

    /// The typed weigh-in as stored kg (two decimals); nil when blank.
    var bodyweightKg: Double? {
        guard let v = Double(bodyweight.replacingOccurrences(of: ",", with: ".")) else { return nil }
        return Bodyweight.storedKg(typed: v, unit: model.unit)
    }
    var bodyweightProblem: Bool { !bodyweight.isEmpty && !(bodyweightKg.map(Bodyweight.isValid) ?? false) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                Text("That’s the session.").font(Typeface.sans(34, .heavy, relativeTo: .largeTitle))
                    .tracking(34 * Tokens.trackTight).foregroundStyle(Theme.text)
                Text(summary).eyebrow(size: 13)
                HStack(spacing: Tokens.s6) {
                    countCard("✓ On server", saved)
                    countCard("◐ On phone", model.sets.count - saved)
                }
                Text("How hard was it overall?").font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.s4), count: 6), spacing: Tokens.s4) {
                    ForEach(0...10, id: \.self) { v in
                        Button("\(v)") { rpe = rpe == Double(v) ? nil : Double(v) }
                            .buttonStyle(KeyButtonStyle(selected: rpe == Double(v), height: 56, size: 18))
                    }
                }
                HStack {
                    Text("Bodyweight (optional)").font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
                    Spacer()
                    TextField("—", text: $bodyweight).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .font(Typeface.sans(20, .heavy).monospacedDigit()).frame(maxWidth: 110)
                        .accessibilityIdentifier("end-bodyweight")
                    Text(model.unit.rawValue).foregroundStyle(Theme.textDim)
                }
                if bodyweightProblem {
                    Text("Bodyweight is between 1 and 400 kg.").font(Typeface.sans(14)).foregroundStyle(Theme.danger)
                }
                if let e = model.error { Text(e).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                if model.endCount?.confirmedEmpty == true {
                    // An accidental start must not mark the planned day DONE:
                    // with nothing logged AND the server agreeing, discard
                    // leads. An unconfirmed zero never gets here.
                    Text("The server confirms nothing was logged. Discard it, or end it and count the day as done.")
                        .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                    Button(model.discardAttempt == nil ? "Discard empty session" : "Discard waiting for sync…") {
                        Task {
                            if case .discarded? = await model.discard() { discarded() }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 22))
                    .disabled(model.discardAttempt != nil)
                    .accessibilityIdentifier("discard")
                    Button("End anyway (counts as done)") {
                        if !bodyweightProblem, model.finish(sessionRpe: rpe, bodyweightKg: bodyweightKg) { onEnded() }
                    }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                    .disabled(model.discardAttempt != nil)
                    .accessibilityIdentifier("finish")
                } else {
                    Button("End session") {
                        if !bodyweightProblem, model.finish(sessionRpe: rpe, bodyweightKg: bodyweightKg) { onEnded() }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tapLog, size: 22))
                    .disabled(model.discardAttempt != nil)
                    .accessibilityIdentifier("finish")
                }
                if let n = model.discardNotice {
                    Text(n).font(Typeface.sans(14)).foregroundStyle(Theme.text).accessibilityIdentifier("discard-notice")
                }
                Text("Sets still on this phone keep sending after you end.").font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                Button("‹ Back") { dismiss() }.buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
            }
            .padding(Theme.gutter)
        }
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await model.confirmEmptiness() }
        // A discard that was waiting to sync settles when the log changes.
        .onChange(of: app.logRevision) { _, _ in
            if model.discardAttempt != nil, case .discarded? = model.resolveDiscard() { discarded() }
        }
    }

    func discarded() {
        app.notice = "Session discarded"
        onEnded()
    }

    var saved: Int { model.sets.filter { $0.receipt == .saved }.count }

    var summary: String {
        let started = ISOTime.date(model.session.startedAt) ?? Date()
        let minutes = max(0, Int(Date().timeIntervalSince(started) / 60))
        let exercises = Set(model.sets.map(\.row.exerciseId)).count
        let n = model.sets.count
        return "\(minutes) min · \(n) set\(n == 1 ? "" : "s") logged · \(exercises) of \(model.entries.count) exercises"
    }

    func countCard(_ title: String, _ n: Int) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(title).eyebrow(Theme.text, size: 13)
            Text("\(n)").font(Typeface.sans(34, .heavy)).foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Tokens.s8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rPanel))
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

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                Text("\(model.entryName(for: target.exerciseId)) · set \(model.ordinal(of: target)) · \(formatSet(target, unit: model.unit))")
                    .font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                TextField("How did it go?", text: $text, axis: .vertical)
                    .font(Typeface.sans(18)).lineLimit(3...6)
                    .padding(Tokens.s8)
                    .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                    .accessibilityIdentifier("note-text")
                Button("Save note") { if model.saveNote(text, on: target) { dismiss() } }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: !text.trimmingCharacters(in: .whitespaces).isEmpty))
                    .accessibilityIdentifier("note-save")
                Spacer()
            }
            .padding(Theme.gutter)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { text = model.notes[target.id] ?? "" }
        }
        .presentationDetents([.medium])
    }
}

/// Skip this exercise (or only its warmups), with an optional reason the
/// coach reads next time. Held on the phone; written at Finish.
struct SkipSheet: View {
    @Bindable var model: SessionModel
    let entry: Entry
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""

    var hasUnloggedWarmups: Bool {
        entry.brackets.contains { $0.setType == .warmup } && !model.setsFor(entry).contains { $0.row.setType == .warmup }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                Text("Skip \(entry.name)?").font(Typeface.sans(24, .heavy)).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: Tokens.s4) {
                    Text("Why (optional)").eyebrow(weight: .bold)
                    TextField("Sore shoulder, no rack free…", text: $reason)
                        .font(Typeface.sans(18))
                        .padding(.horizontal, Tokens.s8).frame(minHeight: Tokens.tap)
                        .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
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
                if hasUnloggedWarmups {
                    Button("Already warm · skip warmups only") {
                        model.skip(entry, scope: .warmups, reason: reason)
                        dismiss()
                    }
                    .buttonStyle(KeyButtonStyle(height: Tokens.tap))
                }
                Text("Skips are saved when you finish the workout, so the coach can plan around them.")
                    .font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                Spacer()
            }
            .padding(Theme.gutter)
            .background(Theme.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
