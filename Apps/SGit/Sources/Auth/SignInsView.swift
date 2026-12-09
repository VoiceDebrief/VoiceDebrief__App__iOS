import SwiftUI
import UIKit

/// Sign-ins: what the app holds for GitHub and AWS, for how long, and how to let go of it. In a release build both
/// say "Not set up yet", because nothing signs in yet; a debug build asked for it shows the stand-in, marked as one.
/// No token, key or credential is ever shown here.
struct SignInsView: View {
    let setup: SignInsSetup

    var body: some View {
        List {
            switch setup {
            case .notSetUp:
                Section {
                    Text("Not set up yet").foregroundStyle(.secondary)
                } header: {
                    Text("GitHub")
                }
                Section {
                    Text("Not set up yet").foregroundStyle(.secondary)
                } header: {
                    Text("AWS roles held")
                } footer: {
                    Text("Signing in to GitHub and AWS is being built. Nothing is held and nothing is sent.")
                }
            case .standIn(let github, let wallet):
                Section {
                    StatusPill(text: "Stand-in: talks to nothing", kind: .warning)
                } footer: {
                    Text("A debug build's stand-in for GitHub and AWS, for trying the screen. Nothing here is real.")
                }
                GitHubSignInSection(auth: github)
                AWSWalletSection(wallet: wallet)
            }
        }
        .navigationTitle(SGSection.signins.title)
    }
}

/// GitHub: the client id (pasted), Sign in, the code to enter, the state, Sign out.
struct GitHubSignInSection: View {
    let auth: GitHubAuth
    @State private var running: Task<Void, Never>?
    @State private var pasteProblem: String?
    @Environment(\.openURL) private var openURL

    /// GitHub's page for entering the code. A page named by the reply is opened only if it is this one.
    static let devicePage = URL(string: "https://github.com/login/device")!

    var body: some View {
        Section {
            switch auth.phase {
            case .signedOut:
                LabeledContent("Client id", value: auth.hasClient ? auth.clientID : "None yet")
                Button("Paste the client id", systemImage: "doc.on.clipboard") { paste() }
                if let pasteProblem { ProblemLabel(text: pasteProblem) }
                Button("Sign in to GitHub", systemImage: "person.badge.key") { start() }
                    .disabled(!auth.hasClient)
                if let problem = auth.lastProblem, let text = problem.errorDescription { ProblemLabel(text: text) }
            case .waiting(let code, let page, let until, let slowedDown):
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("Enter this code on GitHub")
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(.secondary)
                    Text(code)
                        .font(DS.TypeScale.number)
                        .textSelection(.enabled)
                        .accessibilityLabel(code.map(String.init).joined(separator: " "))
                }
                .padding(.vertical, DS.Space.xxs)
                Button("Open github.com/login/device", systemImage: "safari") { openURL(Self.safePage(page)) }
                StatusPill(text: slowedDown ? "Waiting: GitHub asked to be checked less often" : "Waiting for you on GitHub",
                           kind: .working)
                LabeledContent("The code ends", value: until.formatted(date: .omitted, time: .shortened))
                Button("Cancel", role: .cancel) { running?.cancel() }
            case .signedIn(let until):
                StatusPill(text: "Signed in to GitHub", kind: .done)
                if let until { LabeledContent("Ends", value: until.formatted(date: .abbreviated, time: .shortened)) }
                Button("Sign out", role: .destructive) { auth.signOut() }
            }
        } header: {
            Text("GitHub")
        } footer: {
            Text("You enter a code on GitHub; the app keeps no password and no secret. The sign-in stays on this device and is readable only while it is unlocked.")
        }
    }

    /// The reply's page if it is GitHub's device page, otherwise GitHub's device page.
    static func safePage(_ page: URL) -> URL {
        page.scheme == "https" && page.host() == "github.com" && page.path() == "/login/device" ? page : devicePage
    }

    private func paste() {
        let text = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { pasteProblem = "Nothing to paste: copy the client id from GitHub first."; return }
        pasteProblem = auth.setClient(text) ? nil : "That is not a GitHub App client id (it starts with Iv)."
    }

    private func start() {
        running?.cancel()
        running = Task { try? await auth.signIn() }
    }
}

/// The AWS roles held right now (design 12, read-only): each with what it can do, minutes left and Drop.
struct AWSWalletSection: View {
    let wallet: AWSWallet

    var body: some View {
        Section {
            let roles = wallet.current
            if roles.isEmpty {
                Text("Not connected yet").foregroundStyle(.secondary)
            } else {
                ForEach(roles) { held in
                    AWSHeldRoleRow(held: held) { wallet.drop(held) }
                }
            }
        } header: {
            Text("AWS roles held")
        } footer: {
            Text("Each role is held for one step and dropped after. Green roles only look; amber ones see sensitive things or change something.")
        }
    }
}

struct AWSHeldRoleRow: View {
    let held: AWSWallet.Held
    let drop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.xs) {
                Circle()
                    .fill(held.isLook ? DS.Palette.green : DS.Palette.amber)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(held.role.name).font(.body.weight(.semibold))
            }
            if let plain = held.role.plain {
                Text(plain).font(DS.TypeScale.caption).foregroundStyle(.secondary)
            }
            HStack {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text("\(AWSWallet.minutesLeft(held, at: context.date)) min left")
                        .font(DS.TypeScale.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Drop", action: drop)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, DS.Space.xxs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(held.role.name), \(held.isLook ? "looks only" : "sensitive or changes something")")
    }
}
