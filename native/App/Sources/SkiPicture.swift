// A ski day on the painted map of its resort: made on this phone from the map's
// own files, kept as a picture, and shown on the day's page and full screen.
// What is painted is decided in StrengthPresentation (Painted/). Shared with the
// Mac app, whose own stage is in Mac/Sources/Maps.

import CoreText
import CryptoKit
import StrengthPresentation
import StrengthStyle
import StrengthUI
import SwiftUI

/// A finished picture and where the day's runs lie on it, in its pixels.
struct SkiPicture {
    let key: String
    let image: PlatformImage
    let day: [Int: [[CGPoint]]]
    let way: PaintedWay
    /// "Frost, without Peaks", for VoiceOver.
    let name: String
}

@MainActor @Observable final class SkiPictures {
    static let shared = SkiPictures()

    enum State {
        case painting
        case ready(SkiPicture)
        /// No resort here, or its files could not be read: the flat map is shown.
        case absent
    }

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var work: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var recent: [String] = []
    /// The landscape in use, so that a switch draws on it at once.
    @ObservationIgnored private var landscape: (key: String, made: Task<Landscape?, Never>)?

    /// Raised when the painting changes, so kept pictures are painted again.
    nonisolated private static let version = 5
    /// Decoded, a picture is 25 MB.
    private static let kept = 2

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ski-pictures", isDirectory: true)
    }

    /// The state to show: while a changed picture is made, the one before it.
    func shown(_ key: String, else last: SkiPicture?) -> State {
        let state = states[key] ?? .painting
        if case .painting = state, let last { return .ready(last) }
        return state
    }

    static func key(_ route: RouteDrawing, _ folder: URL, _ signs: SkiSigns, _ look: PaintedLook, _ off: Set<PaintedPart>, _ tint: TintKind? = nil) -> String {
        "\(landscapeKey(route, folder, signs, look)) \(PaintedPart.write(off)) \(tint?.rawValue ?? "")"
    }

    private static func landscapeKey(_ route: RouteDrawing, _ folder: URL, _ signs: SkiSigns, _ look: PaintedLook) -> String {
        // The summits' heights are painted in. Pictures from before there was a choice are metric, and stay good.
        let unit = EnduranceText.unit.rawValue
        let text = "\(version) \(folder.pathComponents.suffix(2)) \(signs.rawValue) \(look.rawValue) \(digest(of: route))" + (unit == "km" ? "" : " \(unit)")
        return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Asked for on every step of the playhead: the last day is remembered, and
    /// a day still held compares as the same one without reading its points.
    private static var lastDigest: (route: RouteDrawing, digest: String)?

    private static func digest(of route: RouteDrawing) -> String {
        if let last = lastDigest, last.route == route { return last.digest }
        var hash = SHA256()
        hash.update(data: Data("\(route.corners)".utf8))
        for leg in route.legs { hash.update(data: Data("\(leg.id) \(leg.kind.rawValue) \(leg.lines.map(\.count))".utf8)) }
        for line in route.lines { for p in line { withUnsafeBytes(of: (p.x, p.y)) { hash.update(bufferPointer: $0) } } }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        lastDigest = (route, digest)
        return digest
    }

    func want(_ route: RouteDrawing, folder: URL, signs: SkiSigns, look: PaintedLook, off: Set<PaintedPart>, tint: RouteTint? = nil) {
        let ground = Self.landscapeKey(route, folder, signs, look), key = Self.key(route, folder, signs, look, off, tint?.kind)
        recent.removeAll { $0 == key }
        recent.append(key)
        while recent.count > Self.kept {
            let old = recent.removeFirst()
            if case .ready = states[old] { states[old] = nil }
            // Switched past before it was made.
            if let left = work.removeValue(forKey: old) {
                left.cancel()
                states[old] = nil
            }
        }
        guard states[key] == nil else { return }
        states[key] = .painting
        let landscape: Task<Landscape?, Never>
        if let now = self.landscape, now.key == ground {
            landscape = now.made
        } else {
            let unit = EnduranceText.unit
            landscape = Task.detached(priority: .userInitiated) {
                if let kept = Self.read(ground) { return kept }
                return try? Self.paint(route, folder: folder, signs: signs, look: look, key: ground, heights: { unit.height($0) })
            }
            self.landscape = (ground, landscape)
        }
        let without = PaintedPart.allCases.filter(off.contains).map(\.label)
        let name = look.label + (without.isEmpty ? "" : ", without \(without.joined(separator: ", "))")
        work[key] = Task {
            let made = await Task.detached(priority: .userInitiated) { () -> SkiPicture? in
                guard let on = await landscape.value else { return nil }
                return PaintedType.picture(on.image, on.way.shown(on.marks, off: off, tint: tint, strands: route.strands), front: on.front)
                    .map { SkiPicture(key: key, image: $0, day: Self.points(on.day), way: on.way, name: name) }
            }.value
            guard !Task.isCancelled else { return }
            states[key] = made.map(State.ready) ?? .absent
            work[key] = nil
        }
    }

    var isPainting: Bool { !work.isEmpty }

    /// Frees the room; a picture on show stays until its page is left.
    nonisolated static func removeFiles() throws {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return }
        for file in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) { try files.removeItem(at: file) }
    }

    /// Sign-out: the pictures say where the last person skied.
    func forget() throws {
        for w in work.values { w.cancel() }
        landscape?.made.cancel()
        (states, work, recent, landscape) = ([:], [:], [], nil)
        if FileManager.default.fileExists(atPath: Self.folder.path) { try FileManager.default.removeItem(at: Self.folder) }
    }

    // MARK: made and kept

    /// The painting without anything drawn on it, and all that can be.
    /// A picture never changes once it is made.
    private struct Landscape: @unchecked Sendable {
        var image: CGImage
        /// What stands before the day's line.
        var front: CGImage?
        var marks: [PaintedMark]
        var day: [Int: [[SIMD2<Float>]]]
        var way: PaintedWay
    }

    private struct Drawn: Codable {
        var marks: [PaintedMark]
        var day: [Int: [[SIMD2<Float>]]]
        var way: PaintedWay
    }

    nonisolated private static func files(_ key: String) -> (URL, URL, URL) {
        (folder.appendingPathComponent("\(key).jpg"), folder.appendingPathComponent("\(key).json"), folder.appendingPathComponent("\(key).front"))
    }

    nonisolated private static func read(_ key: String) -> Landscape? {
        let (picture, drawn, before) = files(key)
        guard let data = try? Data(contentsOf: drawn), let on = try? JSONDecoder().decode(Drawn.self, from: data),
              let image = PlatformImage(contentsOfFile: picture.path)?.cgImage,
              let front = try? (Data(contentsOf: before) as NSData).decompressed(using: .lz4) as Data else { return nil }
        return Landscape(image: image, front: PaintedType.mask(front, image.width, image.height), marks: on.marks, day: on.day, way: on.way)
    }

    nonisolated private static func points(_ day: [Int: [[SIMD2<Float>]]]) -> [Int: [[CGPoint]]] {
        day.mapValues { $0.map { $0.map { CGPoint(x: Double($0.x), y: Double($0.y)) } } }
    }

    nonisolated private static func paint(_ route: RouteDrawing, folder: URL, signs: SkiSigns, look: PaintedLook, key: String, heights: (Double) -> String) throws -> Landscape? {
        guard let scene = try PaintedScene(route, folder: folder, decode: { tile in try autoreleasepool { try TerrainImage.pixels(tile) } }) else { return nil }
        let map = scene.map(look, signs: signs, heights: heights, advance: { SceneType.advance(PaintedType.item(String($0), 100)) / 100 })
        guard let image = PaintedType.landscape(map) else { return nil }
        let (file, drawn, before) = files(key), front = Data(map.front)
        // A picture that could not be kept is still shown.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !Task.isCancelled, let jpeg = PlatformImage(cgImage: image).jpegData(compressionQuality: 0.92),
           let json = try? JSONEncoder().encode(Drawn(marks: map.marks, day: map.day, way: map.way)) {
            try? jpeg.write(to: file, options: .atomic)
            try? json.write(to: drawn, options: .atomic)
            try? (front as NSData).compressed(using: .lz4).write(to: before, options: .atomic)
        }
        return Landscape(image: image, front: PaintedType.mask(front, map.width, map.height), marks: map.marks, day: map.day, way: map.way)
    }
}

