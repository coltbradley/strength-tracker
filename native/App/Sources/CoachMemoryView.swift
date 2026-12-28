// What the coach remembers (#94): read, correct and delete it. The rules, the
// words and the server calls are StrengthSync's CoachMemory.swift, where they
// are tested. Online only: nothing here is queued or saved on the phone.

import Foundation
import StrengthSync
import Supabase
import SwiftUI

/// Settings' way to the two pages.
struct CoachSettingsSection: View {
    var body: some View {
        Section(titled: "Coach") {
            NavigationLink("What the coach remembers") { CoachMemoryView() }
                .accessibilityIdentifier("settings-coach-memory")
            NavigationLink("Connect an assistant") { ConnectAssistantView() }
                .accessibilityIdentifier("settings-assistant")
        }
    }
}

protocol CoachMemorySource: Sendable {
    func list(ownerId: String) async throws -> [CoachMemory]
    func correct(_ memory: CoachMemory, to draft: CoachMemoryDraft, ownerId: String, now: Date) async throws -> CoachMemory
    func delete(_ memory: CoachMemory, ownerId: String) async throws
}

extension CoachMemoryService: CoachMemorySource {}

extension AppModel {
    /// Nil when there is no server to ask.
    var coachMemories: CoachMemorySource? {
        #if DEBUG
        if Self.isFixture { return FixtureCoachMemories.shared }
        #endif
        guard let client, let config else { return nil }
        return CoachMemoryService(config: config, auth: client.auth)
    }
}

struct CoachMemoryView: View {
    @Environment(AppModel.self) private var model
    @State private var list = CoachMemoryList()
    @State private var editing: CoachMemory?
    /// Counts changes made here, so a read that began before one is not shown after it.
    @State private var changes = 0

    var body: some View {
        FormPage {
            Section {
                EmptyView()
            } footer: { FormFoot {
                Text("The coach reads these before every answer. Correct or delete anything that isn’t right, and its next answer uses the change.")
            } }
            if let problem = list.problem {
                Section {
                    Text(verbatim: problem.readMessage).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("memory-problem")
                    Button("Try again") { Task { await load() } }
                        .accessibilityIdentifier("memory-retry")
                } footer: { FormFoot {
                    if !list.sections.isEmpty { Text("What’s below was read earlier and may be out of date.") }
                } }
            }
            if list.isLoading { Section { ProgressView("Loading…") } }
            if list.isEmpty {
                Section {
                    Text("Nothing remembered yet.").foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier("memory-empty")
                }
            }
            ForEach(list.sections) { section in
                Section {
                    ForEach(section.items) { memory in
                        Button { editing = memory } label: { CoachMemoryRow(memory: memory) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Correct or delete")
                            .accessibilityIdentifier("memory-\(memory.id)")
                    }
                } header: { FormHead(section.title) }
            }
        }
        .navigationTitle("What the coach remembers")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // A task of its own: the pull's is cancelled when the screen redraws.
        .refreshable { await Task { await load() }.value }
        .sheet(item: $editing) { memory in
            CoachMemoryEditor(memory: memory, save: correct, delete: delete)
        }
    }

    private func load() async {
        guard let owner = model.account?.ownerId, let source = model.coachMemories else {
            list.loaded(.failure(.signedOut))
            return
        }
        while true {
            let before = changes
            let result: Result<[CoachMemory], CoachMemoryError>
            do { result = .success(try await source.list(ownerId: owner)) } catch {
                result = .failure(error as? CoachMemoryError ?? .unreachable)
            }
            if Task.isCancelled { return }
            guard before == changes else { continue }
            list.loaded(result)
            return
        }
    }

    /// Nil when it is saved.
    private func correct(_ memory: CoachMemory, _ draft: CoachMemoryDraft) async -> CoachMemoryError? {
        await change(memory) { source, owner in
            let saved = try await source.correct(memory, to: draft, ownerId: owner, now: Date())
            list.corrected(saved)
        }
    }

    /// Nil when it is gone.
    private func delete(_ memory: CoachMemory) async -> CoachMemoryError? {
        await change(memory) { source, owner in
            try await source.delete(memory, ownerId: owner)
            list.deleted(memory.id)
        }
    }

    private func change(_ memory: CoachMemory,
                        _ work: @MainActor (CoachMemorySource, String) async throws -> Void) async -> CoachMemoryError? {
        guard let owner = model.account?.ownerId, let source = model.coachMemories else { return .signedOut }
        defer { changes += 1 }
        do {
            try await work(source, owner)
            return nil
        } catch {
            let why = error as? CoachMemoryError ?? .unreachable
            if case .changed(let now) = why { list.corrected(now) }
            if why == .gone { list.deleted(memory.id) }
            return why
        }
    }
}

struct CoachMemoryRow: View {
    let memory: CoachMemory

