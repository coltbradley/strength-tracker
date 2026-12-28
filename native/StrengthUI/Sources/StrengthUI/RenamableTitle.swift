// A run's or a ski day's title, with the way to change it where the app gives
// one. The Mac has no log to keep a rename in, so there it is only a title.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// The app's own sheet for an activity's id and its title as shown.
public typealias RenameSheetMaker = @MainActor @Sendable (_ id: String, _ title: String) -> AnyView

private struct RenameActivityKey: EnvironmentKey {
    static let defaultValue: RenameSheetMaker? = nil
}

extension EnvironmentValues {
    /// Set outside the navigation stack, like `routeMap`.
    public var renameActivity: RenameSheetMaker? {
        get { self[RenameActivityKey.self] }
        set { self[RenameActivityKey.self] = newValue }
    }
}

/// The pencil beside a name.
public struct RenamePencil: View {
    let action: () -> Void
    public init(_ action: @escaping () -> Void) { self.action = action }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "pencil").font(Words.strong).foregroundStyle(Theme.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Rename")
    }
}

struct RenamableTitle: View {
    let id: String
    let title: String
    @State private var isAsking = false
    @Environment(\.renameActivity) private var sheet

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title).font(Words.title).accessibilityAddTraits(.isHeader).accessibilityIdentifier("activity-title")
            if let sheet {
                RenamePencil { isAsking = true }
                    .accessibilityIdentifier("activity-rename")
                    .sheet(isPresented: $isAsking) { sheet(id, title) }
            }
        }
    }
}
#endif