/// Puts the ink on the painting, in the app's own type.
enum PaintedType {
    static func item(_ text: String, _ size: Float) -> WordItem { WordItem(text, size: size, weight: 800, edge: 0) }

    static func landscape(_ map: PaintedMap) -> CGImage? {
        guard let data = CGDataProvider(data: Data(map.pixels) as CFData) else { return nil }
        return CGImage(width: map.width, height: map.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: map.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Where a picture is let through: a byte a pixel.
    static func mask(_ bytes: Data, _ w: Int, _ h: Int) -> CGImage? {
        guard bytes.count == w * h, let data = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// `front` is what stands before the day's line, painted again once the line is drawn.
    static func picture(_ landscape: CGImage, _ marks: [PaintedMark], front: CGImage?) -> PlatformImage? {
        let w = landscape.width, h = landscape.height
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: w, height: h)
        g.draw(landscape, in: whole)
        // The marks' rows run down, as the painting's do.
        g.translateBy(x: 0, y: CGFloat(h))
        g.scaleBy(x: 1, y: -1)
        g.setLineCap(.round)
        g.setLineJoin(.round)
        let line = marks.lastIndex { $0.part == .day }
        for (i, mark) in marks.enumerated() {
            put(mark.ink, on: g)
            guard i == line, let front else { continue }
            g.saveGState()
            g.translateBy(x: 0, y: CGFloat(h))
            g.scaleBy(x: 1, y: -1)
            g.clip(to: whole, mask: front)
            g.draw(landscape, in: whole)
            g.restoreGState()
        }
        return g.makeImage().map { PlatformImage(cgImage: $0) }
    }

    private static func colour(_ hex: String, _ strength: Float = 1) -> CGColor {
        let c = SkiSign.colour(hex) ?? .zero
        return CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: CGFloat(strength))
    }

    private static func put(_ ink: PaintedInk, on g: CGContext) {
        func point(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: Double(p.x), y: Double(p.y)) }
        switch ink {
        case .line(let points, let width, let hex, let strength):
            g.setStrokeColor(colour(hex, strength))
            g.setLineWidth(CGFloat(width))
            g.addLines(between: points.map(point))
            g.strokePath()
        case .shape(let points, let hex, let strength):
            g.setFillColor(colour(hex, strength))
            g.addLines(between: points.map(point))
            g.closePath()
            g.fillPath()
        case .word(let letters, let size, let hex, let halo):
            let word = CGMutablePath()
            for l in letters {
                let one = item(l.text, size), wide = CGFloat(SceneType.advance(one))
                // The middle of a capital stands on the letter's place.
                let shape = SceneType.path(one, at: CGPoint(x: -wide / 2, y: CGFloat(size) * 0.35))
                word.addPath(shape, transform: CGAffineTransform(translationX: CGFloat(l.at.x), y: CGFloat(l.at.y)).rotated(by: CGFloat(l.turn)))
            }
            if halo > 0 {
                g.setStrokeColor(colour(SkiSign.edge))
                g.setLineWidth(CGFloat(halo) * 2)
                g.addPath(word)
                g.strokePath()
            }
            g.setFillColor(colour(hex))
            g.addPath(word)
            g.fillPath()
        }
    }
}

