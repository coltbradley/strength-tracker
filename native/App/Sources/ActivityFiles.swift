// A run or ski day from a file: picked on the Endurance page, or shared to the
// app from Files, Mail or a browser. The file is told apart by what is in it
// (IncomingFile), kept on this phone, and handed to endurance-sync
// (ActivityUploads), which alone writes activities.
//
// Lifting comes first. Changes to a workout go before any file, nothing is sent
// while a workout is running, and what was on its way when one starts is
// stopped and sent afterwards.

import StrengthPresentation
import StrengthReads
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class ActivityFiles {
    /// A file that was not taken, and why.
    struct TurnedAway: Identifiable {
        let id = UUID()
        var name: String
        var why: String
    }

    var showing = false
    /// An activity the Endurance page should open.
    var opening: String?
    private(set) var items: [ActivityUpload] = []
    private(set) var turnedAway: [TurnedAway] = []
    /// Files being looked at before they are kept.
    private(set) var reading = 0
    /// The file on its way, and how much of it has left the phone.
    private(set) var current: String?
    private(set) var share = 0.0
    /// Goes up when something was added, so the list is read again.
    private(set) var changes = 0

    /// The sheet is on screen.
    @ObservationIgnored var visible = false
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var queue: ActivityUploads?
    @ObservationIgnored private var isOpen = false
    /// Shared before anyone was signed in here.
    @ObservationIgnored private var early: [URL] = []
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var openNext: String?

    // MARK: The account

    func open(for model: AppModel) {
        self.model = model
        queue = try? Self.queue(for: model)
        isOpen = true
        let shared = early
        early = []
        Task {
            await refresh()
            announced = Set(items.filter { !$0.isWaiting }.map(\.id))
            take(shared, shared: true)
            send()
        }
    }

    /// The account closed. What waits stays in its folder until it signs in again.
    func close() {
        run?.cancel()
        timer?.cancel()
        run = nil
        timer = nil
        queue = nil
        isOpen = false
        again = false
        items = []
        turnedAway = []
        current = nil
        showing = false
        opening = nil
        openNext = nil
    }

    /// Signing out: what was shared before then is not the next person's.
    func forgetEarly() {
        early.forEach(Self.leaveInbox)
        early = []
    }

    private static func queue(for model: AppModel) throws -> ActivityUploads? {
        #if DEBUG
        if AppModel.isFixture {
            let demo = FixtureActivityUpload(offlineFirst: ProcessInfo.processInfo.arguments.contains("-upload-offline"))
            return try ActivityUploads(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent("uploads-\(UUID().uuidString)", isDirectory: true),
                owner: FixtureActivityUpload.owner,
                config: PostgRESTConfig(url: URL(fileURLWithPath: "/"), anonKey: ""),
                accessToken: { FixtureActivityUpload.token }, send: demo.send)
        }
        #endif
        guard let owner = model.account?.ownerId, let config = model.config, let auth = model.client?.auth else { return nil }
        return try ActivityUploads(
            directory: AppModel.dataDirectory.appendingPathComponent("activity-files", isDirectory: true), owner: owner,
            config: PostgRESTConfig(url: config.url, anonKey: config.anonKey),
            accessToken: { try await RunReads.token(for: owner, auth) },
            joinedGarmin: { [model] ids in
                let reads = await MainActor.run { RunReads.source(for: model) as? PostgRESTAnalysisReads }
                return await reads?.joinedGarmin(ids) ?? []
            },
            reporter: model.reporter)
    }

    // MARK: Files coming in

    /// iOS opened the app with a file.
    func opened(_ url: URL) {
        guard url.isFileURL else { return }
        if isOpen { take([url], shared: true) } else { early.append(url) }
    }

    func picked(_ urls: [URL]) { take(urls, shared: false) }

    func notPicked() { turnedAway.append(TurnedAway(name: "File", why: ActivityFileText.refusal(.notOpened))) }

    private func take(_ urls: [URL], shared: Bool) {
        guard !urls.isEmpty else { return }
        let queue = queue
        reading += 1
        Task {
            for url in urls {
                let brought = await Brought.read(url)
                if shared, case .plannedWorkout = brought.kind {
                    model?.openPlanFile(url)
                    continue
                }
                if shared { Self.leaveInbox(url) }
                var why: String?
                switch brought.kind {
                case .plannedWorkout: why = ActivityFileText.plannedWorkout
                case .refused(let refusal): why = ActivityFileText.refusal(refusal)
                case .activity(let format):
                    // Into the folder of whoever was signed in when it was chosen.
                    if let queue, let copy = brought.copy {
                        do { try await queue.add(copy, name: brought.name, format: format.rawValue) } catch { why = ActivityFileText.notKept }
                    } else {
                        why = ActivityFileText.notKept
                    }
                }
                if let copy = brought.copy { try? FileManager.default.removeItem(at: copy) }
                guard self.queue === queue else { continue }
                if let why { turnedAway.append(TurnedAway(name: brought.name, why: why)) }
                showing = true
                await refresh()
            }
            reading -= 1
            send()
        }
    }

    /// iOS copies a shared file into the app's Inbox and leaves it there.
    private static func leaveInbox(_ url: URL) {
        guard url.deletingLastPathComponent().lastPathComponent == "Inbox" else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Files going out

    /// Sends what is due, or stops while a workout is running. Safe to call at any time.
    func send(asked: Bool = false) {
        guard let model, let queue else { return }
        guard model.activeSession == nil else {
            again = false
            run?.cancel()
            return
        }
        guard run == nil else {
            again = true
            return
        }
        run = Task {
            if await queue.all().contains(where: \.isWaiting) {
                // Sets first, then files.
                await model.account?.flushNow()
                if !Task.isCancelled {
                    await uploadGrace.run("activity-files") {
                        _ = await queue.sendDue(evenIfEarly: asked) {
                            Task { @MainActor in await self.refresh() }
                        } progress: { _, share in
                            Task { @MainActor in self.share = share }
                        }
                    }
                }
            }
            guard self.queue === queue else { return }
            await refresh()
            guard self.queue === queue else { return }
            run = nil
            finished()
            if again {
                again = false
                send()
            } else {
                await waitForNext(queue)
            }
        }
    }

    func tryAgain() { send(asked: true) }

    func remove(_ id: String) {
        guard let queue else { return }
        Task {
            await queue.remove(id)
            await refresh()
        }
    }

    private func waitForNext(_ queue: ActivityUploads) async {
        guard let at = await queue.nextTry(), at > Date(), self.queue === queue else { return }
        timer?.cancel()
        timer = Task {
            do { try await Task.sleep(for: .seconds(at.timeIntervalSinceNow + 1)) } catch { return }
            send()
        }
    }

    private func refresh() async {
        guard let queue else { return }
        let now = await queue.all(), sending = await queue.sending
        guard self.queue === queue else { return }
        items = now
        if current != sending { share = 0 }
        current = sending
    }

    private func finished() {
        let fresh = items.filter { !$0.isWaiting && announced.insert($0.id).inserted }
        guard fresh.contains(where: { !ActivityFileRow($0).isProblem }) else { return }
        changes += 1
        // One file, plainly added: straight to it. Anything else is worth reading first.
        if visible, items.count == 1, turnedAway.isEmpty, reading == 0, case .done(let all) = fresh[0].state,
           all.count == 1, all[0].kind == .added, let id = all[0].activityId {
            open(id)
        }
    }

    // MARK: The sheet

    /// Closes the sheet, and opens the activity once it is gone.
    func open(_ id: String) {
        openNext = id
        showing = false
    }

    func sheetClosed() {
        visible = false
        turnedAway = []
        if let openNext { opening = openNext }
        openNext = nil
        guard let queue else { return }
        Task {
            await queue.clearFinished()
            await refresh()
        }
    }
}

/// One file, copied to where the app may keep it, and what it turned out to be.
private struct Brought: Sendable {
    var name: String
    var copy: URL?
    var kind: IncomingFile

    /// Off the main actor: a file in iCloud may have to be fetched first.
    static func read(_ url: URL) async -> Brought {
        await Task.detached(priority: .userInitiated) { now(url) }.value
    }

    private static func now(_ url: URL) -> Brought {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var got = Brought(name: url.lastPathComponent, copy: nil, kind: .refused(.notOpened))
        var refused: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &refused) { at in
            guard let values = try? at.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { return }
            if let size = values.fileSize, size > IncomingFile.maxBytes {
                got.kind = .refused(.tooBig)
                return
            }
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
            guard (try? FileManager.default.copyItem(at: at, to: copy)) != nil else { return }
            got.copy = copy
            got.kind = IncomingFile(file: copy)
        }
        return got
    }
}

