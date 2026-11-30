import Foundation
import Observation

/// Signing in to GitHub from the app with the device flow of a GitHub App (cell/specs/github-sign-in.md): the app
/// shows a code, the person enters it at github.com/login/device and approves, the app polls for the token. Only a
/// client id is needed; there is no client secret in the app or anywhere else. The client id is not a secret but
/// is entered in Settings, so the binary names no account's app. Shaped like the CRM's `GoogleAuth`.
///
/// Tokens go straight into this device's Keychain (this device only, readable only while it is unlocked, never
/// synchronised) and are never returned to a view or logged. No refresh yet: whether GitHub's refresh needs the
/// client secret is item G0's question, so on expiry the person signs in again.
@MainActor
@Observable
final class GitHubAuth {
    enum Problem: LocalizedError, Equatable {
        case noClient, notSignedIn, expired, failed(DeviceFlowFailure)

        var errorDescription: String? {
            switch self {
            case .noClient: return "Paste the GitHub App's client id first (it starts with Iv)."
            case .notSignedIn: return "Not signed in to GitHub."
            case .expired: return "The GitHub sign-in has expired. Sign in again."
            case .failed(.expired): return "The code was not entered in time. Start again."
            case .failed(.denied): return "Sign-in was cancelled on GitHub."
            case .failed(.disabled): return "The GitHub App does not have the device flow switched on."
            case .failed(.badClient): return "GitHub does not know that client id."
            case .failed(.refused(let why)): return "GitHub said no: \(why)"
            }
        }
    }

    enum Phase: Equatable {
        case signedOut
        /// Waiting for the person to enter `userCode` at `verificationURI`. `slowedDown` once GitHub has asked the
        /// app to poll less often.
        case waiting(userCode: String, verificationURI: URL, until: Date, slowedDown: Bool)
        case signedIn(until: Date?)
    }

    nonisolated static let clientKey = "sgit.github.clientID"
    nonisolated static let accessName = "auth.github.access"
    nonisolated static let refreshName = "auth.github.refresh"
    nonisolated static let expiryName = "auth.github.expiry"
    nonisolated static let names = [accessName, refreshName, expiryName]

    private let store: any SecretStore
    private let defaults: UserDefaults
    private let source: any DeviceFlowSource
    private let sleep: @Sendable (Int) async throws -> Void
    private let now: @Sendable () -> Date
    private(set) var clientID: String
    private(set) var phase: Phase = .signedOut
    /// How the last attempt ended, when it did not end signed in; cleared when a new one starts.
    private(set) var lastProblem: Problem?

    init(store: any SecretStore = KeychainStore(service: "ai.sgit.vaults.app.signins", whenUnlocked: true),
         defaults: UserDefaults = .standard,
         source: any DeviceFlowSource = GitHubDeviceFlowSource(),
         sleep: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.defaults = defaults
        self.source = source
        self.sleep = sleep
        self.now = now
        clientID = defaults.string(forKey: Self.clientKey) ?? ""
        if store.get(Self.accessName, .thisDeviceOnly) != nil { phase = .signedIn(until: storedExpiry) }
    }

    var hasClient: Bool { !clientID.isEmpty }

    var isWaiting: Bool {
        if case .waiting = phase { return true }
        return false
    }

    /// Takes the client id as GitHub shows it; anything that is not a plain id is refused (returns false).
    @discardableResult
    func setClient(_ text: String) -> Bool {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isClientID(id) || id.isEmpty else { return false }
        clientID = id
        defaults.set(id, forKey: Self.clientKey)
        return true
    }

    /// A GitHub App's client id: `Iv` and then letters and digits (`Iv1.` followed by hex for older apps).
    nonisolated static func isClientID(_ id: String) -> Bool {
        id.range(of: #"^Iv[0-9A-Za-z.]{8,40}$"#, options: .regularExpression) != nil
    }

    /// Runs the whole flow: asks for a code, sets `phase` to `.waiting` so the screen can show it, polls with the
    /// device flow's state machine, keeps the token. Cancel the task to stop.
    func signIn() async throws {
        guard hasClient else { throw Problem.noClient }
        lastProblem = nil
        do {
            let code = try await source.start(clientID: clientID)
            let until = now().addingTimeInterval(TimeInterval(code.expiresIn))
            phase = .waiting(userCode: code.userCode, verificationURI: code.verificationURI, until: until, slowedDown: false)
            var interval = code.interval
            while true {
                try await sleep(interval)
                try Task.checkCancellation()
                guard now() < until else { throw DeviceFlowFailure.expired }
                let reply = try await source.poll(clientID: clientID, code: code)
                let step = DeviceFlow.next(after: reply, interval: interval)
                interval = step.interval
                switch step.next {
                case .poll:
                    if case .slowDown = reply {
                        phase = .waiting(userCode: code.userCode, verificationURI: code.verificationURI, until: until,
                                         slowedDown: true)
                    }
                case .done(let token):
                    keep(token)
                    return
                case .stop(let failure):
                    throw failure
                }
            }
        } catch let failure as DeviceFlowFailure {
            lastProblem = .failed(failure)
            phase = hasToken ? .signedIn(until: storedExpiry) : .signedOut
            throw Problem.failed(failure)
        } catch {
            phase = hasToken ? .signedIn(until: storedExpiry) : .signedOut
            throw error
        }
    }

    /// Forgets every GitHub token on this device. Revoking the app's authorisation is done on GitHub
    /// (Settings, Applications), which the screen links to: revoking from here would need the client secret.
    func signOut() {
        for name in Self.names { store.set(name, nil, .thisDeviceOnly) }
        phase = .signedOut
    }

    /// The access token, for a GitHub client only: never for a view, a log or a vault.
    func accessToken() throws -> String {
        guard let data = store.get(Self.accessName, .thisDeviceOnly), let token = String(data: data, encoding: .utf8)
        else { throw Problem.notSignedIn }
        if let until = storedExpiry, until <= now().addingTimeInterval(60) {
            signOut()
            lastProblem = .expired
            throw Problem.expired
        }
        return token
    }

    // MARK: Keeping tokens

    private var hasToken: Bool { store.get(Self.accessName, .thisDeviceOnly) != nil }

    private var storedExpiry: Date? {
        store.get(Self.expiryName, .thisDeviceOnly)
            .flatMap { String(data: $0, encoding: .utf8) }
            .flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
    }

    private func keep(_ token: DeviceToken) {
        signOut()
        store.set(Self.accessName, Data(token.accessToken.utf8), .thisDeviceOnly)
        if let refresh = token.refreshToken { store.set(Self.refreshName, Data(refresh.utf8), .thisDeviceOnly) }
        let until = token.expiresIn.map { now().addingTimeInterval(TimeInterval($0)) }
        if let until { store.set(Self.expiryName, Data(String(until.timeIntervalSince1970).utf8), .thisDeviceOnly) }
        phase = .signedIn(until: until)
    }
}
