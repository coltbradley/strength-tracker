// What the sign-in screen decides, and what a build needs before it can sign
// anyone in.

import Foundation
import StrengthReads

public enum SignInRules {
    /// Supabase answers a second code within a minute with an error.
    public static let resendAfter: TimeInterval = 60

    public static func email(_ typed: String) -> String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The six digits of a typed or pasted code ("123 456", "123-456"), or nil.
    public static func code(_ typed: String) -> String? {
        let kept = typed.filter { !$0.isWhitespace && $0 != "-" && $0 != "\u{200B}" }
        return kept.count == 6 && kept.allSatisfy { ("0"..."9").contains($0) } ? kept : nil
    }

    /// Whole seconds until another code may be sent; 0 when it may.
    public static func wait(until: Date?, now: Date) -> Int {
        max(0, Int((until ?? .distantPast).timeIntervalSince(now).rounded(.up)))
    }
}

/// The project's public address and key, put in Info.plist by the build from
/// Config/Secrets.xcconfig under the names the iPhone app uses.
public enum BuildConfiguration {
    public enum Answer: Sendable {
        case ready(PostgRESTConfig)
        case missing(String)
    }

    public static func read(_ info: [String: Any]?) -> Answer {
        let host = (info?["SupabaseHost"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let key = (info?["SupabaseAnonKey"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let blank = host.isEmpty || key.isEmpty || host.contains("$(") || key.contains("$(")
        guard !blank, host != "your-project.supabase.co", key != "your-publishable-key" else {
            return .missing("This build has no server to sign in to. Set SUPABASE_HOST and SUPABASE_ANON_KEY in native/Mac/Config/Secrets.xcconfig, then build it again.")
        }
        guard !isSecret(key) else {
            return .missing("This build carries a secret server key, which must never be in an app. Put the publishable key in native/Mac/Config/Secrets.xcconfig, build again, and replace the secret key in Supabase.")
        }
        guard !host.contains("/"), let url = URL(string: "https://\(host)"), url.host == host else {
            return .missing("SUPABASE_HOST in native/Mac/Config/Secrets.xcconfig should be a host name only, such as your-project.supabase.co.")
        }
        return .ready(PostgRESTConfig(url: url, anonKey: key))
    }

    /// A secret key, or a legacy JWT key whose role is not `anon`.
    static func isSecret(_ key: String) -> Bool {
        if key.hasPrefix("sb_secret_") { return true }
        let parts = key.split(separator: ".")
        guard key.hasPrefix("eyJ"), parts.count == 3 else { return false }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        let claims = Data(base64Encoded: payload).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        return claims?["role"] as? String != "anon"
    }
}
