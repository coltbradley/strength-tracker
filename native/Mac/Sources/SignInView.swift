// Email one-time code, in the words of the PWA's Login.tsx and the iPhone's
// LoginView. The code is the only way in: the email has no link, and an email
// without an invite is told so, never given an account.

import StrengthAuth
import StrengthStyle
import SwiftUI

struct SignInView: View {
    let account: MacAccount

    @State private var email = ""
    @State private var code = ""
    /// The address the last code went to, or nil on the email step.
    @State private var sentTo: String?
    @State private var resendAt: Date?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Strength Log").font(Words.figure).foregroundStyle(Theme.text)
            if let sentTo {
                Text("We sent a 6-digit code to \(sentTo). Check your email and type the code in below.")
                    .fixedSize(horizontal: false, vertical: true)
                TextField("6-digit code", text: $code, prompt: Text("123456"))
                    .textContentType(.oneTimeCode)
                    .font(Typeface.mono(20))
                    .onSubmit(verify)
                Button(busy ? "Signing in…" : "Sign In", action: verify)
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || SignInRules.code(code) == nil)
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        let wait = SignInRules.wait(until: resendAt, now: clock.date)
                        Button(wait > 0 ? "Resend in \(wait)s" : "Resend Code") { send(to: sentTo) }
                            .monospacedDigit()
                            .disabled(busy || wait > 0)
                    }
                    Button("Use a Different Email") { backToEmail() }.disabled(busy)
                }
            } else {
                TextField("Email", text: $email, prompt: Text("you@example.com"))
                    .textContentType(.username)
                    .onSubmit { send(to: SignInRules.email(email)) }
                Button(busy ? "Sending…" : "Email Me a Code") { send(to: SignInRules.email(email)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || !email.contains("@"))
            }
            if let text = problem ?? account.signOutProblem {
                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .frame(width: 380, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func backToEmail() {
        sentTo = nil
        code = ""
        problem = nil
    }

    private func send(to address: String) {
        guard !busy, address.contains("@") else { return }
        run(address) {
            do {
                try await account.sendCode(email: address)
            } catch let failure as AuthFailure {
                // An answer about the address: back to where it can be changed.
                if case .noAccount = failure { backToEmail() }
                throw failure
            }
            // A new code replaces the one that may be half typed.
            code = ""
            sentTo = address
            resendAt = Date().addingTimeInterval(SignInRules.resendAfter)
        }
    }

    private func verify() {
        guard !busy, let sentTo, let digits = SignInRules.code(code) else { return }
        run(sentTo) { try await account.verify(email: sentTo, code: digits) }
    }

    private func run(_ address: String, _ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                try await work()
            } catch {
                problem = (error as? AuthFailure)?.message(email: address) ?? error.localizedDescription
            }
        }
    }
}
