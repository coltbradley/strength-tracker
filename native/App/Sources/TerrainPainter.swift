// The pictures of the 3D view, one after another, for the iPhone's and the
// Mac's TerrainStage: they move the camera and say when to draw.

import MetalKit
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

    private var tint: TintKind?
    private var gradesAreDark: Bool
    private var targets: SceneTargets?
    private var band: SceneSet.Shape?
    private var letters: (buffer: MTLBuffer, count: Int)?
    private var signs: [Float] = []
    /// Pictures the graphics chip has not finished yet.
    private let room = DispatchSemaphore(value: 2)

    var model: TerrainModel { worn.base.scene.model }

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
            commands.addCompletedHandler { @Sendable done in
                room.signal()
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

    private func moment(_ camera: TerrainCamera, _ width: Float, _ height: Float, _ type: CGFloat, _ shop: SceneShop) throws -> SceneMoment {
        let line = worn.dressing.line, look = worn.base.look
        if band == nil {
            let parts = tint.map { SceneLine.parts(model, $0) { SceneLook.colour($0.hex(dark: gradesAreDark)) } } ?? []
            band = try SceneSet.shape(shop, line.band(look.line, over: SceneLine.lifts(model, look) + parts, on: model))
        }
        if letters == nil {
            let corners = PaintedName.letters(worn.dressing.names, words: worn.words)
            letters = (try shop.buffer(corners), corners.count / 6)
        }
        var standing: [SceneSigns.Shown] = []
        if stale {
            // Up to where the names would cover the hills.
            let scale = min(1.55, type)
            let shown = SceneSigns.standing(model, camera: camera, width: width, height: height, names: worn.showsNames, landmarks: worn.base.hasCity, scale: Float(scale), advance: SceneType.advance)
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
        frame.contours = worn.showsContours
        frame.hills = worn.showsHills
        frame.flakes = worn.showsFlakes
        return SceneMoment(frame: frame, band: band!, letters: letters!.buffer, letterCount: letters!.count, signs: signs)
    }
}
