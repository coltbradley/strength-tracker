// Moving around a picture larger than its window, in the window's points: the
// trail map on the Mac. The picture never leaves the window empty beside it
// when it could fill it, and stands in the middle when it cannot.

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public struct PictureWindow: Equatable, Sendable {
    public private(set) var picture: CGSize
    public private(set) var box: CGSize
    /// Points of the window to one of the picture.
    public private(set) var scale: Double
    /// Where the picture's top left corner lies in the window.
    public private(set) var corner: CGPoint

    public init(picture: CGSize, box: CGSize = .zero) {
        self.picture = picture
        self.box = box
        scale = 1
        corner = .zero
        whole()
    }

    /// The scale at which all of it is in sight.
    public var fit: Double {
        guard picture.width > 0, picture.height > 0, box.width > 0, box.height > 0 else { return 1 }
        return min(box.width / picture.width, box.height / picture.height)
    }

    public var size: CGSize { CGSize(width: picture.width * scale, height: picture.height * scale) }
    public var isWhole: Bool { scale <= fit * 1.001 }

    public mutating func whole() {
        scale = fit
        settle()
    }

    /// The window changed: what was in its middle stays there, or all of it stays in sight.
    public mutating func resize(to new: CGSize) {
        guard new != box else { return }
        let wasWhole = isWhole, x = (box.width / 2 - corner.x) / scale, y = (box.height / 2 - corner.y) / scale
        box = new
        if wasWhole { return whole() }
        scale = min(closest, max(fit, scale))
        corner = CGPoint(x: new.width / 2 - x * scale, y: new.height / 2 - y * scale)
        settle()
    }

    public mutating func move(x: Double, y: Double) {
        corner = CGPoint(x: corner.x + x, y: corner.y + y)
        settle()
    }

    /// What is under `at` stays under it.
    public mutating func zoom(by: Double, at: CGPoint) {
        guard by > 0, by.isFinite else { return }
        let new = min(closest, max(fit, scale * by)), k = new / scale
        corner = CGPoint(x: at.x - (at.x - corner.x) * k, y: at.y - (at.y - corner.y) * k)
        scale = new
        settle()
    }

    /// A place of the picture, in its own points, is brought into the middle part of the window.
    public mutating func follow(_ place: CGPoint) {
        let x = corner.x + place.x * scale, y = corner.y + place.y * scale
        let nearX = min(box.width * 0.8, max(box.width * 0.2, x)), nearY = min(box.height * 0.8, max(box.height * 0.2, y))
        if nearX != x || nearY != y { move(x: nearX - x, y: nearY - y) }
    }

    private var closest: Double { max(2, fit * 4) }

    private mutating func settle() {
        func edge(_ at: Double, _ long: Double, _ room: Double) -> Double { long <= room ? (room - long) / 2 : min(0, max(room - long, at)) }
        corner = CGPoint(x: edge(corner.x, size.width, box.width), y: edge(corner.y, size.height, box.height))
    }
}
