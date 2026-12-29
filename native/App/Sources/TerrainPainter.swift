// The pictures of the 3D view, one after another, for the iPhone's and the
// Mac's TerrainStage: they move the camera and say when to draw.

import MetalKit
import os
import StrengthPresentation

@MainActor
final class TerrainPainter {
    let view = MTKView(frame: .zero)
    private(set) var worn: SceneSet
    /// Something changed since the last picture.
    var stale = true
    /// The clouds' own time: it stands still when they do.
    var drift: CFTimeInterval = 0
    var names = NameFade()
    private var strokes = StrokeCount()

    private var tint: TintKind?
    private var gradesAreDark: Bool
    private var targets: SceneTargets?
    private var band: SceneSet.Shape?
    private var letters: (buffer: MTLBuffer, count: Int)?
    private var signs: [Float] = []
    #if DEBUG
    private let times = FrameTimes()
    #endif
    /// Pictures the graphics chip has not finished yet.
    private let room = DispatchSemaphore(value: 2)

    var model: TerrainModel { worn.base.scene.model }
    /// Whether anything in the picture moves by itself.
    var hasAir: Bool { worn.base.look.hasAir }

    init(_ set: SceneSet, tint: TintKind?, gradesAreDark: Bool) {
        worn = set
        self.tint = tint
        self.gradesAreDark = gradesAreDark
        view.device = (try? SceneShop.open())?.device
        view.colorPixelFormat = SceneShop.shown
        view.framebufferOnly = true
        // Drawn when something changed, not all the time.
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        // Its size is set by the stage: by itself it takes the screen's.
        view.autoResizeDrawable = false
        #if DEBUG
        if FrameTimes.isShown {
            #if os(macOS)
            view.wantsLayer = true
            view.layer?.addSublayer(times.label)
            #else
            view.layer.addSublayer(times.label)
            #endif
        }
        #endif
    }

    /// Whether this is anything new.
    func wear(_ new: SceneSet, tint nowTint: TintKind?, gradesAreDark nowDark: Bool) -> Bool {
        guard new !== worn || nowTint != tint || nowDark != gradesAreDark else { return false }
        if new !== worn {
            letters = nil
            names = NameFade()
        }
        worn = new
        tint = nowTint
        gradesAreDark = nowDark
        band = nil
        return true
    }

    /// Fewer of a painting's strokes, and less of what is only close up on a
    /// summer's day, while things move or the phone is warm.
    /// True while their number changes, which takes a few pictures.
    func count(_ seconds: Float, isMoving: Bool) -> Bool {
        guard worn.base.look.hasStrokes else { return false }
        let phone = ProcessInfo.processInfo
        let isSpent = phone.isLowPowerModeEnabled || phone.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        return strokes.step(seconds, to: StrokeCount.wanted(isMoving: isMoving, isSpent: isSpent))
    }

    func resized() {
        targets = nil
        stale = true
    }

    /// The graphics memory goes with the view.
    func empty() {
        targets = nil
        band = nil
        letters = nil
    }

    /// `type` is how much larger than usual the person reads. `drawn` is told once the picture is there.
    /// `atOnce`: with the view's new size, not a moment later, or the old picture would be seen pulled out of shape.
    func draw(_ camera: TerrainCamera, width: Float, height: Float, type: CGFloat, atOnce: Bool = false, drawn: @escaping @MainActor (SceneSet) -> Void) {
        let size = view.drawableSize
        guard width > 80, height > 80, size.width > 80, size.height > 80, let shop = try? SceneShop.open() else { return }
        guard room.wait(timeout: atOnce ? .now() + 0.05 : .now()) == .success else { return }
        do {
            if targets?.width != Int(size.width) || targets?.height != Int(size.height) { targets = try SceneTargets(shop, width: Int(size.width), height: Int(size.height)) }
            let now = try moment(camera, width, height, type, shop)
            if view.presentsWithTransaction != atOnce { view.presentsWithTransaction = atOnce }
            guard let drawable = view.currentDrawable, let commands = shop.queue.makeCommandBuffer() else {
                room.signal()
                return
            }
            try SceneRenderer.draw(now, worn, in: targets!, to: drawable.texture, commands, shop)
            stale = false
            let shown = worn, room = self.room
            #if DEBUG
            let times = self.times, name = "\(worn.base.look.name) \(worn.base.look.place.rawValue)"
            #endif
            commands.addCompletedHandler { @Sendable done in
                room.signal()
                #if DEBUG
                times.add(done.gpuEndTime - done.gpuStartTime, name)
                #endif
                let isGood = done.status == .completed
                DispatchQueue.main.async { if isGood { drawn(shown) } }
            }
            if atOnce {
                commands.commit()
                commands.waitUntilScheduled()
                drawable.present()
            } else {
                commands.present(drawable)
                commands.commit()
            }
        } catch {
            room.signal()
            #if DEBUG
            if MapHome.isFixture { assertionFailure("the 3D view was not drawn: \(error)") }
            #endif
        }
    }

    /// The run's line and the names on the ground, for what is worn now.
    private func prepare(_ shop: SceneShop) throws {
        let line = worn.dressing.line, look = worn.base.look
        if band == nil {
            let parts = tint.map { SceneLine.parts(model, $0) { SceneLook.colour($0.hex(dark: gradesAreDark)) } } ?? []
            band = try SceneSet.shape(shop, line.band(look.line, lift: look.lift, over: parts, on: model))
        }
        if letters == nil {
            let corners = PaintedName.letters(worn.dressing.names, words: worn.words)
            letters = (try shop.buffer(corners), corners.count / 6)
        }
    }

