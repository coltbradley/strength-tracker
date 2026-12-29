// The Mac's 3D view under the pointer. What it draws with is TerrainPainter's,
// shared with the iPhone: drag to turn and tilt, scroll or pinch to come
// closer to what is under the pointer, drag with Shift or the right button to move across the ground.

import AppKit
import MetalKit
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct TerrainView: NSViewRepresentable {
    let set: SceneSet
    let tint: TintKind?
    let gradesAreDark: Bool
    let returns: Int
    let nearer: Int
    /// Off on a page, which scrolls.
    let moves: Bool
    let here: RouteDrawing.Place?
    let rival: RouteDrawing.Place?
    @Environment(\.paneIsShown) private var isShown

    func makeNSView(context: Context) -> TerrainStage {
        TerrainStage(set, tint: tint, gradesAreDark: gradesAreDark, returns: returns, nearer: nearer, moves: moves)
    }

    func updateNSView(_ view: TerrainStage, context: Context) {
        view.isShown = isShown
        view.wear(set, tint: tint, gradesAreDark: gradesAreDark)
        view.whole(returns)
        view.come(nearer)
        view.mark(here, rival: rival)
    }

    static func dismantleNSView(_ view: TerrainStage, coordinator: ()) { view.close() }
}

/// The model, its light and the camera the pointer moves.
final class TerrainStage: NSView, MTKViewDelegate {
    private struct Move {
        let from: TerrainCamera
        let to: TerrainCamera
        let start: CFTimeInterval
        let length: CFTimeInterval
    }

    private let painter: TerrainPainter
    private let dot = PlayheadDot(), rivalDot = PlayheadDot(isRival: true)
    private let moves: Bool
    private var marked: RouteDrawing.Place?
    private var rival: RouteDrawing.Place?
    private var camera: TerrainCamera?
    private var returns: Int
    private var nearer: Int
    private var move: Move?
    private var clock: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lastTouch: CFTimeInterval = 0
    /// A pane kept behind another draws nothing.
    var isShown = true { didSet { if isShown != oldValue { isShown ? show() : stopClock() } } }

    private var view: MTKView { painter.view }
    private var model: TerrainModel { painter.model }
    private var width: Float { Float(bounds.width) }
    private var height: Float { Float(bounds.height) }

