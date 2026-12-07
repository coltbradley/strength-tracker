import SwiftUI

/// Email one-time code. The code IS the sign-in path; the email has no link.
struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var code = ""
    @State private var sent = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Text("Strength").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.text)
            Text(sent ? "Enter the 6-digit code we emailed to \(email)." : "Sign in with your email. We’ll send a 6-digit code.")
                .foregroundStyle(Theme.textDim)
            if !sent {
                TextField("Email", text: $email)
                    .textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(14).frame(minHeight: 52)
                    .background(Theme.input, in: RoundedRectangle(cornerRadius: 12))
                Button(busy ? "Sending…" : "Send code") { Task { await send() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || !email.contains("@"))
            } else {
                TextField("123456", text: $code)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                    .font(.title2.monospacedDigit())
                    .padding(14).frame(minHeight: 52)
                    .background(Theme.input, in: RoundedRectangle(cornerRadius: 12))
                Button(busy ? "Checking…" : "Sign in") { Task { await verify() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || code.filter(\.isNumber).count < 6)
                Button("Use a different email") { sent = false; code = "" }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if let error { Text(error).foregroundStyle(Theme.danger).font(.callout) }
            Spacer()
        }
        .padding(24)
        .background(Theme.paper.ignoresSafeArea())
    }

    func send() async {
        busy = true
        defer { busy = false }
        do {
            try await model.sendCode(email: email)
            error = nil
            sent = true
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