    /// One picture to keep, sharper than the screen, of what the screen shows.
    func still(_ camera: TerrainCamera, width: Float, height: Float, wide: Int, type: CGFloat) async throws -> CGImage {
        guard width > 80, height > 80 else { throw SceneFailure.stopped }
        let shop = try SceneShop.open(), high = Int((Float(wide) * height / width).rounded()), set = worn, look = set.base.look
        try prepare(shop)
        let shown = SceneSigns.standing(model, camera: camera, width: width, height: height, names: set.showsNames, landmarks: set.base.hasCity,
                                        line: set.dressing.line, scale: Float(min(1.55, type)), advance: SceneType.advance)
        var frame = SceneFrame(view: SceneView(camera), width: Float(wide), height: Float(high), pixelsPerPoint: Float(wide) / width)
        frame.seconds = Float(drift)
        frame.airSteps = 32
        frame.raySteps = 32
        set.dressing.sight(&frame, signs: shown)
        // The names that show, but none that was only on its way in or out.
        frame.names = names.shown.count == frame.names.count ? names.shown.map { $0 > 0.5 ? 1 : 0 } : frame.names.map(NameFade.film)
        frame.contours = set.showsContours
        frame.hills = set.showsHills
        frame.flakes = set.showsFlakes
        let now = SceneMoment(frame: frame, band: band!, letters: letters!.buffer, letterCount: letters!.count, signs: SceneSigns.corners(shown, words: set.words, look: look))
        let targets = try SceneTargets(shop, width: wide, height: high)
        let picture = try shop.texture(SceneShop.shown, wide, high, usage: [.renderTarget, .shaderRead], storage: .private)
        let row = (wide * 4 + 255) / 256 * 256
        guard let bytes = shop.device.makeBuffer(length: row * high, options: .storageModeShared), let commands = shop.queue.makeCommandBuffer() else { throw SceneFailure.noMemory }
        try SceneRenderer.draw(now, set, in: targets, to: picture, commands, shop)
        guard let blit = commands.makeBlitCommandEncoder() else { throw SceneFailure.noMemory }
        blit.copy(from: picture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: wide, height: high, depth: 1),
                  to: bytes, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * high)
        blit.endEncoding()
        let isGood = await withCheckedContinuation { (answer: CheckedContinuation<Bool, Never>) in
            commands.addCompletedHandler { @Sendable done in answer.resume(returning: done.status == .completed) }
            commands.commit()
        }
        guard isGood else { throw SceneFailure.stopped }
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(bytes: bytes.contents(), count: row * high) as CFData),
              let image = CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space, bitmapInfo: info,
                                  provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw SceneFailure.noMemory }
        return image
    }

    private func moment(_ camera: TerrainCamera, _ width: Float, _ height: Float, _ type: CGFloat, _ shop: SceneShop) throws -> SceneMoment {
        let look = worn.base.look
        try prepare(shop)
        var standing: [SceneSigns.Shown] = []
        if stale {
            // Up to where the names would cover the hills.
            let scale = min(1.55, type)
            let shown = SceneSigns.standing(model, camera: camera, width: width, height: height, names: worn.showsNames, landmarks: worn.base.hasCity, line: worn.dressing.line, scale: Float(scale), advance: SceneType.advance)
            signs = SceneSigns.corners(shown, words: worn.words, look: look)
            standing = shown
        }
        let size = view.drawableSize
        var frame = SceneFrame(view: SceneView(camera), width: Float(size.width), height: Float(size.height), pixelsPerPoint: Float(size.width) / width)
        frame.seconds = Float(drift)
        if stale {
            worn.dressing.sight(&frame, signs: standing)
            names.wanted = frame.names
        }
        frame.names = names.shown
        frame.strokes = strokes.now
        frame.contours = worn.showsContours
        frame.hills = worn.showsHills
        frame.flakes = worn.showsFlakes
        return SceneMoment(frame: frame, band: band!, letters: letters!.buffer, letterCount: letters!.count, signs: signs)
    }
}

#if DEBUG
/// How long the graphics chip works on each picture, by look and land. For
/// Instruments as signposts, in the log once in 60 pictures, and with the
/// launch argument -frame-times in the view's corner.
final class FrameTimes: @unchecked Sendable {
    static let isShown = ProcessInfo.processInfo.arguments.contains("-frame-times")
    private static let log = Logger(subsystem: "Strength", category: "3D view"), posts = OSSignposter(subsystem: "Strength", category: "3D view")

    let label: CATextLayer = {
        let l = CATextLayer()
        l.frame = CGRect(x: 8, y: 120, width: 260, height: 18)
        l.fontSize = 13
        l.contentsScale = 2
        l.foregroundColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        l.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 0.6)
        return l
    }()
    private let lock = NSLock()
    private var name = ""
    private var last: [Double] = []

    func add(_ seconds: Double, _ name: String) {
        lock.lock()
        if name != self.name { (self.name, last) = (name, []) }
        last.append(seconds * 1_000)
        let all = last
        if all.count == 60 { last = [] }
        lock.unlock()
        Self.posts.emitEvent("picture", "\(name, privacy: .public) \(seconds * 1_000, format: .fixed(precision: 2)) ms")
        guard all.count == 60 else { return }
        let text = String(format: "%@: %.1f ms, worst %.1f", name, all.reduce(0, +) / 60, all.max() ?? 0)
        Self.log.debug("\(text, privacy: .public)")
        guard Self.isShown else { return }
        DispatchQueue.main.async { [weak self] in self?.label.string = text }
    }
}
#endif
