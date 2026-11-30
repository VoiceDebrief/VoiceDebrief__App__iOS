import Foundation
import Testing
@testable import SGit

/// A clock that only moves when the flow sleeps, so a test of a 15-minute code takes no time.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 1_800_000_000
    private(set) var slept: [Int] = []

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return Date(timeIntervalSince1970: seconds)
    }

    func sleep(_ interval: Int) {
        lock.lock(); defer { lock.unlock() }
        slept.append(interval)
        seconds += TimeInterval(interval)
    }

    var sleeps: [Int] {
        lock.lock(); defer { lock.unlock() }
        return slept
    }
}

@Suite("Sign-ins: GitHub's device flow over typed events")
@MainActor
struct GitHubSignInFlowTests {
    static func auth(_ scenario: SignInsStandIn.Scenario, clock: TestClock) -> (GitHubAuth, MemoryStore) {
        let store = MemoryStore()
        let name = "SignInsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let auth = GitHubAuth(store: store, defaults: defaults, source: SignInsStandIn.Source(scenario: scenario),
                              sleep: { clock.sleep($0) }, now: { clock.now })
        auth.setClient(SignInsStandIn.clientID)
        return (auth, store)
    }

    @Test func approvalAfterASlowDownKeepsTheTokenOnThisDeviceOnly() async throws {
        let clock = TestClock()
        let (auth, store) = Self.auth(.approvesAfterASlowDown, clock: clock)
        try await auth.signIn()
        #expect(clock.sleeps == [5, 5, 10])
        #expect(auth.phase == .signedIn(until: clock.now.addingTimeInterval(28_800)))
        #expect(auth.lastProblem == nil)
        #expect(store.get(GitHubAuth.accessName, .thisDeviceOnly) != nil)
        #expect(store.names(.synchronised).isEmpty)
        #expect(try auth.accessToken() == SignInsStandIn.token.accessToken)
    }

    @Test func aRefusalOnGitHubLeavesNothingBehind() async {
        let clock = TestClock()
        let (auth, store) = Self.auth(.denies, clock: clock)
        await #expect(throws: GitHubAuth.Problem.failed(.denied)) { try await auth.signIn() }
        #expect(auth.phase == .signedOut)
        #expect(auth.lastProblem == .failed(.denied))
        #expect(store.names(.thisDeviceOnly).isEmpty)
    }

    @Test func aCodeNobodyEntersExpiresOnTheAppsOwnClock() async {
        let clock = TestClock()
        let (auth, store) = Self.auth(.neverAnswered, clock: clock)
        await #expect(throws: GitHubAuth.Problem.failed(.expired)) { try await auth.signIn() }
        #expect(auth.phase == .signedOut)
        #expect(clock.sleeps.reduce(0, +) >= 900)
        #expect(store.names(.thisDeviceOnly).isEmpty)
    }

    @Test func cancellingStopsTheFlowAndKeepsNothing() async {
        let (auth, store) = Self.auth(.neverAnswered, clock: TestClock())
        let task = Task { try await auth.signIn() }
        task.cancel()
        _ = await task.result
        #expect(auth.phase == .signedOut)
        #expect(store.names(.thisDeviceOnly).isEmpty)
    }
}

@Suite("Sign-ins: what a build may show")
struct SignInsSetupTests {
    @Test func aReleaseBuildNeverShowsTheStandIn() {
        #expect(SignInsSetup.mode(debugBuild: false, standInRequested: true) == .notSetUp)
        #expect(SignInsSetup.mode(debugBuild: false, standInRequested: false) == .notSetUp)
        #expect(SignInsSetup.mode(debugBuild: true, standInRequested: false) == .notSetUp)
        #expect(SignInsSetup.mode(debugBuild: true, standInRequested: true) == .standIn)
    }

    @Test @MainActor func withoutBeingAskedEvenADebugBuildShowsNotSetUp() {
        // The unit tests are not launched with -SGSignInsStandIn or as the signins screen.
        guard case .notSetUp = SignInsSetup.forThisBuild() else {
            Issue.record("expected not set up")
            return
        }
    }

    @Test func onlyGitHubsOwnDevicePageIsOpened() throws {
        let page = try #require(URL(string: "https://github.com/login/device"))
        #expect(GitHubSignInSection.safePage(page) == page)
        for other in ["https://github.com.evil.example/login/device", "http://github.com/login/device",
                      "https://github.com/login/oauth/authorize", "https://example.com/"] {
            #expect(GitHubSignInSection.safePage(try #require(URL(string: other))) == GitHubSignInSection.devicePage)
        }
    }
}

@Suite("Sign-ins: the AWS wallet")
@MainActor
struct AWSWalletTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func held(_ id: String, _ risk: AWSRisk, minutes: Double) -> AWSWallet.Held {
        AWSWallet.Held(role: AWSCatalogue.Role(id: id, name: id, risk: risk, roleName: id, durationSeconds: 3600,
                                               stored: "never"),
                       sessionName: "plan-\(id.replacingOccurrences(of: "-", with: ""))-s1",
                       expires: start.addingTimeInterval(minutes * 60))
    }

    @Test func emptyMeansNotConnected() {
        #expect(AWSWallet().current.isEmpty)
    }

    @Test func runningRolesSoonestFirstExpiredOnesGone() {
        let wallet = AWSWallet(held: [Self.held("a", .look, minutes: 40), Self.held("b", .change, minutes: 5),
                                      Self.held("c", .look, minutes: -1)], now: { Self.start })
        #expect(wallet.current.map(\.role.id) == ["b", "a"])
        #expect(wallet.current.map(\.isLook) == [false, true])
    }

    @Test func aForbiddenRoleIsNeverListed() {
        let wallet = AWSWallet(held: [Self.held("roles-admin", .look, minutes: 10), Self.held("x", .admin, minutes: 10),
                                      Self.held("read", .look, minutes: 10)], now: { Self.start })
        #expect(wallet.current.map(\.role.id) == ["read"])
    }

    @Test func minutesAreRoundedUpAndNeverNegative() {
        #expect(AWSWallet.minutesLeft(Self.held("a", .look, minutes: 8.1), at: Self.start) == 9)
        #expect(AWSWallet.minutesLeft(Self.held("a", .look, minutes: 15), at: Self.start) == 15)
        #expect(AWSWallet.minutesLeft(Self.held("a", .look, minutes: -2), at: Self.start) == 0)
    }

    @Test func dropLetsGoOfOneRole() {
        let wallet = AWSWallet(held: [Self.held("a", .look, minutes: 40), Self.held("b", .look, minutes: 5)],
                               now: { Self.start })
        wallet.drop(wallet.current[0])
        #expect(wallet.current.map(\.role.id) == ["a"])
        wallet.dropAll()
        #expect(wallet.current.isEmpty)
    }

    @Test func theStandInWalletSaysWhatItIs() {
        let wallet = SignInsStandIn.wallet(start: Self.start, clock: { Self.start })
        #expect(wallet.current.count == 3)
        #expect(wallet.current.allSatisfy { $0.role.name.contains("stand-in") })
        #expect(wallet.current.contains { !$0.isLook })
    }
}
