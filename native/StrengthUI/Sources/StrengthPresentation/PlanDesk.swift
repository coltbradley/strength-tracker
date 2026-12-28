// The Mac's planning desk: what is on the board, what is being typed, what is
// being saved, and what can be taken back. The views only show it and call it.
//
// Rules it keeps:
//  - every change is one `PlanRequest`, sent one after another, and the day is
//    read again after it, so what is shown is what the server has;
//  - no queue: a change that is not saved stays on the screen with the reason,
//    and is sent again only when asked, under the SAME id when nobody answered;
//  - undo sends the opposite change, and only while the plan still holds what
//    this desk wrote. What has no opposite is said before it is done.

import Foundation
import Observation
import StrengthCore
import StrengthReads

public enum PlanSaving: Equatable, Sendable {
    case idle, saving
    case saved(String)
    case failed(String)
}

@MainActor @Observable public final class PlanDesk {
    // MARK: What is shown

    public private(set) var data: PlanBoardData?
    public private(set) var weeks: [PlanBoardWeek] = []
    public private(set) var stale: StaleReason?
    public private(set) var fetchedAt: Date?
    public private(set) var didLoad = false
    public private(set) var weeksBefore = PlanBoard.weeksBefore
    public var selected: String?
    public private(set) var saving: PlanSaving = .idle
    public var ask: PlanAsk?

    /// What is typed in a cell and not saved, and why it was not.
    public private(set) var typed: [PlanCell: String] = [:]
    public private(set) var problems: [PlanCell: String] = [:]

    public private(set) var drafts: [PlanDraftPage] = []
    public private(set) var templates: [PlanBoardDay]?
    /// Why the drafts, the exercises or the saved workouts are not here.
    public private(set) var draftsProblem: String?
    public private(set) var exercisesProblem: String?
    public private(set) var templatesProblem: String?
    public var listProblems: [String] { [draftsProblem, exercisesProblem, templatesProblem].compactMap { $0 } }
    public private(set) var exercises: [PlanExercise] = []

    /// A cell has the keyboard, so Undo is the text's own.
    public var isTyping = false

    public private(set) var unit: LoadUnit
    /// What the runs' distances were last worded in.
    private var distance = DistanceUnit.current
    public private(set) var today: String
    /// 0 = Sunday ... 6 = Saturday, as the settings keep it.
    public private(set) var weekStartsOn: Int

    private var source: any PlanBoardSource
    private var last: Task<Void, Never>?
    private var loads = 0
    private var writes = 0
    private var steps: [Step] = []
    private var unsent: Unsent?
    private var attested: [String: Int] = [:]
    /// The drafts as they were read, so another unit can print them again.
    private var rawDrafts: PlanDrafts?
    /// Cells whose text may be sent again as it is.
    private var retries: Set<PlanCell> = []
    /// Of those, the ones left while an unsettled change stood in front.
    private var held: Set<PlanCell> = []
    private let now: () -> Date
    private let newId: () -> String

    public init(source: any PlanBoardSource, today: String, unit: LoadUnit, weekStartsOn: Int = 1, now: @escaping () -> Date = Date.init,
                newId: @escaping () -> String = { UUID().uuidString.lowercased() }) {
        self.source = source
        self.today = today
        self.unit = unit
        self.weekStartsOn = weekStartsOn
        self.now = now
        self.newId = newId
    }

    /// The day turned, or a setting was changed. Weeks that start on another
    /// day reach further, so they want a `load` after this.
    public func show(today: String, unit: LoadUnit, weekStartsOn: Int = 1) {
        guard today != self.today || unit != self.unit || weekStartsOn != self.weekStartsOn || distance != .current else { return }
        if unit != self.unit {
            // A load typed in the old unit and not saved stays in it.
            for (cell, text) in typed where cell.field == .load { typed[cell] = PlanCells.inUnit(text, self.unit) }
        }
        self.today = today
        self.unit = unit
        self.weekStartsOn = weekStartsOn
        distance = .current
        draw()
        drawDrafts()
    }

    public var day: PlanBoardDay? { selected.flatMap(find) }
    public var page: PlanDayPage? { day.map { PlanDayPage.of($0, today: today) } }

