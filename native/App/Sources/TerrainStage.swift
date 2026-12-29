// The iPhone's 3D view under a finger. What it draws with is TerrainPainter's.

import MetalKit
import StrengthPresentation
import SwiftUI

struct TerrainView: UIViewRepresentable {
    let set: SceneSet
    let tint: TintKind?
    let gradesAreDark: Bool
    let returns: Int
    let here: RouteDrawing.Place?
    let rival: RouteDrawing.Place?
    let tapped: () -> Void

    func makeUIView(context: Context) -> TerrainStage { TerrainStage(set, tint: tint, gradesAreDark: gradesAreDark, returns: returns) }

    func updateUIView(_ view: TerrainStage, context: Context) {
        view.tapped = tapped
        view.wear(set, tint: tint, gradesAreDark: gradesAreDark)
        view.whole(returns)
        view.mark(here, rival: rival)
    }

    static func dismantleUIView(_ view: TerrainStage, coordinator: ()) { view.close() }
}

/// The model, its light and the camera a finger moves.
final class TerrainStage: UIView, UIGestureRecognizerDelegate, MTKViewDelegate {
    private struct Move {
        let from: TerrainCamera
        let to: TerrainCamera
        let start: CFTimeInterval
        let length: CFTimeInterval
    }

    /// One tap; two show the whole run.
    var tapped: (() -> Void)?
    private let painter: TerrainPainter
    private let dot = PlayheadDot(), rivalDot = PlayheadDot(isRival: true)
    private var marked: RouteDrawing.Place?
    private var rival: RouteDrawing.Place?
    private var camera: TerrainCamera?
    /// Nobody moved the view since the whole run was shown.
    private var isWhole = true
    /// The size it was last laid out in, and where its middle was in the window.
    private var laid: (size: CGSize, middle: CGPoint)?
    /// The picture for a new size is drawn along with that size.
    private var isResizing = false
    private var returns: Int
    private var move: Move?
    private var clock: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lastTouch: CFTimeInterval = 0
    private weak var acrossPan: UIPanGestureRecognizer?

    private var view: MTKView { painter.view }
    private var model: TerrainModel { painter.model }
    private var width: Float { Float(bounds.width) }
    private var height: Float { Float(bounds.height) }

