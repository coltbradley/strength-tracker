import StrengthSync
import SwiftUI

/// Email one-time code, worded as the PWA's Login.tsx. The code IS the
/// sign-in path; the email has no link.
struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var code = ""
    @State private var sent = false
    @State private var busy = false
    @State private var error: String?
    /// The server's answer for an email it will not sign in (invite-only, ST-173).
    @State private var refusal: String?
    @State private var resendAt: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                Text("Strength Log").font(Typeface.sans(34, .heavy, relativeTo: .largeTitle))
                    .tracking(34 * Tokens.trackTight).foregroundStyle(Theme.text)
                    .padding(.top, 96)
                if !sent {
                    VStack(alignment: .leading, spacing: Tokens.s4) {
                        Text("Email").eyebrow(weight: .bold)
                        field("you@example.com", text: $email)
                            .textContentType(.emailAddress).keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("login-email")
                    }
                    Button(busy ? "Sending…" : "Email me a code") { Task { await send() } }
                        .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: email.contains("@")))
                        .disabled(busy || !email.contains("@"))
                } else {
                    Text("We sent a 6-digit code to \(email). Check your email and type the code in below.")
                        .font(Typeface.sans(16)).foregroundStyle(Theme.text)
                    VStack(alignment: .leading, spacing: Tokens.s4) {
                        Text("6-digit code").eyebrow(weight: .bold)
                        field("123456", text: $code)
                            .textContentType(.oneTimeCode).keyboardType(.numberPad)
                            .font(Typeface.mono(24, .bold))
                    }
                    Button(busy ? "Verifying…" : "Sign in") { Task { await verify() } }
                        .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: code.filter(\.isNumber).count >= 6))
                        .disabled(busy || code.filter(\.isNumber).count < 6)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let wait = Int(max(0, (resendAt ?? .distantPast).timeIntervalSince(ctx.date)).rounded(.up))
                        Button(wait > 0 ? "Resend in \(wait)s" : "Resend code") { Task { await send(resend: true) } }
                            .buttonStyle(KeyButtonStyle(height: Tokens.tap))
                            .disabled(wait > 0 || busy)
                    }
                    Button("Use a different email") { sent = false; code = "" }.buttonStyle(LinkButtonStyle())
                }
                if let refusal {
                    Text(refusal).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("login-refusal")
                }
                if let error { Text(error).font(Typeface.sans(15)).foregroundStyle(Theme.danger) }
            }
            .padding(.horizontal, Theme.gutter)
        }
        .background(Theme.paper.ignoresSafeArea())
    }

    func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(Typeface.sans(18))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, Tokens.s8)
            .frame(minHeight: Tokens.tap)
            .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
    }

    func send(resend: Bool = false) async {
        busy = true
        defer { busy = false }
        refusal = nil
        do {
            try await model.sendCode(email: email)
            error = nil
            sent = true
            if resend { code = "" }
            resendAt = Date().addingTimeInterval(60)
        } catch let answer as NoAccount {
            // An answer, not a fault: back to the email field with what to do.
            sent = false
            code = ""
            error = nil
            refusal = answer.message(email: email)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func verify() async {
        busy = true
        defer { busy = false }
        do {
            try await model.verify(email: email, code: code.filter(\.isNumber))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
