// The painted trail map under the pointer: drag or scroll to move, pinch or a
// mouse wheel to come closer, double-click for closer and back. Where it is
// and how far it goes is PictureWindow's.

import AppKit
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct SkiPictureStage: View {
    let picture: SkiPicture
    let picked: Int?
    let here: RouteDrawing.Point?
    @State private var window = PictureWindow(picture: .zero)

    var body: some View {
        GeometryReader { box in
            SkiPicturePreview(picture: picture, picked: picked, here: here)
                .frame(width: max(1, window.size.width), height: max(1, window.size.height))
                .offset(x: window.corner.x, y: window.corner.y)
                .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
                .clipped()
                .overlay { PointerPad(moved: { window.move(x: $0, y: $1) }, zoomed: { window.zoom(by: $0, at: $1) }, twice: closer) }
                .onChange(of: box.size, initial: true) { _, size in window.resize(to: size) }
                .onChange(of: picture.image.size, initial: true) { _, size in
                    if size != window.picture { window = PictureWindow(picture: size, box: box.size) }
                }
                .onChange(of: here) { _, at in
                    guard let place = at.flatMap(picture.way.place), !window.isWhole else { return }
                    window.follow(CGPoint(x: Double(place.at.x), y: Double(place.at.y)))
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Painted trail map of the resort with the day's runs")
        .accessibilityValue(picture.name)
        .accessibilityIdentifier("ski-picture")
    }

    private func closer(_ at: CGPoint) {
        if window.isWhole { window.zoom(by: 2.5, at: at) } else { window.whole() }
    }
}

/// What SwiftUI does not tell of the pointer: the wheel, and where a pinch is.
struct PointerPad: NSViewRepresentable {
    let moved: @MainActor (Double, Double) -> Void
    let zoomed: @MainActor (Double, CGPoint) -> Void
    let twice: @MainActor (CGPoint) -> Void

    func makeNSView(context: Context) -> Pad { Pad(frame: .zero) }
    func updateNSView(_ view: Pad, context: Context) { view.told = self }

    final class Pad: NSView {
        var told: PointerPad?

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        private func at(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

        override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { told?.twice(at(event)) } }
        override func mouseDragged(with event: NSEvent) { told?.moved(Double(event.deltaX), Double(event.deltaY)) }
        override func magnify(with event: NSEvent) { told?.zoomed(max(0.2, 1 + Double(event.magnification)), at(event)) }

        override func scrollWheel(with event: NSEvent) {
            if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
                told?.moved(Double(event.scrollingDeltaX), Double(event.scrollingDeltaY))
            } else {
                told?.zoomed(exp(Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.06)), at(event))
            }
        }
    }
}
