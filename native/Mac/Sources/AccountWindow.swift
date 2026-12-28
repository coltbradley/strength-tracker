// Shows an account's screens once its time zone is known, and keeps their
// "today" up with the clock (audit B-4; docs/rules/offline.md, "Calendar
// days"). The Mac's own zone is never used in its place: with no answer and
// nothing saved, the window says so.

import StrengthPresentation
import StrengthReads
import SwiftUI

struct AccountWindow<Content: View>: View {
    let reads: any AccountReads & NameReads
    @ViewBuilder let content: (TimeZone) -> Content

    @State private var zone: TimeZone?
    @State private var asked = false
    @State private var reload = 0

    var body: some View {
        Group {
            if let zone {
                content(zone).id(zone.identifier)
            } else if asked {
                ContentUnavailableView {
                    Label("Your time zone could not be loaded", systemImage: "clock.badge.questionmark")
                } description: {
                    Text("Without it this Mac cannot tell which day a session or a planned day belongs to.")
                } actions: {
                    Button("Try Again") { reload += 1 }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: .strengthRefresh)) { _ in reload += 1 }
        .task(id: reload) {
            let answer = AccountDay.zone(await reads.accountTimeZone())
            guard !Task.isCancelled else { return }
            if let answer { zone = answer }
            asked = true
        }
        // What the phone named: every title asks for it (GivenNames).
        .task(id: reload) { if let names = await reads.sessionNames() { GivenNames.current = GivenNames(sessions: names.value) } }
        .task(id: zone?.identifier) {
            // A window left open overnight: a new day reads everything again.
            guard let zone else { return }
            var day = AccountDay(Date(), zone)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                let now = AccountDay(Date(), zone)
                if now != day, !Task.isCancelled {
                    day = now
                    NotificationCenter.default.post(name: .strengthRefresh, object: nil)
                }
            }
        }
    }
}
