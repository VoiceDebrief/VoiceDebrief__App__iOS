import Foundation
import Testing
@testable import SGit

// The state machine and the safety nets, with no response bodies. The replies GitHub sends are tested in
// GitHubDeviceFlowReplayTests once they are recorded (cell backlog item G0); none is invented here.

@Suite("Device flow: the state machine")
struct DeviceFlowStateTests {
    static let token = DeviceToken(accessToken: "t", tokenType: "bearer", scope: "", expiresIn: 28_800,
                                   refreshToken: nil, refreshTokenExpiresIn: nil)

    @Test func pendingPollsAgainAtTheSameInterval() {
        let step = DeviceFlow.next(after: .pending, interval: 5)
        #expect(step.next == .poll(after: 5))
        #expect(step.interval == 5)
    }

    @Test func slowDownAddsFiveSecondsAndNeverGoesBack() {
        var interval = 5
        for expected in [10, 15, 20] {
            let step = DeviceFlow.next(after: .slowDown(interval: nil), interval: interval)
            #expect(step.next == .poll(after: expected))
            interval = step.interval
        }
        #expect(DeviceFlow.next(after: .pending, interval: interval).next == .poll(after: 20))
    }

    @Test func slowDownTakesTheProvidersIntervalWhenItIsLonger() {
        #expect(DeviceFlow.next(after: .slowDown(interval: 30), interval: 5).interval == 30)
        #expect(DeviceFlow.next(after: .slowDown(interval: 6), interval: 5).interval == 10)
    }

    @Test func grantedAndFailedStop() {
        #expect(DeviceFlow.next(after: .granted(Self.token), interval: 5).next == .done(Self.token))
        #expect(DeviceFlow.next(after: .failed(.denied), interval: 5).next == .stop(.denied))
    }

    @Test func providerErrorCodesMapToFailures() {
        #expect(DeviceFlow.failure("expired_token") == .expired)
        #expect(DeviceFlow.failure("access_denied") == .denied)
        #expect(DeviceFlow.failure("device_flow_disabled") == .disabled)
        #expect(DeviceFlow.failure("incorrect_client_credentials") == .badClient)
        #expect(DeviceFlow.failure("incorrect_device_code") == .badClient)
        #expect(DeviceFlow.failure("unsupported_grant_type") == .refused("unsupported_grant_type"))
    }

    @Test func anEmptyOrUnreadableReplyIsAFailureNotAToken() {
        #expect(DeviceFlow.parsePoll(status: 502, body: Data()) == .failed(.refused("status 502")))
        #expect(throws: DeviceFlowFailure.refused("status 404")) {
            try DeviceFlow.parseCode(status: 404, body: Data())
        }
    }

    @Test func theFormIsEncodedASCIIOnlyAndInAStableOrder() {
        let body = String(decoding: DeviceFlow.form(["scope": "a b", "client_id": "Iv1.x", "grant_type": DeviceFlow.deviceGrant]),
                          as: UTF8.self)
        #expect(body == "client_id=Iv1.x&grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code&scope=a%20b")
        #expect(String(decoding: DeviceFlow.form(["x": "é"]), as: UTF8.self) == "x=%C3%A9")
    }

    @Test func aTokenNeverShowsItself() {
        let secret = DeviceToken(accessToken: "access-part", tokenType: "bearer", scope: "", expiresIn: nil,
                                 refreshToken: "refresh-part", refreshTokenExpiresIn: nil)
        var dumped = ""
        dump(secret, to: &dumped)
        for shown in ["\(secret)", String(reflecting: secret), dumped] {
            #expect(!shown.contains("access-part"))
            #expect(!shown.contains("refresh-part"))
        }
    }
}

@Suite("GitHub sign-in: client id and storage")
@MainActor
struct GitHubAuthTests {
    static func defaults() -> UserDefaults {
        let name = "GitHubAuthTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func onlyAGitHubAppClientIdIsTaken() {
        let auth = GitHubAuth(store: MemoryStore(), defaults: Self.defaults())
        #expect(!auth.hasClient)
        #expect(auth.setClient("  Iv23liAbCdEf0123456789 \n"))
        #expect(auth.clientID == "Iv23liAbCdEf0123456789")
        #expect(auth.setClient("Iv1.0123456789abcdef"))
        #expect(!auth.setClient("not a client id"))
        #expect(!auth.setClient("Iv1.abc def"))
        #expect(auth.clientID == "Iv1.0123456789abcdef")
    }

