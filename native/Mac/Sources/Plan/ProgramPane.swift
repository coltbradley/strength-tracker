// The Program pane: weeks of days to plan in, and one thing opened beside them.
// What is shown, said and sent is `PlanDesk` and the plan models of
// StrengthPresentation, tested on Linux; these views draw it and call it.

import Accessibility
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import StrengthUI
import SwiftUI

struct ProgramPane: View {
    let reads: any AnalysisReads
    /// Not used: the reads carry the account's session. Kept for the shell's call.
    let account: MacAccount
    let timeZone: TimeZone
    let unit: LoadUnit
    /// The account's local date.
    let today: String
    let reload: Int
    /// The window keeps hold of it, to ask before typed text is lost.
    let opened: @MainActor (PlanDesk) -> Void

    @State private var desk: PlanDesk?
    @AppStorage(PlanBoard.weekStartKey) private var weekStartsOn = PlanBoard.monday
    @AppStorage(MacDistance.key) private var distance = DistanceUnit.km

    private struct Load: Equatable {
        var today: String
        var reload: Int
        var weekStartsOn: Int
    }

    var body: some View {
        // Not a Group: that would hand the task to each branch, and read twice.
        ZStack {
            if let desk {
                PlanDeskView(desk: desk, timeZone: timeZone, weather: reads as? any RunOutlookLine.Reads, today: today, reload: reload).id(distance)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: Load(today: today, reload: reload, weekStartsOn: weekStartsOn)) { await read() }
        .onChange(of: distance) { desk?.show(today: today, unit: unit, weekStartsOn: weekStartsOn) }
        .onChange(of: unit) { _, unit in desk?.show(today: today, unit: unit, weekStartsOn: weekStartsOn) }
    }

    private func read() async {
        if desk == nil, let source = reads.planBoardSource(today: today) {
            let made = PlanDesk(source: source, today: today, unit: unit, weekStartsOn: weekStartsOn)
            desk = made
            OpenPlans.shared.add(made)
            opened(made)
        }
        guard let desk else { return }
        desk.show(today: today, unit: unit, weekStartsOn: weekStartsOn)
        await desk.load()
    }
}

/// What is open beside the board.
enum PlanSide: Equatable {
    case day
    case run(PlannedRun)
    case draft(String)
    case saved
}

struct PlanDeskView: View {
    let desk: PlanDesk
    let timeZone: TimeZone
    let weather: (any RunOutlookLine.Reads)?
    let today: String
    let reload: Int
    @State private var side: PlanSide?

    var body: some View {
        VStack(spacing: 0) {
            if let text = desk.readOnly { FreshnessBanner(text: text) }
            if desk.data != nil {
                HStack(spacing: 0) {
                    board
                    if let side { panel(side) }
                }
            } else {
                nothing
            }
            PlanStatusBar(desk: desk)
        }
        .background(Theme.paper)
        .onChange(of: desk.selected) { _, id in
            if id != nil { side = .day } else if side == .day { side = nil }
            Task { await desk.commitAll() }
        }
        .modifier(PlanQuestion(desk: desk))
    }

    @ViewBuilder private var nothing: some View {
        if desk.didLoad {
            ContentUnavailableView("Nothing to show", systemImage: "icloud.slash", description: Text(Freshness.nothingYet))
                .frame(maxHeight: .infinity)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var board: some View {
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                PlanBoardTop(desk: desk, isSavedOpen: side == .saved, toggleSaved: toggleSaved, thisWeek: { place(scroll) }, review: { open(.draft($0)) })
                PlanBoardView(desk: desk) { open(.run($0)) }
            }
            // Opens on this week, with the past a scroll above it.
            .task { place(scroll) }
        }
        .frame(minWidth: 620, maxWidth: .infinity)
    }

    private func place(_ scroll: ScrollViewProxy) {
        if let now = desk.weeks.first(where: { $0.isNow })?.id { scroll.scrollTo(now, anchor: .top) }
    }

    /// Anything but a day lets go of the day, so choosing it again opens it again.
    private func open(_ next: PlanSide) {
        side = next
        desk.selected = nil
    }

    private func toggleSaved() { if side == .saved { close() } else { open(.saved) } }

    private func close() {
        side = nil
        desk.selected = nil
    }

