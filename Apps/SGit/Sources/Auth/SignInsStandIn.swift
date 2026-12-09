#if DEBUG
import Foundation

/// A stand-in for GitHub and AWS, for debug builds, the screen pictures and tests only: a release build does not
/// contain this file's code. It answers the device flow with typed events (no invented HTTP bodies, decision 004),
/// keeps its "token" in memory, and fills the wallet with made-up roles whose names say what they are.
enum SignInsStandIn {
    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("-SGSignInsStandIn") || LaunchOptions.screen == "signins"
    }

    /// The code the stand-in shows: RFC 8628's own example.
    static let userCode = "WDJB-MJHT"
    static let clientID = "Iv1.0000standin0000"

    enum Scenario: Sendable {
        case approvesAfterASlowDown, denies, neverAnswered, approvesAtOnce
    }

    /// The device flow, as events.
    struct Source: DeviceFlowSource {
        let scenario: Scenario
        let replies = Replies()

        final class Replies: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int {
                lock.lock(); defer { lock.unlock() }
                count += 1
                return count
            }
        }

        func start(clientID: String) async throws -> DeviceCode {
            DeviceCode(deviceCode: "stand-in", userCode: SignInsStandIn.userCode,
                       verificationURI: URL(string: "https://github.com/login/device")!,
                       expiresIn: 900, interval: 5)
        }

        func poll(clientID: String, code: DeviceCode) async throws -> DeviceFlow.PollReply {
            let n = replies.next()
            switch scenario {
            case .approvesAtOnce: return .granted(SignInsStandIn.token)
            case .approvesAfterASlowDown: return n == 1 ? .pending : n == 2 ? .slowDown(interval: nil) : .granted(SignInsStandIn.token)
            case .denies: return n == 1 ? .pending : .failed(.denied)
            case .neverAnswered: return .pending
            }
        }
    }

    static let token = DeviceToken(accessToken: "stand-in, not a token", tokenType: "bearer", scope: "",
                                   expiresIn: 28_800, refreshToken: nil, refreshTokenExpiresIn: nil)

    @MainActor
    static func github(_ scenario: Scenario, sleep: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
                       now: @escaping @Sendable () -> Date = { Date() }) -> GitHubAuth {
        let defaults = UserDefaults(suiteName: "SignInsStandIn") ?? .standard
        defaults.removePersistentDomain(forName: "SignInsStandIn")
        let auth = GitHubAuth(store: MemoryStore(), defaults: defaults, source: Source(scenario: scenario),
                              sleep: sleep, now: now)
        auth.setClient(clientID)
        return auth
    }

    /// Three made-up roles: two look roles and one change role, ending at different times.
    @MainActor
    static func wallet(start now: Date = Date(), clock: @escaping @Sendable () -> Date = { Date() }) -> AWSWallet {
        func role(_ id: String, _ name: String, _ risk: AWSRisk, _ plain: String) -> AWSCatalogue.Role {
            AWSCatalogue.Role(id: id, name: name, risk: risk, roleName: id, durationSeconds: 3600,
                              stored: "never", plain: plain)
        }
        return AWSWallet(held: [
            .init(role: role("stand-in-costs", "See costs (stand-in)", .look, "Costs, forecasts and budgets"),
                  sessionName: "plan-standin1-s1", expires: now.addingTimeInterval(41 * 60)),
            .init(role: role("stand-in-dns", "See DNS records (stand-in)", .look, "Zones and their records"),
                  sessionName: "plan-standin2-s1", expires: now.addingTimeInterval(12 * 60)),
            .init(role: role("stand-in-edit", "Edit one DNS record (stand-in)", .changeWide, "One record, one change"),
                  sessionName: "plan-standin2-s2", expires: now.addingTimeInterval(9 * 60)),
        ], now: clock)
    }

    @MainActor
    static func setup(_ scenario: Scenario) -> SignInsSetup {
        .standIn(github: github(scenario), wallet: wallet())
    }
}
#endif