// MARK: shown

enum SkiChoice {
    static let look = "ski-picture-look", off = "ski-picture-off"
    static let usuallyOff = PaintedPart.write(PaintedPart.usuallyOff)
}

/// The picture on the day's page, still, with one run brought out of it.
struct SkiPicturePreview: View {
    let picture: SkiPicture
    let picked: Int?
    let here: RouteDrawing.Point?

    private static func image(_ image: PlatformImage) -> Image {
        #if os(iOS)
        Image(uiImage: image)
        #else
        Image(nsImage: image)
        #endif
    }

    var body: some View {
        let size = picture.image.size, place = here.flatMap(picture.way.place)
        Self.image(picture.image)
            .resizable()
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .overlay {
                if let lines = picked.flatMap({ picture.day[$0] }), !lines.isEmpty {
                    Canvas { g, box in
                        let k = box.width / size.width
                        g.fill(Path(CGRect(origin: .zero, size: box)), with: .color(.black.opacity(0.4)))
                        let path = Path { p in for l in lines { p.addLines(l.map { CGPoint(x: $0.x * k, y: $0.y * k) }) } }
                        g.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        g.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .overlay {
                if let place {
                    GeometryReader { box in
                        let k = box.size.width / size.width
                        Circle()
                            .fill(Theme.accent.opacity(place.isSeen ? 1 : 0.2))
                            .stroke(.white, lineWidth: 3)
                            .frame(width: 16, height: 16)
                            .shadow(radius: 2)
                            .position(x: CGFloat(place.at.x) * k, y: CGFloat(place.at.y) * k)
                    }
                    .allowsHitTesting(false)
                }
            }
    }
}

#if os(iOS)
/// The picture to move around and come close to.
struct SkiPictureStage: UIViewRepresentable {
    let picture: SkiPicture
    let picked: Int?
    let here: RouteDrawing.Point?
    let tapped: () -> Void

    func makeUIView(context: Context) -> SkiPictureBox { SkiPictureBox() }
    func updateUIView(_ view: SkiPictureBox, context: Context) {
        view.tapped = tapped
        view.show(picture, picked: picked)
        view.mark(here.flatMap(picture.way.place))
    }
}

final class SkiPictureBox: UIScrollView, UIScrollViewDelegate {
    private let image = UIImageView(), shade = CAShapeLayer(), edge = CAShapeLayer(), line = CAShapeLayer()
    /// One tap; two come closer.
    var tapped: (() -> Void)?
    private var framed = CGSize.zero
    /// As it was first shown, and where it was last moved to, in a window of `framed`.
    private var first: (zoom: CGFloat, offset: CGPoint)?
    private var last = CGPoint.zero
    private let dot = PlayheadDot()
    private var marked: (at: CGPoint, isSeen: Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        backgroundColor = UIColor(Theme.paper)
        addSubview(image)
        addSubview(dot)
        for l in [shade, edge, line] {
            l.fillColor = nil
            l.lineCap = .round
            l.lineJoin = .round
            image.layer.addSublayer(l)
        }
        shade.fillColor = UIColor.black.withAlphaComponent(0.4).cgColor
        edge.strokeColor = UIColor.white.cgColor
        edge.lineWidth = 26
        line.strokeColor = UIColor(Theme.accent).cgColor
        line.lineWidth = 15
        let twice = UITapGestureRecognizer(target: self, action: #selector(closer))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
        let once = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        once.require(toFail: twice)
        addGestureRecognizer(once)
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "Painted trail map of the resort with the day's runs"
        accessibilityIdentifier = "ski-picture"
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func mark(_ place: (at: SIMD2<Float>, isSeen: Bool)?) {
        let new = place.map { (at: CGPoint(x: Double($0.at.x), y: Double($0.at.y)), isSeen: $0.isSeen) }
        guard new?.at != marked?.at || new?.isSeen != marked?.isSeen else { return }
        marked = new
        putDot()
        guard let new, framed != .zero, !isTracking else { return }
        // Come close, the playhead takes the picture along.
        let at = CGPoint(x: new.at.x * zoomScale, y: new.at.y * zoomScale), room = bounds.insetBy(dx: bounds.width * 0.2, dy: bounds.height * 0.2)
        var to = contentOffset
        to.x += at.x - min(room.maxX, max(room.minX, at.x))
        to.y += at.y - min(room.maxY, max(room.minY, at.y))
        to = kept(to)
        if to != contentOffset { contentOffset = to }
    }

    /// Never past the picture's edges.
    private func kept(_ to: CGPoint) -> CGPoint {
        CGPoint(x: max(-contentInset.left, min(to.x, max(-contentInset.left, contentSize.width - bounds.width))),
                y: max(-contentInset.top, min(to.y, max(-contentInset.top, contentSize.height - bounds.height))))
    }

    /// The same size however close the picture is.
    private func putDot() {
        dot.put(marked.map { CGPoint(x: $0.at.x * zoomScale, y: $0.at.y * zoomScale) }, isSeen: marked?.isSeen ?? false)
    }

    func show(_ picture: SkiPicture, picked: Int?) {
        accessibilityValue = picture.name
        if image.image !== picture.image {
            let isNew = image.image?.size != picture.image.size
            image.image = picture.image
            if isNew {
                zoomScale = 1
                image.frame = CGRect(origin: .zero, size: picture.image.size)
                contentSize = picture.image.size
                framed = .zero
                setNeedsLayout()
            }
        }
        let lines = picked.flatMap { picture.day[$0] } ?? [], path = CGMutablePath()
        for l in lines { path.addLines(between: l) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.path = lines.isEmpty ? nil : CGPath(rect: CGRect(origin: .zero, size: picture.image.size), transform: nil)
        edge.path = path
        line.path = path
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = image.image?.size, bounds.width > 0, bounds.height > 0 else { return }
        if framed != bounds.size {
            // Another window, turned or full screen: what was in its middle stays there, as close as it was.
            let wasMoved = first.map { abs($0.zoom - zoomScale) > 0.001 || hypot($0.offset.x - last.x, $0.offset.y - last.y) > 1 } ?? false
            let hold = framed != .zero && wasMoved ? PictureHold(picture: size, window: framed, zoom: zoomScale, offset: last) : nil
            framed = bounds.size
            minimumZoomScale = min(bounds.width / size.width, bounds.height / size.height)
            maximumZoomScale = max(2, minimumZoomScale * 4)
            if let hold {
                let to = hold.placed(size, in: bounds.size)
                zoomScale = min(maximumZoomScale, max(minimumZoomScale, to.zoom))
                centre()
                contentOffset = kept(to.offset)
            } else {
                // As large as the screen is high, so the names can be read at once.
                zoomScale = PictureHold.filling(size, bounds.size)
                contentOffset = CGPoint(x: max(0, (contentSize.width - bounds.width) / 2), y: 0)
                first = (zoomScale, contentOffset)
            }
            last = contentOffset
        }
        centre()
        putDot()
    }

    private func centre() {
        contentInset = UIEdgeInsets(top: max(0, (bounds.height - contentSize.height) / 2), left: max(0, (bounds.width - contentSize.width) / 2), bottom: 0, right: 0)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { NotificationCenter.default.post(name: .mapMoved, object: nil) }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { NotificationCenter.default.post(name: .mapMoved, object: nil) }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Not what the system makes of the offset while the window changes.
        if framed == bounds.size { last = contentOffset }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centre()
        putDot()
    }

    @objc private func tappedOnce() { tapped?() }

    @objc private func closer(_ tap: UITapGestureRecognizer) {
        let near = max(bounds.width / image.bounds.width, bounds.height / image.bounds.height) * 2
        guard zoomScale < near * 0.9 else { return setZoomScale(near / 2, animated: true) }
        let at = tap.location(in: image), size = CGSize(width: bounds.width / near, height: bounds.height / near)
        zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
#endif

/// The full screen's picture: still being painted, there, or not to be had.
struct SkiPictureGround: View {
    let route: RouteDrawing
    let folder: URL
    let signs: SkiSigns
    let picked: Int?
    let here: RouteDrawing.Point?
    /// The route's colours, drawn under the names.
    var tint: RouteTint?
    #if os(iOS)
    /// A tap on the map, also while it is still being painted.
    let tapped: () -> Void
    #endif
    @AppStorage(SkiChoice.look) private var look = PaintedLook.golden
    @AppStorage(SkiChoice.off) private var off = SkiChoice.usuallyOff
    @State private var pictures = SkiPictures.shared
    /// The last picture that was ready, shown while the next one is made.
    @State private var last: SkiPicture?

    #if os(iOS)
    private static let instead = "The 2D map shows the day."
    #else
    private static let instead = "The 3D view shows the day."
    #endif

    var body: some View {
        let key = SkiPictures.key(route, folder, signs, look, PaintedPart.read(off), tint?.kind)
        Group {
            switch pictures.shown(key, else: last) {
            case .ready(let picture):
                stage(picture)
                    .overlay {
                        if picture.key != key { ProgressView().controlSize(.large).padding(Tokens.s8).background(Theme.raised.opacity(0.9), in: Circle()).allowsHitTesting(false) }
                    }
                    .onChange(of: picture.key, initial: true) { last = picture }
            case .absent:
                waits { Text("The trail map could not be painted. \(Self.instead)").multilineTextAlignment(.center).padding(32) }
            case .painting:
                waits { ProgressView { Text("Painting the resort") } }
            }
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .task(id: key) { pictures.want(route, folder: folder, signs: signs, look: look, off: PaintedPart.read(off), tint: tint) }
    }

    private func stage(_ picture: SkiPicture) -> SkiPictureStage {
        #if os(iOS)
        SkiPictureStage(picture: picture, picked: picked, here: here, tapped: tapped)
        #else
        SkiPictureStage(picture: picture, picked: picked, here: here)
        #endif
    }

    private func waits(@ViewBuilder _ words: () -> some View) -> some View {
        #if os(iOS)
        words()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: tapped)
        #else
        words()
        #endif
    }
}

/// Golden hour or Frost, and what is drawn on it; remembered on this device.
struct SkiPictureChoices: View {
    @AppStorage(SkiChoice.look) private var look = PaintedLook.golden
    @AppStorage(SkiChoice.off) private var saved = SkiChoice.usuallyOff

    var body: some View {
        let off = PaintedPart.read(saved)
        VStack(alignment: .leading, spacing: Tokens.s8) {
            HStack {
                Text("Trail map style")
                Spacer()
                Picker("Trail map style", selection: $look) { ForEach(PaintedLook.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.menu)
                    .tint(Theme.text)
                    .accessibilityIdentifier("ski-picture-look")
            }
            .frame(minHeight: Theme.minTarget)
            VStack(spacing: 0) {
                ForEach(PaintedPart.allCases) { part in
                    Toggle(part.label, isOn: shown(part))
                        .frame(minHeight: Theme.minTarget)
                        .disabled(part == .chairs && off.contains(.lifts))
                        .accessibilityIdentifier("ski-part-\(part.rawValue)")
                }
            }
            .cardStyle()
            HStack {
                Text("Remembered on this \(MapHome.device).").font(Typeface.sans(13, relativeTo: .footnote)).foregroundStyle(Theme.textDim)
                Spacer()
                if off != PaintedPart.usuallyOff {
                    Button("Back to the usual") { saved = SkiChoice.usuallyOff }
                        .buttonStyle(LinkButtonStyle())
                        .accessibilityIdentifier("ski-parts-usual")
                }
            }
        }
        .font(Typeface.sans(16))
        .foregroundStyle(Theme.text)
    }

    private func shown(_ part: PaintedPart) -> Binding<Bool> {
        Binding(get: { PaintedPart.shows(part, off: PaintedPart.read(saved)) }, set: { on in
            var now = PaintedPart.read(saved)
            if on { now.remove(part) } else { now.insert(part) }
            saved = PaintedPart.write(now)
        })
    }
}

#if os(iOS)
/// Half the screen, so the map changes in sight.
struct SkiPictureSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { SkiPictureChoices().padding(Theme.gutter) }
                .accessibilityIdentifier("ski-picture-sheet")
                .background(Theme.paper)
                .navigationTitle("Trail map")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
}
#endif