    /// Why nothing can be changed now; nil when it can.
    public var readOnly: String? {
        switch stale {
        case nil: nil
        case .offline: "You are offline. This Mac keeps no changes to send later, so the plan is read-only until you are back."
        case .refused: "The plan could not be read again, so nothing can be changed until it is."
        }
    }

    public var canChange: Bool { data != nil && readOnly == nil }
    public func canEdit(_ day: PlanBoardDay) -> Bool { canChange && !day.isLocked }
    public var isWaiting: Bool { unsent != nil }

    private func find(_ id: String) -> PlanBoardDay? { data?.days.first { $0.id == id } }

    private func draw() {
        weeks = data.map { PlanBoard.weeks($0, today: today, before: weeksBefore, startsOn: weekStartsOn, unit: unit) } ?? []
        // Text for a row that has left the plan has nowhere to go.
        guard !typed.isEmpty, let data else { return }
        let rows = Set(data.days.flatMap(\.rows).map(\.id))
        for cell in typed.keys where !rows.contains(cell.row) { forget(cell) }
    }

    private func drawDrafts() { drafts = rawDrafts?.pages(today: today, unit: unit) ?? [] }

    // MARK: Reading

    public func load() async {
        loads += 1
        let mine = loads
        guard let window = PlanBoard.window(today: today, before: weeksBefore, startsOn: weekStartsOn) else { return }
        let wrote = writes
        let answer = await source.planBoard(from: window.from, to: window.to)
        guard mine == loads, !Task.isCancelled else { return }
        // Read while something was being saved, it may be from before.
        guard wrote == writes else { return await load() }
        didLoad = true
        guard let answer else {
            // Keeps what is on the screen, and says it is old.
            if data != nil { stale = .offline }
            return
        }
        data = answer.value
        stale = answer.stale
        fetchedAt = answer.fetchedAt
        if let selected, find(selected) == nil { self.selected = nil }
        draw()
        if stale == nil { await loadLists() }
    }

    public func earlier() async {
        weeksBefore += PlanBoard.earlierStep
        await load()
    }

    private func loadLists() async {
        do {
            rawDrafts = try await source.planDrafts(today: today)
            draftsProblem = nil
            drawDrafts()
        } catch {
            draftsProblem = "Your coach’s drafts could not be read. " + Self.whyUnread(error)
        }
        guard exercises.isEmpty else { return }
        do {
            exercises = try await source.planExercises()
            exercisesProblem = nil
        } catch {
            exercisesProblem = "The exercise list could not be read, so no lift can be added yet. " + Self.whyUnread(error)
        }
    }

    public func loadTemplates() async {
        do {
            templates = try await source.planTemplates()
            templatesProblem = nil
        } catch {
            templatesProblem = "Your saved workouts could not be read. " + Self.whyUnread(error)
        }
    }

    /// The day as the server has it now; false when it could not be read.
    @discardableResult private func readAgain(_ id: String) async -> Bool {
        do {
            if let fresh = try await source.planDay(id) { put(fresh) } else {
                data?.days.removeAll { $0.id == id }
                if selected == id { selected = nil }
                draw()
            }
            return true
        } catch { return false }
    }

    private func put(_ day: PlanBoardDay) {
        guard let i = data?.days.firstIndex(where: { $0.id == day.id }) else { return }
        data?.days[i] = day
        draw()
    }

    // MARK: Cells

    public func text(_ row: PlanBoardRow, _ field: PlanField) -> String {
        typed[PlanCell(row: row.id, field: field)] ?? PlanCells.editing(row, field, unit: unit)
    }

    public func type(_ text: String, in cell: PlanCell) {
        settled(cell)
        let row = data?.days.lazy.flatMap(\.rows).first { $0.id == cell.row }
        typed[cell] = row.map { PlanCells.editing($0, cell.field, unit: unit) } == text ? nil : text
    }

    /// Escape: back to what the plan says.
    public func forget(_ cell: PlanCell) {
        typed[cell] = nil
        settled(cell)
    }

    private func settled(_ cell: PlanCell) {
        problems[cell] = nil
        retries.remove(cell)
        held.remove(cell)
    }

    /// The same text may get through if it is sent again.
    public func canRetry(_ cell: PlanCell) -> Bool { canChange && unsent == nil && retries.contains(cell) }

