// "Report a problem" (ST-156), the PWA's ReportBugSheet: one question, and
// every detail that goes with it shown before it is sent.

import StrengthStore
import StrengthSync
import SwiftUI

struct ReportProblemView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Where they were, in the app's own words.
    let screen: String
    @State private var text = ""
    @State private var error: String?
    @State private var sent = false

    var body: some View {
        let rows = BugReport.rows(model.bugFacts(screen: screen))
        let count = text.unicodeScalars.count
        FormPage {
            if sent {
                Section {
                    Text("Report saved. It sends as soon as there’s a connection. Thank you.").accessibilityIdentifier("report-sent")
                    Button("Done") { dismiss() }
                }
            } else {
                Section {
                    TextField("What were you doing, and what happened instead?", text: $text, axis: .vertical)
                        .lineLimit(4...10)
                        .accessibilityIdentifier("report-text")
                } header: { FormHead("What went wrong?") } footer: { FormFoot {
                    Text("\(count) of \(BugReport.maxDetail) characters")
                        .foregroundStyle(count > BugReport.maxDetail ? Theme.danger : Theme.textDim)
                } }
                Section {
                    if let error { Text(error).foregroundStyle(Theme.danger) }
                    Button("Send report") { send(rows) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || count > BugReport.maxDetail)
                        .accessibilityIdentifier("report-send")
                }
                Section {
                    ForEach(rows) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.label).font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                            Text(r.value).font(Typeface.sans(15)).foregroundStyle(Theme.text)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: { FormHead("Sent with it") } footer: { FormFoot {
                    Text("This includes your account and workout ids. Workout names and errors may contain text you typed.")
                } }
            }
        }
        .navigationTitle("Report a problem")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    func send(_ rows: [BugReport.Row]) {
        guard let log = model.account?.log else { return }
        do {
            try BugReport.send(log, message: text, rows: rows)
            sent = true
            model.flush()
        } catch {
            self.error = (error as? SetWriteRefused)?.message ?? "Couldn’t save the report on this phone. Try again."
        }
    }
}

extension AppModel {
    func bugFacts(screen: String) -> BugFacts {
        var f = BugFacts()
        f.version = Bundle.main.versionString
        f.screen = screen
        f.unit = settings.unit.rawValue
        f.userId = account?.ownerId ?? "signed out"
        f.device = "\(Self.deviceModel) · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        f.workout = activeSession.map {
            .init(id: $0.id, label: $0.label, startedAt: ISOTime.date($0.startedAt) ?? Date())
        }
        f.online = isOnline
        f.queued = counts.pending
        f.failed = counts.dead
        f.held = counts.held
        f.syncState = "\(uploadStatus.state)"
        f.syncError = uploadStatus.lastError
        f.recentErrors = errors.log
        f.openedAt = openedAt
        return f
    }

    /// "iPhone17,1".
    private static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
