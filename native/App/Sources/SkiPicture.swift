// A ski day on the painted map of its resort: made on this phone from the map's
// own files, kept as a picture, and shown on the day's page and full screen.
// What is painted is decided in StrengthPresentation (Painted/).

import CoreText
import CryptoKit
import StrengthPresentation
import StrengthUI
import SwiftUI
import UIKit

/// A finished picture and where the day's runs lie on it, in its pixels.
struct SkiPicture {
    let image: UIImage
    let day: [Int: [[CGPoint]]]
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

    /// Raised when the painting changes, so kept pictures are painted again.
    private static let version = 1
    /// Decoded, a picture is 25 MB.
    private static let kept = 2

    nonisolated private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ski-pictures", isDirectory: true)
    }

    static func key(_ route: RouteDrawing, _ folder: URL, _ signs: SkiSigns, _ look: PaintedLook) -> String {
        var hash = SHA256()
        let box = route.corners
        hash.update(data: Data("\(version) \(folder.pathComponents.suffix(2)) \(signs.rawValue) \(look.rawValue) \(box)".utf8))
        for leg in route.legs { hash.update(data: Data("\(leg.id) \(leg.kind.rawValue) \(leg.lines.map(\.count))".utf8)) }
        for line in route.lines { for p in line { withUnsafeBytes(of: (p.x, p.y)) { hash.update(bufferPointer: $0) } } }
        return hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func want(_ route: RouteDrawing, folder: URL, signs: SkiSigns, look: PaintedLook) {
        let key = Self.key(route, folder, signs, look)
        recent.removeAll { $0 == key }
        recent.append(key)
        while recent.count > Self.kept {
            let old = recent.removeFirst()
            if case .ready = states[old] { states[old] = nil }
        }
        guard states[key] == nil else { return }
        states[key] = .painting
        work[key] = Task {
            let made = await Task.detached(priority: .userInitiated) { () -> SkiPicture? in
                if let kept = Self.read(key) { return kept }
                return try? Self.paint(route, folder: folder, signs: signs, look: look, key: key)
            }.value
            guard !Task.isCancelled else { return }
            states[key] = made.map(State.ready) ?? .absent
            work[key] = nil
        }
    }

    /// Sign-out: the pictures say where the last person skied.
    func forget() throws {
        for w in work.values { w.cancel() }
        (states, work, recent) = ([:], [:], [])
        if FileManager.default.fileExists(atPath: Self.folder.path) { try FileManager.default.removeItem(at: Self.folder) }
    }

    // MARK: made and kept

    private struct Day: Codable { var lines: [Int: [[[Float]]]] }

    nonisolated private static func files(_ key: String) -> (URL, URL) {
        (folder.appendingPathComponent("\(key).jpg"), folder.appendingPathComponent("\(key).json"))
    }

    nonisolated private static func read(_ key: String) -> SkiPicture? {
        let (picture, lines) = files(key)
        guard let data = try? Data(contentsOf: lines), let day = try? JSONDecoder().decode(Day.self, from: data),
              let image = UIImage(contentsOfFile: picture.path)?.preparingForDisplay() else { return nil }
        return SkiPicture(image: image, day: points(day))
    }

    nonisolated private static func points(_ day: Day) -> [Int: [[CGPoint]]] {
        day.lines.mapValues { $0.map { $0.map { CGPoint(x: Double($0[0]), y: Double($0[1])) } } }
    }

    nonisolated private static func paint(_ route: RouteDrawing, folder: URL, signs: SkiSigns, look: PaintedLook, key: String) throws -> SkiPicture? {
        guard let scene = try PaintedScene(route, folder: folder, decode: { tile in try autoreleasepool { try TerrainImage.pixels(tile) } }) else { return nil }
        let map = scene.map(look, signs: signs, heights: { "\(Int($0.rounded()).formatted()) m" }, advance: { SceneType.advance(PaintedType.item(String($0), 100)) / 100 })
        guard let image = PaintedType.picture(map) else { return nil }
        let day = Day(lines: map.day.mapValues { $0.map { $0.map { [$0.x, $0.y] } } }), (file, lines) = files(key)
        // A picture that could not be kept is still shown.
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !Task.isCancelled, let jpeg = image.jpegData(compressionQuality: 0.9), let json = try? JSONEncoder().encode(day) {
            try? jpeg.write(to: file, options: .atomic)
            try? json.write(to: lines, options: .atomic)
        }
        return SkiPicture(image: image, day: points(day))
    }
}

