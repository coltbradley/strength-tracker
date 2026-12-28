// "Connect an assistant" (ST-79): this build's own MCP address and the steps.
// The words are StrengthSync's AssistantConnection. No token is shown or made:
// the assistant opens the server's sign-in page.

import StrengthSync
import SwiftUI

extension AppModel {
    /// Nil when the build has no server.
    var assistantAddress: String? {
        #if DEBUG
        if Self.isFixture, let url = URL(string: "https://example.supabase.co") {
            return AssistantConnection.address(SupabaseConfig(url: url, anonKey: ""))
        }
        #endif
        return config.map(AssistantConnection.address)
    }
}

struct ConnectAssistantView: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        FormPage {
            Section {
                Text(AssistantConnection.intro).foregroundStyle(Theme.text)
                Text(AssistantConnection.access).foregroundStyle(Theme.text)
            }
            Section {
                if let address = model.assistantAddress {
                    Text(verbatim: address).font(Typeface.mono(14)).foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("assistant-address")
                    Button(copied ? "Copied" : "Copy address") {
                        UIPasteboard.general.string = address
                        copied = true
                    }
                    .frame(minHeight: Theme.minTarget)
                    .accessibilityIdentifier("assistant-copy")
                } else {
                    Text("This build has no server address.").foregroundStyle(Theme.textDim)
                }
            } header: { FormHead("Address") } footer: { FormFoot { Text(AssistantConnection.safety) } }
            ForEach(AssistantConnection.clients) { client in
                Section {
                    ForEach(Array(client.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                            Text("\(i + 1).").foregroundStyle(Theme.textDim)
                            Text(step).foregroundStyle(Theme.text)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: { FormHead(client.name) }
            }
            Section {
                EmptyView()
            } footer: { FormFoot { Text(AssistantConnection.footer) } }
        }
        .navigationTitle("Connect an assistant")
        .navigationBarTitleDisplayMode(.inline)
    }
}