    init(_ set: SceneSet, tint: TintKind?, gradesAreDark: Bool, returns: Int) {
        painter = TerrainPainter(set, tint: tint, gradesAreDark: gradesAreDark)
        self.returns = returns
        super.init(frame: .zero)
        view.delegate = self
        view.isUserInteractionEnabled = false
        // While the screen turns, the picture is cut and not squashed.
        view.layer.contentsGravity = .resizeAspectFill
        addSubview(view)
        addSubview(rivalDot)
        addSubview(dot)
        listen()
        isAccessibilityElement = true
        accessibilityIdentifier = "run-terrain"
        accessibilityLabel = TerrainText.label
        accessibilityCustomActions = [
            action("Turn left") { stage in stage.change { $0.turn -= .pi / 4 } },
            action("Turn right") { stage in stage.change { $0.turn += .pi / 4 } },
            action(TerrainText.whole) { stage in stage.goHome() },
        ]
        for name in [UIApplication.willResignActiveNotification, UIApplication.didBecomeActiveNotification,
                     UIAccessibility.reduceMotionStatusDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(circumstancesChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    // MARK: the scene

    /// Another look, parts of the map turned off or on, or the route in
    /// other colours. The camera stays.
    func wear(_ new: SceneSet, tint nowTint: TintKind?, gradesAreDark nowDark: Bool) {
        if new !== painter.worn { accessibilityValue = nil }
        if painter.wear(new, tint: nowTint, gradesAreDark: nowDark) { show() }
    }

    /// Everything where the camera now wants it.
    private func show() {
        painter.stale = true
        runClock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        painter.resized()
    }

    func draw(in view: MTKView) {
        // iOS ends an app that draws while it is not in front.
        guard window != nil, UIApplication.shared.applicationState != .background, let camera = camera?.above(model) else { return }
        // The names follow the text size of the phone.
        painter.draw(camera, width: width, height: height, type: UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 1), atOnce: isResizing) { [weak self] shown in
            // The UI test takes its picture once everything it shows was drawn.
            guard let self, self.painter.worn === shown, self.accessibilityValue == nil else { return }
            self.accessibilityValue = "Drawn"
        }
    }

    // MARK: the playhead

    func mark(_ place: RouteDrawing.Place?, rival other: RouteDrawing.Place?) {
        guard place != marked || other != rival else { return }
        marked = place
        rival = other
        putDot()
    }

    /// Over the picture, where the ground of that moment is in it.
    private func putDot() {
        put(dot, at: marked)
        put(rivalDot, at: rival)
    }

    private func put(_ dot: PlayheadDot, at marked: RouteDrawing.Place?) {
        guard let marked, let camera = camera?.above(model), let spot = model.ground(at: marked),
              let at = camera.screen(spot, width: width, height: height) else { return dot.put(nil, isSeen: false) }
        dot.put(CGPoint(x: CGFloat(at.x), y: CGFloat(at.y)), isSeen: !camera.hides(spot, model))
    }

    // MARK: moving

    override func layoutSubviews() {
        super.layoutSubviews()
        // Two pixels to a point is as sharp as this gets, on every phone.
        let sharp = min(2, window?.screen.scale ?? 2), size = CGSize(width: (bounds.width * sharp).rounded(), height: (bounds.height * sharp).rounded())
        view.frame = bounds
        let isNew = view.drawableSize != size
        if isNew { view.drawableSize = size }
        guard width > 80, height > 80 else { return }
        let wasShown = refit()
        if camera == nil {
            let first = home
            camera = first
            if !UIAccessibility.isReduceMotionEnabled {
                // A short approach, so it is seen to be solid.
                var far = first
                far.turn -= 0.5
                far.tilt = min(1.3, first.tilt + 0.3)
                far.distance *= 1.3
                camera = far
                go(to: first, in: 1.6)
            }
        }
        show()
        guard isNew, wasShown, window != nil else { return }
        putDot()
        isResizing = true
        view.draw()
        isResizing = false
    }

    /// Turned, the whole run is shown again if it was; else the ground stays
    /// where it is on the screen, as large as it was. False the first time.
    private func refit() -> Bool {
        let middle = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil), old = laid
        laid = (bounds.size, middle)
        guard let old, let now = camera else { return false }
        guard old.size != bounds.size else { return true }
        let isTurn = MapPlaces.isTurn(from: old.size, to: bounds.size), wasMoving = move != nil
        move = nil
        if isWhole, isTurn || wasMoving {
            camera = home
        } else {
            camera = now.resized(from: Float(old.size.height), to: height, movedX: isTurn ? 0 : Float(old.middle.x - middle.x), y: isTurn ? 0 : Float(old.middle.y - middle.y))
        }
        return true
    }

    private var home: TerrainCamera { TerrainCamera.opening(model, width: width, height: height) }

    func whole(_ count: Int) {
        guard count != returns else { return }
        returns = count
        goHome()
    }

    private func goHome() {
        guard camera != nil else { return }
        if UIAccessibility.isReduceMotionEnabled {
            let first = home
            change { $0 = first }
        } else {
            go(to: home, in: 0.6)
        }
        isWhole = true
    }

    private func go(to place: TerrainCamera, in length: CFTimeInterval) {
        guard let from = camera else { return }
        move = Move(from: from, to: place, start: CACurrentMediaTime(), length: length)
        runClock()
    }

    /// Clouds move only where that is welcome and costs nothing that matters.
    private var drifts: Bool {
        !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled && !FilmExporter.shared.isDrawing
            && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
    }

    private func runClock() {
        guard clock == nil, window != nil, UIApplication.shared.applicationState != .background else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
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
            putDot()
        }
        let moves = now - lastTouch < 0.3
        FilmExporter.shared.screenIsMoving = moves
        // Sixty pictures a second under a finger, thirty for the clouds.
        link.preferredFrameRateRange = moves ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        if drifts { painter.drift += min(0.1, now - lastTick) * breeze }
        painter.names.step(Float(now - lastTick), atOnce: UIAccessibility.isReduceMotionEnabled)
        let counts = painter.count(Float(now - lastTick), isMoving: moves)
        lastTick = now
        if painter.stale || drifts || painter.names.isMoving || counts { view.draw() }
        if !painter.stale, !drifts, !painter.names.isMoving, !counts, move == nil, !moves { stopClock() }
    }

