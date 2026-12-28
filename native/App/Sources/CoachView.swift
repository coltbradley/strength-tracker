import CoreBridge
import PhotosUI
import CoreBridge
import StrengthStore
import StrengthSync
import SwiftUI
import UniformTypeIdentifiers

/// Where coach turns come from (the edge function, or the demo fixture).
protocol CoachSource: Sendable {
    func ask(_ turns: [CoachTurn], unit: String, weekStartsOn: Int, turnId: String,
             onEvent: @escaping @Sendable (CoachEvent) -> Void, onInterrupted: @escaping @Sendable () -> Void) async
    func recover(turnId: String) async -> String?
    func enabled(userId: String) async -> (enabled: Bool, reason: String?)
    /// This person's own answer to what the coach sends (ST-172).
    func consent(userId: String) async -> CoachConsent
    func saveConsent(userId: String, accepted: Bool) async -> Bool
}

extension CoachClient: CoachSource {}

struct CoachMessage: Codable, Equatable, Identifiable {
    var id = UUID()
    var turn: CoachTurn
    /// The server's record of this answer, so an interrupted one can be recovered.
    var turnId: String?
    var interrupted = false
}

/// The coach thread. Answers are drawn by `CoachReply` from a parsed structure,
/// the native equivalent of never using dangerouslySetInnerHTML; what the
/// lifter typed stays plain text.
struct CoachView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [CoachMessage] = []
    @State private var draft = ""
    @State private var busy = false
    @State private var activity: String?
    @State private var error: String?
    @State private var access: (enabled: Bool, reason: String?) = (true, nil)
    @State private var consent: CoachConsent = .checking
    /// The person asked to read the notice again, from the thread or after a no.
    @State private var reviewing = false
    @State private var saving = false
    @State private var noticeError: String?
    @State private var files: [CoachAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importing = false

    static let maxTurns = 40
    /// What a message with only files says.
    static let filesOnly = "(see attached)"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                switch screen {
                case .thread:
                    thread
                    composer
                case .notice:
                    CoachNoticeView(saving: saving, error: noticeError) { yes in Task { await answer(yes) } }
                case .off:
                    CoachOffView { review() }
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if reviewing {
                        Button("Back") { reviewing = false }.disabled(saving)
                    } else {
                        Button("Close") { dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if screen == .thread {
                        if canAsk {
                            Button { review() } label: { Image(systemName: "info.circle") }
                                .disabled(busy)
                                .accessibilityLabel("What the coach sends, and your answer")
                                .accessibilityIdentifier("coach-about")
                        }
                        Button("New") { messages = []; save() }.disabled(busy || messages.isEmpty)
                    }
                }
            }
            .task { await open() }
        }
    }

    /// Which screen the person's answer allows (ST-172).
    var screen: CoachScreen { .of(accessEnabled: access.enabled, consent: consent, reviewing: reviewing) }
    var canAsk: Bool { CoachScreen.canSend(accessEnabled: access.enabled, consent: consent) }

    var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.s6) {
                    if messages.isEmpty, canAsk {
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
    }

    /// In place of the composer until there is a yes to send on.
    @ViewBuilder
    var consentPending: some View {
        if consent == .failed {
            Text(CoachNotice.notChecked).font(Typeface.sans(15)).foregroundStyle(Theme.text)
                .accessibilityIdentifier("coach-not-checked")
            Button("Try again") { Task { await check() } }
                .buttonStyle(KeyButtonStyle())
                .accessibilityIdentifier("coach-check-again")
        } else {
            Text(CoachNotice.checking).font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
        }
    }

    var composer: some View {
        VStack(spacing: Tokens.s4) {
            if !access.enabled {
                Text(access.reason ?? "The coach is switched off for your account.")
                    .font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
            } else if !canAsk {
                consentPending
            } else {
                if !files.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Tokens.s4) {
                            ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                                HStack(spacing: Tokens.s2) {
                                    Image(systemName: f.kind == .image ? "photo" : f.kind == .pdf ? "doc.richtext" : "doc.text")
                                    Text(f.name).font(Typeface.sans(14)).lineLimit(1)
                                    Button { files.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }
                                        .frame(minWidth: 44, minHeight: 44)
                                        .accessibilityLabel("Remove \(f.name)")
                                }
                                .padding(.leading, Tokens.s4)
                                .foregroundStyle(Theme.text)
                                .background(Theme.key, in: Capsule())
                                .accessibilityIdentifier("coach-file")
                            }
                        }
                    }
                }
                HStack(alignment: .bottom, spacing: Tokens.s4) {
                    Menu {
                        Button { importing = false; photoPickerShown = true } label: { Label("Photo or screenshot", systemImage: "photo") }
                        Button { importing = true } label: { Label("File (PDF, CSV, text)", systemImage: "doc") }
                    } label: {
                        Image(systemName: "paperclip").font(.system(size: 20, weight: .semibold))
                            .frame(width: 48, height: 48).foregroundStyle(Theme.text)
                            .background(Theme.key, in: Circle())
                    }
                    .accessibilityLabel("Attach a photo or file")
                    .accessibilityIdentifier("coach-attach")
                    TextField("Message your coach", text: $draft, axis: .vertical)
                        .font(Typeface.sans(17)).lineLimit(1...5)
                        .padding(Tokens.s6)
                        .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                        .accessibilityIdentifier("coach-input")
                    Button { Task { await send() } } label: {
                        Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold))
                            .frame(width: 48, height: 48)
                            .foregroundStyle(canSend ? Theme.onAccent : Theme.textDim)
                            .background(canSend ? Theme.accent : Theme.key, in: Circle())
                            .overlay(Circle().stroke(canSend ? Color.clear : Theme.rule, lineWidth: 1))
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                    .accessibilityIdentifier("coach-send")
                }
            }
        }
        .padding(Tokens.s6)
        .background(Theme.dock.ignoresSafeArea(edges: .bottom))
        .photosPicker(isPresented: $photoPickerShown, selection: $photoItems, maxSelectionCount: CoachAttachment.maxPerMessage,
                      matching: .images)
        .onChange(of: photoItems) { _, items in Task { await addPhotos(items) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .commaSeparatedText, .plainText, .json,
                                                                     UTType(filenameExtension: "md") ?? .plainText],
                      allowsMultipleSelection: true) { result in addFiles(result) }
    }

    @State private var photoPickerShown = false

    var canSend: Bool { !busy && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty) }

    /// Photos become JPEG, the long edge at most 2048 px: a phone screenshot
    /// reads the same, and a 12 MP photo stays well under the 8 MB ceiling.
    func addPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for (n, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                error = "Couldn’t read that photo."
                continue
            }
            let scale = min(1, 2048 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let jpeg = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.85) { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let a = CoachAttachment.make(name: "photo-\(files.count + n + 1).jpg", type: "image/jpeg", bytes: jpeg) {
                files.append(a)
            }
        }
        photoItems = []
        error = CoachAttachment.check(files)
    }

    func addFiles(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            guard let data = try? Data(contentsOf: url),
                  let a = CoachAttachment.make(name: url.lastPathComponent, type: type, bytes: data) else {
                error = "Can’t read \(url.lastPathComponent). Try a photo, PDF, CSV or text file"
                continue
            }
            files.append(a)
        }
        error = CoachAttachment.check(files)
    }

    @ViewBuilder
    func bubble(_ m: CoachMessage) -> some View {
        if m.turn.role == .user {
            if let files = m.turn.attachments, !files.isEmpty {
                Text(files.map { "📎 \($0.name)" }.joined(separator: "  "))
                    .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Text(verbatim: m.turn.text)
                .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                .padding(Tokens.s6)
                .background(Theme.key, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        } else {
            VStack(alignment: .leading, spacing: Tokens.s3) {
                Text("Coach").eyebrow(Theme.accent, size: 12, weight: .bold)
                CoachReply(source: m.turn.text.isEmpty ? "…" : m.turn.text)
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
        await check()
    }

    /// Asked of the server every time the coach opens: an answer remembered on
    /// the phone could be one the person has since taken back elsewhere.
    func check() async {
        guard let coach = model.coach, let owner = model.account?.ownerId else {
            consent = .failed
            return
        }
        consent = .checking
        async let on = coach.enabled(userId: owner)
        async let answer = coach.consent(userId: owner)
        let (nowOn, nowAnswer) = await (on, answer)
        guard model.account?.ownerId == owner else { return }
        access = nowOn
        consent = nowAnswer
    }

    func review() {
        noticeError = nil
        reviewing = true
    }

    /// Nothing changes on screen until the server has the answer.
    func answer(_ accepted: Bool) async {
        guard !saving, let coach = model.coach, let owner = model.account?.ownerId else { return }
        saving = true
        noticeError = nil
        let saved = await coach.saveConsent(userId: owner, accepted: accepted)
        saving = false
        guard saved else {
            noticeError = CoachNotice.notSaved
            return
        }
        consent = accepted ? .accepted : .declined
        reviewing = false
    }

    /// Files are not kept in the thread (coach.ts saveThread): names stay, data goes.
    func save() {
        let light = messages.map { m -> CoachMessage in
            var x = m
            x.turn.attachments = m.turn.attachments?.map { var a = $0; a.data = ""; return a }
            return x
        }
        try? model.account?.log.setValue(light, for: "coach_thread")
    }

    func send() async {
        guard let coach = model.coach else {
            error = "The coach isn’t available in this build."
            return
        }
        guard canAsk else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !files.isEmpty else { return }
        if let refusal = CoachAttachment.check(files) {
            error = refusal
            return
        }
        let sending = files
        draft = ""
        files = []
        error = nil
        busy = true
        let turnId = UUID().uuidString.lowercased()
        messages.append(CoachMessage(turn: CoachTurn(role: .user, text: text.isEmpty ? Self.filesOnly : text,
                                                     attachments: sending.isEmpty ? nil : sending)))
        let turns = Array(messages.map(\.turn).suffix(Self.maxTurns))
        messages.append(CoachMessage(turn: CoachTurn(role: .assistant, text: ""), turnId: turnId))
        let answerId = messages.last!.id
        save()
        // The coach can write a plan in any turn (LocalLink).
        let local = model.account?.local ?? LocalLink()
        await local.write([.plan]) {
            await coach.ask(turns, unit: model.settings.unit.rawValue, weekStartsOn: model.settings[SettingKeys.weekStartsOn], turnId: turnId, onEvent: { e in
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
        case .consentNeeded(let answer):
            busy = false
            activity = nil
            messages.remove(at: i)
            unsend()
            consent = answer
            noticeError = nil
            save()
        }
    }

    /// Put the refused message back in the composer, so it can be sent after a yes.
    func unsend() {
        guard let last = messages.last, last.turn.role == .user else { return }
        messages.removeLast()
        let returned = last.turn.attachments ?? []
        let text = !returned.isEmpty && last.turn.text == Self.filesOnly ? "" : last.turn.text
        draft = [text, draft].filter { !$0.isEmpty }.joined(separator: "\n")
        files = returned + files
    }

    func recover(_ id: UUID, _ turnId: String) async {
        // The turn went on without this phone, and may have written a plan since.
        let local = model.account?.local ?? LocalLink()
        guard let coach = model.coach, let text = await local.write([.plan], { await coach.recover(turnId: turnId) }),
              let i = messages.firstIndex(where: { $0.id == id }) else {
            error = "Not finished yet. Try again in a moment."
            return
        }
        messages[i].turn.text = text
        messages[i].interrupted = false
        save()
    }
}
