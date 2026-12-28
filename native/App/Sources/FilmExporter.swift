// Makes a film of a run. The app owns it, not a screen: it goes on when the
// map is closed, stops drawing the moment the app is left (no iPhone lets an
// app draw in the background) and goes on when it is back. What comes next and
// what may be kept is decided in FilmJob; here it is drawn and written.

import AVFoundation
import CoreVideo
import ErrorReports
import Metal
import StrengthPresentation
import StrengthReads
import SwiftUI
import UserNotifications

@MainActor @Observable
final class FilmExporter {
    static let shared = FilmExporter()

    enum Stage: Equatable {
        case none
        case making(Double)
        case waiting(FilmJob.Wait)
        case joining
        case ready(URL)
        case failed
    }

    private(set) var stage = Stage.none
    /// Why it could not be made, for a report: never what was in it.
    private(set) var fault: String?
    /// The run a film is of, to tell it from the one on the screen.
    private(set) var activity: String?
    /// "Film ready" was seen over the pages; the film is still on its run's page.
    private(set) var isPutAway = false
    /// Whether a finger is moving the 3D view: the film steps aside.
    @ObservationIgnored var screenIsMoving = false { didSet { pace.isSlow = screenIsMoving } }
    /// Whether the graphics chip works on a film now.
    var isDrawing: Bool { if case .making = stage { return true } else { return false } }

    /// Whether it is finished: one on its way is not thrown away for room.
    var isReady: Bool { if case .ready = stage { return true } else { return false } }
    /// The finished film of one run or ski day.
    func film(of activity: String) -> URL? {
        if case .ready(let url) = stage, self.activity == activity { return url }
        return nil
    }
    /// The map a film is being made on.
    var map: URL? { studio?.map }

    @ObservationIgnored private var job: FilmJob?
    @ObservationIgnored private var studio: FilmStudio?
    @ObservationIgnored private var around = FilmJob.Surroundings()
    @ObservationIgnored private var working: Task<Void, Never>?
    @ObservationIgnored private var stop: FilmStop?
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    /// Changes when a film is thrown away: work still under way is then nobody's.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var isResuming = false
    @ObservationIgnored private let pace = FilmPace()
    @ObservationIgnored private weak var model: AppModel?

    nonisolated static var folder: URL { AppModel.dataDirectory.appendingPathComponent("film", isDirectory: true) }
    private nonisolated static var note: URL { folder.appendingPathComponent("film.json") }
    private nonisolated static var film: URL { folder.appendingPathComponent("Run.mp4") }
    fileprivate nonisolated static func piece(_ i: Int) -> URL { folder.appendingPathComponent("piece-\(i).mp4") }
    private static let reminder = "film-paused"

