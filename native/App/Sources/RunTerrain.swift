// A run on a 3D model of the ground, to turn, tilt and come close to. The
// heights, the map laid over them and the names all come from the region's
// files on this phone (ST-177, ST-179). What is drawn is decided in
// StrengthPresentation (Terrain/); here it goes to SceneKit.

import MapLibre
import SceneKit
import StrengthPresentation
import SwiftUI

/// "2D | 3D" on a run's open map.
struct MapDimension: View {
    @Binding var solid: Bool

    var body: some View {
        HStack(spacing: 0) {
            choice("2D", "Flat map", on: !solid) { solid = false }
            choice("3D", "3D view", on: solid) { solid = true }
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
                .frame(minWidth: 52, minHeight: Theme.minTarget)
                .background(on ? Theme.accent : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("map-\(title.lowercased())")
    }
}

struct RunTerrain: View {
    let route: RouteDrawing
    let folder: URL
    /// The run painted by how steep it was.
    let graded: Bool

    private enum Stage {
        case building
        case ready(TerrainParts)
        case failed
    }

    @Environment(\.colorScheme) private var scheme
    @AppStorage(MapChoice.look) private var look = MapLook.standard
    @AppStorage(MapChoice.off) private var off = ""
    @State private var stage = Stage.building
    /// Kept while the look changes: the ground does not.
    @State private var shape: TerrainShape?
    /// Counts the taps on "Show the whole run".
    @State private var returns = 0

    private var file: String { look.file(phone: scheme == .dark) }

    var body: some View {
        ZStack {
            Theme.paper
            content
        }
        .task(id: "\(file) \(off)") {
            await build(file: file, dark: look.isDark(phone: scheme == .dark), off: MapPart.read(off))
        }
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
        case .ready(let parts):
            TerrainView(parts: parts, graded: graded, returns: returns)
                .overlay(alignment: .topLeading) { scale }
                .overlay(alignment: .topTrailing) { whole }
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

    private var whole: some View {
        Button { returns += 1 } label: {
            Image(systemName: "arrow.counterclockwise")
                .foregroundStyle(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.raised, in: Circle())
                .overlay(Circle().stroke(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TerrainText.whole)
        .accessibilityIdentifier("terrain-whole")
        // Under the 2D and 3D buttons.
        .padding(.top, Theme.minTarget + Tokens.s4 * 2)
        .padding(.trailing, Tokens.s4)
    }

    private func build(file: String, dark: Bool, off: Set<MapPart>) async {
        // A change of look keeps the old one in sight until the new one is ready.
        if case .failed = stage { stage = .building }
        let route = self.route, folder = self.folder
        do {
            let shape: TerrainShape
            if let kept = self.shape {
                shape = kept
            } else {
                shape = try await Task.detached(priority: .userInitiated) { try TerrainShape.read(route, folder) }.value
                self.shape = shape
            }
            try Task.checkCancellation()
            guard let shipped = TopoMap.shipped(file: file, folder: folder) else { throw MapPicture.Failure.noStyle }
            let lacking = Set(["trails", "contours"].filter { name in
                !FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name).pmtiles").path)
            })
            let map = try await MapPicture().draw(shape.picture, style: TerrainStyle.draped(shipped, lacking: lacking, off: off))
            try Task.checkCancellation()
            stage = .ready(TerrainParts(shape: shape, map: map, look: TerrainLook(dark: dark, style: shipped, off: off)))
        } catch is CancellationError {
            // The view closed, or the look changed and it is building again.
        } catch {
            #if DEBUG
            if AppModel.isFixture { assertionFailure("the 3D view was not built: \(error)") }
            #endif
            stage = .failed
        }
    }
}

/// The shapes, made off the main thread. Nothing else holds them while they
/// are made, so they may cross to it.
private struct TerrainShape: @unchecked Sendable {
    let model: TerrainModel
    let picture: TerrainBox.Picture
    let ground: SCNGeometry
    let sides: SCNGeometry

    enum Failure: Error { case noBox, noGround }

    static func read(_ route: RouteDrawing, _ folder: URL) throws -> TerrainShape {
        let (southWest, northEast) = route.corners
        guard let box = TerrainBox(south: southWest.lat, west: southWest.lon, north: northEast.lat, east: northEast.lon) else {
            throw Failure.noBox
        }
        func pack(_ name: String) throws -> PMTiles? {
            let file = folder.appendingPathComponent("\(name).pmtiles")
            return FileManager.default.fileExists(atPath: file.path) ? try PMTiles(file: file) : nil
        }
        guard let terrain = try pack("terrain") else { throw Failure.noGround }
        let grid = try TerrainGrid.load(box, from: terrain) { tile in
            try autoreleasepool { try TerrainImage.pixels(tile) }
        }
        var peaks: [Peak] = [], trails: [FollowedTrail] = []
        if let streets = try pack("streets") { peaks = try Peak.inside(box, streets: streets) }
        if let named = try pack("trails") { trails = try FollowedTrail.along(route, in: box, trails: named) }
        let picture = box.picture()
        guard let model = TerrainModel(route: route, grid: grid, peaks: peaks, trails: trails, picture: picture) else {
            throw Failure.noGround
        }
        return TerrainShape(model: model, picture: picture, ground: geometry(model.ground), sides: geometry(model.sides))
    }

    static func geometry(_ mesh: TerrainMesh) -> SCNGeometry {
        func source(_ numbers: [Float], _ semantic: SCNGeometrySource.Semantic, _ each: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: numbers.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic,
                              vectorCount: numbers.count / each, usesFloatComponents: true, componentsPerVector: each,
                              bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: each * MemoryLayout<Float>.size)
        }
        var sources = [source(mesh.positions, .vertex, 3), source(mesh.normals, .normal, 3)]
        if !mesh.texture.isEmpty { sources.append(source(mesh.texture, .texcoord, 2)) }
        let triangles = SCNGeometryElement(data: mesh.triangles.withUnsafeBufferPointer { Data(buffer: $0) }, primitiveType: .triangles,
                                           primitiveCount: mesh.triangles.count / 3, bytesPerIndex: MemoryLayout<UInt32>.size)
        return SCNGeometry(sources: sources, elements: [triangles])
    }
}

/// The colours: the flat map's for the run and the trails, the app's for the
/// rest, light or dark as the map is.
private struct TerrainLook {
    let dark: Bool
    let paper: UIColor
    let raised: UIColor
    let text: UIColor
    let side: UIColor
    let line: UIColor
    let edge: UIColor
    let trail: UIColor
    /// A dark map is drawn to be read flat; lit like a light one its hills
    /// would sink into black.
    let sun: CGFloat
    let sky: CGFloat
    let names: Bool
    let trailNames: Bool

    init(dark: Bool, style: [String: Any], off: Set<MapPart>) {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        func token(_ colour: Color) -> UIColor { UIColor(colour).resolvedColor(with: traits) }
        func layer(_ name: String, _ otherwise: Color) -> UIColor {
            TerrainStyle.lineColour(name, in: style).map(Self.plain) ?? token(otherwise)
        }
        self.dark = dark
        paper = token(Theme.paper)
        raised = token(Theme.raised)
        text = token(Theme.text)
        side = token(Theme.keyPress)
        line = layer("route", Theme.accent)
        edge = layer("route-edge", Theme.raised)
        trail = layer("trail-path", Theme.text)
        // Without hill shading only enough is left to see that it is solid.
        let shaded = !off.contains(.hills)
        sun = shaded ? (dark ? 1_600 : 850) : (dark ? 500 : 300)
        sky = shaded ? (dark ? 800 : 420) : (dark ? 1_500 : 780)
        names = !off.contains(.names)
        trailNames = names && !off.contains(.trails)
    }

    static func plain(_ c: SIMD3<Double>) -> UIColor {
        UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }

    /// "#0a2a66", as the bands' colours are written.
    static func plain(_ hex: String) -> UIColor? { TerrainStyle.colour(hex).map { plain($0) } }

    func shows(_ label: TerrainLabel) -> Bool {
        switch label.kind {
        case .end, .kilometre, .north: true
        case .summit: names
        case .trail: trailNames
        }
    }
}

private struct TerrainParts {
    let shape: TerrainShape
    let map: UIImage
    let look: TerrainLook
    /// A new build is a new view.
    let id = UUID()
}

/// One picture of the map, looking straight down, from the phone's own files.
@MainActor
private final class MapPicture {
    enum Failure: Error { case noStyle, noPicture, slow }

    private var snapshotter: MLNMapSnapshotter?
    private var waiting: CheckedContinuation<UIImage, any Error>?

    func draw(_ picture: TerrainBox.Picture, style: [String: Any]) async throws -> UIImage {
        // MapLibre takes a style for a picture only as an address, so it is a
        // file for a moment. The run is not in it.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("terrain-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: style).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let centre = CLLocationCoordinate2D(latitude: picture.lat, longitude: picture.lon)
        let camera = MLNMapCamera(lookingAtCenter: centre, altitude: 1_000, pitch: 0, heading: 0)
        let options = MLNMapSnapshotOptions(styleURL: file, camera: camera, size: CGSize(width: picture.width, height: picture.height))
        options.zoomLevel = picture.zoom
        options.scale = CGFloat(picture.scale)
        // MapCredits says it on the screen, where it can be read.
        options.showsLogo = false
        options.showsAttribution = false
        let snapshotter = MLNMapSnapshotter(options: options)
        self.snapshotter = snapshotter
        // A file that cannot be read may never be reported.
        let limit = Task { [weak self] in
            try await Task.sleep(nanoseconds: 30_000_000_000)
            self?.finish(.failure(Failure.slow))
        }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage, any Error>) in
                waiting = continuation
                snapshotter.start { [weak self] snapshot, error in
                    if let image = snapshot?.image {
                        self?.finish(.success(image))
                    } else {
                        self?.finish(.failure(error ?? Failure.noPicture))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<UIImage, any Error>) {
        guard let continuation = waiting else { return }
        waiting = nil
        if case .failure = result { snapshotter?.cancel() }
        snapshotter = nil
        continuation.resume(with: result)
    }
}

private struct TerrainView: UIViewRepresentable {
    let parts: TerrainParts
    let graded: Bool
    let returns: Int

    func makeUIView(context: Context) -> TerrainStage { TerrainStage(parts, graded: graded, returns: returns) }

    func updateUIView(_ view: TerrainStage, context: Context) {
        view.wear(parts)
        view.paint(graded: graded)
        view.whole(returns)
    }

    static func dismantleUIView(_ view: TerrainStage, coordinator: ()) { view.close() }
}

/// The model, its light and the camera a finger moves.
private final class TerrainStage: UIView, UIGestureRecognizerDelegate {
    private struct Name {
        let label: TerrainLabel
        let size: CGSize
        let node: SCNNode
    }

    private struct Move {
        let from: TerrainCamera
        let to: TerrainCamera
        let start: CFTimeInterval
        let length: CFTimeInterval
    }

    private let view = SCNView(frame: .zero)
    private let eye = SCNNode()
    private let sun = SCNNode()
    /// The run's line, in pieces that are made again as the view closes in.
    private let run = SCNNode()
    private var parts: TerrainParts
    private var graded: Bool
    private var names: [Name] = []
    private var camera: TerrainCamera?
    private var lineRadius: Float = 0
    private var returns: Int
    private var move: Move?
    private var clock: CADisplayLink?
    private weak var acrossPan: UIPanGestureRecognizer?

    private var model: TerrainModel { parts.shape.model }
    private var width: Float { Float(bounds.width) }
    private var height: Float { Float(bounds.height) }

    init(_ parts: TerrainParts, graded: Bool, returns: Int) {
        self.parts = parts
        self.graded = graded
        self.returns = returns
        super.init(frame: .zero)
        view.antialiasingMode = .multisampling4X
        view.isUserInteractionEnabled = false
        addSubview(view)
        listen()
        isAccessibilityElement = true
        accessibilityIdentifier = "run-terrain"
        accessibilityLabel = TerrainText.label
        accessibilityCustomActions = [
            action("Turn left") { stage in stage.change { $0.turn -= .pi / 4 } },
            action("Turn right") { stage in stage.change { $0.turn += .pi / 4 } },
            action(TerrainText.whole) { stage in stage.goHome() },
        ]
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    // MARK: the scene

    /// Another look, or parts of the map turned off or on. The camera stays.
    func wear(_ new: TerrainParts) {
        guard new.id != parts.id else { return }
        parts = new
        build()
        show()
    }

    func paint(graded now: Bool) {
        guard now != graded else { return }
        graded = now
        lineRadius = 0
        show()
    }

    private func build() {
        let look = parts.look, scene = SCNScene(), root = scene.rootNode
        view.backgroundColor = look.paper
        accessibilityValue = nil

        let ground = SCNMaterial()
        ground.lightingModel = .lambert
        ground.diffuse.contents = parts.map.cgImage
        ground.diffuse.mipFilter = .linear
        ground.diffuse.maxAnisotropy = 16
        ground.diffuse.wrapS = .clamp
        ground.diffuse.wrapT = .clamp
        parts.shape.ground.materials = [ground]
        let side = SCNMaterial()
        side.lightingModel = .lambert
        side.diffuse.contents = look.side
        parts.shape.sides.materials = [side]
        root.addChildNode(SCNNode(geometry: parts.shape.ground))
        root.addChildNode(SCNNode(geometry: parts.shape.sides))
        root.addChildNode(run)
        lineRadius = 0

        let sky = SCNLight()
        sky.type = .ambient
        sky.intensity = look.sky
        let above = SCNNode()
        above.light = sky
        root.addChildNode(above)
        let lamp = SCNLight()
        lamp.type = .directional
        lamp.intensity = look.sun
        sun.light = lamp
        root.addChildNode(sun)

        let lens = SCNCamera()
        lens.projectionDirection = .vertical
        lens.fieldOfView = CGFloat(TerrainCamera.view * 180 / .pi)
        lens.zNear = 0.05
        lens.zFar = 200
        eye.camera = lens
        root.addChildNode(eye)

        names = model.labels.filter(look.shows).map { label in
            let image = Self.picture(of: label, look)
            let plane = SCNPlane(width: image.size.width, height: image.size.height)
            plane.materials = [Self.plain(image, seenThroughHills: true)]
            let node = SCNNode(geometry: plane)
            node.renderingOrder = 10
            node.isHidden = true
            root.addChildNode(node)
            return Name(label: label, size: image.size, node: node)
        }
        view.scene = scene
        view.pointOfView = eye
        let id = parts.id
        view.prepare([scene]) { _ in
            // The UI test takes its picture once everything is on the graphics chip.
            Task { @MainActor [weak self] in
                guard let self, self.parts.id == id else { return }
                self.accessibilityValue = "Drawn"
            }
        }
    }

    /// A colour or picture that no light changes.
    private static func plain(_ contents: Any, seenThroughHills: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = contents
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = !seenThroughHills
        return material
    }

    /// Everything where the camera now wants it.
    private func show() {
        guard let camera = camera?.above(model), width > 80, height > 80 else { return }
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        let facing = Self.facing(camera.turn, camera.tilt)
        eye.simdPosition = camera.position
        eye.simdOrientation = facing
        // A lamp over the viewer's left shoulder: the model turns under it, and
        // its hills stand out from every side.
        sun.simdOrientation = Self.facing(camera.turn - 1.75, 0.75)
        if camera.lineRadius != lineRadius { drawRun(camera.lineRadius) }

        let sizes = names.map { (width: Float($0.size.width), height: Float($0.size.height)) }
        let places = TerrainLabels.layout(names.map(\.label), sizes: sizes, camera: camera, model: model, width: width, height: height)
        for (name, place) in zip(names, places) {
            name.node.isHidden = place == nil
            guard let place else { continue }
            let point = TerrainCamera.pointSize(at: place.depth, height: height)
            name.node.simdScale = SIMD3<Float>(repeating: point)
            name.node.simdOrientation = facing
            // It stands on its place.
            name.node.simdPosition = name.label.at + camera.up * (Float(name.size.height) / 2 * point)
            name.node.opacity = place.hidden ? 0.35 : 1
        }
    }

    private static func facing(_ turn: Float, _ tilt: Float) -> simd_quatf {
        simd_quatf(angle: turn, axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: -tilt, axis: SIMD3<Float>(1, 0, 0))
    }

    /// Drawn after the ground and in this order, so an edge never covers the
    /// line: faint where a hill hides it, the edge, the line, its bands.
    private func drawRun(_ radius: Float) {
        lineRadius = radius
        run.childNodes.forEach { $0.removeFromParentNode() }
        func add(_ line: [[SIMD3<Float>]], _ thick: Float, _ colour: UIColor, seenThroughHills: Bool = false) {
            let geometry = TerrainShape.geometry(TerrainModel.tube(line, radius: thick, rise: radius))
            geometry.materials = [Self.plain(colour, seenThroughHills: seenThroughHills)]
            let node = SCNNode(geometry: geometry)
            node.renderingOrder = run.childNodes.count + 1
            run.addChildNode(node)
        }
        let look = parts.look, bands = graded ? model.bands : []
        let edge = bands.isEmpty ? look.edge : TerrainLook.plain(GradeBand.edge(dark: look.dark)) ?? look.edge
        // Behind a hill the bands are not told apart, so it is the grey one.
        let faint = bands.isEmpty ? look.line : TerrainLook.plain(GradeBand.flat.hex(dark: look.dark)) ?? look.line
        add(model.line, radius, faint.withAlphaComponent(0.28), seenThroughHills: true)
        add(model.line, radius * 1.75, edge)
        add(model.line, radius, look.line)
        for band in bands { add(band.line, radius, TerrainLook.plain(band.band.hex(dark: look.dark)) ?? look.line) }
    }

    // MARK: names

    private static func picture(of label: TerrainLabel, _ look: TerrainLook) -> UIImage {
        // Follows the text size of the phone, up to where names would cover the hills.
        let font = UIFontMetrics(forTextStyle: .caption1)
            .scaledFont(for: UIFont.systemFont(ofSize: 12, weight: .semibold), maximumPointSize: 19)
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        var text = label.text, plate: UIColor?, ink = look.text
        switch label.kind {
        case .end:
            // The line's own two colours always show on each other.
            plate = look.line
            ink = look.edge
        case .kilometre, .north: plate = look.raised
        case .summit: text += "\n▲"
        case .trail: ink = look.trail
        }
        let words: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: centred, .foregroundColor: ink]
        let written = text as NSString, options: NSStringDrawingOptions = [.usesLineFragmentOrigin]
        let measured = written.boundingRect(with: CGSize(width: font.pointSize * 10, height: 400), options: options, attributes: words, context: nil)
        let inner = CGSize(width: ceil(measured.width), height: ceil(measured.height))
        // Room for the rounded plate or the halo. All but a peak float a little
        // above their place.
        let padX: CGFloat = plate == nil ? 4 : 7, padY: CGFloat = plate == nil ? 3 : 2, lift: CGFloat = label.kind == .summit ? 0 : 5
        let tall = inner.height + padY * 2, wide = max(inner.width + padX * 2, tall)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: wide, height: tall + lift), format: format).image { _ in
            let place = CGRect(x: (wide - inner.width) / 2, y: padY, width: inner.width, height: inner.height)
            if let plate {
                let shape = UIBezierPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: wide - 1, height: tall - 1), cornerRadius: min(tall / 2, 11))
                plate.setFill()
                shape.fill()
                ink.setStroke()
                shape.lineWidth = 1
                if label.kind == .end { shape.stroke() }
            } else {
                var halo = words
                halo[.strokeColor] = look.raised
                halo[.foregroundColor] = look.raised
                halo[.strokeWidth] = -30
                written.draw(with: place, options: options, attributes: halo, context: nil)
            }
            written.draw(with: place, options: options, attributes: words, context: nil)
        }
    }

    // MARK: moving

    override func layoutSubviews() {
        super.layoutSubviews()
        view.frame = bounds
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
        guard clock == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        clock = link
    }

    @objc private func tick() {
        guard let move else {
            stop()
            return
        }
        let share = (CACurrentMediaTime() - move.start) / move.length
        camera = move.from.toward(move.to, Float(share))
        show()
        if share >= 1 { stop() }
    }

    private func stop() {
        move = nil
        // It holds this view until it is ended.
        clock?.invalidate()
        clock = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
    }

    /// The map's picture and the graphics memory go with the view.
    func close() {
        stop()
        names = []
        view.scene = nil
        parts.shape.ground.materials = []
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
        stop()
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