    /// Typed text that never reached the plan.
    public var hasUnsaved: Bool { !typed.isEmpty || unsent != nil }

    /// "Close without saving" was chosen, so a quit does not ask it over again.
    public func letGo() {
        unsent = nil
        for cell in typed.keys { forget(cell) }
    }

    /// The cell was left. Nothing typed, or the same said again, writes nothing.
    public func commit(_ cell: PlanCell) async {
        guard typed[cell] != nil else { return }
        await inLine { await self.save(cell) }
    }

    /// Everything typed and not refused, when the day is left.
    public func commitAll() async {
        for cell in typed.keys.filter({ problems[$0] == nil }) { await commit(cell) }
    }

    /// Days holding typed text that is not in the plan.
    public var unsavedDays: Set<String> {
        let rows = Set(typed.keys.map(\.row))
        return Set((data?.days ?? []).filter { d in d.rows.contains { rows.contains($0.id) } }.map(\.id))
    }

    private func save(_ cell: PlanCell) async {
        // Read here, not when it was asked: an earlier save may have changed the row.
        guard let text = typed[cell] else { return }
        settled(cell)
        guard let day = data?.days.first(where: { $0.rows.contains { $0.id == cell.row } }), let row = day.rows.first(where: { $0.id == cell.row }) else {
            typed[cell] = nil
            return
        }
        guard canEdit(day) else {
            problems[cell] = readOnly ?? PlanDayPage.locked
            if !day.isLocked { retries.insert(cell) }
            return
        }
        let edit: PlanEdit, patch: [String: PlanValue]
        do {
            patch = try PlanCells.patch(row, cell.field, typed: text, unit: unit, equipment: equipment(row, cell.field, text))
            guard !patch.isEmpty else { return forget(cell) }
            edit = try PlanEditor.commitRow(day.rows, rowId: row.id, patch: patch, section: row.section, supersetGroup: row.supersetGroup)
        } catch {
            problems[cell] = Self.why(error)
            return
        }
        // An undo or a move that may yet land would write over this one.
        guard nothingWaits() else {
            problems[cell] = "Not saved yet. The change before it is not settled."
            retries.insert(cell)
            held.insert(cell)
            return
        }
        saving = .saving
        do {
            // Setting the same value twice is harmless, so a save nobody
            // answered may be made again under a new id.
            try await sent(PlanRequest(id: newId(), at: now(), write: .edit(edit, day: day.id)))
        } catch {
            problems[cell] = Self.why(error)
            saving = .failed("\(cell.field.title) of \(row.exerciseName) not saved. \(Self.why(error))")
            if case PlanWriteError.refused = error {} else { retries.insert(cell) }
            if case PlanWriteError.changed = error { await load() } else if case PlanWriteError.refused = error { await readAgain(day.id) }
            return
        }
        if typed[cell] == text { typed[cell] = nil }
        if !(await readAgain(day.id)) {
            var local = day
            local.rows = day.rows.map { $0.id == row.id ? $0.applying(patch) : $0 }
            put(local)
        }
        let before = row.values(for: patch.keys)
        if Self.canPutBack(before) {
            remember(.patch(day: day.id, row: row.id, before: before, after: patch), "\(cell.field.title.lowercased()) of \(row.exerciseName)")
            saving = .saved("Saved")
        } else {
            // The older change under it can no longer be reached safely.
            steps.removeAll { $0.day == day.id }
            saving = .saved("Saved. The load it replaced was from an older app, so this one cannot be undone.")
        }
    }

    /// Which way the exercise is loaded decides half or double, so without the
    /// exercise list it is asked, never guessed.
    private func equipment(_ row: PlanBoardRow, _ field: PlanField, _ text: String) throws -> String? {
        if let e = exercises.first(where: { $0.id == row.exerciseId }) { return e.equipment }
        let t = text.lowercased()
        if field == .load, !t.isEmpty, !t.contains("%"), row.loadKg == nil, row.loadEntry == nil, !t.hasSuffix("each"), !t.hasSuffix("total") {
            throw PlanEditError.refused("Say each or total, such as 30 kg each. The exercise list has not been read yet.")
        }
        return nil
    }