/// Puts the ink on the painting, in the app's own type.
enum PaintedType {
    static func item(_ text: String, _ size: Float) -> WordItem { WordItem(text, size: size, weight: 800, edge: 0) }

    static func picture(_ map: PaintedMap) -> UIImage? {
        let w = map.width, h = map.height
        var pixels = map.pixels
        let image = pixels.withUnsafeMutableBytes { bytes -> CGImage? in
            guard let g = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            // Rows run down, as the painting's do.
            g.translateBy(x: 0, y: CGFloat(h))
            g.scaleBy(x: 1, y: -1)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            for ink in map.ink { put(ink, on: g) }
            return g.makeImage()
        }
        return image.map { UIImage(cgImage: $0) }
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
    static let look = "ski-picture-look"
}

/// The picture on the day's page, still, with one run brought out of it.
struct SkiPicturePreview: View {
    let picture: SkiPicture
    let picked: Int?

    var body: some View {
        let size = picture.image.size
        Image(uiImage: picture.image)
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
    }
}

/// The picture to move around and come close to.
struct SkiPictureStage: UIViewRepresentable {
    let picture: SkiPicture
    let picked: Int?

    func makeUIView(context: Context) -> SkiPictureBox { SkiPictureBox() }
    func updateUIView(_ view: SkiPictureBox, context: Context) { view.show(picture, picked: picked) }
}

final class SkiPictureBox: UIScrollView, UIScrollViewDelegate {
    private let image = UIImageView(), shade = CAShapeLayer(), edge = CAShapeLayer(), line = CAShapeLayer()
    private var framed = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        decelerationRate = .fast
        backgroundColor = UIColor(Theme.paper)
        addSubview(image)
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
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "Painted trail map of the resort with the day's runs"
        accessibilityIdentifier = "ski-picture"
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ picture: SkiPicture, picked: Int?) {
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
            framed = bounds.size
            // As large as the screen is high, so the names can be read at once.
            minimumZoomScale = min(bounds.width / size.width, bounds.height / size.height)
            maximumZoomScale = max(2, minimumZoomScale * 4)
            zoomScale = max(bounds.width / size.width, bounds.height / size.height)
            contentOffset = CGPoint(x: max(0, (contentSize.width - bounds.width) / 2), y: 0)
        }
        centre()
    }

    private func centre() {
        contentInset = UIEdgeInsets(top: max(0, (bounds.height - contentSize.height) / 2), left: max(0, (bounds.width - contentSize.width) / 2), bottom: 0, right: 0)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    @objc private func closer(_ tap: UITapGestureRecognizer) {
        let near = max(bounds.width / image.bounds.width, bounds.height / image.bounds.height) * 2
        guard zoomScale < near * 0.9 else { return setZoomScale(near / 2, animated: true) }
        let at = tap.location(in: image), size = CGSize(width: bounds.width / near, height: bounds.height / near)
        zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

/// The full screen's picture: still being painted, there, or not to be had.
struct SkiPictureGround: View {
    let route: RouteDrawing
    let folder: URL
    let signs: SkiSigns
    let picked: Int?
    @AppStorage(SkiChoice.look) private var look = PaintedLook.golden
    @State private var pictures = SkiPictures.shared

    var body: some View {
        Group {
            switch pictures.states[SkiPictures.key(route, folder, signs, look)] {
            case .ready(let picture): SkiPictureStage(picture: picture, picked: picked)
            case .absent:
                Text("The trail map could not be painted. The 2D map shows the day.").multilineTextAlignment(.center).padding(32)
            case .painting, nil: ProgressView { Text("Painting the resort") }
            }
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .task(id: look) { pictures.want(route, folder: folder, signs: signs, look: look) }
    }
}

/// Golden hour or Frost.
struct SkiPictureLook: View {
    @AppStorage(SkiChoice.look) private var look = PaintedLook.golden

    var body: some View {
        Menu {
            Picker("Trail map style", selection: $look) { ForEach(PaintedLook.allCases) { Text($0.label).tag($0) } }
        } label: {
            Label("Trail map style", systemImage: "paintpalette")
        }
        .accessibilityIdentifier("ski-picture-look")
    }
}