// MARK: - Screens

/// The way in, above the activity list.
struct AddActivityRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let files = model.activityFiles
        Button { files.showing = true } label: {
            HStack(spacing: Tokens.s4) {
                VStack(alignment: .leading, spacing: Tokens.s1) {
                    Label(ActivityFileText.title, systemImage: "plus").font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
                    if let summary = ActivityFileText.summary(files.items, sending: files.current != nil) {
                        Text(summary).font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                            .accessibilityIdentifier("activity-files-summary")
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.gutter)
        .padding(.top, Tokens.s4)
        .accessibilityIdentifier("add-activity")
    }
}

/// Shows the sheet over whichever tab is open. It waits while a workout is on
/// screen, and behind a coach's plan that came at the same time.
struct ActivityFilesHandoff: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Go to where the activity will open.
    let goToEndurance: () -> Void

    func body(content: Content) -> some View {
        let files = model.activityFiles
        let show = files.showing && model.presentedSession == nil && model.openedPlanFiles.isEmpty
        content
            .sheet(isPresented: Binding(get: { show }, set: { if !$0 { files.showing = false } }), onDismiss: { files.sheetClosed() }) {
                AddActivityView(files: files)
            }
            .onChange(of: files.opening) { _, id in if id != nil { goToEndurance() } }
    }
}