    static func canPutBack(_ values: [String: PlanValue]) -> Bool {
        guard let kg = values["load_kg"], kg != .null else { return true }
        func number(_ v: PlanValue?) -> Double? { if case .number(let n)? = v { n } else { nil } }
        func text(_ v: PlanValue?) -> String? { if case .string(let s)? = v { s } else { nil } }
        return SetLoad.isAcceptedAuthoredLoad(AuthoredLoadFields(
            loadKg: number(kg), loadEntry: text(values["load_entry"]), enteredLoad: number(values["entered_load"]),
            enteredUnit: text(values["entered_unit"]), loadPctTm: number(values["load_pct_tm"])), table: .prescriptions).isOK
    }

    // MARK: The day's rows

    public func move(_ item: String, by direction: Int, in day: String) async {
        await inLine {
            guard let d = self.ready(day), let edit = PlanEditor.move(d.rows, entryKey: item, by: direction) else { return }
            let before = d.rows.map(\.id)
            await self.run([PlanRequest(id: self.newId(), at: self.now(), write: .edit(edit, day: day))], saved: "Order saved") {
                await self.settle(day)
                self.remember(.order(day: day, before: before, after: edit.orderedIds), "the order")
            }
        }
    }

    /// Three sets of eight with no load, as the iPhone starts one: the table is where it is made right.
    public func add(_ exercise: PlanExercise, to day: String) async {
        await inLine {
            guard let d = self.ready(day) else { return }
            let rows: [PrescriptionInsert]
            do {
                rows = try PlanEditor.additionRows(plannedWorkoutId: day, existing: d.rows,
                                                   additions: [(exercise.id, [SetGroup(sets: 3, repsMin: 8, repsMax: 8, load: nil)])], newId: self.newId)
            } catch {
                self.saving = .failed(Self.why(error))
                return
            }
            await self.run([PlanRequest(id: self.newId(), at: self.now(), write: .add(rows))], saved: "\(exercise.name) added") {
                await self.settle(day)
                await self.putInOrder(day)
                if let id = rows.first?.id { self.remember(.added(day: day, row: id), "adding \(exercise.name)") }
            }
        }
    }

    /// A row is stored last, which is wrong when the day ends in a named part.
    private func putInOrder(_ day: String) async {
        guard let d = find(day) else { return }
        let order = Sections.canonicalRowIds(d.rows)
        guard order != d.rows.map(\.id) else { return }
        do {
            try await sent(PlanRequest(id: newId(), at: now(), write: .edit(PlanEdit(orderedIds: order), day: day)))
            await settle(day)
        } catch {
            // It is in the day and shown where it belongs; the next change stores the order.
        }
    }

    public func askToRemove(_ row: PlanBoardRow) {
        ask = PlanAsk(title: "Remove \(row.exerciseName)?", message: "\(PlanDayPage.scheme(row, unit: unit)) leaves this day. It cannot be undone here.",
                      yes: "Remove", isDestructive: true, action: .remove(row: row.id, day: row.plannedWorkoutId))
    }

    // MARK: Days on the board

    /// Something was dropped on a date: a planned day, or a saved workout.
    public func drop(_ id: String, on date: String) async {
        if let d = find(id) {
            await place(d, on: date)
        } else if let t = templates?.first(where: { $0.id == id }) {
            guard canChange else { return saving = .failed(readOnly ?? "") }
            decide(PlanMoves.use(t, on: date, days: data?.days ?? [], today: today))
        }
    }

    /// The keyboard's drag: the open day, some days on.
    public func moveSelected(by days: Int) async {
        guard let day, let date = PlanMoves.date(day, by: days) else { return }
        await place(day, on: date)
    }

    private func place(_ d: PlanBoardDay, on date: String) async {
        guard canChange else { return saving = .failed(readOnly ?? "") }
        await inLine {
            guard let now = self.find(d.id) else { return }
            let drop = PlanMoves.drop(now, on: date, days: self.data?.days ?? [], today: self.today)
            guard case .trade(let other) = drop, let there = self.find(other), let from = now.scheduledDate else { return self.decide(drop) }
            guard self.nothingWaits() else { return }
            let said = "\(DayTitle.of(now.label, index: now.dayIndex)) traded places with \(DayTitle.of(there.label, index: there.dayIndex))"
            await self.run([PlanRequest(id: self.newId(), at: self.now(), write: .swap(now.id, other))], saved: said) {
                await self.load()
                self.remember(.swap(now.id, on: date, with: other, onto: from), "the trade")
            }
        }
    }

