import StrengthStore
import StrengthSync
import SwiftUI

/// Where coach turns come from (the edge function, or the demo fixture).
protocol CoachSource: Sendable {
    func ask(_ turns: [CoachTurn], unit: String, weekStartsOn: Int, turnId: String,
             onEvent: @escaping @Sendable (CoachEvent) -> Void, onInterrupted: @escaping @Sendable () -> Void) async
    func recover(turnId: String) async -> String?
    func enabled(userId: String) async -> (enabled: Bool, reason: String?)
}

extension CoachClient: CoachSource {}

struct FixtureCoach: CoachSource {
    func ask(_ turns: [CoachTurn], unit: String, weekStartsOn: Int, turnId: String,
             onEvent: @escaping @Sendable (CoachEvent) -> Void, onInterrupted: @escaping @Sendable () -> Void) async {
        onEvent(.thinking)
        try? await Task.sleep(for: .milliseconds(300))
        onEvent(.tool("get_recent_sessions"))
        try? await Task.sleep(for: .milliseconds(300))
        onEvent(.toolResult(name: "get_recent_sessions", isError: false))
        for word in "Squat moved well last week: 110 × 5, 5, 4. Keep 112.5 for the top sets today and stop at a hard 3 if bar speed drops.".split(separator: " ") {
            onEvent(.text(word + " "))
            try? await Task.sleep(for: .milliseconds(25))
        }
        onEvent(.done)
    }
    func recover(turnId: String) async -> String? { nil }
    func enabled(userId: String) async -> (enabled: Bool, reason: String?) { (true, nil) }
}

struct CoachMessage: Codable, Equatable, Identifiable {
    var id = UUID()
    var turn: CoachTurn
    /// The server's record of this answer, so an interrupted one can be recovered.
    var turnId: String?
    var interrupted = false
}

/// The coach thread. Model output is rendered as plain text (no automatic
/// links), the native equivalent of never using dangerouslySetInnerHTML.
struct CoachView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [CoachMessage] = []
    @State private var draft = ""
    @State private var busy = false
    @State private var activity: String?
    @State private var error: String?
    @State private var access: (enabled: Bool, reason: String?) = (true, nil)

    static let maxTurns = 40

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                            if messages.isEmpty {
                                Text("Ask about today’s session, your progress, or send what your coach wrote.")
                                    .font(Typeface.sans(16)).foregroundStyle(Theme.textDim).padding(.top, Tokens.s9)
                            }
                            ForEach(messages) { m in bubble(m).id(m.id) }
                            if let activity {
                                Text(activity).eyebrow(Theme.accent, size: 12, weight: .bold)
                                    .accessibilityIdentifier("coach-activity")
                            }
                            if let error { Text(error).font(Typeface.sans(15)).foregroundStyle(Theme.danger) }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(Theme.gutter)
                    }
                    .onChange(of: messages) { _, _ in withAnimation { proxy.scrollTo("end") } }
                }
                composer
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("New") { messages = []; save() }.disabled(busy || messages.isEmpty)
                }
            }
            .task { await open() }
        }
    }

    var composer: some View {
        VStack(spacing: Tokens.s4) {
            if !access.enabled {
                Text(access.reason ?? "The coach is switched off for your account.")
                    .font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            } else {
                HStack(alignment: .bottom, spacing: Tokens.s4) {
                    TextField("Message your coach", text: $draft, axis: .vertical)
                        .font(Typeface.sans(17)).lineLimit(1...5)
                        .padding(Tokens.s6)
                        .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                        .accessibilityIdentifier("coach-input")
                    Button { Task { await send() } } label: {
                        Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold))
                            .frame(width: 48, height: 48)
                            .foregroundStyle(Theme.onAccent)
                            .background(canSend ? Theme.accent : Theme.completed, in: Circle())
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                    .accessibilityIdentifier("coach-send")
                }
            }
        }
        .padding(Tokens.s6)
        .background(Theme.dock.ignoresSafeArea(edges: .bottom))
    }

    var canSend: Bool { !busy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @ViewBuilder
    func bubble(_ m: CoachMessage) -> some View {
        if m.turn.role == .user {
            Text(verbatim: m.turn.text)
                .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                .padding(Tokens.s6)
                .background(Theme.key, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        } else {
            VStack(alignment: .leading, spacing: Tokens.s3) {
                Text("Coach").eyebrow(Theme.accent, size: 12, weight: .bold)
                Text(verbatim: m.turn.text.isEmpty ? "…" : m.turn.text)
                    .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("coach-answer")
                if m.interrupted, let turnId = m.turnId {
                    Button("The answer was cut off · check again") { Task { await recover(m.id, turnId) } }
                        .buttonStyle(LinkButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: actions

    func open() async {
        messages = (try? model.account?.log.value([CoachMessage].self, for: "coach_thread")) ?? []
        if let coach = model.coach, let owner = model.account?.ownerId {
            access = await coach.enabled(userId: owner)
        }
    }

    func save() {
        try? model.account?.log.setValue(messages, for: "coach_thread")
    }

    func send() async {
        guard let coach = model.coach else {
            error = "The coach isn’t available in this build."
            return
        }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        error = nil
        busy = true
        let turnId = UUID().uuidString.lowercased()
        messages.append(CoachMessage(turn: CoachTurn(role: .user, text: text)))
        let turns = Array(messages.map(\.turn).suffix(Self.maxTurns))
        messages.append(CoachMessage(turn: CoachTurn(role: .assistant, text: ""), turnId: turnId))
        let answerId = messages.last!.id
        save()
        await coach.ask(turns, unit: model.settings.unit, weekStartsOn: 1, turnId: turnId, onEvent: { e in
            Task { @MainActor in handle(e, answerId) }
        }, onInterrupted: {
            Task { @MainActor in
                if let i = messages.firstIndex(where: { $0.id == answerId }) { messages[i].interrupted = true }
                busy = false
                activity = nil
                save()
            }
        })
    }

    @MainActor
    func handle(_ e: CoachEvent, _ answerId: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == answerId }) else { return }
        switch e {
        case .thinking: activity = "Thinking…"
        case .tool(let name): activity = "Looking at \(name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "get ", with: ""))…"
        case .toolResult: activity = "Thinking…"
        case .text(let t):
            messages[i].turn.text += t
            activity = nil
        case .done:
            busy = false
            activity = nil
            save()
            model.flush()
        case .error(let m):
            busy = false
            activity = nil
            if messages[i].turn.text.isEmpty { messages.remove(at: i) }
            error = m
            save()
        }
    }

    func recover(_ id: UUID, _ turnId: String) async {
        guard let coach = model.coach, let text = await coach.recover(turnId: turnId),
              let i = messages.firstIndex(where: { $0.id == id }) else {
            error = "Not finished yet. Try again in a moment."
            return
        }
        messages[i].turn.text = text
        messages[i].interrupted = false
        save()
    }
}