    /// Whether the map in this folder has the heights a film is drawn on.
    static func canFilm(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("terrain.pmtiles").path) }

    /// How long the film of a route is. Shorter in a UI test.
    static func seconds(_ route: RouteDrawing) -> Double {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-short-film") { return 3 }
        #endif
        return route.filmLength
    }

    private init() {
        around.isAway = UIApplication.shared.applicationState != .active
        around.isHot = Self.isHot
        let centre = NotificationCenter.default
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            _ = centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.left() }
            }
        }
        _ = centre.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tellPaused() }
        }
        _ = centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        }
        _ = centre.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.change { $0.isHot = Self.isHot } }
        }
    }

    private static var isHot: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    // MARK: asked for

    func start(_ route: RouteDrawing, folder map: URL, base: SceneBase?, look: MapLook, isDark: Bool, hidesEnds: Bool) {
        guard stage == .none || stage == .failed, let card = route.card, let owner = model?.account?.ownerId else { return }
        clear()
        let spec = Self.spec(route, card, map, owner, look, isDark, hidesEnds)
        do {
            try Self.makeFolder()
        } catch {
            stage = .failed
            return
        }
        begin(FilmJob(spec, now: Date()), FilmStudio(route: route, card: card, map: map, base: base, spec: spec))
    }

    private static func spec(_ route: RouteDrawing, _ card: RunCard, _ map: URL, _ owner: String, _ look: MapLook, _ isDark: Bool, _ hidesEnds: Bool) -> FilmSpec {
        FilmSpec(activity: card.activity, owner: owner, hidesEnds: hidesEnds, look: look, isDark: isDark,
                 frames: Int((seconds(route) * Double(FilmPlan.fps)).rounded()), content: RunScene.content(route, map: map.lastPathComponent))
    }

    private func begin(_ job: FilmJob, _ studio: FilmStudio) {
        self.job = job
        self.studio = studio
        activity = job.manifest.spec.activity
        stage = .making(job.progress())
        save()
        go()
    }

    func putAway() {
        guard isReady else { return }
        isPutAway = true
        job?.putAway()
        save()
    }

    /// Cancelled, shared, signed out: nothing of it stays.
    func clear() {
        turn += 1
        stop?.abandon()
        stop = nil
        working = nil
        job = nil
        studio = nil
        activity = nil
        isPutAway = false
        fault = nil
        stage = .none
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.reminder])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.reminder])
        endBackground()
        try? FileManager.default.removeItem(at: Self.folder)
    }

    // MARK: after the app was closed

    /// The signed-in account is known: go on with what it left, or throw away
    /// what is another's or old.
    func attach(_ model: AppModel) {
        self.model = model
        around.isLifting = model.activeSession != nil
        if let job, job.manifest.spec.owner != model.account?.ownerId { clear() }
        guard job == nil, !isResuming, let owner = model.account?.ownerId else { return }
        guard let data = try? Data(contentsOf: Self.note), let left = try? JSONDecoder().decode(FilmManifest.self, from: data) else {
            try? FileManager.default.removeItem(at: Self.folder)
            return
        }
        let files = Set((0..<100).filter { FileManager.default.fileExists(atPath: Self.piece($0).path) })
        guard let job = FilmJob(left, files: files, hasFilm: FileManager.default.fileExists(atPath: Self.film.path), owner: owner, now: Date()) else {
            clear()
            return
        }
        if job.end == .ready {
            self.job = job
            activity = left.spec.activity
            isPutAway = left.isPutAway == true
            stage = .ready(Self.film)
            return
        }
        isResuming = true
        let mine = turn
        Task {
            defer { isResuming = false }
            // Nothing of the run is kept with the film, so it is read again
            // from what this phone holds.
            guard let reads = RunReads.source(for: model) else { return }
            guard let zone = AccountDay.zone(await reads.accountTimeZone()) else { return }
            guard let detail = await reads.activity(id: left.spec.activity)?.value else { return }
            guard turn == mine, self.job == nil, model.account?.ownerId == owner else { return }
            guard let route = left.spec.inItsUnit({ ActivityDetailModel.build(detail, timeZone: zone) })?.route, let card = route.card, let look = MapLook(rawValue: left.spec.look),
                  let map = Self.map(route) else {
                clear()
                return
            }
            // Another line, title or map since: those pieces show something else.
            guard left.spec.inItsUnit({ Self.spec(route, card, map, owner, look, left.spec.isDark, left.spec.hidesEnds) }).hash == left.hash else {
                clear()
                return
            }
            begin(job, FilmStudio(route: route, card: card, map: map, base: nil, spec: left.spec))
        }
    }

    private static func map(_ route: RouteDrawing) -> URL? {
        let packs = MapPacks.shared
        return packs.region(for: route).flatMap { packs.folder($0) }
    }

    // MARK: what goes on around it

    func lifting(_ now: Bool) { change { $0.isLifting = now } }

    private func change(_ act: (inout FilmJob.Surroundings) -> Void) {
        let before = around
        act(&around)
        guard around != before else { return }
        if around.wait != nil { stop?.raise() }
        go()
    }

    private func left() {
        // Time to close the piece that is being written, not to draw.
        if working != nil, background == .invalid {
            background = UIApplication.shared.beginBackgroundTask(withName: "film") { [weak self] in
                MainActor.assumeIsolated { self?.endBackground() }
            }
        }
        change { $0.isAway = true }
    }

    private func cameBack() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.reminder])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.reminder])
        endBackground()
        if let started = job?.manifest, !started.isGood(owner: model?.account?.ownerId, now: Date()) { clear() }
        change { $0.isAway = false }
        if job == nil, let model { attach(model) }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// Once a film, quietly, and only where notifications are already allowed.
    private func tellPaused() {
        guard job != nil else { return }
        let mine = turn
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard turn == mine, job?.shouldTell(around, mayNotify: settings.authorizationStatus == .authorized) == true else { return }
            save()
            let words = UNMutableNotificationContent()
            words.body = FilmText.paused
            words.interruptionLevel = .passive
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.reminder, content: words, trigger: nil))
        }
    }

    // MARK: the work

    private func go() {
        guard working == nil, job != nil else { return }
        let mine = turn
        working = Task { [weak self] in
            await self?.work(mine)
            guard let self, self.turn == mine else { return }
            self.working = nil
            self.endBackground()
            // Something may have changed while the last piece was being closed.
            if let job = self.job {
                switch job.next(self.around) {
                case .make, .join: self.go()
                case .wait, .nothing: break
                }
            }
        }
    }

    private func work(_ mine: Int) async {
        while turn == mine, let job, let studio {
            switch job.next(around) {
            case .nothing:
                if job.end == .failed { fail() }
                return
            case .wait(let why):
                stage = .waiting(why)
                return
            case .make(let i):
                stage = .making(self.job?.shown() ?? 0)
                let stop = FilmStop()
                self.stop = stop
                do {
                    let made = try await studio.make(i, job.frames(i), stop, pace) { [weak self] drawn in
                        Task { @MainActor in
                            guard let self, self.turn == mine, self.stop === stop, self.isDrawing, let share = self.job?.shown(drawn) else { return }
                            self.stage = .making(share)
                        }
                    }
                    guard turn == mine else { return }
                    if made { self.job?.made(i) } else { self.job?.dropped(i) }
                } catch {
                    guard turn == mine else { return }
                    // Drawing that was cut off by leaving is no fault.
                    if around.isAway {
                        self.job?.dropped(i)
                    } else {
                        note("film_piece", error)
                        self.job?.failed()
                    }
                }
                self.stop = nil
                save()
            case .join:
                stage = .joining
                do {
                    try await FilmStudio.join((0..<job.pieces).map { (Self.piece($0), job.frames($0).count) }, to: Self.film)
                    guard turn == mine else { return }
                    self.job?.joined()
                    save()
                    self.studio = nil
                    for i in 0..<job.pieces { try? FileManager.default.removeItem(at: Self.piece(i)) }
                    stage = .ready(Self.film)
                    return
                } catch {
                    guard turn == mine else { return }
                    if around.isAway {
                        self.job?.joinCutOff()
                        stage = .waiting(.away)
                        return
                    }
                    note("film_join", error)
                    var lost: Set<Int> = []
                    for i in 0..<job.pieces where await !FilmStudio.isWhole(Self.piece(i), job.frames(i).count) { lost.insert(i) }
                    guard turn == mine else { return }
                    self.job?.unjoined(unreadable: lost)
                    save()
                }
            }
        }
    }

    private func fail() {
        let why = fault
        clear()
        fault = why
        stage = .failed
    }

    private func note(_ step: String, _ error: any Error) {
        let known = error as? FilmFault
        let step = known?.step ?? step, error = (known?.error ?? error) as NSError
        // The domain's capitals tell Metal, AVFoundation and our own apart.
        let code = "\(error.domain.filter(\.isUppercase).lowercased().prefix(8))\(abs(error.code))"
        fault = "\(step) \(code)"
        model?.reporter.report(ErrorEvents.failedRead(read: step, status: nil, code: code))
    }

    // MARK: on the disk

    private static func makeFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var url = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    private func save() {
        guard let job, let data = try? JSONEncoder().encode(job.manifest) else { return }
        try? data.write(to: Self.note, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// What went wrong, and at which step.
struct FilmFault: Error {
    let step: String
    let error: any Error
}

/// Raised once, read between two pictures.
final class FilmStop: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false

    private var void = false

    func raise() { lock.withLock { up = true } }
    var isRaised: Bool { lock.withLock { up } }

    /// Not only for now: nobody wants the piece any more.
    func abandon() {
        lock.withLock {
            up = true
            void = true
        }
    }
    var isAbandoned: Bool { lock.withLock { void } }
}

/// The film steps aside while a finger moves the 3D view.
final class FilmPace: @unchecked Sendable {
    private let lock = NSLock()
    private var slow = false

    var isSlow: Bool {
        get { lock.withLock { slow } }
        set { lock.withLock { slow = newValue } }
    }
}

/// Draws a film's pieces, one at a time, on a queue of its own.
final class FilmStudio: @unchecked Sendable {
    private let route: RouteDrawing
    private let card: RunCard
    let map: URL
    private let spec: FilmSpec
    private let queue = DispatchQueue(label: "film", qos: .utility)
    // Only ever touched on the queue.
    private var base: SceneBase?
    private var stage: Stage?

    /// All that stays the same from picture to picture.
    private struct Stage {
        let shop: SceneShop
        let set: SceneSet
        let plan: FilmPlan
        let band: SceneSet.Shape
        let letters: MTLBuffer
        let letterCount: Int
        let targets: SceneTargets
        let cache: CVMetalTextureCache
    }

    init(route: RouteDrawing, card: RunCard, map: URL, base: SceneBase?, spec: FilmSpec) {
        self.route = route
        self.card = card
        self.map = map
        self.base = base
        self.spec = spec
    }

    /// False when it was stopped: the piece is then not there.
    func make(_ piece: Int, _ frames: Range<Int>, _ stop: FilmStop, _ pace: FilmPace, drawn: @escaping @Sendable (Int) -> Void) async throws -> Bool {
        try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Bool, any Error>) in
            queue.async {
                answer.resume(with: Result { try autoreleasepool { try self.write(piece, frames, stop, pace, drawn) } })
            }
        }
    }

    private func prepared() throws -> Stage {
        if let stage { return stage }
        let shop = try SceneShop.open(), kept = base, base: SceneBase
        let scene = try kept?.scene ?? RunScene(route, folder: map) { tile in try autoreleasepool { try TerrainImage.pixels(tile) } }
        let look = SceneLook.of(MapLook(rawValue: spec.look) ?? .standard, dark: spec.isDark, scene.setting(spec.chosen))
        if let kept, kept.look == look, kept.hasCity == scene.hasCity {
            base = kept
        } else {
            base = try SceneBase(shop, scene, look, sharing: kept)
        }
        guard let line = SceneLine(base.scene.model, hideEnds: spec.hidesEnds) else { throw RunScene.Failure.noGround }
        let dressing = SceneDressing(base.scene, look: look, line: line, off: [], plants: SceneDressing.filmPlants, hidesFollowed: false, advance: SceneType.advance)
        let plan = FilmPlan(model: base.scene.model, line: line, card: card, sources: scene.sources, sight: SceneSight(base.scene.model, dressing), seconds: Float(spec.frames) / Float(FilmPlan.fps))
        let set = try SceneSet(shop, base, dressing, items: plan.items)
        let letters = PaintedName.letters(dressing.names, words: set.words)
        var cache: CVMetalTextureCache?
        let usage: MTLTextureUsage = [.renderTarget, .shaderRead]
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, shop.device, [kCVMetalTextureUsage: usage.rawValue] as CFDictionary, &cache)
        guard let cache else { throw SceneFailure.noMemory }
        let made = Stage(shop: shop, set: set, plan: plan, band: try SceneSet.shape(shop, line.band(look.line, lift: look.lift, on: base.scene.model)), letters: try shop.buffer(letters),
                         letterCount: letters.count / 6, targets: try SceneTargets(shop, width: Self.width, height: Self.height), cache: cache)
        stage = made
        self.base = nil
        return made
    }

    private static let width = Int(FilmPlan.width * FilmPlan.scale), height = Int(FilmPlan.height * FilmPlan.scale)

    private struct Drawn {
        let commands: MTLCommandBuffer
        let pixels: CVPixelBuffer
        /// Kept until the picture is done.
        let texture: CVMetalTexture
        let frame: Int
    }

    private func write(_ piece: Int, _ frames: Range<Int>, _ stop: FilmStop, _ pace: FilmPace, _ drawn: @Sendable (Int) -> Void) throws -> Bool {
        if stop.isRaised { return false }
        let s = try spec.inItsUnit { try prepared() }, part = FilmExporter.folder.appendingPathComponent("part-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: part, fileType: .mp4)
        // No picture waits for a later one, so pieces can be put end to end.
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Self.width,
            AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 14_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: FilmPlan.fps,
                AVVideoMaxKeyFrameIntervalKey: FilmPlan.fps,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width,
            kCVPixelBufferHeightKey as String: Self.height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? SceneFailure.noMemory }
        writer.startSession(atSourceTime: .zero)
        let rate = CMTimeScale(FilmPlan.fps)

        var going: [Drawn] = []
        /// The oldest picture goes to the encoder once it is drawn.
        func hand() throws {
            let d = going.removeFirst()
            d.commands.waitUntilCompleted()
            guard d.commands.status == .completed else { throw d.commands.error ?? SceneFailure.stopped }
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? SceneFailure.stopped }
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard adaptor.append(d.pixels, withPresentationTime: CMTime(value: CMTimeValue(d.frame - frames.lowerBound), timescale: rate)) else {
                throw writer.error ?? SceneFailure.stopped
            }
        }
        func giveUp() {
            going.forEach { $0.commands.waitUntilCompleted() }
            going = []
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: part)
        }
        do {
            for k in frames {
                if stop.isRaised {
                    giveUp()
                    return false
                }
                if pace.isSlow { Thread.sleep(forTimeInterval: 0.06) }
                try autoreleasepool {
                    guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? SceneFailure.noMemory }
                    var pixels: CVPixelBuffer?, texture: CVMetalTexture?
                    CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixels)
                    guard let pixels else { throw SceneFailure.noMemory }
                    // Named, so a player shows the colours that were drawn.
                    CVBufferSetAttachment(pixels, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                    CVBufferSetAttachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                    CVBufferSetAttachment(pixels, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                    CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, s.cache, pixels, nil, SceneShop.shown, Self.width, Self.height, 0, &texture)
                    guard let texture, let picture = CVMetalTextureGetTexture(texture), let commands = s.shop.queue.makeCommandBuffer() else { throw SceneFailure.noMemory }
                    let f = s.plan.frames[k], look = s.set.base.look
                    var scene = f.scene(steps: 32)
                    s.set.dressing.sight(&scene, signs: f.signs, over: f)
                    scene.names = scene.names.map(NameFade.film)
                    let now = SceneMoment(frame: scene, band: s.band, letters: s.letters, letterCount: s.letterCount,
                                          signs: SceneSigns.corners(f.signs, words: s.set.words, look: look),
                                          cards: s.plan.cards(k, words: s.set.words, look: look), hasSpark: f.head != nil)
                    try SceneRenderer.draw(now, s.set, in: s.targets, to: picture, commands, s.shop)
                    // Asked again: the app may have been left while this one was made ready.
                    guard !stop.isRaised else { return }
                    commands.commit()
                    going.append(Drawn(commands: commands, pixels: pixels, texture: texture, frame: k))
                    if going.count == 3 { try hand() }
                }
                drawn(k - frames.lowerBound + 1)
            }
            if stop.isRaised {
                giveUp()
                return false
            }
            while !going.isEmpty { try hand() }
        } catch {
            giveUp()
            throw error
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames.count), timescale: rate))
        let closed = DispatchSemaphore(value: 0)
        writer.finishWriting { closed.signal() }
        closed.wait()
        guard writer.status == .completed else { throw writer.error ?? SceneFailure.stopped }
        guard !stop.isAbandoned else {
            try? FileManager.default.removeItem(at: part)
            return false
        }
        let place = FilmExporter.piece(piece)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: part, to: place)
        return true
    }

    /// Puts the pieces end to end without drawing or encoding anything again.
    static func join(_ pieces: [(file: URL, frames: Int)], to film: URL) async throws {
        do {
            try await stitch(pieces, to: film)
        } catch let why {
            try Task.checkCancellation()
            do {
                try await compose(pieces, to: film)
            } catch {
                // The first reason is the one worth knowing.
                throw why
            }
        }
    }

    /// The piece under a name never used before. A piece made again keeps its
    /// name, and AVFoundation can go on answering for the file that had it first.
    private static func opened<T>(_ piece: URL, _ act: (AVURLAsset) async throws -> T) async throws -> T {
        let fresh = FilmExporter.folder.appendingPathComponent("read-\(UUID().uuidString).mp4")
        try FileManager.default.linkItem(at: piece, to: fresh)
        defer { try? FileManager.default.removeItem(at: fresh) }
        return try await act(AVURLAsset(url: fresh))
    }

    /// Copies the encoded pictures from piece to film. The system's own export
    /// works in another process, and has refused the same good pieces for as
    /// long as the app stayed open.
    private static func stitch(_ pieces: [(file: URL, frames: Int)], to film: URL) async throws {
        let rate = CMTimeScale(FilmPlan.fps)
        try? FileManager.default.removeItem(at: film)
        let writer = try AVAssetWriter(outputURL: film, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        var input: AVAssetWriterInput?, before = 0, step = "open"
        do {
            for piece in pieces {
                step = "open"
                try await opened(piece.file) { asset in
                    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw JoinFailure.noTrack }
                    step = "read"
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                    output.alwaysCopiesSampleData = false
                    guard reader.canAdd(output) else { throw JoinFailure.unreadable }
                    reader.add(output)
                    guard reader.startReading() else { throw reader.error ?? JoinFailure.unreadable }
                    let start = CMTime(value: CMTimeValue(before), timescale: rate)
                    var copied = 0
                    while let sample = output.copyNextSampleBuffer() {
                        // An empty one only marks a place.
                        guard sample.numSamples > 0 else { continue }
                        step = "write"
                        let into: AVAssetWriterInput
                        if let input {
                            into = input
                        } else {
                            into = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: sample.formatDescription)
                            into.expectsMediaDataInRealTime = false
                            guard writer.canAdd(into) else { throw JoinFailure.unwritable }
                            writer.add(into)
                            guard writer.startWriting() else { throw writer.error ?? JoinFailure.unwritable }
                            writer.startSession(atSourceTime: .zero)
                            input = into
                        }
                        let times = try sample.sampleTimingInfos().map { own in
                            CMSampleTimingInfo(duration: own.duration, presentationTimeStamp: CMTimeAdd(own.presentationTimeStamp, start),
                                               decodeTimeStamp: own.decodeTimeStamp.isValid ? CMTimeAdd(own.decodeTimeStamp, start) : .invalid)
                        }
                        let moved = try CMSampleBuffer(copying: sample, withNewTiming: times)
                        while !into.isReadyForMoreMediaData {
                            guard writer.status == .writing else { throw writer.error ?? JoinFailure.unwritable }
                            try await Task.sleep(for: .milliseconds(2))
                        }
                        guard into.append(moved) else { throw writer.error ?? JoinFailure.unwritable }
                        copied += sample.numSamples
                        step = "read"
                    }
                    guard reader.status == .completed else { throw reader.error ?? JoinFailure.unreadable }
                    guard copied == piece.frames else { throw JoinFailure.short }
                }
                before += piece.frames
            }
            step = "close"
            guard let input else { throw JoinFailure.noTrack }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: CMTimeValue(before), timescale: rate))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? JoinFailure.unwritable }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: film)
            throw FilmFault(step: "film_join_\(step)", error: error)
        }
    }

    private enum JoinFailure: Int, Error {
        case noTrack = 1, unreadable, unwritable, short
    }

    /// The system's export, where copying did not work.
    private static func compose(_ pieces: [(file: URL, frames: Int)], to film: URL) async throws {
        var fresh: [URL] = []
        defer { for file in fresh { try? FileManager.default.removeItem(at: file) } }
        let whole = AVMutableComposition(), rate = CMTimeScale(FilmPlan.fps)
        guard let track = whole.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw SceneFailure.noMemory }
        var at = CMTime.zero
        for piece in pieces {
            let file = FilmExporter.folder.appendingPathComponent("read-\(UUID().uuidString).mp4")
            try FileManager.default.linkItem(at: piece.file, to: file)
            fresh.append(file)
            guard let own = try await AVURLAsset(url: file).loadTracks(withMediaType: .video).first else { throw SceneFailure.stopped }
            let length = CMTime(value: CMTimeValue(piece.frames), timescale: rate)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: own, at: at)
            at = CMTimeAdd(at, length)
        }
        do {
            try await export(whole, AVAssetExportPresetPassthrough, to: film)
        } catch {
            // Some phones will not copy the pieces as they are. Encoded once more, they join.
            try Task.checkCancellation()
            try await export(whole, AVAssetExportPresetHighestQuality, to: film)
        }
    }

    private static func export(_ whole: AVAsset, _ preset: String, to film: URL) async throws {
        guard let session = AVAssetExportSession(asset: whole, presetName: preset) else { throw SceneFailure.noMemory }
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: film)
        try await session.export(to: film, as: .mp4)
    }

    /// A piece that can be read, as long as it should be.
    static func isWhole(_ piece: URL, _ frames: Int) async -> Bool {
        let seconds = try? await opened(piece) { asset in
            try await asset.loadTracks(withMediaType: .video).first?.load(.timeRange).duration.seconds
        }
        return (seconds ?? 0) >= Double(frames - 1) / Double(FilmPlan.fps)
    }
}
