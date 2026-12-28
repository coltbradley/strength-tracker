// The little bug button: "Report a problem" from the screen it happened on.
// It lives in a bar, so it never lies over what someone reads or taps.

import SwiftUI

struct BugBarButton: View {
    /// Where they are, in the app's own words. Goes with the report.
    let screen: String
    @State private var isReporting = false

    var body: some View {
        Button("Report a problem", systemImage: "ladybug") { isReporting = true }
            .accessibilityIdentifier("bug-button-\(screen.lowercased())")
            .sheet(isPresented: $isReporting) { ReportSheet(screen: screen) }
    }
}

struct ReportSheet: View {
    let screen: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ReportProblemView(screen: screen)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

extension BugBarButton {
    /// In the app's own bars, which draw their icons themselves.
    var inBar: some View { buttonStyle(BarIconStyle()) }
}

private struct BarIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 18))
            .foregroundStyle(Theme.textDim)
            .frame(width: Theme.minTarget, height: Theme.minTarget)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
