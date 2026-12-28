// The Mac app's composition root: the build's configuration, who is signed in,
// and that account's reads. The rules are StrengthAuth's, tested on Linux;
// this turns them into what the window shows.

import ErrorReports
import Foundation
import Observation
import StrengthAuth
import StrengthReads
import StrengthStyle
import SwiftUI

@MainActor @Observable
final class MacAccount {
    enum Phase {
        case starting
        /// The build has no server configuration, or a wrong one.
        case misconfigured(String)
        case signedOut
        /// The Keychain would not say whether anyone is signed in.
        case unreadable(String)
        case signedIn(SignedInAccount, PostgRESTAnalysisReads)
        #if DEBUG
        /// Made-up data, only when a debug build is launched with -sample-data.
        case sample
        #endif
    }

    private(set) var phase: Phase = .starting
    /// What could not be removed at the last sign-out.
    private(set) var signOutProblem: String?
    private let session: AccountSession?

    init(reporter: ErrorReporter) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-sample-data") {
            session = nil
            phase = .sample
            return
        }
        #endif
        switch BuildConfiguration.read(Bundle.main.infoDictionary) {
        case .missing(let why):
            session = nil
            phase = .misconfigured(why)
        case .ready(let config):
            let folder = URL.applicationSupportDirectory.appending(path: "Strength/mac-reads", directoryHint: .isDirectory)
            let session = AccountSession(
                config: config, secrets: KeychainStore(service: "productions.graphite.strength.mac.session"),
                cache: AccountCache(directory: folder))
            self.session = session
            Task { [weak self] in
                await session.restore()
                for await state in session.states {
                    guard let self else { return }
                    switch state {
                    case .signedOut:
                        self.phase = .signedOut
                        do { try MacMaps.forget() } catch {
                            self.signOutProblem = "You’re signed out, but the maps of your runs could not be removed from this Mac: \(error.localizedDescription)"
                        }
                    case .unreadable(let why): self.phase = .unreadable(why)
                    case .signedIn(let account):
                        // nil: signed out again already; that state is next.
                        if let reads = await session.reads(for: account.id, reporter: reporter) {
                            self.signOutProblem = nil
                            self.phase = .signedIn(account, reads)
                        }
                    }
                }
            }
        }
    }

    func readKeychainAgain() async { await session?.restore() }

    func sendCode(email: String) async throws { try await session?.sendCode(email: email) }

    func verify(email: String, code: String) async throws { try await session?.verify(email: email, code: code) }

    func signOut() async {
        do {
            try await session?.signOut()
        } catch {
            let why = (error as? SignOutIncomplete)?.message ?? error.localizedDescription
            signOutProblem = "You’re signed out, but not everything could be removed from this Mac: \(why)"
        }
    }
}

/// What the main window shows for each phase. Signed out is always the
/// sign-in screen, never sample data.
struct MacWindow: View {
    let account: MacAccount

    var body: some View {
        switch account.phase {
        case .starting:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .misconfigured(let why):
            ContentUnavailableView("This build can’t sign in", systemImage: "wrench.and.screwdriver", description: Text(why))
        case .unreadable(let why):
            ContentUnavailableView {
                Label("The Keychain can’t be read", systemImage: "lock")
            } description: {
                Text("Your sign-in is kept there. \(why)")
            } actions: {
                Button("Try Again") { Task { await account.readKeychainAgain() } }
            }
        case .signedOut:
            SignInView(account: account)
        case .signedIn(let who, let reads):
            // A new identity per account: no screen state crosses over.
            AccountWindow(reads: reads) { zone in
                MacRootView(account: account, reads: reads, isSample: false, timeZone: zone, now: { Date() })
            }
            .id(who.id)
        #if DEBUG
        case .sample:
            AccountWindow(reads: FixtureReads()) { zone in
                MacRootView(account: account, reads: FixtureReads(), isSample: true, timeZone: zone, now: { FixtureReads.now })
            }
        #endif
        }
    }
}

/// The account part of the Settings window.
struct MacAccountSettings: View {
    let account: MacAccount
    @State private var asking = false

    var body: some View {
        if case .signedIn(let who, _) = account.phase {
            VStack(alignment: .leading, spacing: 8) {
                Text("Signed in as \(who.email ?? "an account with no email")").foregroundStyle(Theme.textDim).textSelection(.enabled)
                Button("Sign Out…") { asking = true }
            }
            .padding([.horizontal, .bottom], 20)
            .frame(width: 360, alignment: .leading)
            .confirmationDialog("Sign out on this Mac?", isPresented: $asking) {
                Button("Sign Out") { Task { await account.signOut() } }
            } message: {
                Text("The training data saved on this Mac is deleted. Your log on the server is not touched, and your other devices stay signed in.")
            }
        }
    }
}