    private func decide(_ drop: PlanDrop) {
        switch drop {
        case .nothing, .trade: return
        case .ask(let ask): self.ask = ask
        case .refuse(let why): saving = .failed(why)
        }
    }

    public func askToCopy(_ day: PlanBoardDay, to date: String) {
        guard canChange else { return }
        if date < today { return saving = .failed("\(Dates.shortDay(date)) has passed. Copy it to today or later.") }
        if day.rows.isEmpty { return saving = .failed("There is nothing in this day to copy.") }
        ask = PlanMoves.copy(day, to: date, days: data?.days ?? [])
    }

    /// One week on.
    public func askToCopyWeek(_ start: String) {
        guard canChange, let n = Dates.dayNumber(start) else { return }
        let next = Dates.day(fromNumber: n + 7)
        if let ask = PlanMoves.copyWeek(from: start, to: next, days: data?.days ?? [], today: today) { self.ask = ask } else {
            saving = .failed(PlanMoves.weekCopies(from: start, to: next, days: data?.days ?? []).isEmpty
                ? "There is nothing in that week to copy." : "Some of those dates have passed. Copy a later week, or copy day by day.")
        }
    }

    public func askToPlan(on date: String) {
        guard canChange else { return saving = .failed(readOnly ?? "") }
        ask = PlanMoves.plan(on: date)
    }

    /// An empty day in the newest confirmed program, as the iPhone plans one.
    private func addDay(on date: String) async {
        let new = PlanNewDay(programId: nil, label: nil, scheduledDate: date, prescriptions: [])
        await run([PlanRequest(id: newId(), at: now(), write: .create(new))], saved: "Day added on \(Dates.shortDay(date))") {
            await self.load()
            self.selected = self.data?.days.last { $0.scheduledDate == date && $0.rows.isEmpty }?.id ?? self.selected
        }
    }

    /// The yes to `ask`.
    public func perform(_ ask: PlanAsk) async {
        self.ask = nil
        await inLine {
            guard self.nothingWaits() else { return }
            let days = self.data?.days ?? []
            switch ask.action {
            case .planDay(let date): await self.addDay(on: date)
            case .copyDay(let id, let date):
                guard let d = self.find(id) else { return }
                await self.copy([(d, date)])
            case .copyWeek(let from, let to):
                await self.copy(PlanMoves.weekCopies(from: from, to: to, days: days))
            case .useTemplate(let id, let date):
                guard let t = self.templates?.first(where: { $0.id == id }) else { return }
                let request = PlanMoves.create(t, on: date, programId: nil, at: self.now(), newId: self.newId)
                await self.run([request], saved: "\(DayTitle.of(t.label, index: t.dayIndex)) added on \(Dates.shortDay(date))") { await self.load() }
            case .remove(let row, let day):
                guard self.ready(day) != nil else { return }
                await self.run([PlanRequest(id: self.newId(), at: self.now(), write: .edit(PlanEditor.delete(rowId: row), day: day))], saved: "Removed") {
                    // What was undone past this could need the row that is gone.
                    self.steps.removeAll { $0.day == day }
                    await self.settle(day)
                }
            case .discardDraft(let id):
                await self.run([PlanRequest(id: self.newId(), at: self.now(), write: .discard(draft: id))], saved: "Draft discarded") { await self.load() }
            }
        }
    }

    private func copy(_ pairs: [(day: PlanBoardDay, date: String)]) async {
        guard !pairs.isEmpty else { return }
        let requests = pairs.map { PlanMoves.create($0.day, on: $0.date, programId: $0.day.programId, at: now(), newId: newId) }
        let said = pairs.count == 1 ? "Copied to \(Dates.shortDay(pairs[0].date))" : "Copied \(pairs.count) days"
        await run(requests, saved: said) { await self.load() }
    }

    // MARK: Drafts

    public func isAttested(_ draft: PlanDraftPage) -> Bool { attested[draft.id] == draft.revision }

    /// Given for what was read: a changed draft asks again.
    public func attest(_ draft: PlanDraftPage, _ yes: Bool) { attested[draft.id] = yes ? draft.revision : nil }

