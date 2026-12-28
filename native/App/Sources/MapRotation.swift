// Turning the phone, for an open map alone. The app is upright everywhere else:
// the app delegate answers iOS with this one object's mask, and an open map
// takes a seat here while it is on screen. When it may turn is decided in
// StrengthPresentation (MapTurn).

import StrengthPresentation
import SwiftUI
import UIKit

@MainActor @Observable
final class MapRotation: NSObject {
    static let shared = MapRotation()

    /// A map is on top or was a moment ago: the pages behind it keep their upright size.
    private(set) var holdsPages = false
    @ObservationIgnored private var turn = MapTurn()
    @ObservationIgnored private var isListening = false

    private override init() { super.init() }

    /// What the app delegate tells iOS.
    var mask: UIInterfaceOrientationMask {
        switch turn.allowed {
        case .upright: .portrait
        case .sideways: .landscape
        case .any: .allButUpsideDown
        }
    }

    var isSideways: Bool { scenes.contains { $0.effectiveGeometry.interfaceOrientation.isLandscape } }

    func sit(_ id: UUID, turns: Bool) {
        turn.sit(id, turns: turns)
        listen(true)
        changed()
    }

    func leave(_ id: UUID) {
        turn.leave(id)
        if !turn.isOpen { listen(false) }
        changed()
    }

    private func changed() {
        if turn.isOnTop { holdsPages = true }
        apply()
        guard !turn.isOnTop, holdsPages else { return }
        Task {
            // Until the screen has turned back.
            try? await Task.sleep(for: .seconds(1))
            if !turn.isOnTop { holdsPages = false }
        }
    }

    /// The button on the map. It works with the phone's rotation lock on.
    func press() {
        turn.press(showing: isSideways ? .sideways : .upright, phone: Self.phone)
        apply()
    }

    /// A workout, or a check-in asked for from outside, is on screen.
    func block(_ isBlocked: Bool) {
        guard turn.isBlocked != isBlocked else { return }
        turn.isBlocked = isBlocked
        apply()
    }

    private var scenes: [UIWindowScene] { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene } }

    private func apply() {
        let mask = self.mask
        for scene in scenes {
            for window in scene.windows {
                var next = window.rootViewController
                while let now = next {
                    now.setNeedsUpdateOfSupportedInterfaceOrientations()
                    next = now.presentedViewController
                }
            }
            guard !mask.contains(Self.mask(scene.effectiveGeometry.interfaceOrientation)) else { continue }
            // Turns it at once, whatever the phone's lock says.
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                #if DEBUG
                print("the screen was not turned: \(error)")
                #endif
            }
        }
    }

    private static func mask(_ way: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch way {
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .portraitUpsideDown: .portraitUpsideDown
        default: .portrait
        }
    }

    // MARK: how the phone is held

    private static var phone: MapTurn.Way? {
        switch UIDevice.current.orientation {
        case .portrait: .upright
        case .landscapeLeft, .landscapeRight: .sideways
        default: nil
        }
    }

    private func listen(_ isOn: Bool) {
        guard isOn != isListening else { return }
        isListening = isOn
        if isOn {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            NotificationCenter.default.addObserver(self, selector: #selector(phoneTurned), name: UIDevice.orientationDidChangeNotification, object: nil)
        } else {
            NotificationCenter.default.removeObserver(self, name: UIDevice.orientationDidChangeNotification, object: nil)
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
    }

    @objc private func phoneTurned() {
        guard let way = Self.phone else { return }
        let before = turn.allowed
        turn.phoneTurned(to: way)
        if turn.allowed != before { apply() }
    }
}

/// A page keeps its upright size while a map over it is turned, so nothing on
/// it is laid out sideways and it is found again as it was left.
private struct StaysUpright: ViewModifier {
    @State private var upright = CGSize.zero

    func body(content: Content) -> some View {
        let held = MapRotation.shared.holdsPages && upright != .zero ? upright : nil
        content
            .frame(width: held?.width, height: held?.height, alignment: .topLeading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                let rotation = MapRotation.shared
                if !rotation.isSideways, !rotation.holdsPages || upright == .zero { upright = size }
            }
    }
}

extension View {
    /// For every page a map can be opened from.
    func staysUpright() -> some View { modifier(StaysUpright()) }
}
