import Foundation
import StrengthReads
import Testing
@testable import StrengthAuth

@Suite("Sign-in rules")
struct SignInRulesTests {
    @Test("a pasted code keeps its digits whatever separates them; anything else is not a code")
    func codes() {
        for ok in ["123456", " 123 456\n", "123-456", "123\u{00A0}456"] { #expect(SignInRules.code(ok) == "123456", "\(ok)") }
        for no in ["", "12345", "1234567", "12345a", "١٢٣٤٥٦", "https://x/?token=123456"] { #expect(SignInRules.code(no) == nil, "\(no)") }
        #expect(SignInRules.email(" a@example.com\n") == "a@example.com")
    }

    @Test("the resend wait counts down in whole seconds and never reads 0 while waiting")
    func waits() {
        let now = Date(timeIntervalSince1970: 100)
        #expect(SignInRules.wait(until: nil, now: now) == 0)
        #expect(SignInRules.wait(until: now, now: now) == 0)
        #expect(SignInRules.wait(until: now.addingTimeInterval(0.2), now: now) == 1)
        #expect(SignInRules.wait(until: now.addingTimeInterval(60), now: now) == 60)
    }

    private func missing(_ info: [String: Any]?) -> String? {
        if case .missing(let why) = BuildConfiguration.read(info) { why } else { nil }
    }

    private func jwt(role: String) -> String {
        let payload = Data(#"{"role":"\#(role)"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJub25lIn0.\(payload).sig"
    }

    @Test("a build without configuration says which file to fill in")
    func notConfigured() {
        for info in [nil, [:], ["SupabaseHost": "", "SupabaseAnonKey": ""], ["SupabaseHost": "$(SUPABASE_HOST)", "SupabaseAnonKey": "k"],
                     ["SupabaseHost": "your-project.supabase.co", "SupabaseAnonKey": "your-publishable-key"]] as [[String: Any]?] {
            #expect(missing(info)?.contains("Config/Secrets.xcconfig") == true)
        }
    }

    @Test("a secret key is refused, a public one is used")
    func keys() throws {
        let host = "example.supabase.co"
        #expect(missing(["SupabaseHost": host, "SupabaseAnonKey": "sb_secret_placeholder"])?.contains("secret server key") == true)
        #expect(missing(["SupabaseHost": host, "SupabaseAnonKey": jwt(role: "service_role")])?.contains("secret server key") == true)
        for key in ["sb_publishable_placeholder", jwt(role: "anon")] {
            guard case .ready(let config) = BuildConfiguration.read(["SupabaseHost": host, "SupabaseAnonKey": key]) else {
                Issue.record("refused \(key)"); continue
            }
            #expect(config.url.absoluteString == "https://example.supabase.co" && config.anonKey == key)
        }
        #expect(missing(["SupabaseHost": "https://example.supabase.co", "SupabaseAnonKey": "k"])?.contains("host name only") == true)
    }

    #if canImport(Security)
    @Test("the Keychain keeps, replaces and deletes one item")
    func keychain() throws {
        let store = KeychainStore(service: "productions.graphite.strength.tests.\(UUID().uuidString)")
        defer { try? store.delete() }
        #expect(try store.read() == nil)
        try store.write(Data("one".utf8))
        try store.write(Data("two".utf8))
        #expect(try store.read() == Data("two".utf8))
        try store.delete()
        #expect(try store.read() == nil)
        try store.delete()
    }
    #endif
}
