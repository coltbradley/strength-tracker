// "Connect an assistant" (ST-79): this server's MCP address and how to add it
// to Claude or ChatGPT. Signing in is the assistant's own browser page (OAuth),
// so there is no token to show, make or copy. The steps are docs/setup.md's.

import Foundation

public struct AssistantSteps: Equatable, Sendable, Identifiable {
    public var name: String
    public var steps: [String]
    public var id: String { name }
}

public enum AssistantConnection {
    public static func address(_ config: SupabaseConfig) -> String {
        config.url.appendingPathComponent("functions/v1/mcp-server").absoluteString
    }

    public static let intro =
        "Claude or ChatGPT can read your training log and help you plan. You sign in there with the same email you use here."
    /// What it could do once allowed (docs/rules/record.md, coach-and-mcp.md).
    public static let access =
        "A connected assistant can read what you log here, change your plan and goals, and change what the coach remembers. It can’t log, change or delete your sets."
    public static let safety =
        "The address is not a password. Don’t paste a sign-in code into a chat: it goes only on the sign-in page."

    public static let clients = [
        AssistantSteps(name: "Claude", steps: [
            "In Claude, open Settings, then Connectors, and add a custom connector.",
            "Paste the address and choose Connect.",
            "Sign in with your email and the code that’s emailed to you, then choose Allow.",
        ]),
        AssistantSteps(name: "ChatGPT", steps: [
            "On the web, turn on Developer mode in ChatGPT’s settings. It needs a paid plan.",
            "Create an app with the address, and choose OAuth for sign-in.",
            "Sign in with your email and the code that’s emailed to you, then choose Allow.",
        ]),
    ]
    public static let footer = "Menu names in Claude and ChatGPT change, so yours may differ. To stop access, open Strength Log on the web, go to Settings, then Connected apps."
}