    init(_ set: SceneSet, tint: TintKind?, gradesAreDark: Bool, returns: Int, nearer: Int, moves: Bool) {
        painter = TerrainPainter(set, tint: tint, gradesAreDark: gradesAreDark)
        self.returns = returns
        self.nearer = nearer
        self.moves = moves
        super.init(frame: .zero)
        wantsLayer = true
        view.delegate = self
        addSubview(view)
        addSubview(rivalDot)
        addSubview(dot)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(TerrainText.label)
        if moves {
            setAccessibilityCustomActions([
                action("Turn left") { stage in stage.change { $0.turn -= .pi / 4 } },
                action("Turn right") { stage in stage.change { $0.turn += .pi / 4 } },
                action(TerrainText.whole) { stage in stage.goHome() },
            ])
        }
        let center = NotificationCenter.default, changed = #selector(circumstancesChanged)
        center.addObserver(self, selector: changed, name: .NSProcessInfoPowerStateDidChange, object: nil)
        center.addObserver(self, selector: changed, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: changed, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    /// Rows run down, as the camera counts them.
    override var isFlipped: Bool { true }

    // MARK: the scene

    /// Another look, parts of the map turned off or on, or the route in
    /// other colours. The camera stays.
    func wear(_ new: SceneSet, tint: TintKind?, gradesAreDark: Bool) {
        if painter.wear(new, tint: tint, gradesAreDark: gradesAreDark) { show() }
    }

    /// Everything where the camera now wants it.
    private func show() {
        painter.stale = true
        runClock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { painter.resized() }

    func draw(in view: MTKView) {
        guard isWorthDrawing, let camera = camera?.above(model) else { return }
        painter.draw(camera, width: width, height: height, type: 1.1) { _ in }
    }

    /// Nothing is drawn for a window that is covered, or for a pane behind another.
    private var isWorthDrawing: Bool { isShown && window?.occlusionState.contains(.visible) == true }

    // MARK: the playhead

    func mark(_ place: RouteDrawing.Place?, rival other: RouteDrawing.Place?) {
        guard place != marked || other != rival else { return }
        marked = place
        rival = other
        putDots()
    }

    /// Over the picture, where the ground of that moment is in it.
    private func putDots() {
        put(dot, at: marked)
        put(rivalDot, at: rival)
    }

    private func put(_ dot: PlayheadDot, at marked: RouteDrawing.Place?) {
        guard let marked, let camera = camera?.above(model), let spot = model.ground(at: marked),
              let at = camera.screen(spot, width: width, height: height) else { return dot.put(nil, isSeen: false) }
        dot.put(CGPoint(x: CGFloat(at.x), y: CGFloat(at.y)), isSeen: !camera.hides(spot, model))
    }

    // MARK: moving

    override func layout() {
        super.layout()
        // Two pixels to a point is as sharp as this gets.
        let sharp = min(2, window?.backingScaleFactor ?? 2), size = CGSize(width: (bounds.width * sharp).rounded(), height: (bounds.height * sharp).rounded())
        view.frame = bounds
        if view.drawableSize != size { view.drawableSize = size }
        guard width > 80, height > 80 else { return }
        if camera == nil {
            let first = home
            camera = first
            if moves, !stillness {
                // A short approach, so it is seen to be solid.
                var far = first
                far.turn -= 0.5
                far.tilt = min(1.3, first.tilt + 0.3)
                far.distance *= 1.3
                camera = far
                go(to: first, in: 1.6)
            }
        } else if !moves {
            camera = home
        }
        show()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    private var home: TerrainCamera { TerrainCamera.opening(model, width: width, height: height) }
    private var stillness: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func whole(_ count: Int) {
        guard count != returns else { return }
        returns = count
        goHome()
    }

    func come(_ count: Int) {
        guard count != nearer else { return }
        let by = pow(1.35, Float(count - nearer))
        nearer = count
        guard var to = move?.to ?? camera else { return }
        to.pinch(by, farthest: 45)
        if stillness { change { $0 = to } } else { go(to: to, in: 0.25) }
    }

    private func goHome() {
        guard camera != nil else { return }
        if stillness {
            let first = home
            change { $0 = first }
        } else {
            go(to: home, in: 0.6)
        }
    }

    private func go(to place: TerrainCamera, in length: CFTimeInterval) {
        guard let from = camera else { return }
        move = Move(from: from, to: place, start: CACurrentMediaTime(), length: length)
        runClock()
    }

    /// Clouds move only where that is welcome and costs nothing that matters.
    private var drifts: Bool {
        moves && !stillness && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    private func runClock() {
        guard clock == nil, isWorthDrawing else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        clock = link
        lastTick = CACurrentMediaTime()
    }

    private static let driftsFor: CFTimeInterval = 20

    private func stopClock() {
        // It holds this view until it is ended.
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // The clouds slow down and stand still once the map has been left alone.
        let breeze = min(1, max(0, (Self.driftsFor - (now - lastTouch)) / 4)), drifts = self.drifts && painter.hasAir && breeze > 0
        if let move {
            let share = (now - move.start) / move.length
            camera = move.from.toward(move.to, Float(share))
            painter.stale = true
            if share >= 1 { self.move = nil }
        }
        if painter.stale {
            lastTouch = now
            putDots()
        }
        let isMoving = now - lastTouch < 0.3
        // Sixty pictures a second under the pointer, thirty for the clouds.
        link.preferredFrameRateRange = isMoving ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        if drifts { painter.drift += min(0.1, now - lastTick) * breeze }
        painter.names.step(Float(now - lastTick), atOnce: stillness)
        let counts = painter.count(Float(now - lastTick), isMoving: isMoving)
        lastTick = now
        if painter.stale || drifts || painter.names.isMoving || counts { view.draw() }
        if !painter.stale, !drifts, !painter.names.isMoving, !counts, move == nil, !isMoving { stopClock() }
    }

    @objc private func circumstancesChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.isWorthDrawing { self.show() } else { self.stopClock() }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopClock()
        if window != nil { show() }
    }

    /// The graphics memory goes with the view.
    func close() {
        move = nil
        stopClock()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        painter.empty()
        view.delegate = nil
        view.releaseDrawables()
        view.removeFromSuperview()
    }

    // MARK: the pointer

    /// Everything goes to the stage, never to the picture; on a page, to the page.
    override func hitTest(_ point: NSPoint) -> NSView? { moves && super.hitTest(point) != nil ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { if moves { addCursorRect(bounds, cursor: .openHand) } }

    private func change(_ act: (inout TerrainCamera) -> Void) {
        move = nil
        guard var now = camera else { return }
        act(&now)
        camera = now
        show()
    }

    private func slide(_ x: CGFloat, _ y: CGFloat) {
        let height = self.height, model = self.model
        change { $0.slide(x: Float(x), y: Float(y), height: height, over: model) }
    }

    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { goHome() } }

    override func mouseDragged(with event: NSEvent) {
        if event.modifierFlags.contains(.shift) { return slide(event.deltaX, event.deltaY) }
        change { $0.drag(x: Float(event.deltaX), y: Float(event.deltaY)) }
    }

    override func rightMouseDragged(with event: NSEvent) { slide(event.deltaX, event.deltaY) }

    /// The ground under the pointer stays under it.
    private func hold(_ event: NSEvent, closer: Float = 1, turned: Float = 0) {
        let p = convert(event.locationInWindow, from: nil), at = SIMD2(Float(p.x), Float(p.y)), width = self.width, height = self.height, model = self.model
        change { $0.hold(at, to: at, closer: closer, turned: turned, farthest: 45, width: width, height: height, over: model) }
    }

    override func scrollWheel(with event: NSEvent) {
        // A wheel counts its notches, a trackpad its points.
        let by = Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.06)
        guard by != 0 else { return }
        hold(event, closer: exp(by))
    }

    override func magnify(with event: NSEvent) { hold(event, closer: max(0.2, 1 + Float(event.magnification))) }

    /// Degrees, against the clock.
    override func rotate(with event: NSEvent) { hold(event, turned: -event.rotation * .pi / 180) }

    private func action(_ name: String, _ act: @escaping @MainActor (TerrainStage) -> Void) -> NSAccessibilityCustomAction {
        NSAccessibilityCustomAction(name: name) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return false }
                act(self)
                return true
            }
        }
    }
}

/// The marker on the painted map and the 3D view: solid in sight, a ring behind a hill.
final class PlayheadDot: NSView {
    /// The older run beside this one: hollow.
    private let isRival: Bool

    init(isRival: Bool = false) {
        self.isRival = isRival
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        wantsLayer = true
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func put(_ at: CGPoint?, isSeen: Bool) {
        isHidden = at == nil
        guard let at, let layer else { return }
        setFrameOrigin(CGPoint(x: at.x - 12, y: at.y - 12))
        var accent = NSColor.white
        effectiveAppearance.performAsCurrentDrawingAppearance { accent = NSColor(Theme.accent).usingColorSpace(.sRGB) ?? .white }
        let fill = isRival ? NSColor.white : accent, edge = isRival ? accent : NSColor.white
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = 12
        layer.borderWidth = 4
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.45
        layer.shadowRadius = 3
        layer.backgroundColor = fill.withAlphaComponent(isSeen ? 1 : 0.2).cgColor
        layer.borderColor = edge.withAlphaComponent(isSeen ? 1 : 0.8).cgColor
        CATransaction.commit()
    }
}
