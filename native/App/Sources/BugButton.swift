// The little bug button: "Report a problem" from the screen it happened on. It
// lies over content, so it can be moved: hold it, then drag. It rests at a side,
// at the same share of the height on every screen. Never over the workout's dock.

import StrengthCore
import SwiftUI

struct BugButton: ViewModifier {
    /// Where they are, in the app's own words. Goes with the report.
    let screen: String

    @AppStorage private var isLeft: Bool
    @AppStorage private var height: Double
    @State private var isReporting = false
    /// Ends by itself, also when the system takes the finger away.
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var drag: CGSize?

    private static let size = Tokens.tapMin
    /// UI tests tap what lies beneath it, so there it shows only when asked for.
    private static let isShown = !AppModel.isUITest || ProcessInfo.processInfo.arguments.contains("-bug-button")

    /// A workout has its keys on the right, so there it starts on the left and
    /// keeps a place of its own.
    init(screen: String, startsLeft: Bool) {
        self.screen = screen
        let place = startsLeft ? "-workout" : ""
        _isLeft = AppStorage(wrappedValue: startsLeft, "bug-button-left\(place)")
        _height = AppStorage(wrappedValue: 0.66, "bug-button-height\(place)")
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if Self.isShown {
                    GeometryReader { box in button.position(place(in: box.size)).gesture(moves(in: box.size)) }
                }
            }
            .sheet(isPresented: $isReporting) {
                NavigationStack {
                    ReportProblemView(screen: screen)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { isReporting = false } } }
                }
            }
    }

    private var button: some View {
        Image(systemName: "ladybug")
            .font(.system(size: 18))
            .foregroundStyle(Theme.textDim)
            .frame(width: Self.size, height: Self.size)
            .background(Theme.raised.opacity(drag == nil ? 0.85 : 1), in: Circle())
            .overlay(Circle().strokeBorder(drag == nil ? Theme.rule : Theme.accent, lineWidth: 1))
            .scaleEffect(drag == nil ? 1 : 1.15)
            .contentShape(Circle())
            .onTapGesture { isReporting = true }
            .accessibilityElement()
            .accessibilityLabel("Report a problem")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isReporting = true }
            .accessibilityIdentifier("bug-button")
    }

    private func rest(in box: CGSize) -> CGPoint {
        let edge = Self.size / 2 + 6, room = max(0, box.height - 2 * edge)
        return CGPoint(x: isLeft ? edge : box.width - edge, y: edge + room * min(1, max(0, height)))
    }

    private func place(in box: CGSize) -> CGPoint {
        let at = rest(in: box)
        return CGPoint(x: at.x + (drag?.width ?? 0), y: at.y + (drag?.height ?? 0))
    }

    /// Held first, so a scroll that begins on it is not taken for a move.
    private func moves(in box: CGSize) -> some Gesture {
        LongPressGesture(minimumDuration: 0.4)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($drag) { step, drag, _ in
                if case .second(true, let move) = step { drag = move?.translation ?? .zero }
            }
            .onEnded { step in
                guard case .second(true, let move?) = step else { return }
                let from = rest(in: box), edge = Self.size / 2 + 6, room = max(1, box.height - 2 * edge)
                isLeft = from.x + move.translation.width < box.width / 2
                height = Double(min(1, max(0, (from.y + move.translation.height - edge) / room)))
            }
    }
}

/// The same, in a bar: for a map, which nothing should lie on.
struct BugBarButton: View {
    let screen: String
    @State private var isReporting = false

    var body: some View {
        Button("Report a problem", systemImage: "ladybug") { isReporting = true }
            .sheet(isPresented: $isReporting) {
                NavigationStack {
                    ReportProblemView(screen: screen)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { isReporting = false } } }
                }
            }
    }
}

extension View {
    func bugButton(_ screen: String, startsLeft: Bool = false) -> some View {
        modifier(BugButton(screen: screen, startsLeft: startsLeft))
    }
}
