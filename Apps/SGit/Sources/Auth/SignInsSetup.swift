import Foundation

/// What the Sign-ins screen has to show. A release build is always `.notSetUp`: nothing signs in to GitHub or AWS
/// yet, and the screen must not claim otherwise. Only a debug build asked for it (a UI test, or the launch
/// argument `-SGSignInsStandIn`) gets the stand-in, which talks to nothing and says so on screen.
@MainActor
enum SignInsSetup {
    case notSetUp
    case standIn(github: GitHubAuth, wallet: AWSWallet)

    enum Mode: Equatable { case notSetUp, standIn }

    /// The rule, apart from the build, so a test can check the release side of it.
    nonisolated static func mode(debugBuild: Bool, standInRequested: Bool) -> Mode {
        debugBuild && standInRequested ? .standIn : .notSetUp
    }

    nonisolated static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static func forThisBuild() -> SignInsSetup {
        #if DEBUG
        if mode(debugBuild: isDebugBuild, standInRequested: SignInsStandIn.requested) == .standIn {
            return SignInsStandIn.setup(.approvesAfterASlowDown)
        }
        #endif
        return .notSetUp
    }
}