    @Test func signingInWithoutAClientIdIsRefusedBeforeAnyCall() async {
        let auth = GitHubAuth(store: MemoryStore(), defaults: Self.defaults(), source: NoSource())
        await #expect(throws: GitHubAuth.Problem.noClient) { try await auth.signIn() }
    }

    @Test func signingOutForgetsEveryTokenAndNothingIsEverSynchronised() throws {
        let cloud = MemoryCloud()
        let store = MemoryStore(cloud: cloud)
        for name in GitHubAuth.names { store.set(name, Data("x".utf8), .thisDeviceOnly) }
        let auth = GitHubAuth(store: store, defaults: Self.defaults())
        #expect(auth.phase == .signedIn(until: nil))
        auth.signOut()
        #expect(auth.phase == .signedOut)
        #expect(store.names(.thisDeviceOnly).isEmpty)
        #expect(store.names(.synchronised).isEmpty)
        #expect(throws: GitHubAuth.Problem.notSignedIn) { try auth.accessToken() }
    }

    @Test func anExpiredTokenIsForgottenNotUsed() {
        let store = MemoryStore()
        store.set(GitHubAuth.accessName, Data("x".utf8), .thisDeviceOnly)
        store.set(GitHubAuth.expiryName, Data("1000".utf8), .thisDeviceOnly)
        let auth = GitHubAuth(store: store, defaults: Self.defaults(), now: { Date(timeIntervalSince1970: 5000) })
        #expect(throws: GitHubAuth.Problem.expired) { try auth.accessToken() }
        #expect(store.names(.thisDeviceOnly).isEmpty)
        #expect(auth.phase == .signedOut)
    }
}

/// A source that fails the test if anything asks it.
struct NoSource: DeviceFlowSource {
    func start(clientID: String) async throws -> DeviceCode {
        Issue.record("no call was expected")
        throw URLError(.notConnectedToInternet)
    }

    func poll(clientID: String, code: DeviceCode) async throws -> DeviceFlow.PollReply {
        Issue.record("no call was expected")
        throw URLError(.notConnectedToInternet)
    }
}

@Suite("Redaction of sign-in secrets")
struct RedactTests {
    // Built in pieces so this file holds no token-shaped literal for the repository's secret scan.
    static let gitHubToken = "gh" + "u_" + String(repeating: "a1B2", count: 9)
    static let refreshToken = "gh" + "r_" + String(repeating: "c3D4", count: 10)
    static let awsKeyID = "AS" + "IA" + String(repeating: "Q", count: 16)

    @Test func tokensAndHeadersAreRemoved() {
        let cases = [
            "Authorization: Bearer \(Self.gitHubToken)",
            #"{"access_token":"\#(Self.gitHubToken)","token_type":"bearer","refresh_token":"\#(Self.refreshToken)"}"#,
            "access_token=\(Self.gitHubToken)&scope=",
            "using \(Self.gitHubToken) now",
            "key \(Self.awsKeyID) in a message",
            "<SessionToken>abc/def+ghi==</SessionToken><SecretAccessKey>xyz/123</SecretAccessKey>",
            "device_code=3584d83530557fdd1f46af8289938c8ef79f9dc5",
        ]
        for text in cases {
            let out = Redact.text(text)
            #expect(out.contains(Redact.mark), "\(text)")
            for secret in [Self.gitHubToken, Self.refreshToken, Self.awsKeyID, "abc/def+ghi==", "xyz/123",
                           "3584d83530557fdd1f46af8289938c8ef79f9dc5"] {
                #expect(!out.contains(secret))
            }
        }
    }

    @Test func ordinaryTextIsLeftAlone() {
        for text in ["Signed in to GitHub", #"{"token_type":"bearer","scope":""}"#, "user code WDJB-MJHT"] {
            #expect(Redact.text(text) == text)
        }
    }
}