    var body: some View {
        HStack(spacing: Tokens.s4) {
            VStack(alignment: .leading, spacing: Tokens.s2) {
                Text(verbatim: memory.fact).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                if let date = memory.dateText() {
                    Text(verbatim: date).font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                }
                if let source = memory.sourceText {
                    Text(verbatim: source).font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                .accessibilityHidden(true)
        }
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }
}

/// Correct one memory, or delete it after a question.
struct CoachMemoryEditor: View {
    @Environment(\.dismiss) private var dismiss
    /// As the server last had it: what a save or a delete is allowed to replace.
    @State private var memory: CoachMemory
    @State private var draft: CoachMemoryDraft
    @State private var problem: CoachMemoryError?
    @State private var busy = false
    @State private var confirmDelete = false
    private let save: (CoachMemory, CoachMemoryDraft) async -> CoachMemoryError?
    private let delete: (CoachMemory) async -> CoachMemoryError?

    init(memory: CoachMemory, save: @escaping (CoachMemory, CoachMemoryDraft) async -> CoachMemoryError?,
         delete: @escaping (CoachMemory) async -> CoachMemoryError?) {
        _memory = State(initialValue: memory)
        _draft = State(initialValue: CoachMemoryDraft(memory))
        self.save = save
        self.delete = delete
    }

    private var isGone: Bool { problem == .gone }

    var body: some View {
        NavigationStack {
            FormPage {
                if let problem {
                    Section {
                        Text(verbatim: problem.writeMessage).foregroundStyle(Theme.danger)
                            .accessibilityIdentifier("memory-write-problem")
                        if case .changed(let now) = problem { CoachMemoryNow(memory: now) }
                    }
                }
                Section {
                    TextField("What the coach should know", text: $draft.fact, axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("memory-fact")
                    Picker("Kind", selection: $draft.kind) {
                        ForEach(CoachMemoryKind.allCases) { Text($0.name).tag(Optional($0)) }
                        if memory.kind == nil { Text("Other").tag(CoachMemoryKind?.none) }
                    }
                    .accessibilityIdentifier("memory-kind")
                } footer: { FormFoot {
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        if let kind = draft.kind { Text(kind.meaning) }
                        Text("\(draft.length) of \(CoachMemoryDraft.maxLength) characters")
                            .foregroundStyle(draft.tooLong ? Theme.danger : Theme.textDim)
                    }
                } }
                .disabled(busy || isGone)
                Section {
                    Button("Delete this memory", role: .destructive) { confirmDelete = true }
                        .disabled(busy || isGone)
                        .accessibilityIdentifier("memory-delete")
                        .confirmationDialog("Delete this memory?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { run { await delete(memory) } }
                        } message: {
                            Text("The coach stops using it. You can’t undo this. Your workouts and notes stay.")
                        }
                }
            }
            .navigationTitle("Correct a memory")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isGone ? "Close" : "Cancel") { dismiss() }.disabled(busy)
                        .accessibilityIdentifier("memory-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Save") { run { await save(memory, draft) } }
                        .disabled(busy || isGone || !draft.canSave(over: memory))
                        .accessibilityIdentifier("memory-save")
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func run(_ work: @escaping @MainActor () async -> CoachMemoryError?) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task { @MainActor in
            let why = await work()
            busy = false
            // What was typed stays; the next save goes over the wording now shown.
            if case .changed(let now)? = why { memory = now }
            problem = why
            if why == nil { dismiss() }
        }
    }
}

/// How a memory reads now, when it changed under the person correcting it.
struct CoachMemoryNow: View {
    let memory: CoachMemory

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(memory.kind?.name ?? "Other").font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
            Text(verbatim: memory.fact).font(Typeface.sans(16)).foregroundStyle(Theme.text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("memory-now")
    }
}

#if DEBUG
/// Made-up memories, changed in memory. `-memory offline` answers nothing,
/// `-memory readonly` loses the connection after the read, `-memory empty` has none.
final class FixtureCoachMemories: CoachMemorySource, @unchecked Sendable {
    static let shared = FixtureCoachMemories()
    private let lock = NSLock()
    private let mode = UserDefaults.standard.string(forKey: "memory")
    private var items: [CoachMemory]

    init() {
        func made(_ id: String, _ kind: CoachMemoryKind, _ fact: String, _ source: String, _ created: String,
                  _ updated: String? = nil) -> CoachMemory {
            CoachMemory(id: id, kind: kind, fact: fact, source: source, createdAt: created, updatedAt: updated ?? created)
        }
        items = mode == "empty" ? [] : [
            made("demo-shoulder", .injury, "Left shoulder pinches on overhead pressing", "extracted", "2026-11-03T12:00:00Z"),
            made("demo-gym", .constraint, "Trains at home on Tuesdays: dumbbells up to 30 kg", "checkin", "2026-10-12T12:00:00Z",
                 "2026-11-20T12:00:00Z"),
            // Markup is shown as it was typed.
            made("demo-short", .preference, "Wants **short** answers, no pep talk", "coach", "2026-09-28T12:00:00Z"),
            made("demo-work", .context, "Works nights every third week", "set_note", "2026-10-30T12:00:00Z"),
        ]
    }

    func list(ownerId: String) async throws -> [CoachMemory] {
        if mode == "offline" { throw CoachMemoryError.unreachable }
        return lock.withLock { items }
    }

    func correct(_ memory: CoachMemory, to draft: CoachMemoryDraft, ownerId: String, now: Date) async throws -> CoachMemory {
        if mode != nil { throw CoachMemoryError.unreachable }
        return try lock.withLock {
            guard let i = items.firstIndex(where: { $0.id == memory.id }) else { throw CoachMemoryError.gone }
            items[i].fact = draft.cleaned
            items[i].kind = draft.kind
            items[i].updatedAt = now.ISO8601Format()
            return items[i]
        }
    }

    func delete(_ memory: CoachMemory, ownerId: String) async throws {
        if mode != nil { throw CoachMemoryError.unreachable }
        lock.withLock { items.removeAll { $0.id == memory.id } }
    }
}
#endif