struct AddActivityView: View {
    let files: ActivityFiles

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    Text(ActivityFileText.title).font(Typeface.sans(26, .heavy, relativeTo: .title2)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(ActivityFileText.help).font(Typeface.sans(16)).foregroundStyle(Theme.textDim)
                    if model.activeSession != nil, files.items.contains(where: \.isWaiting) {
                        Text(ActivityFileText.waitsForWorkout).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                    }
                    ForEach(files.turnedAway) { away in
                        card(away.name, [away.why], problem: true) { EmptyView() }
                    }
                    ForEach(files.items) { item in row(item) }
                    if files.reading > 0 {
                        HStack(spacing: Tokens.s4) {
                            ProgressView()
                            Text("Reading the file").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                        }
                    }
                    Button("Choose files", action: choose).buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("choose-activity-files")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, Tokens.s9)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("add-activity-close")
                }
            }
        }
        // Any file can be picked: one that is not a run is told why.
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): files.picked(urls)
            case .failure: files.notPicked()
            }
        }
        .onAppear { files.visible = true }
    }

    private func choose() {
        #if DEBUG
        // The UI tests cannot drive the system's file picker: they name the files.
        if AppModel.isFixture, let paths = ProcessInfo.processInfo.environment["DEMO_FILES"] {
            files.picked(paths.split(separator: ":").map { URL(fileURLWithPath: String($0)) })
            return
        }
        #endif
        choosing = true
    }

    private func row(_ item: ActivityUpload) -> some View {
        let said = ActivityFileRow(item), sending = files.current == item.id
        return card(said.name, sending ? [files.share < 1 ? "Sending" : "Sent. The server is reading it."] : said.lines, problem: said.isProblem) {
            if sending {
                ProgressView(value: files.share).tint(Theme.accent).accessibilityLabel("Sending \(said.name)")
            } else if let id = said.opens {
                Button("Open it") { files.open(id) }.buttonStyle(LinkButtonStyle()).accessibilityIdentifier("open-activity")
            } else if item.isWaiting {
                HStack(spacing: Tokens.s8) {
                    if said.canTryAgain, model.activeSession == nil {
                        Button("Try again") { files.tryAgain() }.buttonStyle(LinkButtonStyle())
                            .accessibilityIdentifier("activity-try-again")
                    }
                    Button("Do not send") { files.remove(item.id) }.buttonStyle(LinkButtonStyle(color: Theme.textDim))
                        .accessibilityLabel("Do not send \(said.name)")
                }
            }
        }
    }

    private func card<Actions: View>(_ name: String, _ lines: [String], problem: Bool, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Text(verbatim: name).font(Typeface.sans(16, .bold)).foregroundStyle(Theme.text)
            ForEach(lines, id: \.self) { line in
                Text(line).font(Typeface.sans(15)).foregroundStyle(problem ? Theme.danger : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}