    private func panel(_ side: PlanSide) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.rule).frame(width: 1)
            PlanPanel(side: side, desk: desk, timeZone: timeZone, weather: weather, today: today, reload: reload, close: close)
                .frame(width: side == .saved ? 300 : 500)
        }
    }
}

struct PlanPanel: View {
    let side: PlanSide
    let desk: PlanDesk
    let timeZone: TimeZone
    let weather: (any RunOutlookLine.Reads)?
    let today: String
    let reload: Int
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                HStack {
                    Spacer()
                    Button("Close", action: close).buttonStyle(LinkButtonStyle()).help("Close this side")
                }
                content
            }
            .padding(Theme.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.raised)
    }

    @ViewBuilder private var content: some View {
        switch side {
        case .day:
            if let day = desk.day, let page = desk.page { PlanInspector(desk: desk, day: day, page: page).id(day.id) } else {
                Text("This day is not in the weeks shown.").font(Words.plain).foregroundStyle(Theme.textDim)
            }
        case .run(let run):
            VStack(alignment: .leading, spacing: Tokens.s8) {
                RunOutlookView(reads: weather, run: run, today: today, reload: "\(reload)")
                PlanRunView(page: PlannedRunPage.build(run, zone: timeZone))
            }
        case .draft(let id):
            if let draft = desk.drafts.first(where: { $0.id == id }) {
                PlanDraftView(desk: desk, draft: draft)
            } else {
                Text("This draft has been answered.").font(Words.plain).foregroundStyle(Theme.textDim)
            }
        case .saved: PlanDrawer(desk: desk)
        }
    }
}

/// The one question a change asks before it is made.
struct PlanQuestion: ViewModifier {
    let desk: PlanDesk

    private var isAsked: Binding<Bool> {
        Binding(get: { desk.ask != nil }, set: { if !$0 { desk.ask = nil } })
    }

    func body(content: Content) -> some View {
        content.confirmationDialog(desk.ask?.title ?? "", isPresented: isAsked, titleVisibility: .visible, presenting: desk.ask) { ask in
            Button(ask.yes, role: ask.isDestructive ? ButtonRole.destructive : nil) { Task { await desk.perform(ask) } }
            Button("Cancel", role: .cancel) {}
        } message: { ask in
            Text(ask.message)
        }
    }
}

/// Saving, saved, or not saved and why; and the way back.
struct PlanStatusBar: View {
    let desk: PlanDesk

    var body: some View {
        HStack(spacing: Tokens.s6) {
            words
            Spacer(minLength: Tokens.s6)
            if desk.canTryAgain { Button("Try again") { Task { await desk.tryAgain() } }.buttonStyle(LinkButtonStyle()) }
            if desk.isWaiting {
                Button("Read the plan again") { Task { await desk.readPlanAgain() } }.buttonStyle(LinkButtonStyle())
            }
            undo
        }
        .padding(.horizontal, Theme.gutter)
        .frame(minHeight: Theme.minTarget)
        .background(Theme.dock)
        .overlay(alignment: .top) { Rectangle().fill(Theme.dockEdge).frame(height: 1) }
        .onChange(of: desk.saving) { _, now in announce(now) }
    }

    private var undo: some View {
        Button(desk.undoTitle ?? "Undo") { Task { await desk.undo() } }
            .buttonStyle(LinkButtonStyle(color: desk.undoTitle == nil ? Theme.textDim : Theme.accent))
            .keyboardShortcut("z")
            .disabled(desk.undoTitle == nil)
            .help("Takes back the last change, while the plan still holds it (⌘Z)")
    }

    @ViewBuilder private var words: some View {
        switch desk.saving {
        case .idle: EmptyView()
        case .saving:
            HStack(spacing: Tokens.s4) {
                ProgressView().controlSize(.small)
                Text("Saving").font(Words.plain).foregroundStyle(Theme.textDim)
            }
        case .saved(let what): Text(what).font(Words.plain).foregroundStyle(Theme.text)
        case .failed(let why): Text(why).font(Words.plain).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func announce(_ now: PlanSaving) {
        switch now {
        case .saved(let text), .failed(let text): AccessibilityNotification.Announcement(text).post()
        case .idle, .saving: break
        }
    }
}
