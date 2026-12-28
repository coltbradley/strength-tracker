// Typed plan text lives in the window and nowhere else (the desk keeps no
// queue), so closing the window or quitting asks first while there is any.

import AppKit
import StrengthPresentation
import SwiftUI

/// The desks of every window, for the quit.
@MainActor final class OpenPlans {
    static let shared = OpenPlans()

    private struct Held { weak var desk: PlanDesk? }
    private var held: [Held] = []

    func add(_ desk: PlanDesk) {
        held.removeAll { $0.desk == nil }
        held.append(Held(desk: desk))
    }

    var hasUnsaved: Bool { held.contains { $0.desk?.hasUnsaved == true } }
}

@MainActor final class QuitGuard: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard OpenPlans.shared.hasUnsaved else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = PlanLeaving.quit
        alert.informativeText = PlanLeaving.message
        alert.addButton(withTitle: PlanLeaving.stay)
        alert.addButton(withTitle: PlanLeaving.quitYes).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

/// On the window's root: inside a pane its buttons would be off whenever
/// another pane shows (`kept`).
struct AsksBeforeClosing: ViewModifier {
    let plan: PlanDesk?

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.dismissalConfirmationDialog(PlanLeaving.close, shouldPresent: plan?.hasUnsaved == true) {
                Button(PlanLeaving.closeYes, role: .destructive) { plan?.letGo() }
                Button(PlanLeaving.stay, role: .cancel) {}
            } message: {
                Text(PlanLeaving.message)
            }
        } else {
            // macOS 14 cannot hold a window open: what was typed is sent instead.
            content.onDisappear { if let plan { Task { await plan.commitAll() } } }
        }
    }
}