    public func canConfirm(_ draft: PlanDraftPage) -> Bool { canChange && !draft.days.isEmpty && (!draft.needsAttest || isAttested(draft)) }

    public func confirm(_ draft: PlanDraftPage) async {
        guard canConfirm(draft) else { return }
        await inLine {
            guard self.nothingWaits() else { return }
            let request = PlanRequest(id: self.newId(), at: self.now(), write: .confirm(draft: draft.id, revision: draft.revision))
            await self.run([request], saved: "\(draft.name) is on your plan") { await self.load() }
        }
    }

    public func askToDiscard(_ draft: PlanDraftPage) {
        ask = PlanAsk(title: "Discard \(draft.name)?", message: "It leaves your drafts. It is kept on the server, not deleted.",
                      yes: "Discard draft", isDestructive: true, action: .discardDraft(draft.id))
    }

    // MARK: Undo

    private struct Step {
        let id = UUID()
        enum Change {
            case patch(day: String, row: String, before: [String: PlanValue], after: [String: PlanValue])
            case order(day: String, before: [String], after: [String])
            case added(day: String, row: String)
            case swap(String, on: String, with: String, onto: String)
        }
        var change: Change
        var name: String
        var day: String? {
            switch change {
            case .patch(let day, _, _, _), .order(let day, _, _), .added(let day, _): day
            case .swap: nil
            }
        }
    }

    private func remember(_ change: Step.Change, _ name: String) {
        steps.append(Step(change: change, name: name))
        if steps.count > 50 { steps.removeFirst() }
    }

    /// "Undo load of Back Squat"; nil when there is nothing to take back.
    public var undoTitle: String? { canChange && unsent == nil && !isTyping ? steps.last.map { "Undo \($0.name)" } : nil }

    public func undo() async {
        await inLine {
            guard self.canChange, self.nothingWaits(), let step = self.steps.last else { return }
            self.saving = .saving
            let write: PlanWrite?
            do {
                write = try await self.opposite(of: step.change)
            } catch {
                self.saving = .failed("Not undone. \(Self.why(error))")
                return
            }
            guard let write else {
                self.drop(step)
                self.saving = .failed("Not undone: \(step.name) changed since, here or on another device.")
                await self.load()
                return
            }
            await self.run([PlanRequest(id: self.newId(), at: self.now(), write: write)], saved: "Undone: \(step.name)", failed: "Not undone. ") {
                self.drop(step)
                if let day = step.day { await self.settle(day) } else { await self.load() }
            }
            // A no is final, so it must not stand in the way of the step before it.
            if case .failed = self.saving, self.unsent == nil { self.drop(step) }
        }
    }

    /// By name, not by place: when a lost answer is asked for again, another may be last.
    private func drop(_ step: Step) { steps.removeAll { $0.id == step.id } }

    /// What puts it back, from the plan as it is NOW; nil when it no longer
    /// holds what this desk wrote.
    private func opposite(of change: Step.Change) async throws -> PlanWrite? {
        switch change {
        case .patch(let day, let id, let before, let after):
            guard let d = try await source.planDay(day), !d.isLocked, let row = d.rows.first(where: { $0.id == id }), row.values(for: after.keys) == after else { return nil }
            return .edit(try PlanEditor.commitRow(d.rows, rowId: id, patch: before, section: row.section, supersetGroup: row.supersetGroup), day: day)
        case .order(let day, let before, let after):
            guard let d = try await source.planDay(day), !d.isLocked, d.rows.map(\.id) == after else { return nil }
            return .edit(PlanEdit(orderedIds: before), day: day)
        case .added(let day, let row):
            guard let d = try await source.planDay(day), !d.isLocked, d.rows.contains(where: { $0.id == row }) else { return nil }
            return .edit(PlanEditor.delete(rowId: row), day: day)
        case .swap(let a, let aOn, let b, let bOn):
            guard let one = try await source.planDay(a), let two = try await source.planDay(b), one.scheduledDate == aOn, two.scheduledDate == bOn,
                  !one.isLocked, !two.isLocked else { return nil }
            return .swap(a, b)
        }
    }

    // MARK: Sending

    private struct Unsent {
        var requests: [PlanRequest]
        var saved: String
        var failed: String
        var finish: @MainActor () async -> Void
    }

