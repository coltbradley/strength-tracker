// A run on a 3D model of the ground, to turn, tilt and come close to. The
// heights, the woods, the trails and the names all come from the region's
// files on this phone (ST-177, ST-179). What is drawn is decided in
// StrengthPresentation (Terrain/) and drawn by SceneRenderer.

import MetalKit
import StrengthPresentation
import SwiftUI

/// What an open map shows: the resort's painted trail map, the flat map or the 3D view.
enum MapGround { case painted, flat, solid }

/// "2D | 3D" on a run's open map, with "Trail map" before them on a ski day.
struct MapDimension: View {
    @Binding var ground: MapGround
    let painted: Bool

    var body: some View {
        HStack(spacing: 0) {
            if painted { choice("Trail map", "Trail map", on: ground == .painted) { ground = .painted } }
            choice("2D", "Flat map", on: ground == .flat) { ground = .flat }
            choice("3D", "3D view", on: ground == .solid) { ground = .solid }
        }
        .background(Theme.raised, in: Capsule())
        .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
        .padding(Tokens.s4)
    }

    private func choice(_ title: String, _ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title)
                .font(Typeface.sans(16, .bold))
                .foregroundStyle(on ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 10)
                .frame(minWidth: 52, minHeight: Theme.minTarget)
                .background(on ? Theme.accent : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("map-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }
}

struct RunTerrain: View {
    let route: RouteDrawing
    let folder: URL
    /// What the route is coloured by.
    let tint: TintKind?
    /// The playhead's place on the route.
    var here: RouteDrawing.Point?
    var rival: RouteDrawing.Place?

    private enum Stage {
        case building
        case ready(SceneSet)
        case failed
    }

    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var runOff = ""
    @AppStorage(MapChoice.skiOff) private var skiOff = MapChoice.usualSkiOff
    private var off: String { route.legs.isEmpty ? runOff : skiOff }
    @State private var stage = Stage.building
    /// Counts the taps on "Show the whole run".
    @State private var returns = 0
    @State private var filming = false

    var body: some View {
        ZStack {
            Theme.paper
            content
        }
        .task(id: "\(look.rawValue) \(scheme == .dark) \(off)") { await build() }
        .sheet(isPresented: $filming) {
            FilmSheet(route: route, folder: folder, base: base, look: look, isDark: scheme == .dark)
        }
    }

    private var base: SceneBase? {
        if case .ready(let set) = stage { return set.base }
        return nil
    }

    @ViewBuilder private var content: some View {
        switch stage {
        case .building:
            ProgressView { Text(TerrainText.building).foregroundStyle(Theme.text) }
        case .failed:
            Text(TerrainText.failed)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .padding(32)
                .accessibilityIdentifier("terrain-failed")
        case .ready(let set):
            TerrainView(set: set, tint: tint, gradesAreDark: SceneLook.gradesAreDark(look), returns: returns, here: here.map(route.place), rival: rival)
                .overlay(alignment: .topLeading) { scale }
                .overlay(alignment: .topTrailing) { actions }
        }
    }

    private var scale: some View {
        Text(TerrainText.scale)
            .font(Typeface.sans(12))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, Tokens.s4).padding(.vertical, 4)
            .background(Theme.raised.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            // Beside the 2D and 3D buttons.
            .frame(maxWidth: 190, alignment: .leading)
            .padding(Tokens.s8)
    }

    private var actions: some View {
        VStack(alignment: .trailing, spacing: Tokens.s4) {
            round("arrow.counterclockwise", TerrainText.whole, "terrain-whole") { returns += 1 }
            if route.card != nil {
                round("film", FilmText.share, "terrain-film") { filming = true }
            }
        }
        // Under the 2D and 3D buttons.
        .padding(.top, Theme.minTarget + Tokens.s4 * 2)
        .padding(.trailing, Tokens.s4)
    }

    private func round(_ symbol: String, _ name: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.raised, in: Circle())
                .overlay(Circle().stroke(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    private func build() async {
        // A change of look keeps the old one in sight until the new one is ready.
        if case .failed = stage { stage = .building }
        let route = self.route, folder = self.folder, kept = base
        let look = self.look, dark = scheme == .dark, off = MapPart.read(self.off)
        do {
            let set = try await Task.detached(priority: .userInitiated) { () throws -> SceneSet in
                let shop = try SceneShop.open()
                let scene = try kept?.scene ?? RunScene(route, folder: folder) { tile in try autoreleasepool { try TerrainImage.pixels(tile) } }
                let light = SceneLook.of(look, dark: dark, scene.setting(nil)), base: SceneBase
                if let kept, kept.look == light {
                    base = kept
                } else {
                    base = try SceneBase(shop, scene, light, sharing: kept)
                }
                guard let line = SceneLine(scene.model) else { throw RunScene.Failure.noGround }
                let dressing = SceneDressing(scene, look: light, line: line, off: off, plants: SceneDressing.livePlants, hidesFollowed: true, advance: SceneType.advance)
                return try SceneSet(shop, base, dressing, items: SceneSigns.items(scene.model.labels), off: off)
            }.value
            try Task.checkCancellation()
            stage = .ready(set)
        } catch is CancellationError {
            // The view closed, or the look changed and it is building again.
        } catch {
            guard !Task.isCancelled else { return }
            #if DEBUG
            if AppModel.isFixture { assertionFailure("the 3D view was not built: \(error)") }
            #endif
            stage = .failed
        }
    }
}

private struct TerrainView: UIViewRepresentable {
    let set: SceneSet
    let tint: TintKind?
    let gradesAreDark: Bool
    let returns: Int
    let here: RouteDrawing.Place?
    let rival: RouteDrawing.Place?

    func makeUIView(context: Context) -> TerrainStage { TerrainStage(set, tint: tint, gradesAreDark: gradesAreDark, returns: returns) }

    func updateUIView(_ view: TerrainStage, context: Context) {
        view.wear(set, tint: tint, gradesAreDark: gradesAreDark)
        view.whole(returns)
        view.mark(here, rival: rival)
    }

    static func dismantleUIView(_ view: TerrainStage, coordinator: ()) { view.close() }
}

/// The model, its light and the camera a finger moves.
private final class TerrainStage: UIView, UIGestureRecognizerDelegate, MTKViewDelegate {
    private struct Move {
        let from: TerrainCamera
        let to: TerrainCamera
        let start: CFTimeInterval
        let length: CFTimeInterval
    }

    private let view = MTKView(frame: .zero)
    private let dot = PlayheadDot(), rivalDot = PlayheadDot(isRival: true)
    private var marked: RouteDrawing.Place?
    private var worn: SceneSet
    private var tint: TintKind?
    private var gradesAreDark: Bool
    private var targets: SceneTargets?
    private var band: SceneSet.Shape?
    private var letters: (buffer: MTLBuffer, count: Int)?
    private var signs: [Float] = []
    private var names = NameFade()
    private var camera: TerrainCamera?
    private var returns: Int
    private var move: Move?
    private var clock: CADisplayLink?
    /// The clouds' own time: it stands still when they do.
    private var drift: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var lastTouch: CFTimeInterval = 0
    private var stale = true
    /// Pictures the graphics chip has not finished yet.
    private let room = DispatchSemaphore(value: 2)
    private weak var acrossPan: UIPanGestureRecognizer?

    private var model: TerrainModel { worn.base.scene.model }
    private var width: Float { Float(bounds.width) }
    private var height: Float { Float(bounds.height) }

    init(_ set: SceneSet, tint: TintKind?, gradesAreDark: Bool, returns: Int) {
        worn = set
        self.tint = tint
        self.gradesAreDark = gradesAreDark
        self.returns = returns
        super.init(frame: .zero)
        view.device = (try? SceneShop.open())?.device
        view.colorPixelFormat = SceneShop.shown
        view.framebufferOnly = true
        // Drawn when something changed, not all the time.
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        // Its size is set in layoutSubviews: by itself it takes the screen's.
        view.autoResizeDrawable = false
        view.delegate = self
        view.isUserInteractionEnabled = false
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
        guard new !== worn || nowTint != tint || nowDark != gradesAreDark else { return }
        if new !== worn {
            letters = nil
            names = NameFade()
            accessibilityValue = nil
        }
        worn = new
        tint = nowTint
        gradesAreDark = nowDark
        band = nil
        show()
    }

    /// Everything where the camera now wants it.
    private func show() {
        stale = true
        runClock()
    }

    private func moment(_ camera: TerrainCamera, _ shop: SceneShop) throws -> SceneMoment {
        let line = worn.dressing.line, look = worn.base.look
        if band == nil {
            let parts = (tint.flatMap { model.tints[$0] } ?? []).map { (SceneLook.colour($0.band.hex(dark: gradesAreDark)), $0.line) }
            band = try SceneSet.shape(shop, line.band(look.line, over: parts))
        }
        if letters == nil {
            let corners = PaintedName.letters(worn.dressing.names, words: worn.words)
            letters = (try shop.buffer(corners), corners.count / 6)
        }
        var standing: [SceneSigns.Shown] = []
        if stale {
            // The names follow the text size of the phone, up to where they
            // would cover the hills.
            let scale = min(1.55, UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 1))
            let shown = SceneSigns.standing(model, camera: camera, width: width, height: height, names: worn.showsNames, scale: Float(scale), advance: SceneType.advance)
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

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        targets = nil
        stale = true
    }

    func draw(in view: MTKView) {
        let size = view.drawableSize
        // iOS ends an app that draws while it is not in front.
        guard window != nil, UIApplication.shared.applicationState != .background, let camera = camera?.above(model), width > 80, height > 80,
              size.width > 80, size.height > 80, let shop = try? SceneShop.open() else { return }
        guard room.wait(timeout: .now()) == .success else { return }
        do {
            if targets?.width != Int(size.width) || targets?.height != Int(size.height) { targets = try SceneTargets(shop, width: Int(size.width), height: Int(size.height)) }
            let now = try moment(camera, shop)
            guard let drawable = view.currentDrawable, let commands = shop.queue.makeCommandBuffer() else {
                room.signal()
                return
            }
            try SceneRenderer.draw(now, worn, in: targets!, to: drawable.texture, commands, shop)
            stale = false
            let shown = worn, room = self.room
            commands.addCompletedHandler { [weak self] done in
                room.signal()
                let isGood = done.status == .completed
                DispatchQueue.main.async {
                    // The UI test takes its picture once everything it shows was drawn.
                    guard let self, isGood, self.worn === shown, self.accessibilityValue == nil else { return }
                    self.accessibilityValue = "Drawn"
                }
            }
            commands.present(drawable)
            commands.commit()
        } catch {
            room.signal()
            #if DEBUG
            if AppModel.isFixture { assertionFailure("the 3D view was not drawn: \(error)") }
            #endif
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
        if view.drawableSize != size { view.drawableSize = size }
        guard width > 80, height > 80 else { return }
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

    private func stopClock() {
        // It holds this view until it is ended.
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), drifts = self.drifts
        if let move {
            let share = (now - move.start) / move.length
            camera = move.from.toward(move.to, Float(share))
            stale = true
            if share >= 1 { self.move = nil }
        }
        if stale {
            lastTouch = now
            putDot()
        }
        let moves = now - lastTouch < 0.3
        FilmExporter.shared.screenIsMoving = moves
        // Sixty pictures a second under a finger, thirty for the clouds.
        link.preferredFrameRateRange = moves ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        if drifts { drift += min(0.1, now - lastTick) }
        names.step(Float(now - lastTick), atOnce: UIAccessibility.isReduceMotionEnabled)
        lastTick = now
        if stale || drifts || names.isMoving { view.draw() }
        if !stale, !drifts, !names.isMoving, move == nil, !moves { stopClock() }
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
        targets = nil
        band = nil
        letters = nil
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
        let all: [UIGestureRecognizer] = [turn, across, pinch, twist, twice]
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
        guard var now = camera else { return }
        act(&now)
        camera = now
        show()
    }

    @objc private func turned(_ g: UIPanGestureRecognizer) {
        let by = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        change { $0.drag(x: Float(by.x), y: Float(by.y)) }
    }

    @objc private func slid(_ g: UIPanGestureRecognizer) {
        let by = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        change { $0.slide(x: Float(by.x), y: Float(by.y), height: height, over: model) }
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        let by = Float(g.scale)
        g.scale = 1
        change { $0.pinch(by, farthest: 45) }
    }

    @objc private func twisted(_ g: UIRotationGestureRecognizer) {
        let by = Float(g.rotation)
        g.rotation = 0
        change { $0.turn += by }
    }

    @objc private func tappedTwice() { goHome() }

    private func action(_ name: String, _ act: @escaping (TerrainStage) -> Void) -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: name) { [weak self] _ in
            guard let self else { return false }
            act(self)
            return true
        }
    }
}