    @objc private func circumstancesChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if UIApplication.shared.applicationState == .active { self.show() } else { self.stopClock() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopClock() } else { show() }
    }

    /// The graphics memory goes with the view.
    func close() {
        move = nil
        stopClock()
        NotificationCenter.default.removeObserver(self)
        FilmExporter.shared.screenIsMoving = false
        painter.empty()
        view.delegate = nil
        view.releaseDrawables()
        view.removeFromSuperview()
    }

    // MARK: fingers

    private func listen() {
        let turn = UIPanGestureRecognizer(target: self, action: #selector(turned))
        turn.maximumNumberOfTouches = 1
        let across = UIPanGestureRecognizer(target: self, action: #selector(slid))
        across.minimumNumberOfTouches = 2
        across.maximumNumberOfTouches = 2
        acrossPan = across
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        let twist = UIRotationGestureRecognizer(target: self, action: #selector(twisted))
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        let once = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        once.require(toFail: twice)
        let all: [UIGestureRecognizer] = [turn, across, pinch, twist, twice, once]
        for gesture in all {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
    }

    /// Two fingers move, turn and zoom at once.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        func two(_ g: UIGestureRecognizer) -> Bool { g is UIPinchGestureRecognizer || g is UIRotationGestureRecognizer || g === acrossPan }
        return two(gesture) && two(other)
    }

    private func change(_ act: (inout TerrainCamera) -> Void) {
        move = nil
        isWhole = false
        guard var now = camera else { return }
        act(&now)
        camera = now
        show()
    }

    private func spot(_ g: UIGestureRecognizer) -> SIMD2<Float> {
        let at = g.location(in: self)
        return SIMD2(Float(at.x), Float(at.y))
    }

    /// The ground under two fingers stays under them.
    private func hold(_ from: SIMD2<Float>, to: SIMD2<Float>, closer: Float = 1, turned: Float = 0) {
        change { $0.hold(from, to: to, closer: closer, turned: turned, farthest: 45, width: width, height: height, over: model) }
    }

    @objc private func turned(_ g: UIPanGestureRecognizer) {
        if g.state == .began { NotificationCenter.default.post(name: .mapMoved, object: nil) }
        let by = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        change { $0.drag(x: Float(by.x), y: Float(by.y)) }
    }

    @objc private func slid(_ g: UIPanGestureRecognizer) {
        if g.state == .began { NotificationCenter.default.post(name: .mapMoved, object: nil) }
        let by = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        let at = spot(g)
        hold(at - SIMD2(Float(by.x), Float(by.y)), to: at)
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { NotificationCenter.default.post(name: .mapMoved, object: nil) }
        let by = Float(g.scale)
        g.scale = 1
        hold(spot(g), to: spot(g), closer: by)
    }

    @objc private func twisted(_ g: UIRotationGestureRecognizer) {
        if g.state == .began { NotificationCenter.default.post(name: .mapMoved, object: nil) }
        let by = Float(g.rotation)
        g.rotation = 0
        hold(spot(g), to: spot(g), turned: by)
    }

    @objc private func tappedTwice() { goHome() }

    @objc private func tappedOnce() { tapped?() }

    private func action(_ name: String, _ act: @escaping (TerrainStage) -> Void) -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: name) { [weak self] _ in
            guard let self else { return false }
            act(self)
            return true
        }
    }
}