    private func sent(_ request: PlanRequest) async throws {
        writes += 1
        defer { writes += 1 }
        try await source.send(request)
    }

    /// One change at a time, in the order they were made.
    private func inLine(_ work: @escaping @MainActor () async -> Void) async {
        let before = last
        let mine = Task { @MainActor in
            await before?.value
            await work()
        }
        last = mine
        await mine.value
    }

    private func ready(_ id: String) -> PlanBoardDay? {
        guard nothingWaits() else { return nil }
        guard let day = find(id), canEdit(day) else {
            saving = .failed(readOnly ?? PlanDayPage.locked)
            return nil
        }
        return day
    }

    /// A change nobody answered comes first: it may have been done.
    private func nothingWaits() -> Bool {
        guard unsent != nil else { return true }
        saving = .failed("The last change is not settled. Try it again, or read the plan again, before the next one.")
        return false
    }

    /// Sends each once, in order. What was not sent, or not answered, waits for `tryAgain`.
    private func run(_ requests: [PlanRequest], saved: String, failed: String = "", finish: @escaping @MainActor () async -> Void) async {
        saving = .saving
        for (i, request) in requests.enumerated() {
            do {
                try await sent(request)
            } catch {
                let done = i == 0 || requests.count == 1 ? "" : "\(i) of \(requests.count) days copied. "
                saving = .failed(failed + done + Self.why(error))
                switch error as? PlanWriteError {
                case .refused, .changed: await load()
                default: unsent = Unsent(requests: Array(requests[i...]), saved: saved, failed: failed, finish: finish)
                }
                return
            }
        }
        unsent = nil
        await finish()
        if case .saving = saving { saving = .saved(saved) }
    }

    /// Something did not get through and can be sent again as it is.
    public var canTryAgain: Bool { unsent != nil || (canChange && !retries.isEmpty) }

    /// The very same change again, never a second one; or the cells that did not get through.
    public func tryAgain() async {
        await inLine {
            guard let u = self.unsent else { return await self.save(self.retries) }
            self.unsent = nil
            await self.run(u.requests, saved: u.saved, failed: u.failed, finish: u.finish)
            guard self.unsent == nil else { return }
            // A no stays on the screen; the cells keep their own way to try again.
            if case .failed = self.saving { self.held = [] } else { await self.save(self.held) }
        }
    }

    private func save(_ cells: Set<PlanCell>) async {
        for cell in cells.sorted(by: { ($0.row, $0.field.rawValue) < ($1.row, $1.field.rawValue) }) { await save(cell) }
    }

    /// Lets go of a change that did not get through, and shows what the plan holds.
    public func readPlanAgain() async {
        await inLine {
            self.unsent = nil
            self.saving = .idle
            await self.load()
            await self.save(self.held)
        }
    }

    /// After a change to one day; the whole board when that day cannot be read.
    private func settle(_ day: String) async {
        if !(await readAgain(day)) { await load() }
    }

    private static func whyUnread(_ error: any Error) -> String {
        if case PlanWriteError.noAnswer = error { "The server did not answer." } else { why(error) }
    }

    static func why(_ error: any Error) -> String {
        switch error {
        case PlanWriteError.noAnswer: "The server did not answer, so it may or may not be saved. Trying again never saves it twice."
        case PlanWriteError.signedOut: "You are signed out. Sign in and try again."
        case PlanWriteError.refused(let why), PlanWriteError.changed(let why), PlanWriteError.failed(let why): why
        case let e as PlanEditError: e.errorDescription ?? "The plan refused it."
        default: "Something went wrong. Try again."
        }
    }
}

/// Asked before a window or the app goes with typed text in it.
public enum PlanLeaving {
    public static let close = "Close without saving?"
    public static let quit = "Quit without saving?"
    public static let message = "Something you changed on your plan is not saved. This Mac does not keep it for later."
    public static let stay = "Keep working"
    public static let closeYes = "Close without saving"
    public static let quitYes = "Quit without saving"
}

extension PlanDrafts {
    func pages(today: String, unit: LoadUnit) -> [PlanDraftPage] {
        drafts.map { PlanDraftReview.page($0, live: live, today: today, unit: unit) }
    }
}
